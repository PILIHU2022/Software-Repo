package com.pengstem.baidunetgo.data

import com.pengstem.baidunetgo.goapi.BngFile
import com.pengstem.baidunetgo.goapi.DedupGroup as GoDedupGroup
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The pure mapping of the Go core's DTOs onto the UI value types: no Android
 * APIs, no network, no Robolectric.
 */
class GoUiMappingTest {

    @Test
    fun listingEntryCarriesTheGoFields() {
        val file = BngFile(
            name = "报告.pdf",
            path = "/文档/报告.pdf",
            isDir = false,
            size = 1_234L,
            md5 = "abc",
            mtime = 1_700_000_000L,
            ctime = 1_600_000_000L,
            thumb = "https://example.invalid/thumb",
            fsId = 42L,
        ).toRemoteFile()

        assertEquals("报告.pdf", file.name)
        assertEquals("/文档/报告.pdf", file.path)
        assertFalse(file.isDir)
        assertEquals(1_234L, file.size)
        assertEquals(42L, file.fsId)
        assertEquals("abc", file.md5)
        // mtime/ctime are seconds on both sides of the mapping.
        assertEquals(1_700_000_000L, file.modified)
        assertEquals(1_600_000_000L, file.created)
        assertEquals("https://example.invalid/thumb", file.thumbUrl)
    }

    @Test
    fun dedupGroupsOrderCopiesByModifiedThenPath() {
        fun file(path: String, modified: Long, fsId: Long) = BngFile(
            name = path.substringAfterLast('/'),
            path = path,
            size = 100L,
            md5 = "abc",
            mtime = modified,
            fsId = fsId,
        )

        val group = GoDedupGroup(
            size = 100L,
            md5 = "abc",
            reclaim = 200L,
            files = listOf(
                file("/b/x", modified = 20L, fsId = 3L),
                file("/a/y", modified = 10L, fsId = 1L),
                file("/a/z", modified = 10L, fsId = 2L),
            ),
        ).toDedupGroup()

        requireNotNull(group)
        assertEquals(DedupKey(100L, "abc"), group.key)
        // Earliest modified first, path breaking a tie: files[0] is kept.
        assertEquals(listOf("/a/y", "/a/z", "/b/x"), group.files.map { it.path })
        assertEquals(listOf(1L, 2L, 3L), group.files.map { it.fsId })
        assertEquals(100L, group.size)
        assertEquals(300L, group.total)
        assertEquals(200L, group.reclaim)
    }

    @Test
    fun singleCopyGroupIsDropped() {
        val lone = GoDedupGroup(
            size = 10L,
            md5 = "m",
            files = listOf(BngFile(name = "a", path = "/a", size = 10L, md5 = "m")),
        )
        assertNull(lone.toDedupGroup())
        assertTrue(listOf(lone).toDedupGroups().isEmpty())
    }

    @Test
    fun dedupFileKeepsTheFullPath() {
        val mapped = BngFile(name = "a", path = "/a", size = 1L, md5 = "m", mtime = 9L).toDedupFile()
        assertEquals("/a", mapped.path)
        assertEquals("a", mapped.name)
        assertEquals(9L, mapped.modified)
    }
}
