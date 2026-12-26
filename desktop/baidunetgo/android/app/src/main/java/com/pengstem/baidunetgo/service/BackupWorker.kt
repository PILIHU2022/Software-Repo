package com.pengstem.baidunetgo.service

import android.app.Notification
import android.content.Context
import android.content.pm.ServiceInfo
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.os.Build
import android.os.PowerManager
import androidx.work.CoroutineWorker
import androidx.work.ForegroundInfo
import androidx.work.WorkerParameters
import com.pengstem.baidunetgo.BaiduNetGoApplication
import com.pengstem.baidunetgo.data.BackupRunner
import com.pengstem.baidunetgo.data.MediaPermissions
import com.pengstem.baidunetgo.data.RunKind
import com.pengstem.baidunetgo.data.RunSnapshot
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.filterNotNull
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/**
 * Periodic folder/album backup, scheduled by
 * [com.pengstem.baidunetgo.data.BackupScheduler].
 *
 * The worker reads settings from the Go core's `settings.json` and drives the
 * same [BackupRunner] the foreground service uses, with `background = true`:
 * Go applies its own network / power gate and skips conflicts without asking
 * (and without remembering them). WorkManager's input data is plain-text
 * persisted, so no secret ever travels through it; the Go core already holds
 * the session and the encryption keys.
 *
 * A blocked attempt (no folders, not logged in, autoBlocked, a paused run, a
 * manual backup already running, missing permission) ends as success and waits
 * for the next interval. Transient errors are retried up to [MAX_RETRIES] with
 * WorkManager's backoff; a cancelled worker lets the cancellation propagate
 * after [BackupRunner] has stopped the Go run. Long runs use WorkManager's
 * foreground notification; Android 12+ may refuse a foreground start from the
 * background, in which case the run continues under WorkManager's scheduling.
 */
class BackupWorker(
    appContext: Context,
    params: WorkerParameters,
) : CoroutineWorker(appContext, params) {

    override suspend fun doWork(): Result = withContext(Dispatchers.IO) {
        val app = applicationContext as? BaiduNetGoApplication ?: return@withContext Result.failure()
        val container = app.container
        val kind = inputData.getString(KEY_KIND) ?: return@withContext Result.failure()
        val settings = container.goSettings.load()

        if (settings.wifiOnly && !isUnmetered()) return@withContext Result.retry()

        val runKind = when (kind) {
            BackupRunner.KIND_FOLDER -> {
                if (!settings.autoFolder || settings.folders.isEmpty()) {
                    return@withContext Result.success()
                }
                RunKind.Folder
            }

            BackupRunner.KIND_ALBUM -> {
                if (!settings.autoAlbum) return@withContext Result.success()
                // Permission can be revoked between scheduling and running;
                // retrying would not help, so wait for the next interval.
                if (!MediaPermissions.granted(applicationContext)) {
                    return@withContext Result.success()
                }
                if (settings.selectedAlbums.isEmpty()) return@withContext Result.success()
                RunKind.Album
            }

            else -> return@withContext Result.failure()
        }

        // Report the device state so Go's background gate sees the same
        // metered / power-save facts as WorkManager. A failed report only means
        // Go keeps its previous/default state; the run itself decides.
        container.bngApi?.let { api ->
            runCatching { api.setNetworkState(metered = !isUnmetered(), powerSave = isPowerSave()) }
        }

        // Keep a long automatic run alive with WorkManager's foreground
        // notification. Android 12+ may refuse a foreground start from the
        // background; that is caught and the run continues under WorkManager's
        // own scheduling, exactly like the Flutter reference worker.
        val snapshots = MutableStateFlow<RunSnapshot?>(null)
        val notifyScope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
        val notifyJob = notifyScope.launch {
            snapshots.filterNotNull().collect { snapshot ->
                trySetForeground(BackupNotifications.autoProgress(applicationContext, snapshot))
            }
        }
        try {
            trySetForeground(BackupNotifications.autoPreparing(applicationContext))
            if (isStopped) return@withContext Result.success()
            // No SSE and no conflict resolver: Go is told background=true, so
            // it never publishes a conflict question and skips conflicts
            // without remembering the skip. A null result means autoBlocked,
            // paused or nothing to run.
            container.runner.runBackground(runKind, settings) { snapshot ->
                snapshots.value = snapshot
            }
            Result.success()
        } catch (e: CancellationException) {
            // WorkManager cancelled us (constraints lost, user cancelled, ...).
            // BackupRunner already posted /api/backup/cancel before rethrowing.
            throw e
        } catch (e: Exception) {
            if (isPermanentFailure(e)) Result.success() else retryOrSuccess()
        } finally {
            notifyJob.cancel()
            notifyScope.cancel()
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
        } catch (e: CancellationException) {
            throw e
        } catch (_: Throwable) {
            // Android 12+ may reject a background foreground-service start;
            // the work still runs under WorkManager's scheduling.
        }
    }

    private fun isUnmetered(): Boolean {
        val manager = applicationContext.getSystemService(ConnectivityManager::class.java)
            ?: return false
        val network = manager.activeNetwork ?: return false
        val capabilities = manager.getNetworkCapabilities(network) ?: return false
        return capabilities.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET) &&
            capabilities.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_METERED)
    }

    private fun isPowerSave(): Boolean =
        applicationContext.getSystemService(PowerManager::class.java)?.isPowerSaveMode == true

    private fun retryOrSuccess(): Result =
        if (runAttemptCount < MAX_RETRIES) Result.retry() else Result.success()

    /** Configuration / login / concurrency errors will not fix themselves on retry. */
    private fun isPermanentFailure(e: Exception): Boolean {
        val message = e.message.orEmpty()
        return PERMANENT_FAILURES.any { message.contains(it) }
    }

    companion object {
        const val KEY_KIND = "kind"
        private const val MAX_RETRIES = 3
        private val PERMANENT_FAILURES = listOf(
            "请先登录",
            "未登录",
            "还没有选择",
            "请先设置",
            "请先导入",
            "备份正在进行",
            "备份已暂停",
            "已有备份任务",
            "没有可备份",
            "没有可读取的文件夹",
            "没有相册读取权限",
            "Go 核心未运行",
            "Go 核心尚未就绪",
            "假网盘",
        )
    }
}
