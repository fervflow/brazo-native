// SPDX-License-Identifier: GPL-3.0-only
package dev.fervflow.brazonative

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder

/**
 * Minimal foreground service that keeps the Brazo Native session process
 * alive while the Activity is in the background. The display server itself
 * lives in the app process; this service only supplies the foreground
 * lifecycle guarantee and the ongoing notification.
 */
class SessionService : Service() {
    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        ensureChannel()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val notification = buildNotification()
        if (Build.VERSION.SDK_INT >= 34) {
            startForeground(
                NOTIFICATION_ID,
                notification,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE,
            )
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }
        return START_STICKY
    }

    private fun ensureChannel() {
        val nm = getSystemService(NotificationManager::class.java)
        val channel = NotificationChannel(
            CHANNEL_ID,
            "Brazo Native session",
            NotificationManager.IMPORTANCE_LOW,
        ).apply {
            description = "Keeps the native Linux desktop session running"
            setShowBadge(false)
        }
        nm.createNotificationChannel(channel)
    }

    private fun buildNotification(): Notification =
        Notification.Builder(this, CHANNEL_ID)
            .setSmallIcon(android.R.drawable.stat_sys_download_done)
            .setContentTitle("Brazo Native")
            .setContentText("Linux desktop session active")
            .setOngoing(true)
            .build()

    companion object {
        const val CHANNEL_ID = "brazo-native-session"
        const val NOTIFICATION_ID = 4210

        fun start(context: Context) {
            val intent = Intent(context, SessionService::class.java)
            context.startForegroundService(intent)
        }

        fun stop(context: Context) {
            context.stopService(Intent(context, SessionService::class.java))
        }
    }
}
