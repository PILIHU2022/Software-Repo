package com.pengstem.baidunetgo.ui

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The pure speed model behind the player and preview overlays: buffered
 * percent, cache (buffer growth) speed, download (real bandwidth) speed and
 * their 2-second staleness. No Android types.
 */
class MediaSpeedTrackerTest {

    @Test
    fun bufferedPercentUsesAbsolutePosition() {
        assertEquals(0, MediaSpeedTracker.bufferedPercent(0, 0, 0))
        assertEquals(0, MediaSpeedTracker.bufferedPercent(0, -1, 1000))
        assertEquals(30, MediaSpeedTracker.bufferedPercent(0, 30_000, 100_000))
        // ExoPlayer reports the absolute buffered position; after a seek it
        // can lag behind the position, which floors it rather than adding.
        assertEquals(50, MediaSpeedTracker.bufferedPercent(50_000, 10_000, 100_000))
        assertEquals(100, MediaSpeedTracker.bufferedPercent(0, 200_000, 100_000))
    }

    @Test
    fun cacheSpeedComesFromBufferedGrowthAndAverageBitrate() {
        val tracker = MediaSpeedTracker()
        tracker.update(
            bandwidthBitsPerSecond = 0,
            bufferedMs = 20_000,
            positionMs = 0,
            durationMs = 100_000,
            fileSizeBytes = 1_000_000,
            nowMs = 1_000,
            sampleAtMs = 0,
        )
        // 1 MB / 100 s = 10 bytes per media ms; buffered 20 s over 1 s of real
        // time = 10 * 20_000 / 1_000 * 1_000 = 200_000 bytes/s.
        val speeds = tracker.update(
            bandwidthBitsPerSecond = 0,
            bufferedMs = 40_000,
            positionMs = 0,
            durationMs = 100_000,
            fileSizeBytes = 1_000_000,
            nowMs = 2_000,
            sampleAtMs = 0,
        )
        assertEquals(40, speeds.bufferedPercent)
        assertEquals(200_000L, speeds.cacheBytesPerSecond)
        assertEquals(0L, speeds.downloadBytesPerSecond)
        assertTrue(speeds.hasSpeed)
    }

    @Test
    fun downloadSpeedUsesRealBandwidthSamplesAndExpiresWhenStale() {
        val tracker = MediaSpeedTracker()
        val first = tracker.update(
            bandwidthBitsPerSecond = 8L * 1024 * 1024,
            bufferedMs = 1_000,
            positionMs = 0,
            durationMs = 100_000,
            fileSizeBytes = 1_000_000,
            nowMs = 1_000,
            sampleAtMs = 1_000,
        )
        assertEquals(1024L * 1024, first.downloadBytesPerSecond)
        // Over 2 s after the first sample, but a new sample with the same
        // bandwidth arrives and no buffer growth: the speed stays fresh.
        val renewed = tracker.update(
            bandwidthBitsPerSecond = 8L * 1024 * 1024,
            bufferedMs = 1_000,
            positionMs = 0,
            durationMs = 100_000,
            fileSizeBytes = 1_000_000,
            nowMs = 3_500,
            sampleAtMs = 3_400,
        )
        assertEquals(1024L * 1024, renewed.downloadBytesPerSecond)
        // Over 2 s with no new bandwidth sample and no buffer growth: unknown.
        val stale = tracker.update(
            bandwidthBitsPerSecond = 8L * 1024 * 1024,
            bufferedMs = 1_000,
            positionMs = 0,
            durationMs = 100_000,
            fileSizeBytes = 1_000_000,
            nowMs = 6_000,
            sampleAtMs = 3_400,
        )
        assertEquals(0L, stale.downloadBytesPerSecond)
        assertEquals(0L, stale.cacheBytesPerSecond)
        assertFalse(stale.hasSpeed)
    }

    @Test
    fun resetForgetsThePreviousStream() {
        val tracker = MediaSpeedTracker()
        tracker.update(8L * 1024 * 1024, 10_000, 0, 100_000, 1_000_000, 1_000, 1_000)
        tracker.reset()
        val speeds = tracker.update(0, 20_000, 0, 100_000, 1_000_000, 1_500, 0)
        assertEquals(20, speeds.bufferedPercent)
        assertEquals(0L, speeds.downloadBytesPerSecond)
        assertEquals(0L, speeds.cacheBytesPerSecond)
    }

    @Test
    fun byteRateTrackerAveragesChunksAndGoesStale() {
        val tracker = ByteRateTracker()
        assertEquals(0L, tracker.update(1_000, 1_000))
        val rate = tracker.update(3_000, 1_100)
        assertTrue(rate > 0L)
        // No new bytes for over 2 s: the old speed is not kept.
        assertEquals(0L, tracker.update(3_000, 3_500))
        // New bytes later start a fresh measurement.
        assertTrue(tracker.update(4_000, 3_600) > 0L)
    }
}
