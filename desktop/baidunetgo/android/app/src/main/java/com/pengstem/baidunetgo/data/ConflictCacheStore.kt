package com.pengstem.baidunetgo.data

import java.io.File
import java.io.IOException
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.put

/**
 * One cached 备份冲突 batch: exactly the question the dialog was showing
 * (the row data the user must still see after coming back), the run it
 * belongs to, and when it was saved.
 */
internal data class CachedConflictBatch(
    val id: Long,
    val runId: Long,
    val kind: RunKind,
    val conflicts: List<BackupConflict>,
    val savedAt: Long,
)

/**
 * Local disk cache for the one pending 备份冲突 batch.
 *
 * `pending_batch.json` inside [cacheDir] holds the batch while the user is
 * deciding. It outlives an Activity going to the background and a process
 * restart, so the dialog can be shown again from a single source of truth;
 * [ConflictBridge] deletes it as soon as the batch is answered, cancelled, or
 * the run is over. The Go core keeps its own cache for the run; this one is
 * the Android UI's copy, including the per-row fields the dialog draws and the
 * run id an answer must be posted to.
 *
 * Pure Kotlin + kotlinx.serialization JSON only, so the JVM unit tests can
 * exercise it against a temporary directory with no Android runtime. Writes go
 * to a temporary file in the same directory and are then renamed over the
 * target, so a crash mid-write never leaves a half-written batch behind. Reads
 * and writes are synchronized. A missing or corrupt file simply means "no
 * cached batch" and never fails the backup UI.
 */
internal class ConflictCacheStore(cacheDir: File?) {

    private val file: File? = cacheDir?.let { File(it, FILE_NAME) }
    private val lock = Any()

    /** Writes [batch] atomically; returns false when the cache is unavailable. */
    fun save(batch: CachedConflictBatch): Boolean = synchronized(lock) {
        val target = file ?: return false
        return try {
            val directory = target.parentFile
            if (directory != null && !directory.isDirectory && !directory.mkdirs()) return false
            val tmp = File.createTempFile(TMP_PREFIX, TMP_SUFFIX, directory)
            try {
                tmp.writeText(encodeBatch(batch), Charsets.UTF_8)
                if (!tmp.renameTo(target)) {
                    // Some filesystems refuse to rename over an existing file.
                    target.delete()
                    if (!tmp.renameTo(target)) {
                        tmp.delete()
                        return false
                    }
                }
                true
            } catch (_: IOException) {
                tmp.delete()
                false
            }
        } catch (_: IOException) {
            false
        } catch (_: SecurityException) {
            false
        }
    }

    /** Reads the cached batch; null when there is none or it cannot be parsed. */
    fun load(): CachedConflictBatch? = synchronized(lock) {
        val source = file ?: return null
        return try {
            if (!source.isFile) return null
            decodeBatch(source.readText(Charsets.UTF_8))
        } catch (_: IOException) {
            null
        } catch (_: SecurityException) {
            null
        }
    }

    /** Deletes the cached batch; a file that is already gone is fine. */
    fun clear() {
        synchronized(lock) {
            runCatching { file?.delete() }
        }
    }

    private fun encodeBatch(batch: CachedConflictBatch): String = buildJsonObject {
        put("version", CACHE_VERSION)
        put("id", batch.id)
        put("runId", batch.runId)
        put("kind", batch.kind.name)
        put("savedAt", batch.savedAt)
        put("conflicts", buildJsonArray {
            batch.conflicts.forEach { add(encodeConflict(it)) }
        })
    }.toString()

    private fun encodeConflict(conflict: BackupConflict): JsonObject = buildJsonObject {
        put("label", conflict.label)
        put("relativePath", conflict.relativePath)
        put("remote", conflict.remote)
        put("localSize", conflict.localSize)
        put("localModified", conflict.localModified)
        put("localCreated", conflict.localCreated)
        put("localMd5", conflict.localMd5)
        put("remoteSize", conflict.remoteSize)
        put("remoteModified", conflict.remoteModified)
        put("remoteCreated", conflict.remoteCreated)
        put("remoteMd5", conflict.remoteMd5)
        put("encrypted", conflict.encrypted)
    }

    private fun decodeBatch(text: String): CachedConflictBatch? {
        return try {
            val root = json.parseToJsonElement(text).jsonObject
            val conflicts = (root["conflicts"] as? JsonArray)
                ?.mapNotNull { element -> decodeConflict(element as? JsonObject ?: return@mapNotNull null) }
                .orEmpty()
            val id = root.long("id") ?: return null
            if (id <= 0L || conflicts.isEmpty()) return null
            CachedConflictBatch(
                id = id,
                runId = root.long("runId") ?: 0L,
                kind = RunKind.entries.firstOrNull { it.name == root.string("kind") } ?: RunKind.Folder,
                conflicts = conflicts,
                savedAt = root.long("savedAt") ?: 0L,
            )
        } catch (_: Exception) {
            // Corrupt JSON or an unexpected shape: treat it as no cached batch.
            null
        }
    }

    private fun decodeConflict(obj: JsonObject): BackupConflict = BackupConflict(
        label = obj.string("label").orEmpty(),
        relativePath = obj.string("relativePath").orEmpty(),
        remote = obj.string("remote").orEmpty(),
        localSize = obj.long("localSize") ?: 0L,
        localModified = obj.long("localModified") ?: 0L,
        localCreated = obj.long("localCreated") ?: 0L,
        localMd5 = obj.string("localMd5").orEmpty(),
        remoteSize = obj.long("remoteSize") ?: 0L,
        remoteModified = obj.long("remoteModified") ?: 0L,
        remoteCreated = obj.long("remoteCreated") ?: 0L,
        remoteMd5 = obj.string("remoteMd5").orEmpty(),
        encrypted = obj.bool("encrypted") ?: false,
    )

    private fun JsonObject.string(key: String): String? {
        val value = this[key] as? JsonPrimitive ?: return null
        if (value is JsonNull) return null
        return value.content
    }

    private fun JsonObject.long(key: String): Long? = string(key)?.trim()?.toLongOrNull()

    private fun JsonObject.bool(key: String): Boolean? = when (string(key)?.trim()?.lowercase()) {
        "true", "1" -> true
        "false", "0" -> false
        else -> null
    }

    companion object {
        /** File name inside the injected cache directory. */
        const val FILE_NAME = "pending_batch.json"
        private const val CACHE_VERSION = 1
        private const val TMP_PREFIX = ".pending_batch-"
        private const val TMP_SUFFIX = ".tmp"

        private val json = Json {
            ignoreUnknownKeys = true
            isLenient = true
        }
    }
}
