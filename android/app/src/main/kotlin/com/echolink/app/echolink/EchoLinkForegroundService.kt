package com.echolink.app.echolink

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import androidx.core.app.NotificationCompat

/**
 * Foreground service keeping Person A's explicit microphone stream alive when
 * the app moves to the background on Android, with a persistent notification
 * and an immediate "Stop Sharing" action.
 */
class EchoLinkForegroundService : Service() {

    companion object {
        const val CHANNEL_ID = "echolink_live_audio"
        const val NOTIFICATION_ID = 4101
        const val ACTION_START = "com.echolink.app.action.START_MIC"
        const val ACTION_STOP_FROM_NOTIFICATION = "com.echolink.app.action.STOP_FROM_NOTIFICATION"
        const val BROADCAST_STOP_REQUESTED = "com.echolink.app.broadcast.STOP_REQUESTED"
        const val EXTRA_PARTNER_NAME = "partnerName"

        fun start(context: Context, partnerName: String) {
            val intent = Intent(context, EchoLinkForegroundService::class.java).apply {
                action = ACTION_START
                putExtra(EXTRA_PARTNER_NAME, partnerName)
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                context.startForegroundService(intent)
            } else {
                context.startService(intent)
            }
        }

        fun stop(context: Context) {
            context.stopService(Intent(context, EchoLinkForegroundService::class.java))
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_STOP_FROM_NOTIFICATION -> {
                sendBroadcast(Intent(BROADCAST_STOP_REQUESTED).setPackage(packageName))
                stopForeground(STOP_FOREGROUND_REMOVE)
                stopSelf()
                return START_NOT_STICKY
            }
            ACTION_START, null -> {
                val partner = intent?.getStringExtra(EXTRA_PARTNER_NAME) ?: "your partner"
                ensureChannel()
                val notification = buildNotification(partner)
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    startForeground(
                        NOTIFICATION_ID,
                        notification,
                        ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE
                    )
                } else {
                    startForeground(NOTIFICATION_ID, notification)
                }
            }
        }
        return START_NOT_STICKY
    }

    private fun ensureChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val manager = getSystemService(NotificationManager::class.java)
            if (manager.getNotificationChannel(CHANNEL_ID) == null) {
                val channel = NotificationChannel(
                    CHANNEL_ID,
                    "EchoLink Live Microphone",
                    NotificationManager.IMPORTANCE_LOW
                ).apply {
                    description = "Shown while your microphone is actively shared with your paired partner."
                    setShowBadge(false)
                }
                manager.createNotificationChannel(channel)
            }
        }
    }

    private fun buildNotification(partnerName: String): Notification {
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

        return NotificationCompat.Builder(this, CHANNEL_ID)
            .setContentTitle("EchoLink Microphone Active")
            .setContentText("Streaming live audio to $partnerName")
            .setSmallIcon(android.R.drawable.ic_btn_speak_now)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setContentIntent(openPendingIntent)
            .addAction(
                android.R.drawable.ic_media_pause,
                "Stop Sharing",
                stopPendingIntent
            )
            .build()
    }
}
