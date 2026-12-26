package com.pengstem.baidunetgo.backup

import android.content.Context
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Flutter 与 Android 备份宿主之间的 MethodChannel。
 *
 * 频道 `com.pengstem.baidunetgo/backup`：
 * - `schedule {auto, intervalMinutes, wifiOnly}` → `{scheduled, nextRun}`；
 * - `cancel` → `{scheduled, nextRun}`；
 * - `info {intervalMinutes}` → `{scheduled, nextRun}`（不重新 enqueue）；
 * - `startForeground` → bool（启动手动备份前台服务）；
 * - `stopForeground` → bool（停止前台服务）。
 *
 * 调度与查询放到后台线程（WorkManager 查询会阻塞等待），结果回到主线程。
 */
class BackupHost(context: Context, messenger: BinaryMessenger) {

    private val appContext = context.applicationContext
    private val main = Handler(Looper.getMainLooper())
    private val channel = MethodChannel(messenger, "com.pengstem.baidunetgo/backup")

    init {
        BackupNotifications.ensureChannel(appContext)
        channel.setMethodCallHandler { call, result -> handle(call, result) }
    }

    fun dispose() {
        channel.setMethodCallHandler(null)
    }

    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "schedule" -> {
                val auto = call.argument<Boolean>("auto") ?: false
                val interval = call.argument<Int>("intervalMinutes") ?: 0
                val wifiOnly = call.argument<Boolean>("wifiOnly") ?: true
                Thread {
                    val info = try {
                        BackupScheduler.apply(appContext, auto, interval, wifiOnly)
                    } catch (_: Throwable) {
                        BackupScheduleInfo(false, "")
                    }
                    main.post { result.success(info.toMap()) }
                }.start()
            }
            "cancel" -> Thread {
                val info = try {
                    BackupScheduler.cancel(appContext)
                } catch (_: Throwable) {
                    BackupScheduleInfo(false, "")
                }
                main.post { result.success(info.toMap()) }
            }.start()
            "info" -> {
                val interval = call.argument<Int>("intervalMinutes") ?: 0
                Thread {
                    val info = try {
                        BackupScheduler.info(appContext, interval)
                    } catch (_: Throwable) {
                        BackupScheduleInfo(false, "")
                    }
                    main.post { result.success(info.toMap()) }
                }.start()
            }
            "startForeground" -> result.success(BackupForegroundService.start(appContext))
            "stopForeground" -> {
                BackupForegroundService.stop(appContext)
                result.success(true)
            }
            else -> result.notImplemented()
        }
    }
}
