package com.pengstem.baidunetgo

import android.app.Activity
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.IntentSender
import android.content.pm.PackageInstaller
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import io.flutter.plugin.common.MethodChannel
import java.io.File

/**
 * Android 上的「无损更新」安装器：把已下载的 APK 交给系统按更新安装。
 *
 * 用 [PackageInstaller] 建一个完整安装会话，并把会话的应用包名设成本应用的
 * 包名（[PackageInstaller.SessionParams.setAppPackageName]）。系统据此把它当作
 * “同一个应用的更新”处理：不会先卸载旧版本，应用数据、登录会话、设置和传输
 * 记录都保留；签名对不上时系统直接拒绝，而不是把数据覆盖掉。
 *
 * 少数 ROM 上 PackageInstaller 会话不可用（或系统安装器不接受会话），此时退回
 * ACTION_VIEW + FileProvider，让系统安装器直接打开同一个文件——同样是覆盖
 * 安装，只是多一次「打开方式」确认。
 *
 * 安装过程中系统会通过 commit 时给的 PendingIntent 广播进度：需要用户确认时
 * 这里负责把系统给的确认界面拉起来，成功/失败/取消再通过 MethodChannel 的
 * `installStatus` 回调告诉 Dart。
 */
class ApkInstaller(
    private val activity: Activity,
    private val channel: MethodChannel,
) {
    companion object {
        /** 安装会话状态的广播 action，只发给本应用。 */
        const val ACTION_STATUS = "com.pengstem.baidunetgo.INSTALL_STATUS"

        /** APK 文件的 MIME 类型。 */
        private const val APK_MIME = "application/vnd.android.package-archive"

        /** commit 用 PendingIntent 的请求码。 */
        private const val REQUEST_CODE = 0x1A2B
    }

    /** 回调给 Dart 的通道方法名。 */
    private val callbackMethod = "installStatus"

    private var receiver: BroadcastReceiver? = null

    /** 系统是否已允许本应用安装未知应用（Android 8.0 起按应用授权）。 */
    fun canRequestInstalls(): Boolean =
        activity.packageManager.canRequestPackageInstalls()

    /**
     * 打开系统设置里的「安装未知应用」页，让用户为本应用打开开关。
     * 打开失败（个别 ROM 没有这个页面）返回 false。
     */
    fun openPermissionSettings(): Boolean {
        val withPackage = Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES).apply {
            data = Uri.parse("package:${activity.packageName}")
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        if (startActivity(withPackage)) return true
        // 有些 ROM 只认不带 package 的入口。
        val plain = Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES).apply {
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        return startActivity(plain)
    }

    /**
     * 安装一个已下载的 APK。
     *
     * 返回给 Dart 的 Map：`state` 取值
     * - started：会话已提交，系统随后弹确认框；
     * - fallback：已用系统安装器打开 APK（兜底）；
     * - permission：还没允许安装未知应用；
     * - error：失败。
     * `message` 是给用户看的中文提示。
     */
    fun install(apkPath: String): Map<String, Any> {
        val file = File(apkPath)
        if (!file.isFile || !file.canRead()) {
            return result("error", "找不到更新包：$apkPath")
        }
        // 先确认它真的是本应用的 APK：别的包（例如另一个 applicationId 的
        // 开发版）不可能作为本应用的更新安装，早点说清楚比让系统报错好。
        val archive = activity.packageManager.getPackageArchiveInfo(apkPath, 0)
        if (archive == null) {
            return result("error", "更新包不是有效的 APK 文件，请重新下载。")
        }
        if (archive.packageName != activity.packageName) {
            return result(
                "error",
                "更新包的包名是 ${archive.packageName}，与当前应用（${activity.packageName}）" +
                    "不一致，不能作为更新覆盖安装。"
            )
        }
        if (!canRequestInstalls()) {
            return result(
                "permission",
                "还没有允许 BaiduNetGo 安装未知应用。请在「设置 → 应用 → 特殊应用权限 → 安装未知应用」" +
                    "里允许本应用，然后回来再点「安装更新」。"
            )
        }
        return try {
            installWithSession(file)
        } catch (e: Exception) {
            // 会话方式失败时退回系统安装器：数据一样保留，只是要多确认一次。
            try {
                fallbackOpen(file)
                result("fallback", "已交给系统安装器打开更新包，请在弹窗中确认安装。")
            } catch (e2: Exception) {
                result(
                    "error",
                    "无法安装更新：${e.message ?: e2.message ?: "未知错误"}"
                )
            }
        }
    }

    /** 页面销毁时停掉安装状态接收器。 */
    fun dispose() {
        receiver?.let { runCatching { activity.unregisterReceiver(it) } }
        receiver = null
    }

    // --- PackageInstaller 会话 --------------------------------------

    private fun installWithSession(file: File): Map<String, Any> {
        ensureReceiver()
        val installer = activity.packageManager.packageInstaller
        val params = PackageInstaller.SessionParams(
            PackageInstaller.SessionParams.MODE_FULL_INSTALL
        ).apply {
            // 关键：按本应用的包名发起，系统把它当作“更新”安装，不会卸载
            // 旧版本，应用数据、登录与设置都保留。
            setAppPackageName(activity.packageName)
        }
        val sessionId = installer.createSession(params)
        try {
            installer.openSession(sessionId).use { session ->
                val size = file.length()
                session.openWrite("base.apk", 0, size).use { out ->
                    file.inputStream().use { input ->
                        input.copyTo(out, 256 * 1024)
                    }
                    session.fsync(out)
                }
                session.commit(statusIntentSender())
            }
        } catch (e: Exception) {
            // 没提交成功的会话要放弃，否则会一直占着系统安装队列。
            runCatching { installer.abandonSession(sessionId) }
            throw e
        }
        return result(
            "started",
            "已打开系统安装界面，请在弹窗里确认更新；安装完成后应用会自动重启。"
        )
    }

    private fun statusIntentSender(): IntentSender {
        val intent = Intent(ACTION_STATUS).setPackage(activity.packageName)
        val flags = if (Build.VERSION.SDK_INT >= 31) {
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_MUTABLE
        } else {
            PendingIntent.FLAG_UPDATE_CURRENT
        }
        return PendingIntent.getBroadcast(activity, REQUEST_CODE, intent, flags)
            .intentSender
    }

    private fun ensureReceiver() {
        if (receiver != null) return
        val filter = IntentFilter(ACTION_STATUS)
        val next = object : BroadcastReceiver() {
            override fun onReceive(context: Context, intent: Intent) {
                if (intent.action == ACTION_STATUS) handleStatus(intent)
            }
        }
        ContextCompat.registerReceiver(
            activity, next, filter, ContextCompat.RECEIVER_NOT_EXPORTED
        )
        receiver = next
    }

    /** 处理系统安装器发回的会话状态。 */
    private fun handleStatus(intent: Intent) {
        val status = intent.getIntExtra(
            PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE
        )
        val detail = intent.getStringExtra(PackageInstaller.EXTRA_STATUS_MESSAGE)
            ?.takeIf { it.isNotBlank() } ?: ""
        when (status) {
            PackageInstaller.STATUS_SUCCESS -> notifyDart(
                "installed", "更新已安装。"
            )
            PackageInstaller.STATUS_PENDING_USER_ACTION -> {
                // 系统需要用户点一次「更新」：把系统给的确认界面拉起来。
                val confirm = confirmIntent(intent)
                if (confirm == null) {
                    notifyDart("failed", "系统安装器没有给出确认界面，请重试。")
                    return
                }
                confirm.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                if (!startActivity(confirm)) {
                    notifyDart("failed", "无法打开系统的安装确认界面，请重试。")
                    return
                }
                notifyDart(
                    "confirm",
                    "请在系统弹窗中确认更新；安装完成后应用会自动重启。"
                )
            }
            PackageInstaller.STATUS_FAILURE_ABORTED -> notifyDart(
                "cancelled", "已取消安装更新。"
            )
            PackageInstaller.STATUS_FAILURE_INCOMPATIBLE -> notifyDart(
                "failed",
                "更新包与已安装版本的签名不一致，系统拒绝覆盖安装。" +
                    "请安装与当前版本同一签名的更新包。"
            )
            PackageInstaller.STATUS_FAILURE_STORAGE -> notifyDart(
                "failed", "存储空间不足，更新包无法安装。"
            )
            PackageInstaller.STATUS_FAILURE_BLOCKED -> notifyDart(
                "failed",
                (if (detail.isEmpty()) "安装被系统拦截" else "安装被系统拦截：$detail") +
                    "。请确认已允许本应用安装未知应用。"
            )
            else -> notifyDart(
                "failed",
                if (detail.isEmpty()) "安装更新失败（状态 $status）。"
                else "安装更新失败：$detail"
            )
        }
    }

    @Suppress("DEPRECATION")
    private fun confirmIntent(intent: Intent): Intent? =
        if (Build.VERSION.SDK_INT >= 33) {
            intent.getParcelableExtra(Intent.EXTRA_INTENT, Intent::class.java)
        } else {
            intent.getParcelableExtra(Intent.EXTRA_INTENT)
        }

    // --- 兜底：ACTION_VIEW + FileProvider ---------------------------

    private fun fallbackOpen(file: File) {
        val uri = FileProvider.getUriForFile(
            activity, "${activity.packageName}.files", file
        )
        val intent = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, APK_MIME)
            addFlags(
                Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK
            )
        }
        activity.startActivity(intent)
    }

    // --- 工具 -------------------------------------------------------

    private fun startActivity(intent: Intent): Boolean = try {
        activity.startActivity(intent)
        true
    } catch (_: Exception) {
        false
    }

    private fun notifyDart(state: String, message: String) {
        activity.runOnUiThread {
            try {
                channel.invokeMethod(
                    callbackMethod, mapOf("state" to state, "message" to message)
                )
            } catch (_: Exception) {
                // 引擎已经 detach 时没人接这个回调，忽略即可。
            }
        }
    }

    private fun result(state: String, message: String): Map<String, Any> =
        mapOf("state" to state, "message" to message)
}
