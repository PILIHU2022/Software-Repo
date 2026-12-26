package com.pengstem.baidunetgo.backup

import android.content.Context
import androidx.work.BackoffPolicy
import androidx.work.Constraints
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.NetworkType
import androidx.work.PeriodicWorkRequestBuilder
import androidx.work.WorkInfo
import androidx.work.WorkManager
import java.time.Instant
import java.util.concurrent.TimeUnit

/** 调度结果：是否已安排，以及下一次运行时间（ISO-8601，空串表示没有）。 */
data class BackupScheduleInfo(
    val scheduled: Boolean,
    val nextRun: String,
) {
    fun toMap(): Map<String, Any> = mapOf(
        "scheduled" to scheduled,
        "nextRun" to nextRun,
    )
}

/**
 * 文件夹自动备份的 WorkManager 周期任务。
 *
 * Android 上 Go 核心自己的 timer 被禁用（background=true），这里按 Go 设置里
 * 的 backup.auto / backup.interval 调度；WorkManager 最小周期是 15 分钟。
 * 只有设置变化时才 enqueue，应用每次启动重复调用相同配置不会重置下一次
 * 运行时间。
 */
object BackupScheduler {

    const val FOLDER_WORK = "folder-auto-backup"
    const val MIN_INTERVAL_MINUTES = 15L

    private const val PREFS = "bng_backup_schedule"
    private const val KEY_AUTO = "auto"
    private const val KEY_INTERVAL = "interval"
    private const val KEY_WIFI_ONLY = "wifi_only"

    @Synchronized
    fun apply(
        context: Context,
        auto: Boolean,
        intervalMinutes: Int,
        wifiOnly: Boolean,
    ): BackupScheduleInfo {
        val manager = WorkManager.getInstance(context)
        val enabled = auto && intervalMinutes.toLong() >= MIN_INTERVAL_MINUTES
        if (!enabled) {
            manager.cancelUniqueWork(FOLDER_WORK)
            saveConfig(context, false, intervalMinutes, wifiOnly)
            return BackupScheduleInfo(false, "")
        }
        val existing = workInfos(manager)
        val active = existing.any {
            it.state == WorkInfo.State.ENQUEUED ||
                it.state == WorkInfo.State.RUNNING ||
                it.state == WorkInfo.State.BLOCKED
        }
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val unchanged = prefs.getBoolean(KEY_AUTO, false) &&
            prefs.getInt(KEY_INTERVAL, 0) == intervalMinutes &&
            prefs.getBoolean(KEY_WIFI_ONLY, true) == wifiOnly
        if (!(active && unchanged)) {
            val request = PeriodicWorkRequestBuilder<BackupWorker>(
                intervalMinutes.toLong(),
                TimeUnit.MINUTES,
            )
                .setConstraints(
                    Constraints.Builder()
                        .setRequiredNetworkType(
                            if (wifiOnly) NetworkType.UNMETERED else NetworkType.CONNECTED,
                        )
                        .build(),
                )
                .setBackoffCriteria(BackoffPolicy.EXPONENTIAL, 10, TimeUnit.MINUTES)
                .build()
            manager.enqueueUniquePeriodicWork(
                FOLDER_WORK,
                ExistingPeriodicWorkPolicy.UPDATE,
                request,
            )
            saveConfig(context, true, intervalMinutes, wifiOnly)
        }
        return BackupScheduleInfo(true, nextRun(context, intervalMinutes))
    }

    /** 取消周期任务，返回取消后的调度状态。 */
    @Synchronized
    fun cancel(context: Context): BackupScheduleInfo {
        WorkManager.getInstance(context).cancelUniqueWork(FOLDER_WORK)
        saveConfig(context, false, 0, true)
        return BackupScheduleInfo(false, "")
    }

    /** 查询当前调度；不重新 enqueue。 */
    @Synchronized
    fun info(context: Context, intervalMinutes: Int): BackupScheduleInfo {
        val manager = WorkManager.getInstance(context)
        val active = workInfos(manager).any {
            it.state == WorkInfo.State.ENQUEUED ||
                it.state == WorkInfo.State.RUNNING ||
                it.state == WorkInfo.State.BLOCKED
        }
        if (!active) return BackupScheduleInfo(false, "")
        return BackupScheduleInfo(true, nextRun(context, intervalMinutes))
    }

    private fun workInfos(manager: WorkManager): List<WorkInfo> = try {
        manager.getWorkInfosForUniqueWork(FOLDER_WORK).get(5, TimeUnit.SECONDS)
    } catch (_: Throwable) {
        emptyList()
    }

    private fun nextRun(context: Context, intervalMinutes: Int): String {
        val manager = WorkManager.getInstance(context)
        val info = workInfos(manager).firstOrNull {
            it.state == WorkInfo.State.ENQUEUED || it.state == WorkInfo.State.RUNNING
        }
        val scheduled = info?.nextScheduleTimeMillis ?: -1L
        val millis = if (scheduled > 0 && scheduled < Long.MAX_VALUE / 2) {
            scheduled
        } else {
            val interval = intervalMinutes.toLong().coerceAtLeast(MIN_INTERVAL_MINUTES)
            System.currentTimeMillis() + interval * 60_000L
        }
        return Instant.ofEpochMilli(millis).toString()
    }

    private fun saveConfig(
        context: Context,
        auto: Boolean,
        intervalMinutes: Int,
        wifiOnly: Boolean,
    ) {
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .edit()
            .putBoolean(KEY_AUTO, auto)
            .putInt(KEY_INTERVAL, intervalMinutes)
            .putBoolean(KEY_WIFI_ONLY, wifiOnly)
            .commit()
    }
}
