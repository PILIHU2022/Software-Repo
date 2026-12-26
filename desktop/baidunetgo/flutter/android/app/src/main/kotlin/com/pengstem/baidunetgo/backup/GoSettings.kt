package com.pengstem.baidunetgo.backup

import android.content.Context
import org.json.JSONObject
import java.io.File

/**
 * Worker 在启动 Go 核心前读取 Go 的 settings.json，做一次防御性检查。
 *
 * 调度由 Flutter 在设置变化时更新；但 WorkManager 的旧请求可能还在，所以
 * Worker 自己再确认一次 backup.auto / backup.interval / backup.folders 与
 * wifi_only，避免设置关掉后仍从后台启动核心或跑备份。这里只读 Go 的公开
 * 设置文件，不写任何 Go 状态。
 */
internal data class AutoBackupSettings(
    val auto: Boolean,
    val intervalMinutes: Int,
    val folderCount: Int,
    val wifiOnly: Boolean,
) {
    /** 是否应当执行一次自动备份：开关开着、间隔达到 WorkManager 最小值、有文件夹。 */
    val enabled: Boolean
        get() = auto && intervalMinutes >= BackupScheduler.MIN_INTERVAL_MINUTES && folderCount > 0
}

internal object GoSettings {
    fun autoBackup(context: Context): AutoBackupSettings {
        val file = File(context.filesDir, "settings.json")
        val root = try {
            if (file.isFile) JSONObject(file.readText(Charsets.UTF_8)) else null
        } catch (_: Throwable) {
            null
        }
        val backup = root?.optJSONObject("backup")
        val folders = backup?.optJSONArray("folders")
        // wifi_only 缺省为 true（旧设置文件没有该键时按省流量处理），与 Go 侧
        // WifiOnlyOrDefault 保持一致。
        val wifiOnly = root?.let {
            if (it.has("wifi_only")) it.optBoolean("wifi_only", true) else true
        } ?: true
        return AutoBackupSettings(
            auto = backup?.optBoolean("auto", false) ?: false,
            intervalMinutes = backup?.optInt("interval", 0) ?: 0,
            folderCount = folders?.length() ?: 0,
            wifiOnly = wifiOnly,
        )
    }
}
