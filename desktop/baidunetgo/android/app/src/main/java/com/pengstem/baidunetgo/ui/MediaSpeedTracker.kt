package com.pengstem.baidunetgo.ui

import kotlin.math.roundToInt
import kotlin.math.roundToLong

/**
 * The speed numbers shown by the video/audio player and streamed previews.
 * Both speeds are bytes per second and 0 when unknown; [bufferedPercent] is
 * 0..100. [cacheBytesPerSecond] is how fast content is filling the player's
 * buffer, [downloadBytesPerSecond] is the network read rate.
 */
data class MediaSpeeds(
    val bufferedPercent: Int = 0,
    val cacheBytesPerSecond: Long = 0L,
    val downloadBytesPerSecond: Long = 0L,
) {
    val hasSpeed: Boolean
        get() = cacheBytesPerSecond > 0L || downloadBytesPerSecond > 0L
}

/**
 * Turns ExoPlayer snapshots plus the real bandwidth samples into the two
 * speeds the player shows:
 *
 * - cache speed: how fast the playback buffer grows, converted to bytes/s
 *   using the file's average bitrate (`size / duration`);
 * - download speed: bytes/s from the latest real bandwidth sample.
 *
 * Like Flutter's `VideoSpeedTracker`, a value older than [staleAfterMs] with
 * no fresh sample is reported as 0 instead of a stale number. The native
 * bandwidth meter's initial guessed seed (elapsedMs <= 0) must not be fed in;
 * callers only pass real samples.
 */
class MediaSpeedTracker(private val staleAfterMs: Long = STALE_AFTER_MS) {

    private var lastBufferedMs = 0L
    private var lastBandwidthBits = 0L
    private var lastBandwidthSampleAt = 0L
    private var lastSampleAt = 0L
    private var nativeAt = 0L
    private var cacheBps = 0L
    private var cacheAt = 0L

    /** Forgets the previous stream's buffer growth and samples. */
    fun reset() {
        lastBufferedMs = 0L
        lastBandwidthBits = 0L
        lastBandwidthSampleAt = 0L
        lastSampleAt = 0L
        nativeAt = 0L
        cacheBps = 0L
        cacheAt = 0L
    }

    fun update(
        bandwidthBitsPerSecond: Long,
        bufferedMs: Long,
        positionMs: Long,
        durationMs: Long,
        fileSizeBytes: Long,
        nowMs: Long,
        sampleAtMs: Long,
    ): MediaSpeeds {
        var cacheActive = false
        if (lastSampleAt != 0L) {
            val dt = nowMs - lastSampleAt
            val grew = bufferedMs - lastBufferedMs
            if (dt > 0 && grew > 0 && durationMs > 0 && fileSizeBytes > 0) {
                val bytesPerMs = fileSizeBytes.toDouble() / durationMs.toDouble()
                val bps = (bytesPerMs * grew / dt * 1000.0).roundToLong()
                if (bps > 0) {
                    cacheBps = bps
                    cacheAt = nowMs
                    cacheActive = true
                }
            }
        }
        if (bandwidthBitsPerSecond > 0 &&
            (sampleAtMs != lastBandwidthSampleAt ||
                bandwidthBitsPerSecond != lastBandwidthBits ||
                cacheActive)
        ) {
            nativeAt = nowMs
        }
        if (bandwidthBitsPerSecond <= 0) nativeAt = 0L
        lastBandwidthBits = bandwidthBitsPerSecond
        lastBandwidthSampleAt = sampleAtMs
        lastBufferedMs = bufferedMs
        lastSampleAt = nowMs

        val download = if (
            bandwidthBitsPerSecond > 0 && nativeAt != 0L && nowMs - nativeAt <= staleAfterMs
        ) {
            bandwidthBitsPerSecond / 8
        } else {
            0L
        }
        val cache = if (cacheBps > 0 && cacheAt != 0L && nowMs - cacheAt <= staleAfterMs) {
            cacheBps
        } else {
            0L
        }
        return MediaSpeeds(
            bufferedPercent = bufferedPercent(positionMs, bufferedMs, durationMs),
            cacheBytesPerSecond = cache,
            downloadBytesPerSecond = download,
        )
    }

    companion object {
        const val STALE_AFTER_MS = 2_000L

        /**
         * The buffered percentage. The callers pass ExoPlayer's absolute
         * buffered position; right after a seek it can briefly lag behind the
         * current position, which is used as the floor so the percentage never
         * drops below the playback position or adds up to a bogus end.
         */
        fun bufferedPercent(positionMs: Long, bufferedMs: Long, durationMs: Long): Int {
            if (durationMs <= 0L || bufferedMs < 0L) return 0
            val pos = positionMs.coerceAtLeast(0L)
            val end = maxOf(bufferedMs, pos)
            return ((end.coerceAtMost(durationMs).toDouble() / durationMs) * 100.0)
                .roundToInt()
                .coerceIn(0, 100)
        }
    }
}

/**
 * Smooths byte counts reported by a streamed download (the image preview) into
 * a bytes/s rate. A rate not refreshed for [staleAfterMs] becomes 0 so a
 * stalled download does not keep showing the old speed.
 */
class ByteRateTracker(private val staleAfterMs: Long = 2_000L) {
    private var lastBytes = 0L
    private var lastAt = 0L
    private var rate = 0L
    private var rateAt = 0L

    fun reset() {
        lastBytes = 0L
        lastAt = 0L
        rate = 0L
        rateAt = 0L
    }

    fun update(bytes: Long, nowMs: Long): Long {
        if (lastAt != 0L) {
            val dt = nowMs - lastAt
            val grew = bytes - lastBytes
            if (dt > 0 && grew > 0) {
                val instant = (grew.toDouble() * 1000.0 / dt.toDouble()).roundToLong()
                rate = if (rate <= 0L) instant else (rate + instant) / 2
                rateAt = nowMs
            }
        }
        lastBytes = bytes
        lastAt = nowMs
        return if (rate > 0L && rateAt != 0L && nowMs - rateAt <= staleAfterMs) rate else 0L
    }
}
