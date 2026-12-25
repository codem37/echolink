package com.echolink.app.echolink

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.media.AudioManager
import android.os.Build
import android.provider.Settings
import android.util.Log
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val channelName = "com.echolink.app/audio"
    private val locationChannelName = "com.echolink.app/location"
    private var methodChannel: MethodChannel? = null
    private var locationChannel: MethodChannel? = null

    private val stopReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            methodChannel?.invokeMethod("onStopSharingRequested", null)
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

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        methodChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
        methodChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "startTransmitterSession" -> {
                    val partnerName = call.argument<String>("partnerName") ?: "your partner"
                    val audioManager = getSystemService(Context.AUDIO_SERVICE) as AudioManager
                    audioManager.mode = AudioManager.MODE_IN_COMMUNICATION
                    EchoLinkForegroundService.start(this, partnerName)
                    result.success(true)
                }
                "startListenerSession" -> {
                    val audioManager = getSystemService(Context.AUDIO_SERVICE) as AudioManager
                    audioManager.mode = AudioManager.MODE_IN_COMMUNICATION
                    result.success(true)
                }
                "stopAudioSession" -> {
                    EchoLinkForegroundService.stop(this)
                    val audioManager = getSystemService(Context.AUDIO_SERVICE) as AudioManager
                    audioManager.mode = AudioManager.MODE_NORMAL
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }

        val filter = IntentFilter(EchoLinkForegroundService.BROADCAST_STOP_REQUESTED)
        val locStopFilter = IntentFilter(EchoLinkLocationService.BROADCAST_LOCATION_STOP_REQUESTED)
        val locStateFilter = IntentFilter(EchoLinkLocationService.BROADCAST_LOCATION_STATE)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            registerReceiver(stopReceiver, filter, Context.RECEIVER_NOT_EXPORTED)
            registerReceiver(locationStopReceiver, locStopFilter, Context.RECEIVER_NOT_EXPORTED)
            registerReceiver(locationStateReceiver, locStateFilter, Context.RECEIVER_NOT_EXPORTED)
        } else {
            @Suppress("UnspecifiedRegisterReceiverFlag")
            registerReceiver(stopReceiver, filter)
            @Suppress("UnspecifiedRegisterReceiverFlag")
            registerReceiver(locationStopReceiver, locStopFilter)
            @Suppress("UnspecifiedRegisterReceiverFlag")
            registerReceiver(locationStateReceiver, locStateFilter)
        }

        locationChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, locationChannelName)
        locationChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "startLocationSharing" -> {
                    val pairId = call.argument<String>("pairId") ?: ""
                    val transmitterUserId = call.argument<String>("transmitterUserId") ?: ""
                    val workerBaseUrl = call.argument<String>("workerBaseUrl") ?: ""
                    val idToken = call.argument<String>("idToken") ?: ""
                    Log.i("EchoLinkLocation", "MainActivity invoking EchoLinkLocationService.start(pairId=$pairId)")
                    try {
                        EchoLinkLocationService.start(
                            this,
                            pairId = pairId,
                            transmitterUserId = transmitterUserId,
                            workerBaseUrl = workerBaseUrl,
                            idToken = idToken,
                        )
                        result.success(true)
                    } catch (e: Exception) {
                        Log.e("EchoLinkLocation", "Failed to start EchoLinkLocationService: ${e.message}")
                        result.success(false)
                    }
                }
                "stopLocationSharing" -> {
                    Log.i("EchoLinkLocation", "MainActivity invoking EchoLinkLocationService.stop()")
                    EchoLinkLocationService.stop(this)
                    result.success(true)
                }
                "updateAuthToken" -> {
                    val idToken = call.argument<String>("idToken") ?: ""
                    EchoLinkLocationService.updateToken(this, idToken)
                    result.success(true)
                }
                "flushPendingLocations" -> {
                    EchoLinkLocationService.flush(this)
                    result.success(true)
                }
                "getLocationServiceState" -> {
                    val prefs = getSharedPreferences(EchoLinkLocationService.PREFS_NAME, Context.MODE_PRIVATE)
                    result.success(
                        mapOf(
                            "isSharing" to EchoLinkLocationService.isSharingActive(this),
                            "lastUploadedAt" to prefs.getString(EchoLinkLocationService.KEY_LAST_UPLOADED_AT, null),
                            "lastRecordJson" to prefs.getString(EchoLinkLocationService.KEY_LAST_RECORD_JSON, null),
                        )
                    )
                }
                "openBatteryOptimizationSettings" -> {
                    try {
                        val intent = Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS)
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

    override fun onDestroy() {
        try {
            unregisterReceiver(stopReceiver)
        } catch (_: IllegalArgumentException) {
        }
        try {
            unregisterReceiver(locationStopReceiver)
        } catch (_: IllegalArgumentException) {
        }
        try {
            unregisterReceiver(locationStateReceiver)
        } catch (_: IllegalArgumentException) {
        }
        super.onDestroy()
    }
}
