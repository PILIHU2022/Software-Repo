package com.pengstem.baidunetgo.data

import com.pengstem.baidunetgo.goapi.BackupConflict as GoBackupConflict
import java.time.Instant
import java.time.OffsetDateTime
import java.time.format.DateTimeParseException

/**
 * How to treat a same-name file whose cloud copy is not the app's last upload.
 */
enum class ConflictAction {
    /** Upload the local file, replacing the cloud copy. */
    Overwrite,

    /** Keep the cloud copy; the local file is not uploaded. */
    Skip,
}

/**
 * A true backup conflict, as shown by the 备份冲突 dialog.
 *
 * Times are wall-clock milliseconds, `0` when the Go core did not report one.
 * [localMd5] is the local plaintext MD5; [remoteMd5] is the cloud copy's MD5 as
 * listed (the ciphertext's for an encrypted backup, in which case [encrypted]
 * is true).
 */
data class BackupConflict(
    val label: String,
    val relativePath: String,
    val remote: String,
    val localSize: Long,
    val localModified: Long,
    val localCreated: Long = 0,
    val localMd5: String,
    val remoteSize: Long,
    val remoteModified: Long,
    val remoteCreated: Long = 0,
    val remoteMd5: String,
    val encrypted: Boolean,
)

/**
 * Maps the Go core's `backup-conflicts` entry to the model the UI draws.
 *
 * The Go entry carries `folder` (the absolute local root) and `rel` (the file's
 * path inside it); the dialog's `label` is that local root and `relativePath`
 * is `rel`. Go sends the four times ([localMod]/[remoteMod] and the optional
 * [localCreated]/[remoteCreated]) as RFC 3339 text; a blank or unparseable
 * value becomes 0, which the dialog shows as unknown / omits.
 */
internal fun GoBackupConflict.toBackupConflict(): BackupConflict = BackupConflict(
    label = folder,
    relativePath = rel,
    remote = remote,
    localSize = localSize,
    localModified = parseRfc3339Millis(localMod),
    localCreated = parseRfc3339Millis(localCreated),
    localMd5 = localMd5,
    remoteSize = remoteSize,
    remoteModified = parseRfc3339Millis(remoteMod),
    remoteCreated = parseRfc3339Millis(remoteCreated),
    remoteMd5 = remoteMd5,
    encrypted = encrypted,
)

/** Turns one Go conflict batch's answers into `POST /api/backup/conflicts` decisions. */
internal fun conflictDecisions(actions: List<ConflictAction>?, count: Int): List<Int> =
    List(count.coerceAtLeast(0)) { index ->
        when (actions?.getOrNull(index)) {
            ConflictAction.Overwrite -> 0
            // An explicit Skip is remembered. Missing answers, a hidden UI and
            // a timeout use Go's SkipUnremembered (2), so Go is never left
            // waiting and the next run still asks instead of silently
            // suppressing the conflict.
            ConflictAction.Skip -> 1
            null -> 2
        }
    }

/** Parses Go's RFC 3339 timestamps to wall-clock milliseconds; blank/invalid is 0. */
internal fun parseRfc3339Millis(value: String): Long {
    val text = value.trim()
    if (text.isEmpty()) return 0L
    return try {
        OffsetDateTime.parse(text).toInstant().toEpochMilli()
    } catch (_: DateTimeParseException) {
        try {
            Instant.parse(text).toEpochMilli()
        } catch (_: DateTimeParseException) {
            0L
        }
    }
}
