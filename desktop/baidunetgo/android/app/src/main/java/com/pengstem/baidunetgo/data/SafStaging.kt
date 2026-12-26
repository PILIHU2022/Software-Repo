package com.pengstem.baidunetgo.data

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.provider.DocumentsContract
import java.io.File
import java.io.IOException
import java.security.MessageDigest
import kotlinx.coroutines.CancellationException
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.put

/**
 * SAF 文件夹的持久化与暂存（移植自 Flutter Android 的 `backup/SafStaging.kt`）。
 *
 * Go 核心只能读普通文件路径，不能直接读 `content://` 树。用户每次用系统
 * 选择器挑文件夹时，这里把 tree URI 的持久授权保存下来，并把整棵树复制到
 * 应用私有的持久目录 `filesDir/saf/<hash>/<名称>`；备份时 Go 核心只读这个
 * 稳定路径。排程与后台运行前再刷新一次快照，不依赖会被系统清掉的 cache。
 *
 * 复制先写到临时目录，成功后才替换旧快照；整棵树读不到时保留上一次的快照，
 * 避免把已备份的文件误当成本地已删除。单个文件读不到时跳过它，其余文件继续。
 *
 * 持久化使用与 Flutter 相同的 `bng_saf_trees` SharedPreferences 名和 JSON 结构，
 * 这样从 Flutter Android 升级过来的用户沿用同一个 `filesDir/saf/<hash>/<名>`
 * 路径，Go 的 backup-state.json 里的本地路径仍然有效。
 */
object SafStaging {

    private const val PREFS = "bng_saf_trees"
    private const val KEY_TREES = "trees"
    private const val SAF_DIR = "saf"
    private const val COPY_BUFFER = 256 * 1024
    private const val MAX_NAME_LENGTH = 120
    /** A crashed staging's `.tmp-` / `.old-` directory is only reclaimed after this. */
    private const val STALE_TEMP_MS = 60 * 60 * 1000L

    private data class Entry(val uri: String, val hash: String, val name: String)

    /** One configured folder after staging: [path] is null when it could not be read. */
    data class StagedFolder(
        val entry: FolderEntry,
        val path: String?,
        val error: String? = null,
    )

    /**
     * 持久化一个刚选中的 tree URI，并立即暂存一次；返回 Go 可读的目录绝对路径。
     * 失败返回 null（调用方提示用户，不写入设置）。
     *
     * ViewModel 的添加文件夹入口可调用这里；即使调用方只保存了 URI，备份运行
     * 前的 [stageFolders] 也会补做暂存并持久化。
     */
    fun pickAndStage(context: Context, tree: Uri): String? {
        try {
            context.contentResolver.takePersistableUriPermission(
                tree,
                Intent.FLAG_GRANT_READ_URI_PERMISSION,
            )
        } catch (_: Throwable) {
            // 有些 provider 不支持持久授权；本次会话仍能复制。
        }
        val entries = loadEntries(context)
        val existing = entries.firstOrNull { it.uri == tree.toString() }
        // 同一个 tree 重新选择时沿用第一次暂存的目录名，保证稳定路径不变
        // （provider 改了显示名也不会让 Go 设置里的旧路径失效）。
        val name = existing?.name
            ?: safeName(treeDisplayName(context, tree).ifBlank { "folder" })
        val hash = hashOf(tree.toString())
        val root = stageTree(context, tree, hash, name) ?: return null
        val next = entries.filter { it.uri != tree.toString() } + Entry(tree.toString(), hash, name)
        saveEntries(context, next)
        return root.absolutePath
    }

    /**
     * 刷新所有已持久化的 SAF 树，返回仍然可用的暂存目录（包含复制失败但保留的
     * 旧快照）。与 Flutter 的 `stageAll` 一样，返回路径列表；备份运行使用带
     * URI 映射的 [stageFolders]。
     */
    fun stageAll(
        context: Context,
        shouldStop: () -> Boolean = { false },
    ): List<String> {
        val entries = loadEntries(context)
        val base = stagingBase(context)
        // Only the stale temporary directories are reclaimed here. A directory
        // that is no longer in the persisted list may still be referenced by a
        // Flutter-profile `backup.folders` local path; `stageFolders` (which
        // sees the current settings) is where orphaned hash directories are
        // cleaned up safely.
        cleanStagingBase(base, keepHashes = null)
        val out = mutableListOf<String>()
        for (entry in entries) {
            if (shouldStop()) break
            val tree = Uri.parse(entry.uri)
            val root = stageTree(context, tree, entry.hash, entry.name, shouldStop)
                ?: File(File(base, entry.hash), entry.name).takeIf { it.isDirectory }
            if (root != null) out += root.absolutePath
        }
        return out
    }

    /**
     * 刷新 [folders] 里的 SAF 树，按输入顺序返回每一项的暂存结果；本地路径
     * （Flutter 留下的 `filesDir/saf/...` 绝对路径）直接使用，不复制。
     *
     * 持久化列表会与当前设置里的 SAF 树同步，但会保留被本地路径条目引用的
     * 旧条目及其目录，避免从 Flutter 配置迁移后误删 Go 还在使用的快照。
     * [shouldStop] 为 true 时抛出 [CancellationException]，不会以半份快照继续
     * 启动一次备份。
     */
    fun stageFolders(
        context: Context,
        folders: List<FolderEntry>,
        shouldStop: () -> Boolean = { false },
    ): List<StagedFolder> {
        if (folders.isEmpty()) return emptyList()
        val base = stagingBase(context)
        val existing = loadEntries(context)
        val existingByUri = existing.associateBy { it.uri }

        val desired = LinkedHashMap<String, Entry>()
        for (folder in folders) {
            if (folder.uri.startsWith("/")) continue
            val old = existingByUri[folder.uri]
            val name = old?.name ?: safeName(
                folder.name.ifBlank { treeDisplayName(context, Uri.parse(folder.uri)) }
                    .ifBlank { "folder" },
            )
            desired[folder.uri] = Entry(folder.uri, old?.hash ?: hashOf(folder.uri), name)
        }

        // 本地路径条目指向 filesDir/saf/<hash>/<name>；它们可能来自 Flutter 的
        // backup.folders，持久化表里对应的是原始 content:// URI，所以必须保留。
        val localHashes = folders
            .asSequence()
            .filter { it.uri.startsWith("/") }
            .mapNotNull { localHashDirectory(base, it.uri) }
            .toSet()
        val keptOld = existing.filter { it.uri !in desired && it.hash in localHashes }
        val nextEntries = desired.values.toList() + keptOld
        saveEntries(context, nextEntries)

        val keepHashes = desired.values.map { it.hash }.toSet() +
            keptOld.map { it.hash }.toSet() +
            localHashes
        cleanStagingBase(base, keepHashes)

        return folders.map { folder ->
            if (shouldStop()) throw CancellationException("文件夹暂存已取消")
            if (folder.uri.startsWith("/")) {
                val local = File(folder.uri)
                if (local.isDirectory) {
                    StagedFolder(folder, local.absolutePath, null)
                } else {
                    StagedFolder(folder, null, "本地目录不存在")
                }
            } else {
                val entry = desired[folder.uri]
                val root = entry?.let {
                    stageTree(context, Uri.parse(folder.uri), it.hash, it.name, shouldStop)
                }
                val fallback = entry?.let {
                    File(File(base, it.hash), it.name).takeIf { dir -> dir.isDirectory }
                }
                val path = root ?: fallback
                StagedFolder(
                    entry = folder,
                    path = path?.absolutePath,
                    error = if (path == null) "无法读取文件夹" else null,
                )
            }
        }
    }

    /** 把 SAF 树根节点的显示名查出来，用于暂存目录名与界面展示。 */
    fun treeDisplayName(context: Context, tree: Uri): String = try {
        val doc = DocumentsContract.buildDocumentUriUsingTree(
            tree,
            DocumentsContract.getTreeDocumentId(tree),
        )
        context.contentResolver.query(
            doc,
            arrayOf(DocumentsContract.Document.COLUMN_DISPLAY_NAME),
            null,
            null,
            null,
        )?.use { c ->
            if (c.moveToFirst()) c.getString(0) ?: "" else ""
        } ?: ""
    } catch (_: Throwable) {
        ""
    }

    private fun stageTree(
        context: Context,
        tree: Uri,
        hash: String,
        name: String,
        shouldStop: () -> Boolean = { false },
    ): File? {
        val base = stagingBase(context)
        val tmp = File(base, ".tmp-$hash-${System.nanoTime()}")
        val root = File(tmp, name)
        if (!root.mkdirs()) {
            tmp.deleteRecursively()
            return null
        }
        try {
            val treeId = DocumentsContract.getTreeDocumentId(tree)
            copyDocument(context, tree, treeId, root, shouldStop)
        } catch (e: CancellationException) {
            tmp.deleteRecursively()
            throw e
        } catch (_: Throwable) {
            tmp.deleteRecursively()
            return null
        }
        val finalDir = File(base, hash)
        val old = File(base, ".old-$hash-${System.nanoTime()}")
        val hadOld = finalDir.exists()
        if (hadOld && !finalDir.renameTo(old)) {
            tmp.deleteRecursively()
            return null
        }
        if (!tmp.renameTo(finalDir)) {
            if (hadOld) old.renameTo(finalDir)
            tmp.deleteRecursively()
            return null
        }
        if (hadOld) old.deleteRecursively()
        return File(finalDir, name)
    }

    private fun copyDocument(
        context: Context,
        tree: Uri,
        docId: String,
        dest: File,
        shouldStop: () -> Boolean,
    ) {
        val children = DocumentsContract.buildChildDocumentsUriUsingTree(tree, docId)
        val projection = arrayOf(
            DocumentsContract.Document.COLUMN_DOCUMENT_ID,
            DocumentsContract.Document.COLUMN_DISPLAY_NAME,
            DocumentsContract.Document.COLUMN_MIME_TYPE,
            DocumentsContract.Document.COLUMN_LAST_MODIFIED,
        )
        val cursor = context.contentResolver.query(children, projection, null, null, null)
            ?: throw IOException("无法读取文件夹")
        cursor.use { c ->
            while (c.moveToNext()) {
                if (shouldStop()) throw CancellationException("文件夹暂存已取消")
                val childId = c.getString(0) ?: continue
                val childName = safeName(c.getString(1) ?: "file")
                val mime = c.getString(2)
                val lastModified = c.getLong(3)
                if (mime == DocumentsContract.Document.MIME_TYPE_DIR) {
                    val sub = File(dest, childName)
                    if (sub.mkdirs() || sub.isDirectory) {
                        copyDocument(context, tree, childId, sub, shouldStop)
                    }
                } else {
                    val uri = DocumentsContract.buildDocumentUriUsingTree(tree, childId)
                    val file = File(dest, childName)
                    try {
                        context.contentResolver.openInputStream(uri)?.use { input ->
                            file.outputStream().use { output ->
                                input.copyTo(output, COPY_BUFFER)
                            }
                        }
                        // Keep the provider's modification time: Go's backup
                        // state skips unchanged files on (size, mtime) and only
                        // falls back to hashing when the copy time changed, so
                        // without this every SAF run would re-hash the whole
                        // tree. It also makes the conflict dialog show the real
                        // local time.
                        if (lastModified > 0L) {
                            runCatching { file.setLastModified(lastModified) }
                        }
                    } catch (e: CancellationException) {
                        throw e
                    } catch (_: Throwable) {
                        // 单个文件读不到（被回收站、权限或 provider 拒绝）时跳过，
                        // 其余文件继续；删掉可能写了一半的目标，避免把半份文件
                        // 当作完整快照交给 Go 核心。
                        runCatching { file.delete() }
                    }
                }
            }
        }
    }

    private fun stagingBase(context: Context): File {
        val base = File(context.filesDir, SAF_DIR)
        if (!base.exists()) base.mkdirs()
        return base
    }

    /**
     * 清理过期临时目录；[keepHashes] 非空时还清理不再被任何设置引用的散列
     * 目录。传 null 表示暂不回收散列目录（调用方没有完整的设置视图）。
     */
    private fun cleanStagingBase(base: File, keepHashes: Set<String>?) {
        val staleBefore = System.currentTimeMillis() - STALE_TEMP_MS
        base.listFiles()?.forEach { file ->
            when {
                file.name.startsWith(".tmp-") || file.name.startsWith(".old-") -> {
                    // 只回收早已过期的临时目录：另一个线程可能正在暂存同一棵树，
                    // 删掉它的临时目录会让本次备份少掉文件。
                    if (file.lastModified() < staleBefore) file.deleteRecursively()
                }
                file.isDirectory && keepHashes != null && file.name !in keepHashes ->
                    file.deleteRecursively()
            }
        }
    }

    /** The `<hash>` directory of a Flutter-style `filesDir/saf/<hash>/<name>` path. */
    private fun localHashDirectory(base: File, path: String): String? {
        val parent = File(path).parentFile ?: return null
        return if (parent.parentFile?.absoluteFile == base.absoluteFile) parent.name else null
    }

    private fun safeName(raw: String): String {
        val name = raw.trim()
            .replace('/', '_')
            .replace('\\', '_')
            .take(MAX_NAME_LENGTH)
        return if (name.isEmpty() || name == "." || name == "..") "folder" else name
    }

    internal fun hashOf(value: String): String {
        val digest = MessageDigest.getInstance("SHA-256")
            .digest(value.toByteArray(Charsets.UTF_8))
        return digest.take(8).joinToString("") { byte ->
            (byte.toInt() and 0xff).toString(16).padStart(2, '0')
        }
    }

    private fun loadEntries(context: Context): List<Entry> {
        val raw = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .getString(KEY_TREES, null)
            ?: return emptyList()
        return try {
            val array = Json.parseToJsonElement(raw).jsonArray
            array.mapNotNull { element ->
                val obj = element as? JsonObject ?: return@mapNotNull null
                val uri = obj.text("uri")
                val hash = obj.text("hash")
                val name = obj.text("name")
                if (uri.isNullOrEmpty() || hash.isNullOrEmpty() || name.isNullOrEmpty()) {
                    null
                } else {
                    Entry(uri, hash, name)
                }
            }
        } catch (_: Throwable) {
            emptyList()
        }
    }

    private fun saveEntries(context: Context, entries: List<Entry>) {
        val encoded = buildJsonArray {
            entries.forEach { entry ->
                add(buildJsonObject {
                    put("uri", entry.uri)
                    put("hash", entry.hash)
                    put("name", entry.name)
                })
            }
        }.toString()
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .edit()
            .putString(KEY_TREES, encoded)
            .commit()
    }

    private fun JsonObject.text(key: String): String? {
        val primitive = this[key] as? JsonPrimitive ?: return null
        return primitive.takeIf { it !is kotlinx.serialization.json.JsonNull }?.content
    }
}
