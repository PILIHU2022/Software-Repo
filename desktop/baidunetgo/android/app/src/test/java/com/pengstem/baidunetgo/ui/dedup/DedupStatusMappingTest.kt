package com.pengstem.baidunetgo.ui.dedup

import com.pengstem.baidunetgo.goapi.BngFile
import com.pengstem.baidunetgo.goapi.DedupGroup
import com.pengstem.baidunetgo.goapi.DedupProgress
import com.pengstem.baidunetgo.goapi.DedupStatus
import com.pengstem.baidunetgo.ui.DedupUi
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Mapping a Go dedup status onto the page state without scanning: cache hits
 * keep the groups and the cached/stale flags, an old result keeps the user's
 * empty or valid selection, and a first load applies the default selection.
 */
class DedupStatusMappingTest {

    private fun file(path: String, mtime: Long) = BngFile(
        name = path.substringAfterLast('/'),
        path = path,
        size = 100L,
        md5 = "abc",
        mtime = mtime,
        fsId = mtime,
    )

    private fun status(
        cached: Boolean = false,
        stale: Boolean = false,
        running: Boolean = false,
        scannedAt: String = "2026-12-27T10:00:00Z",
        groups: List<DedupGroup> = listOf(
            DedupGroup(
                size = 100L,
                md5 = "abc",
                reclaim = 100L,
                files = listOf(file("/a/one", 1), file("/b/two", 2)),
            ),
        ),
        progress: DedupProgress = DedupProgress(),
    ) = DedupStatus(
        running = running,
        progress = progress,
        root = "/文档",
        scannedAt = scannedAt,
        dirs = 3,
        files = 4,
        skipped = 1,
        stale = stale,
        cached = cached,
        groups = groups,
    )

    @Test
    fun cachedStatusLoadsGroupsAndFlags() {
        val ui = DedupUi().applyGoStatus(status(cached = true, stale = true))

        assertTrue(ui.cached)
        assertTrue(ui.stale)
        assertTrue(ui.loaded)
        assertFalse(ui.scanning)
        assertEquals("/文档", ui.root)
        assertEquals(1, ui.groups.size)
        assertEquals(setOf("/b/two"), ui.chosen)
        assertEquals(3, ui.scannedDirs)
        assertEquals(4, ui.scannedFiles)
        assertEquals(1, ui.skipped)
    }

    @Test
    fun cachedEmptyResultStillCountsAsLoaded() {
        val ui = DedupUi().applyGoStatus(status(cached = true, groups = emptyList()))

        assertTrue(ui.cached)
        assertTrue(ui.loaded)
        assertTrue(ui.groups.isEmpty())
        assertTrue(ui.chosen.isEmpty())
    }

    @Test
    fun userSelectionSurvivesAReload() {
        val first = DedupUi().applyGoStatus(status(cached = true))
        val cleared = first.copy(chosen = emptySet())
        val again = cleared.applyGoStatus(status(cached = true))

        assertTrue("an explicit empty selection must not be reset", again.chosen.isEmpty())

        val kept = first.copy(chosen = setOf("/a/one"))
        assertEquals(setOf("/a/one"), kept.applyGoStatus(status(cached = true)).chosen)
    }

    @Test
    fun freshScanClearsCachedFlag() {
        val cached = DedupUi().applyGoStatus(status(cached = true))
        val fresh = cached.applyGoStatus(status(cached = false, stale = false))

        assertFalse(fresh.cached)
        assertFalse(fresh.stale)
    }

    @Test
    fun runningStatusKeepsCurrentGroupsAndChosen() {
        val current = DedupUi().applyGoStatus(status(cached = true, stale = true))
        val pushed = DedupGroup(
            size = 999L,
            md5 = "old",
            reclaim = 999L,
            files = listOf(file("/old/one", 1), file("/old/two", 2)),
        )
        val next = current.applyGoStatus(
            status(
                cached = true,
                stale = false,
                running = true,
                groups = listOf(pushed),
                progress = DedupProgress(dir = "/正在扫描", dirs = 8, files = 12),
            ),
        )

        assertTrue(next.scanning)
        assertEquals(current.groups, next.groups)
        assertEquals(current.chosen, next.chosen)
        assertTrue(next.cached)
        assertFalse(next.stale)
        assertEquals(8, next.scannedDirs)
        assertEquals(12, next.scannedFiles)
        assertEquals("/正在扫描", next.currentDir)
    }

    @Test
    fun runningStatusDoesNotFillEmptyGroups() {
        val ui = DedupUi().applyGoStatus(status(running = true, groups = status().groups))

        assertTrue(ui.scanning)
        assertTrue(ui.groups.isEmpty())
        assertTrue(ui.chosen.isEmpty())
    }
}
