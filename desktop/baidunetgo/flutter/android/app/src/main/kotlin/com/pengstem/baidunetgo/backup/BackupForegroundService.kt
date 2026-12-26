package com.pengstem.baidunetgo.backup

import android.app.Notification
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.SystemClock
import androidx.core.app.ServiceCompat
import androidx.core.content.ContextCompat
import com.pengstem.baidunetgo.R
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import org.json.JSONObject

/**
 * 手动备份的前台服务（dataSync）。
 *
 * Flutter 在用户点「立即备份」并成功触发 Go 的备份后通过 MethodChannel 启动
 * 本服务，在备份结束/取消后停止它。服务自己持有一份 Go 核心引用（nativeStart
 * 幂等），轮询 GET /api/backup 更新进度通知；通知上的「取消备份」动作调用
 * POST /api/backup/cancel，随后轮询看到 running=false 自动停止。
 *
 * Android 14+ 必须在 Manifest 声明 FOREGROUND_SERVICE_DATA_SYNC 与
 * foregroundServiceType="dataSync"；Android 15 对 dataSync 前台服务有
 * 6 小时/24 小时时长上限，系统会回调 onTimeout，这里取消备份并停止服务。
 */
class BackupForegroundService : Service() {

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val main = Handler(Looper.getMainLooper())
    private var pollJob: Job? = null

    @Volatile
    private var endpoint: CoreApi.Endpoint? = null

    @Volatile
    private var coreStarted = false

    @Volatile
    private var finished = false

    @Volatile
    private var cancelRequested = false

    override fun onCreate() {
        super.onCreate()
        BackupNotifications.ensureChannel(this)
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_START -> startBackup()
            ACTION_CANCEL -> requestCancel()
            ACTION_STOP -> finish()
            else -> finish()
        }
        return START_NOT_STICKY
    }

    private fun startBackup() {
        if (finished) return
        // 必须在 onStartCommand 里尽快进入前台，否则系统会判定超时。
        goForeground(
            BackupNotifications.preparing(this, getString(R.string.bng_notify_manual_title)),
        )
        if (finished) return
        if (pollJob?.isActive == true) return
        pollJob = scope.launch {
            try {
                val ep = CoreApi.startCore(this@BackupForegroundService)
                if (ep == null) {
                    finish()
                    return@launch
                }
                endpoint = ep
                coreStarted = true
                if (cancelRequested) {
                    runCatching { CoreApi.cancelBackup(ep) }
                }
                var lastNotify = 0L
                while (true) {
                    val status = try {
                        CoreApi.backupStatus(ep)
                    } catch (_: Exception) {
                        null
                    }
                    if (status == null) {
                        finish()
                        return@launch
                    }
                    if (!status.optBoolean("running")) {
                        postResult(status)
                        finish()
                        return@launch
                    }
                    val now = SystemClock.elapsedRealtime()
                    if (now - lastNotify >= NOTIFY_INTERVAL_MS) {
                        lastNotify = now
                        BackupNotifications.notify(
                            this@BackupForegroundService,
                            BackupNotifications.PROGRESS_NOTIFICATION_ID,
                            BackupNotifications.progress(
                                this@BackupForegroundService,
                                getString(R.string.bng_notify_manual_title),
                                status,
                                BackupNotifications.cancelIntent(this@BackupForegroundService),
                            ),
                        )
                    }
                    delay(POLL_INTERVAL_MS)
                }
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                finish()
            }
        }
    }

    private fun requestCancel() {
        cancelRequested = true
        val ep = endpoint
        if (ep != null) {
            scope.launch {
                runCatching { CoreApi.cancelBackup(ep) }
            }
        } else if (pollJob?.isActive != true) {
            finish()
        }
        // endpoint 还没拿到时，startBackup 的协程会在拿到后看到 cancelRequested。
    }

    private fun postResult(status: JSONObject) {
        val cancelled = cancelRequested && !status.optBoolean("running")
        val notification = BackupNotifications.result(
            this,
            getString(R.string.bng_notify_manual_title),
            status,
            cancelled,
        )
        BackupNotifications.notify(
            this,
            BackupNotifications.RESULT_NOTIFICATION_ID,
            notification,
        )
    }

    private fun goForeground(notification: Notification) {
        val type = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC
        } else {
            0
        }
        try {
            ServiceCompat.startForeground(
                this,
                BackupNotifications.PROGRESS_NOTIFICATION_ID,
                notification,
                type,
            )
        } catch (_: Throwable) {
            // 系统拒绝进入前台（例如后台启动限制）：停止服务，避免 ANR。
            finish()
        }
    }

    private fun finish() {
        if (finished) return
        finished = true
        pollJob?.cancel()
        main.post {
            ServiceCompat.stopForeground(
                this@BackupForegroundService,
                ServiceCompat.STOP_FOREGROUND_REMOVE,
            )
            stopSelf()
        }
    }

    override fun onTimeout(startId: Int) {
        // Android 15+：短时前台服务/系统超时回调，尽力取消备份后停止。
        handleTimeout()
        super.onTimeout(startId)
    }

    override fun onTimeout(startId: Int, fgsType: Int) {
        // Android 15+：dataSync 前台服务累计 6 小时（24 小时内）会被系统
        // 回调；停止服务并取消当前备份，用户下次可重新开始。
        handleTimeout()
        super.onTimeout(startId, fgsType)
    }

    private fun handleTimeout() {
        cancelRequested = true
        endpoint?.let { ep ->
            Thread {
                runCatching { CoreApi.cancelBackup(ep) }
            }.start()
        }
        finish()
    }

    override fun onDestroy() {
        pollJob?.cancel()
        scope.cancel()
        if (coreStarted) {
            coreStarted = false
            CoreApi.stopCore()
        }
        super.onDestroy()
    }

    companion object {
        const val ACTION_START = "com.pengstem.baidunetgo.action.START_BACKUP_SERVICE"
        const val ACTION_CANCEL = "com.pengstem.baidunetgo.action.CANCEL_BACKUP"
        const val ACTION_STOP = "com.pengstem.baidunetgo.action.STOP_BACKUP_SERVICE"
        private const val POLL_INTERVAL_MS = 700L
        private const val NOTIFY_INTERVAL_MS = 1_000L

        /** 由 Flutter 在手动备份开始后调用；失败（如后台限制）返回 false。 */
        fun start(context: Context): Boolean = try {
            ContextCompat.startForegroundService(
                context,
                Intent(context, BackupForegroundService::class.java).setAction(ACTION_START),
            )
            true
        } catch (_: Throwable) {
            false
        }

        /** 由 Flutter 在手动备份结束/取消后调用。 */
        fun stop(context: Context) {
            runCatching { context.stopService(Intent(context, BackupForegroundService::class.java)) }
        }
    }
}
