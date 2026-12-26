package com.pengstem.baidunetgo.data

import com.pengstem.baidunetgo.goapi.BngEvent
import com.pengstem.baidunetgo.goapi.BngEventTypes
import com.pengstem.baidunetgo.goapi.TuneConfig
import com.pengstem.baidunetgo.goapi.TuneRecord
import com.pengstem.baidunetgo.goapi.TuneStatus
import com.pengstem.baidunetgo.ui.screens.tuneErrorForDisplay
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.jsonObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * JVM tests for the 自动优化传输 bridge: `auto_tune` in settings.json and the
 * `/api/tune` / SSE `tune` payload the Go core sends. Pure JSON, no Android APIs.
 */
class TuneSettingsTest {

    private val json = Json { ignoreUnknownKeys = true }

    private fun parse(text: String): JsonObject = json.parseToJsonElement(text).jsonObject

    // ---- auto_tune in the mapped settings --------------------------------

    @Test
    fun autoTuneIsATriState() {
        // Never chosen: the key is absent (or JSON null), so Go keeps its legacy
        // behaviour unless a MyGo measurement makes the profile automatic.
        assertNull(SettingsMapper.decode(parse("{}")).autoTune)
        assertNull(SettingsMapper.decode(parse("""{"auto_tune":null}""")).autoTune)

        assertEquals(true, SettingsMapper.decode(parse("""{"auto_tune":true}""")).autoTune)
        assertEquals(false, SettingsMapper.decode(parse("""{"auto_tune":false}""")).autoTune)
        // Tolerates the string forms the Go settings file allows.
        assertEquals(true, SettingsMapper.decode(parse("""{"auto_tune":"true"}""")).autoTune)
        assertEquals(false, SettingsMapper.decode(parse("""{"auto_tune":"0"}""")).autoTune)
    }

    @Test
    fun encodeWritesExplicitAutoTuneAndLeavesAnUnsetOneAlone() {
        // An explicit choice is always written, so false is distinguishable
        // from absent and wins over MyGo's manual_transfer on the Go side.
        val off = SettingsMapper.encode(AppSettings(autoTune = false))
        assertEquals("false", (off["auto_tune"] as JsonPrimitive).content)
        val on = SettingsMapper.encode(AppSettings(autoTune = true))
        assertEquals("true", (on["auto_tune"] as JsonPrimitive).content)

        // Never chosen in this client: a value already in the document is kept,
        // and nothing is invented when the document has none.
        val base = parse("""{"auto_tune":true,"threads":8}""")
        val kept = SettingsMapper.encode(AppSettings(), base)
        assertEquals("true", (kept["auto_tune"] as JsonPrimitive).content)
        assertNull(SettingsMapper.encode(AppSettings())["auto_tune"])
        // "threads": 8 from the base was cleared because the Kotlin value is 0
        // ("unset"), as the existing mapper contract requires.
        assertEquals("null", kept["threads"].toString())

        // An explicit false turns a true in the base off.
        assertFalse(SettingsMapper.decode(SettingsMapper.encode(AppSettings(autoTune = false), base)).autoTune!!)
        // And the tri-state survives a full round trip.
        assertEquals(AppSettings(autoTune = true), SettingsMapper.decode(on))
        assertEquals(AppSettings(autoTune = false), SettingsMapper.decode(off))
    }

    // ---- /api/tune and the SSE tune event --------------------------------

    @Test
    fun tuneStatusParsesTheGoResponse() {
        val status = TuneStatus.fromJson(
            parse(
                """
                {
                  "running": false,
                  "stage": "",
                  "error": "",
                  "auto": true,
                  "measured": true,
                  "vip": 2,
                  "config": {
                    "threads": 1,
                    "parallel": 2,
                    "upload": 16,
                    "block": 1048576,
                    "ahead": 2,
                    "hosts": ["fast.example", "slow.example"]
                  },
                  "best_host": "fast.example",
                  "speed": 9437184.0,
                  "record": {
                    "vip": 2,
                    "result": {
                      "version": 2,
                      "file": "/电影/测速.mkv",
                      "size": 536870912,
                      "at": "2026-02-21T10:30:00Z"
                    }
                  },
                  "started_at": "2026-02-21T10:20:00+08:00",
                  "finished_at": "2026-02-21T10:21:00+08:00"
                }
                """.trimIndent(),
            ),
        )
        assertFalse(status.running)
        assertEquals("", status.error)
        assertTrue(status.auto)
        assertTrue(status.measured)
        assertEquals(2, status.vip)
        assertEquals(TuneConfig(1, 2, 16, 1048576, 2, listOf("fast.example", "slow.example")), status.config)
        assertEquals("fast.example", status.bestHost)
        assertEquals(9437184.0, status.speed, 0.0)
        assertEquals(TuneRecord(2, status.record?.result), status.record)
        assertEquals(2, status.record?.result?.version)
        assertEquals("/电影/测速.mkv", status.record?.result?.file)
        assertEquals(536870912L, status.record?.result?.size)
        assertEquals("2026-02-21T10:30:00Z", status.record?.result?.at)
        assertEquals("2026-02-21T10:20:00+08:00", status.startedAt)
        assertEquals("2026-02-21T10:21:00+08:00", status.finishedAt)
    }

    @Test
    fun tuneStatusParsesProgressAndFailureStates() {
        val running = TuneStatus.fromJson(
            parse("""{"running":true,"stage":"每个文件的连接数","auto":true,"measured":false,"vip":0}"""),
        )
        assertTrue(running.running)
        assertEquals("每个文件的连接数", running.stage)
        assertEquals(0, running.vip)
        assertFalse(running.measured)
        assertNull(running.record)
        assertEquals(TuneConfig(), running.config)
        assertEquals("", running.bestHost)
        assertEquals(0.0, running.speed, 0.0)

        val failed = TuneStatus.fromJson(
            parse("""{"running":false,"error":"网盘里没有足够大的文件可以测速","auto":false,"measured":false}"""),
        )
        assertEquals("网盘里没有足够大的文件可以测速", failed.error)
        assertFalse(failed.running)
        // A record without a result and unknown keys are tolerated.
        val sparse = TuneStatus.fromJson(
            parse("""{"record":{"vip":1},"config":{"hosts":[]},"future":"x"}"""),
        )
        assertEquals(TuneRecord(1, null), sparse.record)
        assertEquals(emptyList<String>(), sparse.config.hosts)
    }

    @Test
    fun tuneIsAKnownSseEvent() {
        assertEquals("tune", BngEventTypes.TUNE)
        assertTrue(BngEventTypes.isKnown("tune"))
        assertTrue("tune" in BngEventTypes.all)

        val event = BngEvent(
            type = BngEventTypes.TUNE,
            data = parse("""{"running":false,"measured":true,"best_host":"fast.example"}"""),
        )
        val status = event.tuneStatus()
        assertTrue(status.measured)
        assertEquals("fast.example", status.bestHost)
    }

    // ---- error display ---------------------------------------------------

    @Test
    fun tuneErrorIsRedactedBeforeDisplay() {
        // Go can fail a probe on a signed download link; the card must show
        // 网盘 instead of the address, as the player and preview errors do.
        val raw = "测速失败：Get \"https://d.pcs.baidu.com/file?fid=1&sign=SECRET_SIGN" +
            "&token=SECRET_TOKEN\": dial tcp 127.0.0.1:1: connect: connection refused"
        val shown = tuneErrorForDisplay(raw)
        assertNotNull(shown)
        assertFalse(shown!!.contains("https://"))
        assertFalse(shown.contains("pcs.baidu.com"))
        assertFalse(shown.contains("sign="))
        assertFalse(shown.contains("token="))
        assertFalse(shown.contains("SECRET"))
        assertTrue(shown.contains("网盘"))
        assertTrue(shown.contains("测速失败"))
        assertNull(tuneErrorForDisplay(""))
        assertNull(tuneErrorForDisplay(null))
    }
}
