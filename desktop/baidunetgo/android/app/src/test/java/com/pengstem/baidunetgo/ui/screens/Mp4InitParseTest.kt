package com.pengstem.baidunetgo.ui.screens

import androidx.media3.common.C
import androidx.media3.common.DataReader
import androidx.media3.common.Format
import androidx.media3.common.ParserException
import androidx.media3.common.util.ParsableByteArray
import androidx.media3.extractor.DefaultExtractorInput
import androidx.media3.extractor.Extractor
import androidx.media3.extractor.ExtractorOutput
import androidx.media3.extractor.PositionHolder
import androidx.media3.extractor.SeekMap
import androidx.media3.extractor.TrackOutput
import androidx.media3.extractor.mp4.FragmentedMp4Extractor
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import java.io.ByteArrayOutputStream
import java.nio.ByteBuffer

/**
 * The Go HLS proxy rebuilds a progressive fMP4 quality into a shared
 * initialisation section (`EXT-X-MAP`) plus `moof+mdat` fragments. Media3 is
 * stricter than ffmpeg about the init: its `BoxParser.parseStbl` throws
 * "Track has no sample table size information" when a `moov` has neither
 * `stsz` nor `stz2`. The first 720P build kept only `stsd` and failed on a
 * real device, so these fixtures (produced by
 * `internal/stream` `TestHLSFMP4*`, from the real progressive segments in
 * `internal/stream/testdata`) are parsed with media3's own fragmented-MP4
 * extractor, the one ExoPlayer's HLS reader runs over init + `moof+mdat`.
 */
// Media3 asserts its buffer reads in "test" mode, which it detects through
// Build.FINGERPRINT (plain JVM unit tests leave it null and crash in
// ParsableByteArray); Robolectric provides the Android environment.
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [33])
class Mp4InitParseTest {

    private fun fixture(name: String): ByteArray =
        javaClass.getResourceAsStream("/mp4/$name")?.use { it.readBytes() }
            ?: error("missing test fixture /mp4/$name")

    /** What the extractor handed to its TrackOutputs. */
    private class TrackSink(val id: Int) {
        val formats = mutableListOf<Format>()
        var sampleBytes = 0L
        var samples = 0
    }

    private class ParseResult(
        val tracks: List<TrackSink>,
        val endOfInput: Boolean,
    ) {
        val formats: List<Format> get() = tracks.flatMap { it.formats }
    }

    /** A DataReader over a byte array, the same contract HLS feeds the extractor. */
    private class ByteArrayReader(private val data: ByteArray) : DataReader {
        private var pos = 0

        override fun read(buffer: ByteArray, offset: Int, length: Int): Int {
            if (length == 0) return 0
            if (pos >= data.size) return C.RESULT_END_OF_INPUT
            val n = minOf(length, data.size - pos)
            System.arraycopy(data, pos, buffer, offset, n)
            pos += n
            return n
        }
    }

    /** Runs media3's fragmented-MP4 extractor over the bytes, as HLS feeds it. */
    private fun parseWithMedia3(vararg parts: ByteArray): ParseResult {
        val bytes = if (parts.size == 1) parts[0] else parts.reduce { a, b -> a + b }
        val sinks = linkedMapOf<Int, TrackSink>()
        val output = object : ExtractorOutput {
            override fun track(id: Int, type: Int): TrackOutput = object : TrackOutput {
                private val sink = sinks.getOrPut(id) { TrackSink(id) }
                override fun format(format: Format) {
                    sink.formats += format
                }

                override fun sampleData(
                    input: DataReader,
                    length: Int,
                    allowEndOfInput: Boolean,
                    sampleDataPart: Int,
                ): Int {
                    val buf = ByteArray(length)
                    val read = input.read(buf, 0, length)
                    if (read > 0) sink.sampleBytes += read
                    return read
                }

                override fun sampleData(data: ParsableByteArray, length: Int, sampleDataPart: Int) {
                    data.skipBytes(length)
                    sink.sampleBytes += length
                }

                override fun sampleMetadata(
                    timeUs: Long,
                    flags: Int,
                    size: Int,
                    offset: Int,
                    cryptoData: TrackOutput.CryptoData?,
                ) {
                    sink.samples++
                }
            }

            override fun endTracks() = Unit
            override fun seekMap(seekMap: SeekMap) = Unit
        }
        val extractor: FragmentedMp4Extractor = FragmentedMp4Extractor()
        extractor.init(output)
        val input = DefaultExtractorInput(ByteArrayReader(bytes), 0, bytes.size.toLong())
        val position = PositionHolder()
        var endOfInput = false
        var reads = 0
        while (!endOfInput && reads < 100_000) {
            reads++
            when (extractor.read(input, position)) {
                Extractor.RESULT_END_OF_INPUT -> endOfInput = true
                Extractor.RESULT_CONTINUE -> Unit
                Extractor.RESULT_SEEK -> fail("FragmentedMp4Extractor asked to seek over an in-memory buffer")
            }
        }
        return ParseResult(sinks.values.toList(), endOfInput)
    }

    @Test
    fun rebuiltInitIsAcceptedAndDeclaresBothTracks() {
        // This is the exact parse that failed on the device: the extractor
        // reads the moov and BoxParser.parseStbl runs over each stbl.
        val result = parseWithMedia3(fixture("init_720p.mp4"))
        assertTrue("the extractor did not reach the end of the init", result.endOfInput)
        assertEquals(2, result.tracks.size)
        val formats = result.formats
        assertEquals(listOf("video/hevc", "audio/mp4a-latm"), formats.map { it.sampleMimeType })
        assertEquals(1280, formats[0].width)
        assertEquals(720, formats[0].height)
        assertEquals(48000, formats[1].sampleRate)
        // A moov with empty sample tables declares no samples; the fragments
        // carry them.
        assertTrue("the init alone should not deliver samples", result.tracks.all { it.samples == 0 && it.sampleBytes == 0L })
    }

    @Test
    fun fragmentsParseAndDeliverSamplesAfterTheRebuiltInit() {
        // The same three bodies the real device receives: init, seg0, seg1.
        val result = parseWithMedia3(
            fixture("init_720p.mp4"),
            fixture("seg0.m4s"),
            fixture("seg1.m4s"),
        )
        assertTrue("the extractor did not reach the end of the fragments", result.endOfInput)
        assertEquals(2, result.tracks.size)
        val video = result.tracks.first { it.formats.any { f -> f.sampleMimeType == "video/hevc" } }
        val audio = result.tracks.first { it.formats.any { f -> f.sampleMimeType == "audio/mp4a-latm" } }
        assertTrue("video delivered ${video.samples} samples", video.samples >= 2)
        assertTrue("audio delivered ${audio.samples} samples", audio.samples >= 2)
        assertTrue("video delivered ${video.sampleBytes} bytes", video.sampleBytes > 0)
        assertTrue("audio delivered ${audio.sampleBytes} bytes", audio.sampleBytes > 0)
    }

    @Test
    fun initWithoutSampleTableSizeIsTheOldBugAndMedia3RejectsIt() {
        val init = fixture("init_720p.mp4")
        val legacy = stripSampleTables(init)
        assertTrue("legacy init should be smaller than ${init.size}", legacy.size < init.size)
        val error = runCatching { parseWithMedia3(legacy) }.exceptionOrNull()
        assertTrue(
            "expected ParserException, got $error",
            error is ParserException,
        )
        error as ParserException
        assertTrue(
            "unexpected message: ${error.message}",
            error.message.orEmpty().contains("Track has no sample table size information"),
        )
        assertTrue(error.contentIsMalformed)
        assertEquals(C.DATA_TYPE_MEDIA, error.dataType)
    }

    // -- Test-only dissection of the no-longer-valid init --------------------

    private val containers = setOf("moov", "trak", "mdia", "minf")
    private val sampleTables = setOf("stts", "stsc", "stsz", "stco", "stz2")

    /**
     * Rebuilds the fixture's boxes with each `stbl` reduced to `stsd`, the
     * shape the first proxy build wrote and media3 rejected.
     */
    private fun stripSampleTables(init: ByteArray): ByteArray {
        fun u32(off: Int): Int = ByteBuffer.wrap(init, off, 4).int
        fun body(start: Int, end: Int): ByteArray = init.copyOfRange(start, end)
        fun rewrap(type: String, body: ByteArray): ByteArray {
            val out = ByteBuffer.allocate(8 + body.size)
            out.putInt(body.size + 8)
            out.put(type.toByteArray(Charsets.US_ASCII))
            out.put(body)
            return out.array()
        }

        fun rewrite(start: Int, end: Int): ByteArray {
            val out = ByteArrayOutputStream()
            var off = start
            while (off + 8 <= end) {
                val size = u32(off)
                val type = String(init, off + 4, 4, Charsets.US_ASCII)
                if (size < 8 || off + size > end) fail("bad box $type size $size at $off")
                val payload = when {
                    type == "stbl" -> {
                        val kept = ByteArrayOutputStream()
                        var child = off + 8
                        while (child + 8 <= off + size) {
                            val childSize = u32(child)
                            val childType = String(init, child + 4, 4, Charsets.US_ASCII)
                            if (childType !in sampleTables) kept.write(init, child, childSize)
                            child += childSize
                        }
                        kept.toByteArray()
                    }
                    type in containers -> rewrite(off + 8, off + size)
                    else -> body(off + 8, off + size)
                }
                out.write(rewrap(type, payload))
                off += size
            }
            return out.toByteArray()
        }

        return rewrite(0, init.size)
    }
}
