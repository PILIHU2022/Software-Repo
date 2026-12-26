package com.pengstem.baidunetgo.data

import android.Manifest
import android.annotation.SuppressLint
import android.content.ContentUris
import android.content.Context
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.MediaStore
import androidx.core.content.ContextCompat
import java.io.File
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/**
 * One album as the 相册备份 UI shows it: aggregated from a single MediaStore
 * query per media kind (images, videos), grouped by `bucket_id`.
 *
 * `bucket_id` is the album identity. Rows without a bucket id (rare, e.g. files
 * copied in by other apps) are grouped under [OTHER_BUCKET].
 */
data class MediaAlbum(
    val bucketId: Long,
    val displayName: String,
    /**
     * Absolute parent directory of the album's media rows, from MediaStore's
     * `DATA` column (empty when the provider does not expose it). The Go core
     * reads this path directly for album backup; the backup runner skips an
     * album with no usable path instead of reporting a fake success.
     */
    val path: String = "",
    val imageCount: Int,
    val videoCount: Int,
    val sizeBytes: Long,
    val coverUri: Uri?,
    val lastModified: Long,
) {
    val itemCount: Int get() = imageCount + videoCount
}

/**
 * Whether [name] (one path segment) is an Android trash artifact: a recycled
 * media file renamed in place to `.trashed-<expiry>-<original name>`, or one of
 * the system trash folders (`.mediaTrash`, `.trash*`, `.Trashes`).
 *
 * Reading such a row fails with a permission error, so the scanner drops it
 * instead of handing it to the Go backup engine (which applies the same family
 * of names to a local directory). Matching is case-insensitive because the
 * casing is not guaranteed.
 */
internal fun isTrashArtifact(name: String): Boolean {
    val lower = name.lowercase()
    return lower == ".trash" ||
        lower == ".trashes" ||
        lower == ".mediatrash" ||
        lower.startsWith(".trash-") ||
        lower.startsWith(".trashed-") ||
        lower.startsWith(".mediatrash")
}

/**
 * Whether any segment of [path] is an Android trash directory or recycled media
 * file name (Flutter's `_isTrashPath`). A MediaStore row can sit under a trash
 * directory even when its own display name looks ordinary, so both the full
 * file path and its parent are checked before an album is listed or backed up.
 */
internal fun isTrashPath(path: String): Boolean =
    path.split('/', '\\').any { it.isNotEmpty() && isTrashArtifact(it) }

/**
 * Media read permissions, split by API level.
 *
 * Lint's InlinedApi is suppressed: the READ_MEDIA_* constants are inlined
 * strings that are only ever requested on API 33+, so older devices never see
 * them.
 */
@SuppressLint("InlinedApi")
object MediaPermissions {

    fun required(): Array<String> = when {
        // Android 14: ask for full access, with "selected photos" as a fallback
        // the system may grant instead.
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

    /** True when at least the photo half is readable (videos may be denied). */
    fun canScanImages(context: Context): Boolean =
        granted(context, mediaPermission(Manifest.permission.READ_MEDIA_IMAGES)) || partialAccessGranted(context)

    fun canScanVideos(context: Context): Boolean =
        granted(context, mediaPermission(Manifest.permission.READ_MEDIA_VIDEO)) || partialAccessGranted(context)

    fun granted(context: Context): Boolean =
        canScanImages(context) || canScanVideos(context)

    /**
     * Android 14's partial access ("selected photos") grants
     * READ_MEDIA_VISUAL_USER_SELECTED instead of the media permissions; the
     * MediaStore query then returns those selected items only.
     */
    private fun mediaPermission(fullPermission: String): String =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) fullPermission
        else Manifest.permission.READ_EXTERNAL_STORAGE

    private fun granted(context: Context, permission: String): Boolean =
        ContextCompat.checkSelfPermission(context, permission) == PackageManager.PERMISSION_GRANTED

    private fun partialAccessGranted(context: Context): Boolean =
        Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE &&
            ContextCompat.checkSelfPermission(
                context,
                Manifest.permission.READ_MEDIA_VISUAL_USER_SELECTED,
            ) == PackageManager.PERMISSION_GRANTED
}

/**
 * Reads the device's albums from [MediaStore] on [Dispatchers.IO].
 *
 * Exactly one aggregate query per media kind: both queries select only id,
 * bucket id, bucket name, DATA path, display name, size and last-modified, then
 * the rows are folded into per-bucket counters here (no query per album, no
 * MediaStore grouping quirks).
 */
class MediaStoreScanner(private val context: Context) {

    suspend fun scan(): List<MediaAlbum> = withContext(Dispatchers.IO) { scanBlocking() }

    fun scanBlocking(): List<MediaAlbum> {
        val buckets = LinkedHashMap<Long, BucketAccumulator>()
        if (MediaPermissions.canScanImages(context)) {
            aggregate(
                MediaStore.Images.Media.EXTERNAL_CONTENT_URI,
                images = true,
                buckets = buckets,
            )
        }
        if (MediaPermissions.canScanVideos(context)) {
            aggregate(
                MediaStore.Video.Media.EXTERNAL_CONTENT_URI,
                images = false,
                buckets = buckets,
            )
        }
        return buckets.values.map { it.toAlbum() }.sortedByDescending { it.lastModified }
    }

    private fun aggregate(baseUri: Uri, images: Boolean, buckets: MutableMap<Long, BucketAccumulator>) {
        val projection = arrayOf(
            MediaStore.MediaColumns._ID,
            MediaStore.MediaColumns.BUCKET_ID,
            MediaStore.MediaColumns.BUCKET_DISPLAY_NAME,
            MediaStore.MediaColumns.DATA,
            MediaStore.MediaColumns.DISPLAY_NAME,
            MediaStore.MediaColumns.SIZE,
            MediaStore.MediaColumns.DATE_MODIFIED,
        )
        val cursor = runCatching {
            context.contentResolver.query(
                baseUri,
                projection,
                withTrashedExcluded(null),
                null,
                "${MediaStore.MediaColumns.DATE_MODIFIED} DESC",
            )
        }.getOrNull() ?: return

        cursor.use { c ->
            val idColumn = c.getColumnIndexOrThrow(MediaStore.MediaColumns._ID)
            val bucketColumn = c.getColumnIndexOrThrow(MediaStore.MediaColumns.BUCKET_ID)
            val nameColumn = c.getColumnIndexOrThrow(MediaStore.MediaColumns.BUCKET_DISPLAY_NAME)
            val dataColumn = c.getColumnIndexOrThrow(MediaStore.MediaColumns.DATA)
            val displayNameColumn = c.getColumnIndexOrThrow(MediaStore.MediaColumns.DISPLAY_NAME)
            val sizeColumn = c.getColumnIndexOrThrow(MediaStore.MediaColumns.SIZE)
            val modifiedColumn = c.getColumnIndexOrThrow(MediaStore.MediaColumns.DATE_MODIFIED)
            var rows = 0
            while (rows < MAX_ROWS && c.moveToNext()) {
                rows++
                val bucketId = if (c.isNull(bucketColumn)) OTHER_BUCKET else c.getLong(bucketColumn)
                val rawName = c.getString(nameColumn)
                // A bucket named like recycled media would surface a trashed
                // album in the picker; skip its rows.
                if (rawName != null && isTrashArtifact(rawName)) continue
                // The Go core needs a local directory for an album. A row with
                // no DATA path, or one under a trash directory / recycled name,
                // cannot be backed up, so it is not listed (same rule as
                // Flutter's mediaAlbums bridge).
                val data = c.getString(dataColumn)?.takeIf { it.isNotBlank() } ?: continue
                val fileName = c.getString(displayNameColumn)
                if (isTrashPath(data) || (fileName != null && isTrashArtifact(fileName))) continue
                val parent = File(data).parent?.takeIf { it.isNotBlank() } ?: continue
                if (isTrashPath(parent)) continue
                val displayName = rawName?.takeIf { it.isNotBlank() }
                    ?: if (bucketId == OTHER_BUCKET) OTHER_ALBUM_NAME else UNKNOWN_ALBUM_NAME
                val size = c.getLong(sizeColumn).coerceAtLeast(0L)
                val modified = c.getLong(modifiedColumn) * 1000L
                val accumulator = buckets.getOrPut(bucketId) { BucketAccumulator(bucketId, displayName) }
                accumulator.also {
                    if (it.path.isEmpty()) it.path = parent
                    if (images) it.imageCount++ else it.videoCount++
                    it.sizeBytes += size
                    if (modified > it.lastModified) {
                        it.lastModified = modified
                        it.coverUri = ContentUris.withAppendedId(baseUri, c.getLong(idColumn))
                    }
                }
            }
        }
    }

    /**
     * Adds MediaStore's own trash filter to [selection] on API 30+, where the
     * `is_trashed` column exists; before that the selection is returned
     * unchanged (the column would make the query fail).
     */
    @SuppressLint("InlinedApi")
    private fun withTrashedExcluded(selection: String?): String? = when {
        Build.VERSION.SDK_INT < Build.VERSION_CODES.R -> selection
        selection.isNullOrBlank() -> "${MediaStore.MediaColumns.IS_TRASHED} = 0"
        else -> "($selection) AND ${MediaStore.MediaColumns.IS_TRASHED} = 0"
    }

    private class BucketAccumulator(val bucketId: Long, var displayName: String) {
        var imageCount: Int = 0
        var videoCount: Int = 0
        var sizeBytes: Long = 0
        var lastModified: Long = 0
        var coverUri: Uri? = null
        var path: String = ""

        fun toAlbum(): MediaAlbum = MediaAlbum(
            bucketId = bucketId,
            displayName = displayName,
            path = path,
            imageCount = imageCount,
            videoCount = videoCount,
            sizeBytes = sizeBytes,
            coverUri = coverUri,
            lastModified = lastModified,
        )
    }

    companion object {
        /** Sentinel bucket id for media rows without a bucket. */
        const val OTHER_BUCKET = Long.MIN_VALUE
        private const val OTHER_ALBUM_NAME = "其他"
        private const val UNKNOWN_ALBUM_NAME = "未知相册"

        /** Upper bounds keep a pathological media store from exhausting memory. */
        private const val MAX_ROWS = 60_000
    }
}
