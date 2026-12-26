package com.echolink.app.echolink

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.net.wifi.WifiManager
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import android.util.Log
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat

/**
 * Foreground service keeping EchoLink's live WebRTC voice session alive when
 * the app moves to the background, the screen is locked, or the task is swiped
 * away from Recent Apps on Android.
 *
 * Service types are selected by active media capabilities (microphone,
 * mediaPlayback, or both for full-duplex bilateral audio), not by static role.
 */
class EchoLinkForegroundService : Service() {

    private var wakeLock: PowerManager.WakeLock? = null
    private var wifiLock: WifiManager.WifiLock? = null

    companion object {
        private const val TAG = "EchoLinkAudio"
        const val CHANNEL_ID = "echolink_live_audio"
        const val NOTIFICATION_ID = 4101
        const val ACTION_START_VOICE = "com.echolink.app.action.START_VOICE"
        const val ACTION_STOP_FROM_NOTIFICATION = "com.echolink.app.action.STOP_FROM_NOTIFICATION"
        const val ACTION_TOGGLE_MUTE_FROM_NOTIFICATION = "com.echolink.app.action.TOGGLE_MUTE_FROM_NOTIFICATION"
        const val ACTION_UPDATE_MUTE_FROM_APP = "com.echolink.app.action.UPDATE_MUTE_FROM_APP"
        const val BROADCAST_STOP_REQUESTED = "com.echolink.app.broadcast.STOP_REQUESTED"
        const val BROADCAST_MUTE_TOGGLED = "com.echolink.app.broadcast.MUTE_TOGGLED"
        const val EXTRA_PARTNER_NAME = "partnerName"
        const val EXTRA_INCLUDE_MICROPHONE = "includeMicrophone"
        const val EXTRA_INCLUDE_MEDIA_PLAYBACK = "includeMediaPlayback"
        const val EXTRA_CALL_TYPE = "callType"
        const val EXTRA_IS_MUTED = "isMuted"

        @Volatile
        var callStartTimestampMs: Long = 0L
            private set

        @Volatile
        var lastPartnerName: String = "your partner"
            private set

        @Volatile
        var lastCallType: String = "voice"
            private set

        @Volatile
        var lastIsMuted: Boolean = false
            private set

        @Volatile
        var isRunning: Boolean = false
            private set

        @Volatile
        var activeIncludesMic: Boolean = false
            private set

        @Volatile
        var activeIncludesPlayback: Boolean = false
            private set

        fun startOrUpdate(
            context: Context,
            partnerName: String,
            includeMicrophone: Boolean,
            includeMediaPlayback: Boolean,
            callType: String = "voice",
            isMuted: Boolean = false,
        ): Boolean {
            if (!includeMicrophone && !includeMediaPlayback) {
                stop(context)
                return false
            }
            if (includeMicrophone &&
                ContextCompat.checkSelfPermission(context, Manifest.permission.RECORD_AUDIO)
                != PackageManager.PERMISSION_GRANTED
            ) {
                Log.w(TAG, "Cannot start/promote microphone FGS: RECORD_AUDIO not granted.")
                return false
            }
            val intent = Intent(context, EchoLinkForegroundService::class.java).apply {
                action = ACTION_START_VOICE
                putExtra(EXTRA_PARTNER_NAME, partnerName)
                putExtra(EXTRA_INCLUDE_MICROPHONE, includeMicrophone)
                putExtra(EXTRA_INCLUDE_MEDIA_PLAYBACK, includeMediaPlayback)
                putExtra(EXTRA_CALL_TYPE, callType)
                putExtra(EXTRA_IS_MUTED, isMuted)
            }
            return try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    context.startForegroundService(intent)
                } else {
                    context.startService(intent)
                }
                isRunning = true
                activeIncludesMic = includeMicrophone
                activeIncludesPlayback = includeMediaPlayback
                true
            } catch (e: Exception) {
                isRunning = false
                activeIncludesMic = false
                activeIncludesPlayback = false
                Log.e(TAG, "Failed to start/update EchoLinkForegroundService: ${e.message}", e)
                false
            }
        }

        fun updateMuteState(context: Context, isMuted: Boolean) {
            lastIsMuted = isMuted
            if (!isRunning) return
            val intent = Intent(context, EchoLinkForegroundService::class.java).apply {
                action = ACTION_UPDATE_MUTE_FROM_APP
                putExtra(EXTRA_IS_MUTED, isMuted)
            }
            try {
                context.startService(intent)
            } catch (e: Exception) {
                Log.w(TAG, "Failed to sync mute state to notification: ${e.message}")
            }
        }

        fun stop(context: Context) {
            isRunning = false
            activeIncludesMic = false
            activeIncludesPlayback = false
            callStartTimestampMs = 0L
            try {
                context.stopService(Intent(context, EchoLinkForegroundService::class.java))
            } catch (e: Exception) {
                Log.w(TAG, "Failed to stop EchoLinkForegroundService: ${e.message}")
            }
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_STOP_FROM_NOTIFICATION -> {
                Log.i(TAG, "Stop requested from voice session notification.")
                if (!isRunning) {
                    enterMinimalForegroundBeforeStop()
                }
                isRunning = false
                activeIncludesMic = false
                activeIncludesPlayback = false
                callStartTimestampMs = 0L
                sendBroadcast(Intent(BROADCAST_STOP_REQUESTED).setPackage(packageName))
                stopForegroundCompat()
                releaseLocks()
                stopSelf()
                return START_NOT_STICKY
            }
            ACTION_UPDATE_MUTE_FROM_APP -> {
                lastIsMuted = intent.getBooleanExtra(EXTRA_IS_MUTED, lastIsMuted)
                if (isRunning) {
                    val notification = buildCallNotification(
                        partner = lastPartnerName,
                        includeMic = activeIncludesMic,
                        includePlayback = activeIncludesPlayback,
                        callType = lastCallType,
                        isMuted = lastIsMuted,
                    )
                    val manager = getSystemService(NotificationManager::class.java)
                    manager.notify(NOTIFICATION_ID, notification)
                }
                return START_NOT_STICKY
            }
            ACTION_TOGGLE_MUTE_FROM_NOTIFICATION -> {
                lastIsMuted = !lastIsMuted
                sendBroadcast(Intent(BROADCAST_MUTE_TOGGLED).setPackage(packageName))
                if (isRunning) {
                    val notification = buildCallNotification(
                        partner = lastPartnerName,
                        includeMic = activeIncludesMic,
                        includePlayback = activeIncludesPlayback,
                        callType = lastCallType,
                        isMuted = lastIsMuted,
                    )
                    val manager = getSystemService(NotificationManager::class.java)
                    manager.notify(NOTIFICATION_ID, notification)
                }
                return START_NOT_STICKY
            }
            ACTION_START_VOICE, null -> {
                val partner = intent?.getStringExtra(EXTRA_PARTNER_NAME) ?: "your partner"
                val includeMic = intent?.getBooleanExtra(EXTRA_INCLUDE_MICROPHONE, true) ?: true
                val includePlayback = intent?.getBooleanExtra(EXTRA_INCLUDE_MEDIA_PLAYBACK, true) ?: true
                val callType = intent?.getStringExtra(EXTRA_CALL_TYPE) ?: "voice"
                val isMuted = intent?.getBooleanExtra(EXTRA_IS_MUTED, false) ?: false

                if (includeMic &&
                    ContextCompat.checkSelfPermission(this, Manifest.permission.RECORD_AUDIO)
                    != PackageManager.PERMISSION_GRANTED
                ) {
                    Log.e(TAG, "RECORD_AUDIO permission missing in onStartCommand; stopping.")
                    enterMinimalForegroundBeforeStop()
                    isRunning = false
                    activeIncludesMic = false
                    activeIncludesPlayback = false
                    callStartTimestampMs = 0L
                    stopForegroundCompat()
                    stopSelf()
                    return START_NOT_STICKY
                }

                if (callStartTimestampMs == 0L) {
                    callStartTimestampMs = System.currentTimeMillis()
                }
                lastPartnerName = partner
                lastCallType = callType
                lastIsMuted = isMuted

                ensureChannel()
                val notification = buildCallNotification(
                    partner = partner,
                    includeMic = includeMic,
                    includePlayback = includePlayback,
                    callType = callType,
                    isMuted = isMuted,
                )
                if (!enterForeground(notification, includeMic, includePlayback)) {
                    isRunning = false
                    activeIncludesMic = false
                    activeIncludesPlayback = false
                    stopSelf()
                    return START_NOT_STICKY
                }
                activeIncludesMic = includeMic
                activeIncludesPlayback = includePlayback
                isRunning = true
                acquireLocks()
                Log.i(
                    TAG,
                    "Voice foreground service active (mic=$includeMic, playback=$includePlayback)."
                )
            }
        }
        return START_NOT_STICKY
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        Log.i(
            TAG,
            "Task removed from Recent Apps (voiceServiceRunning=$isRunning, mic=$activeIncludesMic, playback=$activeIncludesPlayback)."
        )
        if (!isRunning) {
            stopSelf()
        }
        super.onTaskRemoved(rootIntent)
    }

    override fun onDestroy() {
        isRunning = false
        activeIncludesMic = false
        activeIncludesPlayback = false
        releaseLocks()
        Log.i(TAG, "EchoLinkForegroundService destroyed.")
        super.onDestroy()
    }

    private fun enterMinimalForegroundBeforeStop() {
        try {
            ensureChannel()
            val notification = buildCallNotification(
                partner = lastPartnerName,
                includeMic = false,
                includePlayback = true,
                callType = lastCallType,
                isMuted = lastIsMuted,
            )
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                startForeground(
                    NOTIFICATION_ID,
                    notification,
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK
                )
            } else {
                startForeground(NOTIFICATION_ID, notification)
            }
        } catch (e: Exception) {
            Log.w(TAG, "Could not enter minimal foreground before stop: ${e.message}")
        }
    }

    private fun enterForeground(
        notification: Notification,
        includeMic: Boolean,
        includePlayback: Boolean,
    ): Boolean {
        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                var fgsType = 0
                if (includeMic) {
                    fgsType = fgsType or ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE
                }
                if (includePlayback) {
                    fgsType = fgsType or ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK
                }
                startForeground(NOTIFICATION_ID, notification, fgsType)
            } else {
                startForeground(NOTIFICATION_ID, notification)
            }
            true
        } catch (e: Exception) {
            Log.e(TAG, "startForeground failed: ${e.message}", e)
            isRunning = false
            activeIncludesMic = false
            activeIncludesPlayback = false
            false
        }
    }

    private fun stopForegroundCompat() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
            stopForeground(STOP_FOREGROUND_REMOVE)
        } else {
            @Suppress("DEPRECATION")
            stopForeground(true)
        }
    }

    private fun acquireLocks() {
        try {
            if (wakeLock == null) {
                val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
                wakeLock = pm.newWakeLock(
                    PowerManager.PARTIAL_WAKE_LOCK,
                    "echolink:VoiceSessionWakeLock"
                ).apply {
                    setReferenceCounted(false)
                }
            }
            if (wakeLock?.isHeld == false) {
                wakeLock?.acquire(4 * 60 * 60 * 1000L)
            }
        } catch (e: Exception) {
            Log.w(TAG, "Could not acquire wakeLock: ${e.message}")
        }

        try {
            if (wifiLock == null) {
                val wm = applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
                val mode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    WifiManager.WIFI_MODE_FULL_LOW_LATENCY
                } else {
                    @Suppress("DEPRECATION")
                    WifiManager.WIFI_MODE_FULL_HIGH_PERF
                }
                wifiLock = wm.createWifiLock(mode, "echolink:VoiceSessionWifiLock").apply {
                    setReferenceCounted(false)
                }
            }
            if (wifiLock?.isHeld == false) {
                wifiLock?.acquire()
            }
        } catch (e: Exception) {
            Log.w(TAG, "Could not acquire wifiLock: ${e.message}")
        }
    }

    private fun releaseLocks() {
        try {
            if (wakeLock?.isHeld == true) {
                wakeLock?.release()
            }
        } catch (_: Exception) {
        }
        try {
            if (wifiLock?.isHeld == true) {
                wifiLock?.release()
            }
        } catch (_: Exception) {
        }
    }

    private fun ensureChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val manager = getSystemService(NotificationManager::class.java)
            if (manager.getNotificationChannel(CHANNEL_ID) == null) {
                val channel = NotificationChannel(
                    CHANNEL_ID,
                    "EchoLink Voice Session",
                    NotificationManager.IMPORTANCE_LOW
                ).apply {
                    description = "Shown while an EchoLink live voice session is active."
                    setShowBadge(false)
                }
                manager.createNotificationChannel(channel)
            }
        }
    }

    private fun buildCallNotification(
        partner: String,
        includeMic: Boolean,
        includePlayback: Boolean,
        callType: String,
        isMuted: Boolean,
    ): Notification {
        val isVideo = callType == "video"
        val (title, text, stopLabel) = when {
            isVideo -> Triple(
                "EchoLink Video Call · $partner",
                if (isMuted) "Active call (Microphone muted)" else "Tap to return to video call",
                "End Call"
            )
            includeMic && includePlayback -> Triple(
                "EchoLink Voice Call · $partner",
                if (isMuted) "Active call (Microphone muted)" else "Live two-way audio · Tap to return",
                "End Call"
            )
            includeMic -> Triple(
                "EchoLink Microphone Active · $partner",
                if (isMuted) "Microphone muted" else "Streaming live audio",
                "Stop Sharing"
            )
            else -> Triple(
                "EchoLink Listening · $partner",
                "Receiving live audio · Tap to return",
                "Disconnect"
            )
        }
        return buildNotification(
            title = title,
            text = text,
            actionLabel = stopLabel,
            includeMuteAction = includeMic,
            isMuted = isMuted,
        )
    }

    private fun buildNotification(
        title: String,
        text: String,
        actionLabel: String,
        includeMuteAction: Boolean = false,
        isMuted: Boolean = false,
    ): Notification {
        val openAppIntent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val openPendingIntent = PendingIntent.getActivity(
            this,
            0,
            openAppIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        val stopIntent = Intent(this, EchoLinkForegroundService::class.java).apply {
            action = ACTION_STOP_FROM_NOTIFICATION
        }
        val stopPendingIntent = PendingIntent.getService(
            this,
            1,
            stopIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        val builder = NotificationCompat.Builder(this, CHANNEL_ID)
            .setContentTitle(title)
            .setContentText(text)
            .setSmallIcon(android.R.drawable.ic_btn_speak_now)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setUsesChronometer(true)
            .setWhen(if (callStartTimestampMs > 0L) callStartTimestampMs else System.currentTimeMillis())
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setCategory(NotificationCompat.CATEGORY_CALL)
            .setContentIntent(openPendingIntent)

        if (includeMuteAction) {
            val muteIntent = Intent(this, EchoLinkForegroundService::class.java).apply {
                action = ACTION_TOGGLE_MUTE_FROM_NOTIFICATION
            }
            val mutePendingIntent = PendingIntent.getService(
                this,
                2,
                muteIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
            builder.addAction(
                android.R.drawable.ic_lock_silent_mode,
                if (isMuted) "Unmute" else "Mute",
                mutePendingIntent
            )
        }

        return builder
            .addAction(
                android.R.drawable.ic_media_pause,
                actionLabel,
                stopPendingIntent
            )
            .build()
    }
}
