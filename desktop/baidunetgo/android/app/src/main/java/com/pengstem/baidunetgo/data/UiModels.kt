package com.pengstem.baidunetgo.data

import com.pengstem.baidunetgo.goapi.BngFile
import com.pengstem.baidunetgo.goapi.DedupGroup as GoDedupGroup
import java.util.Locale

/**
 * UI-side value types the Compose layer already draws.
 *
 * They used to live in the removed Kotlin `:core` module; the client now uses
 * the in-process Go core (`libbngcore.so` + loopback HTTP/SSE). Keeping the
 * shapes here lets the screens stay unchanged while the data layer maps the
 * Go JSON into them.
 */

/** One entry of a netdisk listing, as the file browser and dialogs expect it. */
data class RemoteFile(
    val name: String,
    val isDir: Boolean,
    val size: Long,
    val fsId: Long,
    val md5: String,
    /** Server modification time in seconds. */
    val modified: Long,
    /** Server creation time in seconds, 0 when unknown. */
    val created: Long = 0,
    val thumbUrl: String = "",
    val path: String = "",
)

/** One transcoded video stream, best first. */
data class VideoQuality(
    val type: String,
    val label: String,
    val height: Int,
    /** Loopback URL the in-app player loads; filled from the Go video session. */
    val url: String = "",
)

/** What makes two files the same content: their size and their MD5. */
data class DedupKey(val size: Long, val md5: String)

/** One file a duplicate scan found. */
data class DedupFile(
    val path: String,
    val name: String,
    val size: Long,
    val fsId: Long,
    val md5: String,
    /** Server modification time in seconds. */
    val modified: Long,
)

/**
 * A set of files holding the same content.
 *
 * [files] is ordered earliest modified first, with the path breaking a tie, so
 * `files[0]` is the copy the interface keeps by default.
 */
data class DedupGroup(
    val key: DedupKey,
    val files: List<DedupFile>,
) {
    val size: Long get() = key.size
    val total: Long get() = key.size * files.size
    val reclaim: Long get() = key.size * (files.size - 1)
}

/** Human-readable sizes used by the UI formatting helpers. */
object ByteSize {
    private val UNITS = arrayOf("B", "KB", "MB", "GB", "TB", "PB")

    fun format(bytes: Long): String {
        require(bytes >= 0) { "bytes must not be negative: $bytes" }
        if (bytes < 1024) return "$bytes B"
        var value = bytes.toDouble()
        var unitIndex = 0
        while (value >= 1024.0 && unitIndex < UNITS.lastIndex) {
            value /= 1024.0
            unitIndex++
        }
        return String.format(Locale.ROOT, "%.1f %s", value, UNITS[unitIndex])
    }
}

/** Maps one entry of a Go core listing onto the shape the 文件 page draws. */
fun BngFile.toRemoteFile(): RemoteFile = RemoteFile(
    name = name,
    isDir = isDir,
    size = size,
    fsId = fsId,
    md5 = md5,
    // The netdisk reports server_mtime/server_ctime in seconds; the UI model
    // keeps the same unit as the old Kotlin client did.
    modified = mtime,
    created = ctime,
    thumbUrl = thumb,
    path = path,
)

/** Maps one copy of a Go duplicate group onto the UI model. */
fun BngFile.toDedupFile(): DedupFile = DedupFile(
    // The Go core fills the full path; the name is only a last-resort fallback
    // so a malformed entry is still deletable through the page.
    path = path.ifBlank { name },
    name = name,
    size = size,
    fsId = fsId,
    md5 = md5,
    modified = mtime,
)

/**
 * Maps a Go duplicate group onto the UI model.
 *
 * Copies are ordered earliest modified first with the path breaking a tie, so
 * `files[0]` is the copy the interface keeps by default (the old Kotlin
 * grouping ordered them the same way). A group the core reports with fewer
 * than two copies is dropped, as the old grouping did.
 */
fun GoDedupGroup.toDedupGroup(): DedupGroup? {
    val copies = files
        .map { it.toDedupFile() }
        .sortedWith(compareBy<DedupFile> { it.modified }.thenBy { it.path })
    if (copies.size < 2) return null
    return DedupGroup(key = DedupKey(size = size, md5 = md5), files = copies)
}

/** The UI duplicate groups of one Go dedup status, without single-copy groups. */
fun List<GoDedupGroup>.toDedupGroups(): List<DedupGroup> = mapNotNull { it.toDedupGroup() }
