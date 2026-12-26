package com.pengstem.baidunetgo.backup

import android.Manifest
import android.annotation.SuppressLint
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import com.pengstem.baidunetgo.MainActivity
import com.pengstem.baidunetgo.R
import org.json.JSONObject

/**
 * 备份进度/结果通知。WorkManager 的周期任务与手动备份的前台服务共用同一个
 * 低优先级渠道；进度通知在手动备份时带「取消备份」动作，由前台服务处理。
 *
 * 通知权限（Android 13+）由 Flutter 在用户开启自动备份或开始手动备份时请求；
 * 前台服务通知即使没有权限也会在系统任务管理器中显示，但普通通知更新会被
 * 系统丢弃，所以这里统一先检查权限。
 */
object BackupNotifications {

    const val CHANNEL_ID = "backup-progress"
    const val PROGRESS_NOTIFICATION_ID = 1001
    const val RESULT_NOTIFICATION_ID = 1002
    const val AUTO_NOTIFICATION_ID = 1003

    fun ensureChannel(context: Context) {
        val manager = context.getSystemService(NotificationManager::class.java) ?: return
        val channel = NotificationChannel(
            CHANNEL_ID,
            context.getString(R.string.bng_notify_channel_name),
            NotificationManager.IMPORTANCE_LOW,
        ).apply {
            description = context.getString(R.string.bng_notify_channel_desc)
            setShowBadge(false)
            enableVibration(false)
        }
        manager.createNotificationChannel(channel)
    }

    fun preparing(context: Context, title: String): Notification =
        base(context, title)
            .setContentText(context.getString(R.string.bng_notify_preparing))
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setSilent(true)
            .setContentIntent(openAppIntent(context))
            .build()

    fun progress(
        context: Context,
        title: String,
        status: JSONObject,
        cancelIntent: PendingIntent?,
    ): Notification {
        val percent = percent(status)
        val file = currentFile(status)
        val text = if (file.isEmpty()) {
            context.getString(R.string.bng_notify_preparing)
        } else {
            context.getString(R.string.bng_notify_running, file)
        }
        val builder = base(context, title)
            .setContentText(text)
            .setSubText(summary(context, status))
            .setProgress(100, percent, false)
            .setOnlyAlertOnce(true)
            .setOngoing(true)
            .setSilent(true)
            .setContentIntent(openAppIntent(context))
        if (cancelIntent != null) {
            builder.addAction(
                R.drawable.ic_stat_backup,
                context.getString(R.string.bng_notify_cancel),
                cancelIntent,
            )
        }
        return builder.build()
    }

    fun result(
        context: Context,
        title: String,
        status: JSONObject,
        cancelled: Boolean,
    ): Notification {
        val lastError = status.optString("lastError")
        val text = when {
            cancelled -> context.getString(R.string.bng_notify_cancelled)
            lastError.isNotEmpty() -> context.getString(R.string.bng_notify_failed, lastError)
            else -> context.getString(
                R.string.bng_notify_done,
                status.optInt("uploaded", 0),
                status.optInt("skipped", 0),
                status.optInt("failed", 0),
            )
        }
        return base(context, title)
            .setContentText(text)
            .setStyle(NotificationCompat.BigTextStyle().bigText(text))
            .setOngoing(false)
            .setAutoCancel(true)
            .setContentIntent(openAppIntent(context))
            .build()
    }

    fun percent(status: JSONObject): Int {
        val progress = status.optJSONObject("progress")
        val done = progress?.optLong("done", 0) ?: 0
        val total = progress?.optLong("total", 0) ?: 0
        if (total <= 0) return 0
        return ((done * 100) / total).toInt().coerceIn(0, 100)
    }

    fun currentFile(status: JSONObject): String {
        val progress = status.optJSONObject("progress")
        return progress?.optString("file").orEmpty()
            .substringAfterLast('/')
            .take(48)
    }

    fun summary(context: Context, status: JSONObject): String =
        context.getString(
            R.string.bng_notify_summary,
            status.optInt("uploaded", 0),
            status.optInt("skipped", 0),
            status.optInt("failed", 0),
        )

    fun canPostNotifications(context: Context): Boolean =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            ContextCompat.checkSelfPermission(context, Manifest.permission.POST_NOTIFICATIONS) ==
                PackageManager.PERMISSION_GRANTED
        } else {
            NotificationManagerCompat.from(context).areNotificationsEnabled()
        }

    @SuppressLint("MissingPermission")
    fun notify(context: Context, id: Int, notification: Notification) {
        if (!canPostNotifications(context)) return
        runCatching {
            NotificationManagerCompat.from(context).notify(id, notification)
        }
    }

    fun cancelIntent(context: Context): PendingIntent = PendingIntent.getService(
        context,
        REQUEST_CANCEL,
        Intent(context, BackupForegroundService::class.java)
            .setAction(BackupForegroundService.ACTION_CANCEL),
        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
    )

    private fun openAppIntent(context: Context): PendingIntent = PendingIntent.getActivity(
        context,
        REQUEST_OPEN,
        Intent(context, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
        },
        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
    )

    private fun base(context: Context, title: String): NotificationCompat.Builder =
        NotificationCompat.Builder(context, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_stat_backup)
            .setContentTitle(title)
            .setCategory(NotificationCompat.CATEGORY_PROGRESS)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE)

    private const val REQUEST_CANCEL = 10
    private const val REQUEST_OPEN = 11
}
