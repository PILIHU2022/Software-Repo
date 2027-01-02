package com.pengstem.baidunetgo.ui.screens

import androidx.compose.runtime.saveable.SaverScope
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Test

/**
 * 文件列表滚动位置记忆的纯逻辑：记录、取出、保存/恢复和越界夹紧。
 */
class FilesScrollMemoryTest {

    @Test
    fun record_keepsTheLatestPositionPerPath() {
        val memory = FilesScrollMemory()
        memory.record("/", 4, 30)
        memory.record("/Archives", 2, 0)
        memory.record("/", 6, 12)

        assertEquals(ScrollAnchor(6, 12), memory.anchorOf("/"))
        assertEquals(ScrollAnchor(2, 0), memory.anchorOf("/Archives"))
        assertNull(memory.anchorOf("/missing"))
    }

    @Test
    fun record_ignoresNegativeValues() {
        val memory = FilesScrollMemory()
        memory.record("/", 3, 5)
        memory.record("/", -1, 5)
        memory.record("/", 3, -2)

        assertEquals(ScrollAnchor(3, 5), memory.anchorOf("/"))
    }

    @Test
    fun saver_roundTripsEveryAnchorInOrder() {
        val memory = FilesScrollMemory()
        memory.record("/", 7, 40)
        memory.record("/Archives", 0, 0)
        memory.record("/Archives/Fonts", 2, 9)

        val scope = SaverScope { true }
        val saved = with(FilesScrollMemory.saver) { scope.save(memory) }
        val restored = FilesScrollMemory.saver.restore(requireNotNull(saved))

        assertEquals(
            mapOf(
                "/" to ScrollAnchor(7, 40),
                "/Archives" to ScrollAnchor(0, 0),
                "/Archives/Fonts" to ScrollAnchor(2, 9),
            ),
            restored?.let { listOf("/", "/Archives", "/Archives/Fonts").associateWith(it::anchorOf) },
        )
    }

    @Test
    fun saver_restoreSkipsMalformedTriples() {
        val flat = arrayListOf("/", "oops", "0", "/ok", "3", "8", "/short")
        val restored = FilesScrollMemory.saver.restore(flat)

        assertNull(restored?.anchorOf("/"))
        assertNull(restored?.anchorOf("/short"))
        assertEquals(ScrollAnchor(3, 8), restored?.anchorOf("/ok"))
    }

    @Test
    fun itemCount_matchesTheSectionsTheListingDraws() {
        assertEquals(0, filesListingItemCount(0, 0))
        assertEquals(4, filesListingItemCount(0, 3))
        assertEquals(4, filesListingItemCount(3, 0))
        assertEquals(3, filesListingItemCount(0, 2))
        assertEquals(8, filesListingItemCount(2, 4))
        assertEquals(7, filesListingItemCount(3, 2))
    }

    @Test
    fun clamp_keepsAnInRangeAnchorAndItsOffset() {
        assertEquals(ScrollAnchor(3, 40), clampScrollAnchor(ScrollAnchor(3, 40), 10))
        assertEquals(ScrollAnchor(0, 0), clampScrollAnchor(ScrollAnchor(0, 0), 10))
    }

    @Test
    fun clamp_pullsAnOutOfRangeIndexToTheLastItemAndDropsTheOffset() {
        assertEquals(ScrollAnchor(9, 0), clampScrollAnchor(ScrollAnchor(12, 40), 10))
        assertEquals(ScrollAnchor(4, 0), clampScrollAnchor(ScrollAnchor(9, 120), itemCount = 5))
        assertEquals(ScrollAnchor(4, 0), clampScrollAnchor(ScrollAnchor(5, 120), itemCount = 5))
    }

    @Test
    fun clamp_handlesAnEmptyListing() {
        assertEquals(ScrollAnchor(0, 0), clampScrollAnchor(ScrollAnchor(5, 40), 0))
        assertEquals(ScrollAnchor(0, 0), clampScrollAnchor(ScrollAnchor(2, 30), itemCount = 0))
    }

    @Test
    fun clamp_neverReturnsANegativeOffset() {
        assertEquals(ScrollAnchor(1, 0), clampScrollAnchor(ScrollAnchor(1, -5), 10))
        assertEquals(ScrollAnchor(0, 0), clampScrollAnchor(ScrollAnchor(-3, 40), itemCount = 5))
        assertEquals(ScrollAnchor(2, 0), clampScrollAnchor(ScrollAnchor(2, -10), itemCount = 5))
    }

    @Test
    fun recordAndAnchorOfKeepTheLatestValuePerPath() {
        val memory = FilesScrollMemory()
        assertNull(memory.anchorOf("/"))

        memory.record("/", 3, 120)
        assertEquals(ScrollAnchor(3, 120), memory.anchorOf("/"))

        memory.record("/子目录", 1, 40)
        assertEquals(ScrollAnchor(1, 40), memory.anchorOf("/子目录"))

        memory.record("/", 5, 0)
        assertEquals(ScrollAnchor(5, 0), memory.anchorOf("/"))
        assertEquals(ScrollAnchor(1, 40), memory.anchorOf("/子目录"))
    }

    @Test
    fun recordIgnoresNegativeIndexOrOffset() {
        val memory = FilesScrollMemory()
        memory.record("/", -1, 10)
        memory.record("/", 2, -5)
        assertNull(memory.anchorOf("/"))

        memory.record("/", 4, 60)
        memory.record("/", -1, 0)
        memory.record("/", 0, -1)
        assertEquals(ScrollAnchor(4, 60), memory.anchorOf("/"))
    }

    @Test
    fun toListFlattensRecordsInInsertionOrder() {
        val memory = FilesScrollMemory()
        memory.record("/", 2, 30)
        memory.record("/相册", 0, 0)
        assertEquals(
            arrayListOf("/", "2", "30", "/相册", "0", "0"),
            memory.toList(),
        )
    }

    @Test
    fun saverRoundTripsEveryRecord() {
        val memory = FilesScrollMemory()
        memory.record("/", 4, 88)
        memory.record("/相册/2026", 0, 15)

        val scope = object : SaverScope {
            override fun canBeSaved(value: Any): Boolean = true
        }
        val saved = with(FilesScrollMemory.saver) { scope.save(memory) }
        assertNotNull(saved)

        val restored = FilesScrollMemory.saver.restore(requireNotNull(saved))
        assertNotNull(restored)
        assertEquals(ScrollAnchor(4, 88), restored!!.anchorOf("/"))
        assertEquals(ScrollAnchor(0, 15), restored.anchorOf("/相册/2026"))
        assertNull(restored.anchorOf("/其他"))
    }

    @Test
    fun clampScrollAnchorKeepsValidAnchor() {
        assertEquals(
            ScrollAnchor(2, 50),
            clampScrollAnchor(ScrollAnchor(2, 50), itemCount = 6),
        )
    }
}
