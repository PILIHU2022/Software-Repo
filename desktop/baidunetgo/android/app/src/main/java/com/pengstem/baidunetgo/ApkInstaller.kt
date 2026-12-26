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
import android.widget.Toast
import androidx.annotation.StringRes
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import java.io.File

/**
 * 应用内「无损更新」安装器（原生 Android，不依赖 Flutter 的通道实现）。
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
 * 安装过程中系统会通过 commit 时给的 PendingIntent 广播进度：
 * - [PackageInstaller.STATUS_PENDING_USER_ACTION]：拉起系统给的确认界面；
 * - 成功/失败/取消：用 Toast 告诉用户，并清理更新缓存里的 APK。
 *
 * 用户可见反馈全部走 Toast（不依赖调用方回调），调用方只需在
 * [UpdateDialog][com.pengstem.baidunetgo.ui.components.UpdateDialog] 里创建并
 * 在离开组合时调用 [dispose]。
 */
class ApkInstaller(private val activity: Activity) {

    private var receiver: BroadcastReceiver? = null

    /** The APK this installer is currently handling; deleted when the session ends. */
    private var pendingApk: File? = null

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
     * 安装一个已下载到应用缓存里的 APK（见 UpdateDialog 的 cacheDir/updates）。
     *
     * 返回 true 表示已发起安装流程（系统确认界面或兜底安装器）；返回 false 时
     * 已经通过 Toast 告诉用户失败原因。调用前先用 [canRequestInstalls] 检查
     * 权限，没允许时用 [openPermissionSettings] 引导用户。
     */
    fun install(apkPath: String): Boolean {
        val file = File(apkPath)
        if (!file.isFile || !file.canRead()) {
            toast(R.string.update_install_file_missing)
            return false
        }
        if (!canRequestInstalls()) {
            toast(R.string.update_need_permission)
            return false
        }
        // 先确认它真的是本应用的 APK：别的包（例如另一个 applicationId 的
        // 开发版）不可能作为本应用的更新安装，早点说清楚比让系统报错好。
        val archive = runCatching {
            activity.packageManager.getPackageArchiveInfo(apkPath, 0)
        }.getOrNull()
        if (archive == null) {
            toast(R.string.update_install_invalid_apk)
            return false
        }
        val archivePackage = archive.packageName.orEmpty()
        if (archivePackage != activity.packageName) {
            toast(
                R.string.update_install_package_mismatch,
                archivePackage.ifEmpty { "?" },
                activity.packageName,
            )
            return false
        }
        return try {
            installWithSession(file)
            true
        } catch (e: Exception) {
            // 会话方式失败时退回系统安装器：数据一样保留，只是要多确认一次。
            try {
                fallbackOpen(file)
                toast(R.string.update_install_fallback)
                true
            } catch (e2: Exception) {
                toast(
                    R.string.update_install_failed,
                    e.message ?: e2.message ?: activity.getString(R.string.update_install_failed_generic),
                )
                false
            }
        }
    }

    /** 页面销毁时停掉安装状态接收器。 */
    fun dispose() {
        receiver?.let { runCatching { activity.unregisterReceiver(it) } }
        receiver = null
        // 会话已经提交，原 APK 不再需要；失败/取消时也不会再收到广播，因此
        // 在这里把缓存里的临时 APK 一起清掉（只删 cacheDir 下的文件）。
        clearPending()
    }

    // --- PackageInstaller 会话 --------------------------------------

    private fun installWithSession(file: File) {
        ensureReceiver()
        val installer = activity.packageManager.packageInstaller
        val params = PackageInstaller.SessionParams(
            PackageInstaller.SessionParams.MODE_FULL_INSTALL,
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
                        input.copyTo(out, COPY_BUFFER_BYTES)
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
        pendingApk = file
        toast(R.string.update_install_started)
    }

    private fun statusIntentSender(): IntentSender {
        val intent = Intent(ACTION_STATUS).setPackage(activity.packageName)
        val flags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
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
        // 只接收本应用内显式发给自己的广播；Android 13+ 必须声明导出策略。
        ContextCompat.registerReceiver(
            activity,
            next,
            filter,
            ContextCompat.RECEIVER_NOT_EXPORTED,
        )
        receiver = next
    }

    /** 处理系统安装器发回的会话状态。 */
    private fun handleStatus(intent: Intent) {
        val status = intent.getIntExtra(
            PackageInstaller.EXTRA_STATUS,
            PackageInstaller.STATUS_FAILURE,
        )
        val detail = intent.getStringExtra(PackageInstaller.EXTRA_STATUS_MESSAGE)
            ?.takeIf { it.isNotBlank() }
            .orEmpty()
        when (status) {
            PackageInstaller.STATUS_SUCCESS -> {
                clearPending()
                toast(R.string.update_install_success)
            }

            PackageInstaller.STATUS_PENDING_USER_ACTION -> {
                // 系统需要用户点一次「更新」：把系统给的确认界面拉起来。
                val confirm = confirmIntent(intent)
                if (confirm == null) {
                    toast(R.string.update_install_no_confirm)
                    return
                }
                confirm.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                if (!startActivity(confirm)) {
                    toast(R.string.update_install_no_confirm_open)
                    return
                }
                toast(R.string.update_install_confirm)
            }

            PackageInstaller.STATUS_FAILURE_ABORTED -> {
                clearPending()
                toast(R.string.update_install_cancelled)
            }

            PackageInstaller.STATUS_FAILURE_INCOMPATIBLE -> {
                clearPending()
                toast(R.string.update_install_signature)
            }

            PackageInstaller.STATUS_FAILURE_STORAGE -> {
                clearPending()
                toast(R.string.update_install_storage)
            }

            PackageInstaller.STATUS_FAILURE_BLOCKED -> {
                clearPending()
                if (detail.isNotEmpty()) {
                    toast(R.string.update_install_blocked_detail, detail)
                } else {
                    toast(R.string.update_install_blocked)
                }
            }

            else -> {
                clearPending()
                if (detail.isNotEmpty()) {
                    toast(R.string.update_install_failed, detail)
                } else {
                    toast(R.string.update_install_failed_generic)
                }
            }
        }
    }

    @Suppress("DEPRECATION")
    private fun confirmIntent(intent: Intent): Intent? =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            intent.getParcelableExtra(Intent.EXTRA_INTENT, Intent::class.java)
        } else {
            intent.getParcelableExtra(Intent.EXTRA_INTENT)
        }

    // --- 兜底：ACTION_VIEW + FileProvider ---------------------------

    private fun fallbackOpen(file: File) {
        val uri = FileProvider.getUriForFile(
            activity,
            "${activity.packageName}.files",
            file,
        )
        val intent = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, APK_MIME)
            addFlags(
                Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK,
            )
        }
        activity.startActivity(intent)
    }

    // --- 工具 -------------------------------------------------------

    /**
     * 安装会话结束后删掉临时 APK。只删除应用缓存目录里的文件（UpdateDialog
     * 下载到 cacheDir/updates），不会碰调用方传入的任意路径。
     */
    private fun clearPending() {
        val file = pendingApk ?: return
        pendingApk = null
        val cacheRoot = activity.cacheDir.absolutePath + File.separator
        if (file.absolutePath.startsWith(cacheRoot)) {
            runCatching { file.delete() }
        }
    }

    private fun startActivity(intent: Intent): Boolean = try {
        activity.startActivity(intent)
        true
    } catch (_: Exception) {
        false
    }

    private fun toast(@StringRes resId: Int, vararg args: Any) {
        val message = if (args.isEmpty()) {
            activity.getString(resId)
        } else {
            activity.getString(resId, *args)
        }
        Toast.makeText(activity.applicationContext, message, Toast.LENGTH_LONG).show()
    }

    companion object {
        /** 安装会话状态的广播 action，只发给本应用。 */
        const val ACTION_STATUS = "com.pengstem.baidunetgo.INSTALL_STATUS"

        /** APK 文件的 MIME 类型。 */
        private const val APK_MIME = "application/vnd.android.package-archive"

        /** commit 用 PendingIntent 的请求码。 */
        private const val REQUEST_CODE = 0x1A2B

        /** 写入安装会话的拷贝缓冲区（256 KiB）。 */
        private const val COPY_BUFFER_BYTES = 256 * 1024
    }
}
