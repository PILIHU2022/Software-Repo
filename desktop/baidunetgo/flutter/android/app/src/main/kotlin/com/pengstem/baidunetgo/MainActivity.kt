package com.pengstem.baidunetgo

import android.Manifest
import android.app.Dialog
import android.content.ContentUris
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.database.Cursor
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.provider.DocumentsContract
import android.provider.MediaStore
import android.provider.OpenableColumns
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.webkit.CookieManager
import android.webkit.MimeTypeMap
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.Button
import android.widget.FrameLayout
import android.widget.TextView
import android.widget.VideoView
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.FileProvider
import com.pengstem.baidunetgo.backup.BackupHost
import com.pengstem.baidunetgo.backup.SafStaging
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory
import java.io.File

/**
 * Flutter 与系统之间的桥：目录、SAF 选择器、相册、打开/分享、视频播放。
 * Go 核心通过 FFI 在同一个进程里跑，所以这里复制的文件 Go 可以直接读。
 */
class MainActivity : FlutterActivity() {
    private val channelName = "com.pengstem.baidunetgo/platform"
    private val main = Handler(Looper.getMainLooper())
    private var pendingPick: MethodChannel.Result? = null
    private var pendingPermission: ((Boolean) -> Unit)? = null
    private var pendingNotificationPermission: ((Boolean) -> Unit)? = null
    private var pendingMediaCall: (() -> Unit)? = null
    private val webChannelName = "com.pengstem.baidunetgo/webview"
    private var webChannel: MethodChannel? = null
    private var apkInstaller: ApkInstaller? = null
    private var backupHost: BackupHost? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
        channel.setMethodCallHandler { call, result -> handle(call, result) }
        apkInstaller?.dispose()
        apkInstaller = ApkInstaller(this, channel)
        backupHost?.dispose()
        backupHost = BackupHost(this, flutterEngine.dartExecutor.binaryMessenger)
        webChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, webChannelName)
        webChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "cookies" -> result.success(
                    CookieManager.getInstance().getCookie("https://pan.baidu.com") ?: ""
                )
                "clearCookies" -> {
                    CookieManager.getInstance().removeAllCookies(null)
                    CookieManager.getInstance().flush()
                    result.success(null)
                }
                "back" -> {
                    val web = LoginWebView.web
                    if (web != null && web.canGoBack()) {
                        web.goBack()
                        result.success(true)
                    } else {
                        result.success(false)
                    }
                }
                "reload" -> {
                    LoginWebView.web?.reload()
                    result.success(null)
                }
                "url" -> result.success(LoginWebView.web?.url ?: "")
                else -> result.notImplemented()
            }
        }
        flutterEngine.platformViewsController.registry.registerViewFactory(
            "bng/webview",
            object : PlatformViewFactory(StandardMessageCodec.INSTANCE) {
                override fun create(
                    context: Context,
                    viewId: Int,
                    args: Any?
                ): PlatformView = BngWebView(context, viewId, flutterEngine.dartExecutor.binaryMessenger)
            }
        )
        // 内置播放器：ExoPlayer 的 PlayerView，由 Flutter 的控制层驱动。
        flutterEngine.platformViewsController.registry.registerViewFactory(
            "bng/video",
            BngVideoViewFactory(flutterEngine.dartExecutor.binaryMessenger)
        )
        // 应用级音频播放器：不是平台视图，退出播放页后仍然播放。
        BngAudioPlayer.register(this, flutterEngine.dartExecutor.binaryMessenger)
    }

    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "appDirs" -> result.success(
                mapOf(
                    "files" to filesDir.absolutePath,
                    "cache" to cacheDir.absolutePath,
                    "downloads" to externalDownloadDir().absolutePath,
                )
            )
            "pickFiles" -> pickFiles(call, result)
            "pickFolders" -> pickFolders(result)
            "stageFolders" -> stageFolders(result)
            "pickDownloadTree" -> pickDownloadTree(result)
            "copyToTree" -> copyToTree(call, result)
            "notificationPermission" -> result.success(hasNotificationPermission())
            "requestNotificationPermission" -> requestNotificationPermission(result)
            "mediaAlbums" -> withMediaPermission(result) { mediaAlbums(result) }
            "mediaItems" -> withMediaPermission(result) {
                mediaItems(call.argument<String>("albumId") ?: "", result)
            }
            "openFile" -> openFile(call, result)
            "shareFiles" -> shareFiles(call, result)
            "saveToDownloads" -> saveToDownloads(call, result)
            "playVideo" -> {
                playVideo(call.argument<String>("url") ?: "", call.argument<String>("title") ?: "")
                result.success(null)
            }
            "copyUriToCache" -> copyUriToCache(call.argument<String>("uri") ?: "", result)
            "pickImage" -> pickFiles(call, result)
            "installUpdate" -> installUpdate(call, result)
            "appVersion" -> result.success(packageVersionName())
            "openInstallPermission" ->
                result.success(apkInstaller?.openPermissionSettings() ?: false)
            "networkState" -> main.post { result.success(networkState()) }
            else -> result.notImplemented()
        }
    }

    // --- 网络与省电 -------------------------------------------------

    /**
     * 当前网络与省电状态，Flutter 用它决定视频的初始画质（移动流量下从最低
     * 画质开始）和是否跳过自动备份。
     *
     * metered 看活动网络有没有 NET_CAPABILITY_NOT_METERED，wifi 看它是不是
     * Wi-Fi / 以太网，connected 表示拿得到活动网络的能力；省电模式读
     * PowerManager.isPowerSaveMode。任何一步失败都给中性值（不计流量、没有
     * 省电），绝不抛给 Dart：检测失败不应挡住播放，也不该让自动备份白白
     * 停掉。
     */
    private fun networkState(): Map<String, Any> {
        var connected = false
        var wifi = false
        var metered = false
        var powerSave = false
        try {
            val cm = getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
            val caps = cm?.activeNetwork?.let { cm.getNetworkCapabilities(it) }
            if (caps != null) {
                connected = true
                wifi = caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) ||
                    caps.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET)
                metered = !caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_METERED)
            }
        } catch (_: Throwable) {
            // 没有权限或系统拒绝查询：当作不计流量。
        }
        try {
            val pm = getSystemService(Context.POWER_SERVICE) as? PowerManager
            powerSave = pm?.isPowerSaveMode ?: false
        } catch (_: Throwable) {
            // 省电模式读不到时当作没开。
        }
        return mapOf(
            "connected" to connected,
            "wifi" to wifi,
            "metered" to metered,
            "powerSave" to powerSave,
        )
    }

    // --- 目录与权限 -------------------------------------------------

    /** 安装包的 versionName，供设置页显示补丁版本（0.10.0-patchwork.N）。 */
    private fun packageVersionName(): String = runCatching {
        val info = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            packageManager.getPackageInfo(packageName, PackageManager.PackageInfoFlags.of(0))
        } else {
            @Suppress("DEPRECATION")
            packageManager.getPackageInfo(packageName, 0)
        }
        info.versionName.orEmpty()
    }.getOrDefault("")

    /**
     * Android 14+ 允许用户只授权「部分照片和视频」：此时 READ_MEDIA_IMAGES /
     * READ_MEDIA_VIDEO 是拒绝的，但 READ_MEDIA_VISUAL_USER_SELECTED 已授予。
     * 只要有其中一种授权就认为能读相册（MediaStore 会只返回用户选中的那些）。
     */
    private fun hasMediaAccess(): Boolean {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            val full = checkSelfPermission(Manifest.permission.READ_MEDIA_IMAGES) ==
                PackageManager.PERMISSION_GRANTED &&
                checkSelfPermission(Manifest.permission.READ_MEDIA_VIDEO) ==
                PackageManager.PERMISSION_GRANTED
            val partial = checkSelfPermission(
                Manifest.permission.READ_MEDIA_VISUAL_USER_SELECTED
            ) == PackageManager.PERMISSION_GRANTED
            return full || partial
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            return checkSelfPermission(Manifest.permission.READ_MEDIA_IMAGES) ==
                PackageManager.PERMISSION_GRANTED &&
                checkSelfPermission(Manifest.permission.READ_MEDIA_VIDEO) ==
                PackageManager.PERMISSION_GRANTED
        }
        return checkSelfPermission(Manifest.permission.READ_EXTERNAL_STORAGE) ==
            PackageManager.PERMISSION_GRANTED
    }

    private fun withMediaPermission(result: MethodChannel.Result, action: () -> Unit) {
        if (hasMediaAccess()) {
            action()
            return
        }
        val needed = when {
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE -> arrayOf(
                Manifest.permission.READ_MEDIA_IMAGES,
                Manifest.permission.READ_MEDIA_VIDEO,
                Manifest.permission.READ_MEDIA_VISUAL_USER_SELECTED,
            )
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU -> arrayOf(
                Manifest.permission.READ_MEDIA_IMAGES,
                Manifest.permission.READ_MEDIA_VIDEO,
            )
            else -> arrayOf(Manifest.permission.READ_EXTERNAL_STORAGE)
        }
        pendingPermission = { _ ->
            if (hasMediaAccess()) {
                action()
            } else {
                result.success(emptyList<Any>())
            }
        }
        requestPermissions(needed, 2001)
    }

    private fun hasNotificationPermission(): Boolean =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) ==
                PackageManager.PERMISSION_GRANTED
        } else {
            NotificationManagerCompat.from(this).areNotificationsEnabled()
        }

    /** Android 13+ 的运行时通知权限；Flutter 在开启自动备份/开始手动备份时请求。 */
    private fun requestNotificationPermission(result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU ||
            hasNotificationPermission()
        ) {
            result.success(hasNotificationPermission())
            return
        }
        pendingNotificationPermission = { granted -> result.success(granted) }
        requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 2002)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == 2001) {
            val granted = hasMediaAccess()
            pendingPermission?.invoke(granted)
            pendingPermission = null
        }
        if (requestCode == 2002) {
            val granted = hasNotificationPermission()
            pendingNotificationPermission?.invoke(granted)
            pendingNotificationPermission = null
        }
    }

    override fun onDestroy() {
        apkInstaller?.dispose()
        apkInstaller = null
        backupHost?.dispose()
        backupHost = null
        // 引擎跟着 Activity 销毁：音频播放器也在这里释放，不留后台声音。
        BngAudioPlayer.release()
        super.onDestroy()
    }

    // --- SAF 选择 ---------------------------------------------------

    private fun pickFiles(call: MethodCall, result: MethodChannel.Result) {
        pendingPick = result
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "*/*"
            putExtra(Intent.EXTRA_ALLOW_MULTIPLE, call.argument<Boolean>("multiple") ?: true)
        }
        startActivityForResult(intent, 1001)
    }

    private fun pickFolders(result: MethodChannel.Result) {
        pendingPick = result
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
            addFlags(
                Intent.FLAG_GRANT_READ_URI_PERMISSION or
                    Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION
            )
        }
        startActivityForResult(intent, 1002)
    }

    /**
     * 刷新所有已持久化 SAF 树到 filesDir/saf 下的稳定目录。Flutter 在手动
     * 文件夹备份前调用；Worker 直接调用 SafStaging.stageAll。
     */
    private fun stageFolders(result: MethodChannel.Result) {
        Thread {
            val paths = try {
                SafStaging.stageAll(this)
            } catch (_: Throwable) {
                emptyList()
            }
            main.post { result.success(paths) }
        }.start()
    }

    /**
     * 应用外部下载目录（Android/data/<包名>/files/Download），文件管理器可见、
     * 卸载时删除；取不到外部存储时退回应用私有目录。
     */
    private fun externalDownloadDir(): File {
        val ext = getExternalFilesDir(Environment.DIRECTORY_DOWNLOADS)
        val dir = ext ?: File(filesDir, "downloads")
        dir.mkdirs()
        return dir
    }

    /**
     * 让用户选一个系统文件夹作为下载目录。Go 核心不能直接写 SAF 树，所以下载
     * 仍先落到应用私有目录，完成后再由 [copyToTree] 复制过去并删掉原件。
     */
    private fun pickDownloadTree(result: MethodChannel.Result) {
        pendingPick = result
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
            addFlags(
                Intent.FLAG_GRANT_READ_URI_PERMISSION or
                    Intent.FLAG_GRANT_WRITE_URI_PERMISSION or
                    Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION
            )
        }
        startActivityForResult(intent, 1003)
    }

    /** Copy a finished download into the chosen SAF tree, then report success. */
    private fun copyToTree(call: MethodCall, result: MethodChannel.Result) {
        val path = call.argument<String>("path") ?: return result.success(false)
        val treeText = call.argument<String>("treeUri") ?: return result.success(false)
        val tree = Uri.parse(treeText)
        val src = File(path)
        val name = src.name.ifBlank { "download" }
        Thread {
            val ok = try {
                copyFileToTree(src, tree, name)
            } catch (_: Exception) {
                false
            }
            main.post { result.success(ok) }
        }.start()
    }

    private fun copyFileToTree(src: File, tree: Uri, name: String): Boolean {
        if (!src.isFile) return false
        val parent = DocumentsContract.buildDocumentUriUsingTree(
            tree,
            DocumentsContract.getTreeDocumentId(tree)
        )
        val ext = name.substringAfterLast('.', "").lowercase()
        val mime = MimeTypeMap.getSingleton().getMimeTypeFromExtension(ext)
            ?: "application/octet-stream"
        val doc = DocumentsContract.createDocument(
            contentResolver, parent, mime, name
        ) ?: return false
        return try {
            contentResolver.openOutputStream(doc)?.use { out ->
                src.inputStream().use { it.copyTo(out, 256 * 1024) }
            } ?: throw IllegalStateException("无法写入所选文件夹")
            true
        } catch (_: Exception) {
            try {
                DocumentsContract.deleteDocument(contentResolver, doc)
            } catch (_: Exception) {
            }
            false
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        val result = pendingPick ?: return
        if (resultCode != RESULT_OK || data == null) {
            pendingPick = null
            if (requestCode == 1003) {
                result.success(null)
            } else {
                result.success(emptyList<String>())
            }
            return
        }
        pendingPick = null
        when (requestCode) {
            1001 -> {
                val uris = mutableListOf<Uri>()
                val clip = data.clipData
                if (clip != null) {
                    for (i in 0 until clip.itemCount) uris.add(clip.getItemAt(i).uri)
                } else {
                    data.data?.let { uris.add(it) }
                }
                copyUris(uris, result)
            }
            1002 -> {
                val tree = data.data
                if (tree == null) {
                    result.success(emptyList<String>())
                } else {
                    // 持久化 tree URI 并暂存到 filesDir/saf 下的稳定目录；
                    // Go 核心只读这个本地路径，不依赖会被系统清理的 cache。
                    Thread {
                        val path = try {
                            SafStaging.pickAndStage(this, tree)
                        } catch (_: Throwable) {
                            null
                        }
                        main.post {
                            if (path == null) {
                                result.error("saf", "复制文件夹失败", null)
                            } else {
                                result.success(listOf(path))
                            }
                        }
                    }.start()
                }
            }
            1003 -> {
                val tree = data.data
                if (tree == null) {
                    result.success(null)
                } else {
                    try {
                        contentResolver.takePersistableUriPermission(
                            tree,
                            Intent.FLAG_GRANT_READ_URI_PERMISSION or
                                Intent.FLAG_GRANT_WRITE_URI_PERMISSION
                        )
                    } catch (_: Exception) {
                        // Some providers do not offer persistable grants; the
                        // copy still works for this session.
                    }
                    result.success(
                        mapOf(
                            "uri" to tree.toString(),
                            "name" to SafStaging.treeDisplayName(this, tree),
                        )
                    )
                }
            }
        }
    }

    /** 把选中的 content:// 复制到应用缓存，返回 Go 能直接读的绝对路径。 */
    private fun copyUris(uris: List<Uri>, result: MethodChannel.Result) {
        Thread {
            val out = mutableListOf<String>()
            for (uri in uris) {
                try {
                    val name = displayName(uri)
                    val dir = File(cacheDir, "uploads/${System.currentTimeMillis()}")
                    dir.mkdirs()
                    val file = File(dir, name)
                    contentResolver.openInputStream(uri)?.use { input ->
                        file.outputStream().use { output -> input.copyTo(output, 256 * 1024) }
                    }
                    out.add(file.absolutePath)
                } catch (_: Exception) {
                }
            }
            main.post { result.success(out) }
        }.start()
    }

    private fun displayName(uri: Uri): String {
        var name = "file-${System.currentTimeMillis()}"
        contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
            ?.use { cursor ->
                if (cursor.moveToFirst()) {
                    val index = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                    if (index >= 0) name = cursor.getString(index)
                }
            }
        return name.replace('/', '_')
    }

    // --- 相册 -------------------------------------------------------

    /**
     * 回收站里的媒体：Android 11+ 把删除的照片留在原相册目录里，文件名是
     * `.trashed-<过期时间>-<原名>`；有的机型用 `.trash` / `.mediaTrash`。
     * 备份时这些文件读不到（或被 provider 拒绝），所以列表里直接不显示。
     */
    private fun isTrashName(name: String): Boolean {
        val lower = name.lowercase()
        return lower.startsWith(".trashed-") ||
            lower.startsWith(".trash") ||
            lower.startsWith(".mediatrash")
    }

    /** 路径里任何一段是回收站目录或回收站文件名。 */
    private fun isTrashPath(path: String): Boolean =
        path.split('/', '\\').any { it.isNotEmpty() && isTrashName(it) }

    /**
     * 带「未删除」过滤的查询。IS_TRASHED 是 API 30 才有的列，且少数厂商的
     * MediaProvider 不认它；查询失败时退回普通查询，调用方再按路径/文件名
     * 过滤一次。
     */
    private fun queryMedia(
        uri: Uri,
        projection: Array<String>,
        selection: String?,
        selectionArgs: Array<String>?
    ): Cursor? {
        if (Build.VERSION.SDK_INT >= 30) {
            val notTrashed = "${MediaStore.MediaColumns.IS_TRASHED} = 0"
            val withTrashFilter = if (selection.isNullOrEmpty()) {
                notTrashed
            } else {
                "($selection) AND $notTrashed"
            }
            try {
                return contentResolver.query(
                    uri, projection, withTrashFilter, selectionArgs, null
                )
            } catch (_: Exception) {
                // 退回不带 IS_TRASHED 的查询，下面按路径兜底。
            }
        }
        return contentResolver.query(uri, projection, selection, selectionArgs, null)
    }

    private fun mediaAlbums(result: MethodChannel.Result) {
        Thread {
            try {
                val albums = mutableMapOf<String, MutableMap<String, Any>>()
                val uris = mutableListOf(
                    MediaStore.Images.Media.EXTERNAL_CONTENT_URI,
                    MediaStore.Video.Media.EXTERNAL_CONTENT_URI
                )
                for (uri in uris) {
                    val projection = arrayOf(
                        MediaStore.MediaColumns.BUCKET_ID,
                        MediaStore.MediaColumns.BUCKET_DISPLAY_NAME,
                        MediaStore.MediaColumns.DATA,
                        MediaStore.MediaColumns.DISPLAY_NAME
                    )
                    queryMedia(uri, projection, null, null)?.use { cursor ->
                        while (cursor.moveToNext()) {
                            val id = cursor.getString(0) ?: continue
                            val name = cursor.getString(1) ?: continue
                            val data = cursor.getString(2) ?: continue
                            val displayName = cursor.getString(3)
                            if (isTrashPath(data) ||
                                (displayName != null && isTrashName(displayName))
                            ) {
                                continue
                            }
                            // 相册目录只从没被删除的文件里取；路径为空或落在
                            // 回收站里的相册不列出来。
                            val parent = File(data).parent ?: ""
                            if (parent.isEmpty() || isTrashPath(parent)) continue
                            val entry = albums.getOrPut(id) {
                                mutableMapOf(
                                    "id" to id,
                                    "name" to name,
                                    "count" to 0,
                                    "cover" to "",
                                    "path" to parent
                                )
                            }
                            entry["count"] = (entry["count"] as Int) + 1
                        }
                    }
                }
                val list = albums.values.toList()
                main.post { result.success(list) }
            } catch (e: Exception) {
                main.post { result.error("media", e.message ?: "读取相册失败", null) }
            }
        }.start()
    }

    private fun mediaItems(albumId: String, result: MethodChannel.Result) {
        Thread {
            val items = mutableListOf<Map<String, Any>>()
            for (uri in listOf(
                MediaStore.Images.Media.EXTERNAL_CONTENT_URI,
                MediaStore.Video.Media.EXTERNAL_CONTENT_URI
            )) {
                val video = uri == MediaStore.Video.Media.EXTERNAL_CONTENT_URI
                val projection = arrayOf(
                    MediaStore.MediaColumns._ID,
                    MediaStore.MediaColumns.DATA,
                    MediaStore.MediaColumns.DISPLAY_NAME,
                    MediaStore.MediaColumns.SIZE,
                    MediaStore.MediaColumns.DATE_MODIFIED
                )
                val selection = MediaStore.MediaColumns.BUCKET_ID + "=?"
                try {
                    queryMedia(uri, projection, selection, arrayOf(albumId))
                        ?.use { cursor ->
                            while (cursor.moveToNext()) {
                                val data: String? = cursor.getString(1)
                                if (data == null) continue
                                val name = cursor.getString(2) ?: File(data).name
                                if (isTrashPath(data) || isTrashName(name)) continue
                                items.add(
                                    mapOf(
                                        "id" to (cursor.getString(0) ?: ""),
                                        "path" to data,
                                        "name" to name,
                                        "size" to (cursor.getLong(3)),
                                        "mtime" to cursor.getLong(4),
                                        "video" to video
                                    )
                                )
                            }
                        }
                } catch (_: Exception) {
                }
            }
            main.post { result.success(items) }
        }.start()
    }

    // --- 打开 / 分享 / 保存 -----------------------------------------

    private fun openFile(call: MethodCall, result: MethodChannel.Result) {
        val path = call.argument<String>("path") ?: return result.success(null)
        val rawMime = call.argument<String>("mime")?.trim().orEmpty()
        val displayName = call.argument<String>("name")?.takeIf { it.isNotBlank() }
            ?: File(path).name
        try {
            val file = File(path)
            if (!file.isFile) {
                result.error("open", "文件已不存在，可能已被移动或删除", null)
                return
            }
            val mime = if (rawMime.isNotEmpty() && rawMime != "*/*") {
                rawMime
            } else {
                val ext = displayName.substringAfterLast('.', "").lowercase()
                if (ext.isEmpty()) {
                    "*/*"
                } else {
                    MimeTypeMap.getSingleton().getMimeTypeFromExtension(ext) ?: "*/*"
                }
            }
            val uri = FileProvider.getUriForFile(this, "$packageName.files", file)
            val intent = Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(uri, mime)
                addFlags(
                    Intent.FLAG_GRANT_READ_URI_PERMISSION or
                        Intent.FLAG_ACTIVITY_NEW_TASK,
                )
            }
            if (packageManager.queryIntentActivities(intent, 0).isEmpty()) {
                result.error("open", "无法用其他应用打开此文件", null)
                return
            }
            startActivity(Intent.createChooser(intent, "用其他应用打开"))
        } catch (e: Exception) {
            result.error("open", e.message ?: "无法打开", null)
            return
        }
        result.success(null)
    }

    private fun shareFiles(call: MethodCall, result: MethodChannel.Result) {
        @Suppress("UNCHECKED_CAST")
        val paths = call.argument<List<String>>("paths") ?: emptyList()
        try {
            val uris = ArrayList<Uri>()
            for (p in paths) {
                uris.add(FileProvider.getUriForFile(this, "$packageName.files", File(p)))
            }
            val intent = if (uris.size == 1) {
                Intent(Intent.ACTION_SEND).apply {
                    type = "*/*"
                    putExtra(Intent.EXTRA_STREAM, uris.first())
                }
            } else {
                Intent(Intent.ACTION_SEND_MULTIPLE).apply {
                    type = "*/*"
                    putParcelableArrayListExtra(Intent.EXTRA_STREAM, uris)
                }
            }
            intent.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            startActivity(Intent.createChooser(intent, "分享"))
        } catch (e: Exception) {
            result.error("share", e.message ?: "无法分享", null)
            return
        }
        result.success(null)
    }

    private fun saveToDownloads(call: MethodCall, result: MethodChannel.Result) {
        val path = call.argument<String>("path") ?: return result.success(null)
        val name = call.argument<String>("name")?.takeIf { it.isNotBlank() }
            ?: File(path).name
        Thread {
            try {
                val src = File(path)
                if (Build.VERSION.SDK_INT >= 29) {
                    val values = android.content.ContentValues().apply {
                        put(MediaStore.Downloads.DISPLAY_NAME, name)
                        put(MediaStore.Downloads.MIME_TYPE, "*/*")
                        put(MediaStore.Downloads.IS_PENDING, 1)
                    }
                    val uri = contentResolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
                    if (uri != null) {
                        contentResolver.openOutputStream(uri)?.use { out ->
                            src.inputStream().use { it.copyTo(out, 256 * 1024) }
                        }
                        values.clear()
                        values.put(MediaStore.Downloads.IS_PENDING, 0)
                        contentResolver.update(uri, values, null, null)
                    }
                } else {
                    val dir = Environment.getExternalStoragePublicDirectory(
                        Environment.DIRECTORY_DOWNLOADS
                    )
                    dir.mkdirs()
                    src.copyTo(File(dir, name), overwrite = true)
                }
                main.post { result.success(true) }
            } catch (e: Exception) {
                main.post { result.error("save", e.message ?: "保存失败", null) }
            }
        }.start()
    }

    private fun copyUriToCache(uri: String, result: MethodChannel.Result) {
        copyUris(listOf(Uri.parse(uri)), result)
    }

    // --- 安装更新（Android 无损更新）---------------------------------

    /** 把已下载的 APK 交给系统安装器：同包名同签名按更新覆盖，数据保留。 */
    private fun installUpdate(call: MethodCall, result: MethodChannel.Result) {
        val path = call.argument<String>("path") ?: ""
        if (path.isEmpty()) {
            result.success(mapOf("state" to "error", "message" to "还没有下载更新包。"))
            return
        }
        val installer = apkInstaller
        if (installer == null) {
            result.success(
                mapOf("state" to "error", "message" to "安装器还没准备好，请重启应用后再试。")
            )
            return
        }
        try {
            result.success(installer.install(path))
        } catch (e: Exception) {
            result.success(
                mapOf("state" to "error", "message" to "无法安装更新：${e.message ?: "未知错误"}")
            )
        }
    }

    // --- 视频播放 ---------------------------------------------------

    private fun playVideo(url: String, title: String) {
        if (url.isEmpty()) return
        runOnUiThread {
            val dialog = Dialog(this, android.R.style.Theme_Material_NoActionBar_Fullscreen)
            val frame = FrameLayout(this)
            val video = VideoView(this)
            frame.addView(
                video,
                FrameLayout.LayoutParams(
                    ViewGroup.LayoutParams.MATCH_PARENT,
                    ViewGroup.LayoutParams.MATCH_PARENT,
                    Gravity.CENTER
                )
            )
            val close = Button(this).apply {
                text = "关闭"
                setOnClickListener { dialog.dismiss() }
            }
            frame.addView(
                close,
                FrameLayout.LayoutParams(
                    ViewGroup.LayoutParams.WRAP_CONTENT,
                    ViewGroup.LayoutParams.WRAP_CONTENT,
                    Gravity.TOP or Gravity.END
                ).apply { setMargins(0, 32, 32, 0) }
            )
            val label = TextView(this).apply {
                text = title
                setTextColor(0xFFFFFFFF.toInt())
                textSize = 16f
                setPadding(48, 48, 48, 0)
            }
            frame.addView(
                label,
                FrameLayout.LayoutParams(
                    ViewGroup.LayoutParams.WRAP_CONTENT,
                    ViewGroup.LayoutParams.WRAP_CONTENT,
                    Gravity.TOP or Gravity.START
                )
            )
            video.setVideoURI(Uri.parse(url))
            video.setOnPreparedListener { it.start() }
            video.setOnErrorListener { _, _, _ ->
                label.text = "无法播放：$title"
                true
            }
            dialog.setContentView(frame)
            dialog.setOnDismissListener { video.stopPlayback() }
            dialog.show()
        }
    }
}

/** 登录页 WebView 的全局引用，供 MethodChannel 读取 Cookie 与后退。 */
internal object LoginWebView {
    var web: WebView? = null
}

/**
 * 应用内的登录网页：百度官方的手机号/短信/密码登录页，登录后从 WebView
 * 的 Cookie 里读出 BDUSS 与 STOKEN。用官方页面意味着验证码、短信验证都由
 * 百度自己处理，不需要在这里复刻登录协议。
 */
class BngWebView(
    context: Context,
    viewId: Int,
    messenger: BinaryMessenger
) : PlatformView {
    private val web: WebView = WebView(context)
    private val channel = MethodChannel(messenger, "com.pengstem.baidunetgo/webview")
    private val startUrl = "https://pan.baidu.com/"

    init {
        val settings = web.settings
        settings.javaScriptEnabled = true
        settings.domStorageEnabled = true
        settings.databaseEnabled = true
        settings.mediaPlaybackRequiresUserGesture = false
        settings.loadWithOverviewMode = true
        settings.useWideViewPort = true
        settings.userAgentString =
            "Mozilla/5.0 (Linux; Android 14; Pixel 7) AppleWebKit/537.36 (KHTML, like Gecko) " +
                "Chrome/130.0.0.0 Mobile Safari/537.36"
        CookieManager.getInstance().setAcceptCookie(true)
        CookieManager.getInstance().setAcceptThirdPartyCookies(web, true)
        web.webViewClient = object : WebViewClient() {
            override fun onPageFinished(view: WebView, url: String) {
                view.post {
                    channel.invokeMethod("url", url)
                }
                if (url.contains("pan.baidu.com")) {
                    val cookie = CookieManager.getInstance()
                        .getCookie("https://pan.baidu.com") ?: ""
                    if (cookie.contains("BDUSS=") && cookie.contains("STOKEN=")) {
                        view.post { channel.invokeMethod("loggedIn", cookie) }
                    }
                }
            }
        }
        LoginWebView.web = web
        web.loadUrl(startUrl)
    }

    override fun getView(): View = web

    override fun dispose() {
        if (LoginWebView.web === web) {
            LoginWebView.web = null
        }
        web.stopLoading()
        web.destroy()
    }
}
