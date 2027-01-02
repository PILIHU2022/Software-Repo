package com.pengstem.baidunetgo.service

import android.Manifest
import android.annotation.SuppressLint
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import com.pengstem.baidunetgo.R
import com.pengstem.baidunetgo.data.LauncherIcons
import com.pengstem.baidunetgo.data.RunKind
import com.pengstem.baidunetgo.data.RunSnapshot
import com.pengstem.baidunetgo.data.TransferRecord

/**
 * Progress and result notifications for the foreground backup service and
 * WorkManager's automatic runs.
 *
 * The progress notification carries a 取消备份 action backed by a service
 * intent, so a long manual upload can be stopped from the notification shade;
 * the automatic notification has no action.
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
            context.getString(R.string.notify_channel_name),
            NotificationManager.IMPORTANCE_LOW,
        ).apply {
            description = context.getString(R.string.notify_channel_desc)
            setShowBadge(false)
            enableVibration(false)
        }
        manager.createNotificationChannel(channel)
    }

    /**
     * Removes stale notifications from earlier versions (posted with a
     * different icon or with the right-hand largeIcon). Ordinary result
     * notifications survive `adb install -r`, so on startup we clear the
     * result notification; whenever the launcher icon changes we also clear
     * the progress ones — a running backup immediately reposts its progress
     * notification with the new icon from ACTION_ICON_CHANGED.
     */
    fun clearStaleNotifications(context: Context, includeProgress: Boolean) {
        runCatching {
            val manager = NotificationManagerCompat.from(context)
            manager.cancel(RESULT_NOTIFICATION_ID)
            if (includeProgress) {
                manager.cancel(PROGRESS_NOTIFICATION_ID)
                manager.cancel(AUTO_NOTIFICATION_ID)
            }
        }
    }

    fun progress(context: Context, snapshot: RunSnapshot): Notification {
        return progressNotification(
            context = context,
            snapshot = snapshot,
            title = context.getString(titleFor(snapshot.kind)),
            cancelable = true,
        )
    }

    /** WorkManager's automatic run: a foreground notification without a cancel action. */
    fun autoProgress(context: Context, snapshot: RunSnapshot): Notification {
        return progressNotification(
            context = context,
            snapshot = snapshot,
            title = context.getString(R.string.notify_title_auto),
            cancelable = false,
        )
    }

    /** The initial foreground notification before the Go run has reported progress. */
    fun autoPreparing(context: Context): Notification =
        base(context, context.getString(R.string.notify_title_auto), null)
            .setContentText(context.getString(R.string.notify_preparing))
            .setProgress(0, 0, true)
            .setOnlyAlertOnce(true)
            .setOngoing(true)
            .setSilent(true)
            .setContentIntent(openAppIntent(context))
            .build()

    private fun progressNotification(
        context: Context,
        snapshot: RunSnapshot,
        title: String,
        cancelable: Boolean,
    ): Notification {
        // snapshot.percent is the run's overall progress (0..1), not the
        // current file's, so the bar tracks the whole backup.
        val percent = (snapshot.percent * 100).toInt().coerceIn(0, 100)
        val album = snapshot.kind == RunKind.Album
        val fileName = snapshot.file.substringAfterLast('/').take(48)
        // Albums are backed up one after another; the shade must not flicker
        // through album names. Keep the fixed 相册备份 title with no subtitle
        // and show the current file only (or 正在准备… while there is none).
        val text = if (album) {
            if (fileName.isBlank()) {
                context.getString(R.string.notify_preparing)
            } else {
                context.getString(R.string.notify_running, percent, fileName)
            }
        } else {
            // During the walk / conflict phase there is no current file yet:
            // show the folder (or the run's title) instead of a blank suffix.
            val current = fileName.ifBlank { snapshot.label.ifBlank { title } }
            context.getString(R.string.notify_running, percent, current)
        }
        val summary = context.getString(
            R.string.transfer_summary,
            snapshot.uploaded,
            snapshot.skipped,
            snapshot.failed,
        )
        val builder = base(context, title, if (album) null else snapshot.label)
            .setContentText(text)
            .setSubText(summary)
            .setProgress(100, percent, false)
            .setOnlyAlertOnce(true)
            .setOngoing(true)
            .setSilent(true)
            .setContentIntent(openAppIntent(context))
        if (cancelable) {
            builder.addAction(
                R.drawable.ic_stat_cancel,
                context.getString(R.string.notify_cancel),
                cancelIntent(context),
            )
        }
        return builder.build()
    }

    fun result(context: Context, kind: RunKind, record: TransferRecord): Notification {
        val title = context.getString(titleFor(kind))
        val text = if (record.cancelled) {
            context.getString(R.string.notify_cancelled)
        } else if (record.failed > 0 || record.errors.isNotEmpty()) {
            context.getString(
                R.string.notify_failed,
                record.errors.firstOrNull() ?: context.getString(R.string.transfer_failed),
            )
        } else {
            context.getString(
                R.string.notify_done,
                record.uploaded,
                record.skipped,
                record.failed,
            )
        }
        return base(context, title, record.label)
            .setContentText(text)
            .setStyle(NotificationCompat.BigTextStyle().bigText(text))
            .setOngoing(false)
            .setAutoCancel(true)
            .setContentIntent(openAppIntent(context))
            .build()
    }

    fun failed(context: Context, kind: RunKind, message: String): Notification {
        val title = context.getString(titleFor(kind))
        val text = context.getString(R.string.notify_failed, message)
        return base(context, title, null)
            .setContentText(text)
            .setStyle(NotificationCompat.BigTextStyle().bigText(text))
            .setOngoing(false)
            .setAutoCancel(true)
            .setContentIntent(openAppIntent(context))
            .build()
    }

    /**
     * Result of a user-paused run. Go stopped the run and remembers the pause,
     * so this is neither a completion nor a cancellation; 继续 in the app
     * resumes it through `/api/backup/resume`.
     */
    fun paused(context: Context, kind: RunKind): Notification {
        val title = context.getString(titleFor(kind))
        val text = context.getString(R.string.notify_paused)
        return base(context, title, null)
            .setContentText(text)
            .setStyle(NotificationCompat.BigTextStyle().bigText(text))
            .setOngoing(false)
            .setAutoCancel(true)
            .setContentIntent(openAppIntent(context))
            .build()
    }

    /** Updates the ongoing progress notification (no-op without permission). */
    @SuppressLint("MissingPermission")
    fun notifyProgress(context: Context, snapshot: RunSnapshot) {
        if (!canPostNotifications(context)) return
        runCatching {
            NotificationManagerCompat.from(context)
                .notify(PROGRESS_NOTIFICATION_ID, progress(context, snapshot))
        }
    }

    /** Posts the final result notification (no-op without permission). */
    @SuppressLint("MissingPermission")
    fun notifyResult(context: Context, notification: Notification) {
        if (!canPostNotifications(context)) return
        runCatching {
            NotificationManagerCompat.from(context).notify(RESULT_NOTIFICATION_ID, notification)
        }
    }

    /**
     * Foreground-service notifications are allowed without the runtime grant
     * (the system simply hides them), but regular posts are dropped, so check.
     */
    private fun canPostNotifications(context: Context): Boolean =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            ContextCompat.checkSelfPermission(context, Manifest.permission.POST_NOTIFICATIONS) ==
                PackageManager.PERMISSION_GRANTED
        } else {
            NotificationManagerCompat.from(context).areNotificationsEnabled()
        }

    fun cancelIntent(context: Context): PendingIntent = PendingIntent.getService(
        context,
        REQUEST_CANCEL,
        Intent(context, BackupService::class.java).setAction(BackupService.ACTION_CANCEL),
        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
    )

    /**
     * Launch the currently enabled launcher alias (rather than MainActivity
     * directly) so an Android 12+ cold-start splash triggered from the
     * notification also reads the chosen alias's icon.
     */
    private fun openAppIntent(context: Context): PendingIntent {
        val target = ComponentName(context, LauncherIcons.active(context).alias)
        return PendingIntent.getActivity(
            context,
            REQUEST_OPEN,
            Intent(Intent.ACTION_MAIN).apply {
                component = target
                addCategory(Intent.CATEGORY_LAUNCHER)
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
            },
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
    }

    /**
     * Everything a notification needs to wear the icon picked in 启动图标: the
     * monochrome status-bar glyph and its accent colour. [LauncherIcons.active]
     * reads the enabled alias from the package manager, so the service and
     * WorkManager's worker use the same choice as the home screen even after a
     * process restart.
     *
     * On domestic ColorOS/RealmeUI, OplusNotificationFixHelper rewrites a local
     * notification's smallIcon to <application android:icon> whenever the app
     * declares an application-level icon. The manifest deliberately leaves
     * android:icon off <application> (each launcher alias and MainActivity set
     * their own), so the chosen smallIcon below survives in the shade's left
     * slot and in the status bar, and we omit largeIcon so the chosen art is
     * not pushed to a separate right-hand large icon.
     */
    private fun base(context: Context, title: String, subTitle: String?): NotificationCompat.Builder {
        val icon = LauncherIcons.active(context)
        return NotificationCompat.Builder(context, CHANNEL_ID)
            .setSmallIcon(icon.statusIconRes)
            .setColor(ContextCompat.getColor(context, icon.notificationColorRes))
            // Album runs keep a fixed title, so a subTitle equal to the title is
            // not duplicated; an empty one adds no separator either.
            .setContentTitle(
                if (subTitle.isNullOrBlank() || subTitle == title) title else "$title · $subTitle",
            )
            .setCategory(NotificationCompat.CATEGORY_PROGRESS)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE)
    }

    private fun titleFor(kind: RunKind): Int = when (kind) {
        RunKind.Folder -> R.string.notify_title_folder
        RunKind.Album -> R.string.notify_title_album
    }

    private const val REQUEST_CANCEL = 10
    private const val REQUEST_OPEN = 11
}
