package com.echolink.app.echolink

import android.app.Activity
import android.app.Application
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.media.AudioAttributes
import android.media.AudioDeviceCallback
import android.media.AudioDeviceInfo
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.media.MediaPlayer
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.util.Log
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.FlutterEngineCache
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel

/**
 * Application class owning the cached FlutterEngine and persistent MethodChannel /
 * BroadcastReceiver registrations so an active WebRTC voice session survives
 * MainActivity destruction when the user swipes EchoLink from Recent Apps.
 */
class EchoLinkApplication : Application() {

    companion object {
        const val ENGINE_ID = "echolink_shared_engine"
        private const val AUDIO_CHANNEL = "com.echolink.app/audio"
        private const val LOCATION_CHANNEL = "com.echolink.app/location"
        private const val TAG = "EchoLinkAudio"
    }

    private var audioChannel: MethodChannel? = null
    private var locationChannel: MethodChannel? = null
    private var receiversRegistered = false
    private var audioFocusRequest: AudioFocusRequest? = null
    private var hasAudioFocus = false
    private var ownsAudioMode = false
    private var lastVoiceStartMs = 0L
    private val mainHandler = Handler(Looper.getMainLooper())

    private val audioFocusChangeListener = AudioManager.OnAudioFocusChangeListener { focusChange ->
        // Ignore brief transient focus loss caused by flutter_webrtc's own AudioDeviceModule
        // requesting focus in the same process right as EchoLink starts a voice session.
        if (focusChange == AudioManager.AUDIOFOCUS_LOSS_TRANSIENT &&
            startedActivityCount > 0 &&
            (System.currentTimeMillis() - lastVoiceStartMs) < 400L
        ) {
            val am = getSystemService(Context.AUDIO_SERVICE) as AudioManager
            if (am.mode == AudioManager.MODE_IN_COMMUNICATION && ownsAudioMode) {
                Log.d(TAG, "Ignoring in-process WebRTC startup focus transition.")
                return@OnAudioFocusChangeListener
            }
        }
        val action = CallArbitrationPolicy.evaluateAudioFocusChange(
            focusChange = focusChange,
            echoLinkServiceRunning = EchoLinkForegroundService.isRunning,
            externalCallActive = isExternalCallActive(),
        )
        when (action) {
            CallArbitrationPolicy.FocusAction.YIELD_TO_EXTERNAL_CALL -> {
                hasAudioFocus = false
                ownsAudioMode = false
                // Never overwrite global AudioManager.mode here so an active SIM or
                // WhatsApp call keeps its own communication/in-call mode untouched.
                Log.i(TAG, "AudioFocus lost ($focusChange); yielding audio to external call.")
                mainHandler.post {
                    audioChannel?.invokeMethod(
                        "onAudioInterrupted",
                        mapOf(
                            "type" to "began",
                            "reason" to "external_call_or_focus_loss",
                            "shouldResume" to false,
                            "reactivated" to false,
                        )
                    )
                }
            }
            CallArbitrationPolicy.FocusAction.DUCK_IGNORED -> {
                // Ordinary notification/navigation ducking is not an external call.
                Log.d(TAG, "Ignoring transient ducking focus event.")
            }
            CallArbitrationPolicy.FocusAction.OS_PERMITS_RESUME -> {
                hasAudioFocus = true
                // Notify Flutter that the OS permits resumption, but require explicit
                // user Resume action rather than auto-reactivating microphone/speaker.
                Log.i(TAG, "AudioFocus regained; OS permits user-initiated resume.")
                mainHandler.post {
                    audioChannel?.invokeMethod(
                        "onAudioInterrupted",
                        mapOf(
                            "type" to "ended",
                            "reason" to "audio_focus_regained",
                            "shouldResume" to true,
                            "reactivated" to false,
                        )
                    )
                }
            }
            CallArbitrationPolicy.FocusAction.NONE -> Unit
        }
    }

    @Volatile
    var startedActivityCount: Int = 0
        private set

    private val stopReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            Log.i(TAG, "Forwarding notification stop request to Flutter audio channel.")
            releaseAudioSessionResources()
            audioChannel?.invokeMethod("onStopSharingRequested", null)
        }
    }

    private val muteToggleReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            Log.i(TAG, "Forwarding notification mute toggle to Flutter audio channel.")
            audioChannel?.invokeMethod("onNotificationMuteToggled", null)
        }
    }

    private val locationStopReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            locationChannel?.invokeMethod("onStopLocationRequested", null)
        }
    }

    private val locationStateReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            if (intent == null) return
            val payload = mapOf(
                "isSharing" to intent.getBooleanExtra("isSharing", false),
                "pendingCount" to intent.getIntExtra("pendingCount", 0),
                "lastUploadedAt" to intent.getStringExtra("lastUploadedAt"),
                "lastRecordJson" to intent.getStringExtra("lastRecordJson"),
                "lastError" to intent.getStringExtra("lastError"),
            )
            locationChannel?.invokeMethod("onLocationStateChanged", payload)
        }
    }

    override fun onCreate() {
        super.onCreate()
        registerBluetoothRouteCallback()
        registerActivityLifecycleCallbacks(object : ActivityLifecycleCallbacks {
            override fun onActivityCreated(activity: Activity, savedInstanceState: Bundle?) {}
            override fun onActivityStarted(activity: Activity) {
                val wasBackground = startedActivityCount == 0
                startedActivityCount++
                if (wasBackground) {
                    mainHandler.post {
                        audioChannel?.invokeMethod(
                            "onAppLifecycleChanged",
                            mapOf("state" to "foreground")
                        )
                    }
                }
            }
            override fun onActivityResumed(activity: Activity) {}
            override fun onActivityPaused(activity: Activity) {}
            override fun onActivityStopped(activity: Activity) {
                startedActivityCount = (startedActivityCount - 1).coerceAtLeast(0)
                if (startedActivityCount == 0) {
                    mainHandler.post {
                        audioChannel?.invokeMethod(
                            "onAppLifecycleChanged",
                            mapOf("state" to "background")
                        )
                    }
                }
            }
            override fun onActivitySaveInstanceState(activity: Activity, outState: Bundle) {}
            override fun onActivityDestroyed(activity: Activity) {}
        })
    }

    fun getOrCreateFlutterEngine(): FlutterEngine {
        val cache = FlutterEngineCache.getInstance()
        cache.get(ENGINE_ID)?.let { existing ->
            return existing
        }

        val engine = FlutterEngine(this)
        engine.dartExecutor.executeDartEntrypoint(
            DartExecutor.DartEntrypoint.createDefault()
        )
        setupChannels(engine)
        registerAppReceivers()
        cache.put(ENGINE_ID, engine)
        Log.i(TAG, "Created and cached shared FlutterEngine ($ENGINE_ID).")
        return engine
    }

    private fun setupChannels(flutterEngine: FlutterEngine) {
        audioChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, AUDIO_CHANNEL).apply {
            setMethodCallHandler { call, result ->
                when (call.method) {
                    "startVoiceSession" -> {
                        val partnerName = call.argument<String>("partnerName") ?: "your partner"
                        val includeMic = call.argument<Boolean>("includeMicrophone") ?: false
                        val includePlayback = call.argument<Boolean>("includeMediaPlayback") ?: true
                        val callType = call.argument<String>("callType") ?: "voice"
                        val isMuted = call.argument<Boolean>("isMuted") ?: false
                        result.success(
                            startOrPromoteVoiceService(
                                partnerName = partnerName,
                                includeMic = includeMic,
                                includePlayback = includePlayback,
                                callType = callType,
                                isMuted = isMuted,
                            )
                        )
                    }
                    "startTransmitterSession" -> {
                        val partnerName = call.argument<String>("partnerName") ?: "your partner"
                        result.success(
                            startOrPromoteVoiceService(
                                partnerName = partnerName,
                                includeMic = true,
                                includePlayback = true,
                            )
                        )
                    }
                    "startListenerSession" -> {
                        val partnerName = call.argument<String>("partnerName") ?: "your partner"
                        result.success(
                            startOrPromoteVoiceService(
                                partnerName = partnerName,
                                includeMic = false,
                                includePlayback = true,
                            )
                        )
                    }
                    "stopAudioSession" -> {
                        EchoLinkForegroundService.stop(this@EchoLinkApplication)
                        releaseAudioSessionResources()
                        result.success(null)
                    }
                    "isExternalCallActive" -> {
                        result.success(isExternalCallActive())
                    }
                    "reactivateAudioSession" -> {
                        val am = getSystemService(Context.AUDIO_SERVICE) as AudioManager
                        if (isExternalCallActive()) {
                            result.success(false)
                        } else {
                            val ok = requestVoiceAudioFocus()
                            if (ok) {
                                am.mode = AudioManager.MODE_IN_COMMUNICATION
                                ownsAudioMode = true
                            }
                            result.success(ok)
                        }
                    }
                    "setMicMuted" -> {
                        val muted = call.argument<Boolean>("muted") ?: false
                        EchoLinkForegroundService.updateMuteState(this@EchoLinkApplication, muted)
                        result.success(null)
                    }
                    "setAudioRoute" -> {
                        val route = call.argument<String>("route") ?: "earpiece"
                        applyAudioRoute(route)
                        result.success(null)
                    }
                    "playBundledTone" -> {
                        playBundledTone()
                        result.success(null)
                    }
                    "getVoiceServiceState" -> {
                        result.success(
                            mapOf(
                                "isRunning" to EchoLinkForegroundService.isRunning,
                                "includesMic" to EchoLinkForegroundService.activeIncludesMic,
                                "includesPlayback" to EchoLinkForegroundService.activeIncludesPlayback,
                            )
                        )
                    }
                    else -> result.notImplemented()
                }
            }
        }

        locationChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, LOCATION_CHANNEL).apply {
            setMethodCallHandler { call, result ->
                when (call.method) {
                    "startLocationSharing" -> {
                        val pairId = call.argument<String>("pairId") ?: ""
                        val transmitterUserId = call.argument<String>("transmitterUserId") ?: ""
                        val workerBaseUrl = call.argument<String>("workerBaseUrl") ?: ""
                        val idToken = call.argument<String>("idToken") ?: ""
                        val sessionGeneration = (call.argument<Number>("sessionGeneration"))?.toInt() ?: 0
                        Log.i("EchoLinkLocation", "Application invoking EchoLinkLocationService.start(pairId=$pairId)")
                        try {
                            EchoLinkLocationService.start(
                                this@EchoLinkApplication,
                                pairId = pairId,
                                transmitterUserId = transmitterUserId,
                                workerBaseUrl = workerBaseUrl,
                                idToken = idToken,
                                sessionGeneration = sessionGeneration,
                            )
                            result.success(true)
                        } catch (e: Exception) {
                            Log.e("EchoLinkLocation", "Failed to start EchoLinkLocationService: ${e.message}")
                            result.success(false)
                        }
                    }
                    "stopLocationSharing" -> {
                        Log.i("EchoLinkLocation", "Application invoking EchoLinkLocationService.stop()")
                        EchoLinkLocationService.stop(this@EchoLinkApplication)
                        result.success(true)
                    }
                    "updateAuthToken" -> {
                        val idToken = call.argument<String>("idToken") ?: ""
                        EchoLinkLocationService.updateToken(this@EchoLinkApplication, idToken)
                        result.success(true)
                    }
                    "flushPendingLocations" -> {
                        EchoLinkLocationService.flush(this@EchoLinkApplication)
                        result.success(true)
                    }
                    "getLocationServiceState" -> {
                        val prefs = getSharedPreferences(EchoLinkLocationService.PREFS_NAME, Context.MODE_PRIVATE)
                        result.success(
                            mapOf(
                                "isSharing" to EchoLinkLocationService.isSharingActive(this@EchoLinkApplication),
                                "lastUploadedAt" to prefs.getString(EchoLinkLocationService.KEY_LAST_UPLOADED_AT, null),
                                "lastRecordJson" to prefs.getString(EchoLinkLocationService.KEY_LAST_RECORD_JSON, null),
                            )
                        )
                    }
                    "openBatteryOptimizationSettings" -> {
                        try {
                            val intent = Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS).apply {
                                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            }
                            startActivity(intent)
                            result.success(true)
                        } catch (_: Exception) {
                            result.success(false)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
        }
    }

    private fun registerBluetoothRouteCallback() {
        val am = getSystemService(Context.AUDIO_SERVICE) as AudioManager
        fun reportBt() {
            val devices = am.getDevices(AudioManager.GET_DEVICES_OUTPUTS)
            val btActive = devices.any { d ->
                d.type == AudioDeviceInfo.TYPE_BLUETOOTH_SCO ||
                    d.type == AudioDeviceInfo.TYPE_BLUETOOTH_A2DP ||
                    (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S &&
                        d.type == AudioDeviceInfo.TYPE_BLE_HEADSET)
            }
            mainHandler.post {
                audioChannel?.invokeMethod(
                    "onAudioRouteChanged",
                    mapOf("bluetoothActive" to btActive)
                )
            }
        }
        am.registerAudioDeviceCallback(object : AudioDeviceCallback() {
            override fun onAudioDevicesAdded(addedDevices: Array<out AudioDeviceInfo>?) {
                reportBt()
            }

            override fun onAudioDevicesRemoved(removedDevices: Array<out AudioDeviceInfo>?) {
                reportBt()
            }
        }, mainHandler)
    }

    private fun isExternalCallActive(): Boolean {
        val am = getSystemService(Context.AUDIO_SERVICE) as AudioManager
        return CallArbitrationPolicy.isExternalCallActive(
            audioMode = am.mode,
            echoLinkServiceRunning = EchoLinkForegroundService.isRunning,
            echoLinkHasAudioFocus = hasAudioFocus,
            echoLinkOwnsAudioMode = ownsAudioMode,
        )
    }

    private fun releaseAudioSessionResources() {
        val wasExternalActive = isExternalCallActive()
        abandonVoiceAudioFocus()
        val audioManager = getSystemService(Context.AUDIO_SERVICE) as AudioManager
        if (CallArbitrationPolicy.shouldResetAudioModeOnStop(audioManager.mode, wasExternalActive)) {
            audioManager.mode = AudioManager.MODE_NORMAL
        }
        ownsAudioMode = false
    }

    private fun playBundledTone() {
        try {
            val mp = MediaPlayer.create(this, R.raw.echolink_tone) ?: return
            mp.setOnCompletionListener { it.release() }
            mp.setOnErrorListener { player, _, _ ->
                player.release()
                true
            }
            mp.start()
        } catch (e: Exception) {
            Log.w(TAG, "Failed to play bundled tone: ${e.message}")
        }
    }

    private fun applyAudioRoute(route: String) {
        val am = getSystemService(Context.AUDIO_SERVICE) as AudioManager
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            val devices = am.availableCommunicationDevices
            val targetDevice = when (route) {
                "loudspeaker" -> devices.firstOrNull { it.type == AudioDeviceInfo.TYPE_BUILTIN_SPEAKER }
                "bluetooth" -> devices.firstOrNull {
                    it.type == AudioDeviceInfo.TYPE_BLE_HEADSET ||
                        it.type == AudioDeviceInfo.TYPE_BLUETOOTH_SCO ||
                        it.type == AudioDeviceInfo.TYPE_HEARING_AID
                }
                else -> devices.firstOrNull { it.type == AudioDeviceInfo.TYPE_BUILTIN_EARPIECE }
            }
            if (targetDevice != null) {
                am.setCommunicationDevice(targetDevice)
            } else if (route == "earpiece") {
                am.clearCommunicationDevice()
            }
        } else {
            @Suppress("DEPRECATION")
            when (route) {
                "loudspeaker" -> {
                    am.stopBluetoothSco()
                    am.isBluetoothScoOn = false
                    am.isSpeakerphoneOn = true
                }
                "bluetooth" -> {
                    am.isSpeakerphoneOn = false
                    am.startBluetoothSco()
                    am.isBluetoothScoOn = true
                }
                else -> {
                    am.stopBluetoothSco()
                    am.isBluetoothScoOn = false
                    am.isSpeakerphoneOn = false
                }
            }
        }
    }

    private fun requestVoiceAudioFocus(): Boolean {
        val am = getSystemService(Context.AUDIO_SERVICE) as AudioManager
        val res = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val attrs = AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_VOICE_COMMUNICATION)
                .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                .build()
            val req = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT)
                .setAudioAttributes(attrs)
                .setAcceptsDelayedFocusGain(false)
                .setOnAudioFocusChangeListener(audioFocusChangeListener)
                .build()
            audioFocusRequest = req
            am.requestAudioFocus(req)
        } else {
            @Suppress("DEPRECATION")
            am.requestAudioFocus(
                audioFocusChangeListener,
                AudioManager.STREAM_VOICE_CALL,
                AudioManager.AUDIOFOCUS_GAIN_TRANSIENT
            )
        }
        hasAudioFocus = (res == AudioManager.AUDIOFOCUS_REQUEST_GRANTED)
        if (!hasAudioFocus) {
            abandonVoiceAudioFocus()
        }
        return hasAudioFocus
    }

    private fun abandonVoiceAudioFocus() {
        val am = getSystemService(Context.AUDIO_SERVICE) as AudioManager
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            audioFocusRequest?.let { am.abandonAudioFocusRequest(it) }
            audioFocusRequest = null
        } else {
            @Suppress("DEPRECATION")
            am.abandonAudioFocus(audioFocusChangeListener)
        }
        hasAudioFocus = false
    }

    private fun startOrPromoteVoiceService(
        partnerName: String,
        includeMic: Boolean,
        includePlayback: Boolean,
        callType: String = "voice",
        isMuted: Boolean = false,
    ): Boolean {
        if (isExternalCallActive()) {
            Log.w(TAG, "Refusing to steal audio focus while an external phone/VoIP call is active.")
            return false
        }
        // Android 14+ prohibits starting or promoting a microphone foreground
        // service from the background when microphone was not already active.
        if (includeMic && !EchoLinkForegroundService.activeIncludesMic && startedActivityCount <= 0) {
            Log.w(TAG, "Refusing to start/promote microphone FGS while app is not visible.")
            return false
        }
        if (!EchoLinkForegroundService.isRunning && startedActivityCount <= 0) {
            Log.w(TAG, "Refusing to start voice FGS while app is not visible.")
            return false
        }
        val focusOk = requestVoiceAudioFocus()
        if (!focusOk) {
            Log.w(TAG, "AudioFocus request denied; yielding to higher-priority audio.")
            return false
        }
        val started = EchoLinkForegroundService.startOrUpdate(
            context = this,
            partnerName = partnerName,
            includeMicrophone = includeMic,
            includeMediaPlayback = includePlayback,
            callType = callType,
            isMuted = isMuted,
        )
        if (started) {
            lastVoiceStartMs = System.currentTimeMillis()
            val audioManager = getSystemService(Context.AUDIO_SERVICE) as AudioManager
            audioManager.mode = AudioManager.MODE_IN_COMMUNICATION
            ownsAudioMode = true
        }
        return started
    }

    private fun registerAppReceivers() {
        if (receiversRegistered) return
        receiversRegistered = true
        val filter = IntentFilter(EchoLinkForegroundService.BROADCAST_STOP_REQUESTED)
        val muteFilter = IntentFilter(EchoLinkForegroundService.BROADCAST_MUTE_TOGGLED)
        val locStopFilter = IntentFilter(EchoLinkLocationService.BROADCAST_LOCATION_STOP_REQUESTED)
        val locStateFilter = IntentFilter(EchoLinkLocationService.BROADCAST_LOCATION_STATE)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            registerReceiver(stopReceiver, filter, Context.RECEIVER_NOT_EXPORTED)
            registerReceiver(muteToggleReceiver, muteFilter, Context.RECEIVER_NOT_EXPORTED)
            registerReceiver(locationStopReceiver, locStopFilter, Context.RECEIVER_NOT_EXPORTED)
            registerReceiver(locationStateReceiver, locStateFilter, Context.RECEIVER_NOT_EXPORTED)
        } else {
            @Suppress("UnspecifiedRegisterReceiverFlag")
            registerReceiver(stopReceiver, filter)
            @Suppress("UnspecifiedRegisterReceiverFlag")
            registerReceiver(muteToggleReceiver, muteFilter)
            @Suppress("UnspecifiedRegisterReceiverFlag")
            registerReceiver(locationStopReceiver, locStopFilter)
            @Suppress("UnspecifiedRegisterReceiverFlag")
            registerReceiver(locationStateReceiver, locStateFilter)
        }
    }
}
