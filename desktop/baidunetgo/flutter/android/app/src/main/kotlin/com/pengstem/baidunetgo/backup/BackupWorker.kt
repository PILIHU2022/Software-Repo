package com.pengstem.baidunetgo.backup

import android.app.Notification
import android.content.Context
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.SystemClock
import androidx.work.CoroutineWorker
import androidx.work.ForegroundInfo
import androidx.work.WorkerParameters
import com.pengstem.baidunetgo.R
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext

/**
 * 周期文件夹备份（WorkManager）。
 *
 * 流程与契约一致：启动 Go 核心（background=true）→ 推送网络/省电状态 →
 * POST /api/backup/run {"background":true} → 轮询 GET /api/backup 直到
 * running=false → nativeStop。Go 核心是唯一的备份引擎；Kotlin 只做调度、
 * 前台保活与 SAF 暂存。
 *
 * autoBlocked（移动流量/省电模式跳过）不重试，按成功处理，等下一个周期。
 * 长任务通过 setForeground 保活；Android 12+ 从后台启动前台服务可能被系统
 * 拒绝，这里捕获后继续执行（WorkManager 自身仍受系统调度约束）。
 */
class BackupWorker(
    appContext: Context,
    params: WorkerParameters,
) : CoroutineWorker(appContext, params) {

    override suspend fun doWork(): Result = withContext(Dispatchers.IO) {
        val ctx = applicationContext
        BackupNotifications.ensureChannel(ctx)
        val settings = GoSettings.autoBackup(ctx)
        if (!settings.enabled) return@withContext Result.success()
        if (settings.wifiOnly && CoreApi.isMetered(ctx)) {
            // 调度约束通常已经挡住；这是二次校验，交给 WorkManager 稍后重试。
            return@withContext Result.retry()
        }
        var endpoint: CoreApi.Endpoint? = null
        try {
            trySetForeground(
                BackupNotifications.preparing(ctx, ctx.getString(R.string.bng_notify_auto_title)),
            )
            if (isStopped) return@withContext Result.success()

            // 每次备份前把 SAF 树刷新到 filesDir/saf 下的稳定路径。
            SafStaging.stageAll(ctx) { isStopped }
            if (isStopped) return@withContext Result.success()

            val ep = CoreApi.startCore(ctx) ?: return@withContext retryOrSuccess()
            endpoint = ep
            CoreApi.setNetwork(ep, CoreApi.networkState(ctx))
            val first = CoreApi.runBackup(ep, background = true)
            if (!first.optBoolean("running")) {
                // autoBlocked 跳过、没有文件夹、未登录或手动备份正在跑：本次
                // 自动任务按成功结束，不打断用户，也不反复重试。
                return@withContext Result.success()
            }
            trySetForeground(
                BackupNotifications.progress(
                    ctx,
                    ctx.getString(R.string.bng_notify_auto_title),
                    first,
                    null,
                ),
            )
            var lastNotify = 0L
            while (true) {
                if (isStopped) {
                    runCatching { CoreApi.cancelBackup(ep) }
                    break
                }
                val status = CoreApi.backupStatus(ep)
                if (!status.optBoolean("running")) break
                val now = SystemClock.elapsedRealtime()
                if (now - lastNotify >= NOTIFY_INTERVAL_MS) {
                    lastNotify = now
                    trySetForeground(
                        BackupNotifications.progress(
                            ctx,
                            ctx.getString(R.string.bng_notify_auto_title),
                            status,
                            null,
                        ),
                    )
                }
                delay(POLL_INTERVAL_MS)
            }
            Result.success()
        } catch (e: CancellationException) {
            endpoint?.let { runCatching { CoreApi.cancelBackup(it) } }
            throw e
        } catch (e: Exception) {
            if (isPermanentFailure(e)) Result.success() else retryOrSuccess()
        } finally {
            endpoint?.let { CoreApi.stopCore() }
        }
    }

    private suspend fun trySetForeground(notification: Notification) {
        val info = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            ForegroundInfo(
                BackupNotifications.AUTO_NOTIFICATION_ID,
                notification,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC,
            )
        } else {
            ForegroundInfo(BackupNotifications.AUTO_NOTIFICATION_ID, notification)
        }
        try {
            setForeground(info)
        } catch (_: Throwable) {
            // Android 12+ 后台启动前台服务可能被拒绝；继续执行，等待系统调度。
        }
    }

    private fun retryOrSuccess(): Result =
        if (runAttemptCount < MAX_RETRIES) Result.retry() else Result.success()

    /** 配置/登录/并发类错误重试也不会好，等下一个周期或用户处理。 */
    private fun isPermanentFailure(e: Exception): Boolean {
        val message = e.message.orEmpty()
        return PERMANENT_FAILURES.any { message.contains(it) }
    }

    companion object {
        private const val MAX_RETRIES = 3
        private const val POLL_INTERVAL_MS = 1_000L
        private const val NOTIFY_INTERVAL_MS = 1_000L
        private val PERMANENT_FAILURES = listOf(
            "未登录",
            "请先登录",
            "还没有选择",
            "请先设置",
            "请先导入",
            "备份正在进行",
            "备份已暂停",
            "假网盘",
        )
    }
}
