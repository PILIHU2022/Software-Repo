package com.pengstem.baidunetgo.backup

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.provider.DocumentsContract
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.io.IOException
import java.security.MessageDigest

/**
 * SAF 文件夹的持久化与暂存。
 *
 * Go 核心只能读普通文件路径，不能直接读 `content://` 树。用户每次用系统
 * 选择器挑文件夹时，这里把 tree URI 的持久授权保存下来，并把整棵树复制到
 * 应用私有的持久目录 `filesDir/saf/<hash>/<名称>`；Go 设置里保存的是这个
 * 稳定路径。每次备份前（手动由 Flutter 调 stageFolders，自动由 Worker 直接
 * 调 [stageAll]）再刷新一次，保证快照是最新的，而不是依赖会被系统清掉的
 * cache 路径。
 *
 * 复制先写到临时目录，成功后才替换旧快照；某个树读不到时保留上一次的快照，
 * 避免把已备份的文件误删。
 */
object SafStaging {

    private const val PREFS = "bng_saf_trees"
    private const val KEY_TREES = "trees"
    private const val COPY_BUFFER = 256 * 1024

    private data class Entry(val uri: String, val hash: String, val name: String)

    /**
     * 持久化一个刚选中的 tree URI，并立即暂存一次；返回 Go 可读的目录绝对
     * 路径。失败返回 null（调用方提示用户，不写入设置）。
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
        // 同一个 tree 重新选择时沿用第一次暂存的目录名，保证 Go 设置里保存的
        // 本地路径始终稳定（provider 改显示名也不会让旧路径失效）。
        val existing = loadEntries(context).firstOrNull { it.uri == tree.toString() }
        val name = existing?.name
            ?: safeName(treeDisplayName(context, tree).ifBlank { "folder" })
        val hash = hashOf(tree.toString())
        val root = stageTree(context, tree, hash, name) ?: return null
        val entries = loadEntries(context)
            .filter { it.uri != tree.toString() } + Entry(tree.toString(), hash, name)
        saveEntries(context, entries)
        return root.absolutePath
    }

    /**
     * 刷新所有已持久化 SAF 树的暂存副本。返回仍然可用的暂存目录（包含复制
     * 失败但保留的旧快照）。Worker 与手动备份都调用这里。
     */
    fun stageAll(
        context: Context,
        shouldStop: () -> Boolean = { false },
    ): List<String> {
        val entries = loadEntries(context)
        val base = File(context.filesDir, "saf")
        base.mkdirs()
        val hashes = entries.map { it.hash }.toSet()
        base.listFiles()?.forEach { f ->
            when {
                f.name.startsWith(".tmp-") || f.name.startsWith(".old-") ->
                    f.deleteRecursively()
                f.isDirectory && f.name !in hashes -> f.deleteRecursively()
            }
        }
        val out = mutableListOf<String>()
        for (entry in entries) {
            if (shouldStop()) break
            val tree = Uri.parse(entry.uri)
            val root = stageTree(context, tree, entry.hash, entry.name, shouldStop)
            val path = root
                ?: File(File(base, entry.hash), entry.name).takeIf { it.isDirectory }
            if (path != null) out.add(path.absolutePath)
        }
        return out
    }

    /** 把 SAF 树根节点的显示名查出来，用于暂存目录名与界面展示。 */
    fun treeDisplayName(context: Context, tree: Uri): String {
        return try {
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
    }

    private fun stageTree(
        context: Context,
        tree: Uri,
        hash: String,
        name: String,
        shouldStop: () -> Boolean = { false },
    ): File? {
        val base = File(context.filesDir, "saf")
        if (!base.exists() && !base.mkdirs()) return null
        val tmp = File(base, ".tmp-$hash-${System.nanoTime()}")
        val root = File(tmp, name)
        if (!root.mkdirs()) {
            tmp.deleteRecursively()
            return null
        }
        try {
            val treeId = DocumentsContract.getTreeDocumentId(tree)
            copyDocument(context, tree, treeId, root, shouldStop)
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
        )
        val cursor = context.contentResolver.query(children, projection, null, null, null)
            ?: throw IOException("无法读取文件夹")
        cursor.use { c ->
            while (c.moveToNext()) {
                if (shouldStop()) {
                    throw java.util.concurrent.CancellationException("staging stopped")
                }
                val childId = c.getString(0) ?: continue
                val childName = safeName(c.getString(1) ?: "file")
                val mime = c.getString(2)
                if (mime == DocumentsContract.Document.MIME_TYPE_DIR) {
                    val sub = File(dest, childName)
                    if (sub.mkdirs() || sub.isDirectory) {
                        copyDocument(context, tree, childId, sub, shouldStop)
                    }
                } else {
                    val uri = DocumentsContract.buildDocumentUriUsingTree(tree, childId)
                    try {
                        val file = File(dest, childName)
                        context.contentResolver.openInputStream(uri)?.use { input ->
                            file.outputStream().use { output ->
                                input.copyTo(output, COPY_BUFFER)
                            }
                        }
                    } catch (_: Throwable) {
                        // 单个文件读不到（被回收站、权限或 provider 拒绝）时跳过，
                        // 其余文件继续复制；不因此丢掉旧快照。
                    }
                }
            }
        }
    }

    private fun safeName(raw: String): String {
        val name = raw.trim().replace('/', '_').replace('\\', '_').take(120)
        return if (name.isEmpty() || name == "." || name == "..") "folder" else name
    }

    private fun hashOf(value: String): String {
        val digest = MessageDigest.getInstance("SHA-256")
            .digest(value.toByteArray(Charsets.UTF_8))
        return digest.joinToString("") {
            (it.toInt() and 0xff).toString(16).padStart(2, '0')
        }.take(16)
    }

    private fun loadEntries(context: Context): List<Entry> {
        val raw = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .getString(KEY_TREES, null)
            ?: return emptyList()
        return try {
            val arr = JSONArray(raw)
            val out = mutableListOf<Entry>()
            for (i in 0 until arr.length()) {
                val j = arr.optJSONObject(i) ?: continue
                val uri = j.optString("uri")
                val hash = j.optString("hash")
                val name = j.optString("name")
                if (uri.isNotEmpty() && hash.isNotEmpty() && name.isNotEmpty()) {
                    out.add(Entry(uri, hash, name))
                }
            }
            out
        } catch (_: Throwable) {
            emptyList()
        }
    }

    private fun saveEntries(context: Context, entries: List<Entry>) {
        val arr = JSONArray()
        for (entry in entries) {
            arr.put(
                JSONObject()
                    .put("uri", entry.uri)
                    .put("hash", entry.hash)
                    .put("name", entry.name),
            )
        }
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .edit()
            .putString(KEY_TREES, arr.toString())
            .commit()
    }
}
