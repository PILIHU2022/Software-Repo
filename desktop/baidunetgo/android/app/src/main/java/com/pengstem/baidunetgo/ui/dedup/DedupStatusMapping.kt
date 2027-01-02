package com.pengstem.baidunetgo.ui.dedup

import com.pengstem.baidunetgo.data.toDedupGroups
import com.pengstem.baidunetgo.goapi.DedupStatus as GoDedupStatus
import com.pengstem.baidunetgo.ui.DedupUi

/**
 * Maps one Go `/api/dedup` status onto the 查重 page state without starting a
 * scan. The page, folds and a still-valid selection survive a reload; the
 * default selection is applied only when the page had no result yet.
 */
internal fun DedupUi.applyGoStatus(status: GoDedupStatus): DedupUi {
    // A running status still carries the previous scan's groups. Keep the
    // page's current result and selection until the new scan finishes, so old
    // groups do not reappear (and get selected) during the scan.
    val groups = if (status.running) this.groups else status.groups.toDedupGroups()
    val nextChosen = if (status.running) {
        chosen
    } else {
        val validPaths = groups.flatMap { group -> group.files.map { it.path } }.toHashSet()
        when {
            groups.isEmpty() -> emptySet()
            this.groups.isEmpty() && chosen.isEmpty() -> DedupModel.defaultSelection(groups)
            else -> chosen.filterTo(HashSet()) { it in validPaths }
        }
    }
    return copy(
        root = status.root.ifBlank { "/" },
        scanning = status.running,
        loaded = status.scannedAt.isNotBlank() || groups.isNotEmpty(),
        groups = groups,
        chosen = nextChosen,
        skipped = status.skipped,
        failed = status.failed,
        truncated = status.truncated,
        scannedDirs = if (status.running) status.progress.dirs else status.dirs,
        scannedFiles = if (status.running) status.progress.files else status.files,
        currentDir = if (status.running) status.progress.dir else "",
        cached = status.cached,
        stale = status.stale,
        error = null,
    )
}
