package com.ingun.explorer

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
import android.os.PowerManager

/** Keeps transfers and sharing alive while the app is in the background. */
class TransferService : Service() {
    companion object {
        private const val CHANNEL = "transfers"
        private const val ID = 1

        /** Starts that Android has not delivered yet, and whether to stop after them. Main thread only. */
        private var starting = 0
        private var finished = false

        fun update(c: Context, text: String?, percent: Int) {
            val i = Intent(c, TransferService::class.java)
            finished = text == null
            if (text == null) {
                // Android ends the app when a service stops before it could
                // show its notice, so one that is just starting stops itself.
                if (starting == 0) c.stopService(i)
                return
            }
            i.putExtra("text", text).putExtra("percent", percent)
            try {
                if (Build.VERSION.SDK_INT >= 26) c.startForegroundService(i) else c.startService(i)
                starting++
            } catch (_: IllegalStateException) {
                // Android refuses a new service while the app is in the
                // background; the transfer goes on without a notice.
            }
        }
    }

    private var lock: PowerManager.WakeLock? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val nm = getSystemService(NotificationManager::class.java)
        if (Build.VERSION.SDK_INT >= 26 && nm.getNotificationChannel(CHANNEL) == null) {
            nm.createNotificationChannel(NotificationChannel(CHANNEL, "IngUn Explorer", NotificationManager.IMPORTANCE_LOW))
        }
        val percent = intent?.getIntExtra("percent", 0) ?: 0
        @Suppress("DEPRECATION")
        val b = if (Build.VERSION.SDK_INT >= 26) Notification.Builder(this, CHANNEL) else Notification.Builder(this)
        val open = PendingIntent.getActivity(
            this,
            0,
            Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP),
            PendingIntent.FLAG_IMMUTABLE,
        )
        b.setContentTitle("IngUn Explorer")
            .setContentText(intent?.getStringExtra("text") ?: "")
            .setSmallIcon(R.drawable.ic_stat)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setContentIntent(open)
        if (percent > 0) b.setProgress(100, percent, false)
        if (Build.VERSION.SDK_INT >= 29) {
            startForeground(ID, b.build(), ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)
        } else {
            startForeground(ID, b.build())
        }
        starting = (starting - 1).coerceAtLeast(0)
        if (finished && starting == 0) {
            stopSelf()
            return START_NOT_STICKY
        }
        if (lock == null) {
            lock = getSystemService(PowerManager::class.java)
                .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "ingun:transfer")
                .apply { acquire(6 * 60 * 60 * 1000L) }
        }
        return START_NOT_STICKY
    }

    /** Android 15 ends this kind of service after six hours. */
    override fun onTimeout(startId: Int, fgsType: Int) = stopSelf()

    override fun onDestroy() {
        lock?.let { if (it.isHeld) it.release() }
        lock = null
        super.onDestroy()
    }
}
