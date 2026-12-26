package com.pengstem.baidunetgo.ui.screens

import com.pengstem.baidunetgo.data.VideoQuality
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/**
 * The pure automatic-downgrade model of the in-app player. The Go session lists
 * 原画 first and the HLS transcodes best-first (1080/720/480/360), so lower
 * streams follow the current one. Only transcoded failures downgrade: a failed
 * 原画, an exhausted chain or a chain of already-failed automatic targets ends at
 * the failure card instead of looping.
 */
class VideoPlayerFallbackTest {

    private val original = VideoQuality("original", "原画", 0)
    private val hd1080 = VideoQuality("M3U8_AUTO_1080", "超清 1080P", 1080)
    private val hd720 = VideoQuality("M3U8_AUTO_720", "高清 720P", 720)
    private val sd480 = VideoQuality("M3U8_AUTO_480", "流畅 480P", 480)
    private val sd360 = VideoQuality("M3U8_AUTO_360", "省流 360P", 360)
    private val qualities = listOf(original, hd1080, hd720, sd480, sd360)

    private fun typeOf(quality: VideoQuality?) = quality?.type

    @Test
    fun downgradesToTheNextLowerTranscode() {
        // 720 -> 480, 480 -> 360 and a manually picked 1080 -> 720.
        assertEquals("M3U8_AUTO_480", typeOf(nextFallbackQuality(qualities, hd720, emptySet())))
        assertEquals("M3U8_AUTO_360", typeOf(nextFallbackQuality(qualities, sd480, emptySet())))
        assertEquals("M3U8_AUTO_720", typeOf(nextFallbackQuality(qualities, hd1080, emptySet())))
    }

    @Test
    fun theLastTranscodeFallsBackToOriginal() {
        assertEquals("original", typeOf(nextFallbackQuality(qualities, sd360, emptySet())))
    }

    @Test
    fun originalFailureNeverDowngrades() {
        assertNull(nextFallbackQuality(qualities, original, emptySet()))
    }

    @Test
    fun alreadyFailedAutomaticTargetsAreSkipped() {
        assertEquals(
            "M3U8_AUTO_360",
            typeOf(nextFallbackQuality(qualities, hd720, setOf("M3U8_AUTO_480"))),
        )
        assertEquals(
            "original",
            typeOf(
                nextFallbackQuality(
                    qualities,
                    hd720,
                    setOf("M3U8_AUTO_480", "M3U8_AUTO_360"),
                ),
            ),
        )
        assertNull(
            nextFallbackQuality(
                qualities,
                hd720,
                setOf("M3U8_AUTO_480", "M3U8_AUTO_360", "original"),
            ),
        )
    }

    @Test
    fun originalIsNotRetriedWhenItAlreadyFailed() {
        assertNull(nextFallbackQuality(qualities, sd360, setOf("original")))
    }

    @Test
    fun full720ChainEndsAtTheFailureCard() {
        var current: VideoQuality = hd720
        val failed = mutableSetOf<String>()
        val tried = mutableListOf<String>()
        while (true) {
            val next = nextFallbackQuality(qualities, current, failed) ?: break
            // The target only enters the failed set after its own error; walking
            // the chain like this mirrors that one hop at a time.
            tried += next.type
            failed += next.type
            current = next
        }
        assertEquals(listOf("M3U8_AUTO_480", "M3U8_AUTO_360", "original"), tried)
        assertNull(nextFallbackQuality(qualities, current, failed))
    }

    @Test
    fun noFallbackWithoutAUsableCurrentQuality() {
        assertNull(nextFallbackQuality(qualities, null, emptySet()))
        assertNull(nextFallbackQuality(emptyList(), hd720, emptySet()))
        assertNull(
            nextFallbackQuality(
                qualities,
                VideoQuality("M3U8_AUTO_540", "未知 540P", 540),
                emptySet(),
            ),
        )
    }

    @Test
    fun originalOnlyListNeedsNoDowngrade() {
        assertNull(nextFallbackQuality(listOf(original), original, emptySet()))
    }
}
