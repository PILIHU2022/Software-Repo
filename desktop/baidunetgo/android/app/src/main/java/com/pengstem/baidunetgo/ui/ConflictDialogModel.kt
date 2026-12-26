package com.pengstem.baidunetgo.ui

import com.pengstem.baidunetgo.data.BackupConflict
import com.pengstem.baidunetgo.data.ConflictAction

/**
 * The pure logic behind the 备份冲突 dialog: which files are uploaded over the
 * cloud copy and which keep the cloud version, plus the bulk toggles.
 *
 * Kept out of the composable so the defaults and the 全部覆盖 / 全部跳过 behaviour
 * are unit-tested on the JVM (see `ConflictDialogModelTest`). The dialog holds
 * `List<ConflictAction>` in the exact order of `PendingConflicts.conflicts`; the
 * engine gets it back verbatim.
 */
object ConflictDialogModel {

    /** Every conflicting file defaults to 跳过: keeping the cloud copy is safe. */
    fun defaults(conflicts: List<BackupConflict>): List<ConflictAction> =
        List(conflicts.size) { ConflictAction.Skip }

    /** 全部覆盖 / 全部跳过. */
    fun all(count: Int, action: ConflictAction): List<ConflictAction> =
        List(count.coerceAtLeast(0)) { action }

    fun overwriteAll(count: Int): List<ConflictAction> = all(count, ConflictAction.Overwrite)

    fun skipAll(count: Int): List<ConflictAction> = all(count, ConflictAction.Skip)

    /** One row's segmented control changed; out-of-range indices are ignored. */
    fun withAction(
        actions: List<ConflictAction>,
        index: Int,
        action: ConflictAction,
    ): List<ConflictAction> {
        if (index !in actions.indices) return actions
        return actions.toMutableList().also { it[index] = action }
    }

    fun count(actions: List<ConflictAction>, action: ConflictAction): Int =
        actions.count { it == action }

    fun overwriteCount(actions: List<ConflictAction>): Int =
        count(actions, ConflictAction.Overwrite)

    fun skipCount(actions: List<ConflictAction>): Int =
        count(actions, ConflictAction.Skip)

    /** The file name shown on a row: the last segment of the relative path. */
    fun fileName(conflict: BackupConflict): String =
        conflict.relativePath.substringAfterLast('/').ifBlank { conflict.relativePath }

    /**
     * The path line under the file name, or null when it would only repeat the
     * name (a top-level file, `relativePath == fileName`): the row then shows
     * one title line, like the desktop 备份冲突 modal.
     */
    fun subtitle(conflict: BackupConflict): String? =
        conflict.relativePath.takeIf { it != fileName(conflict) }

    /**
     * The first [length] characters of an MD5 for the row's subtitle ("—" when
     * the engine could not compute one, e.g. a cloud copy without a hash).
     */
    fun md5Prefix(md5: String, length: Int = 12): String {
        val trimmed = md5.trim()
        if (trimmed.isEmpty()) return "—"
        return trimmed.take(length)
    }

    /** A file size for the row; negative/unknown sizes read "—". */
    fun sizeLabel(size: Long): String = if (size < 0) "—" else AppFormat.bytes(size)
}
