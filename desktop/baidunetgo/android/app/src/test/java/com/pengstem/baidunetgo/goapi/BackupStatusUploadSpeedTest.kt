package com.pengstem.baidunetgo.goapi

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonObject
import org.junit.Assert.assertEquals
import org.junit.Test

/**
 * `uploadSpeed` in the top-level `GET /api/backup` / SSE `backup` payload.
 * Pure JVM: no Android and no HTTP involved.
 */
class BackupStatusUploadSpeedTest {

    private fun status(json: String): BackupStatus =
        BackupStatus.fromJson(Json.parseToJsonElement(json).jsonObject)

    @Test
    fun uploadSpeedIsParsedFromTopLevelJson() {
        val parsed = status("""{"running":true,"uploadSpeed":1234567.5}""")
        assertEquals(1234567.5, parsed.uploadSpeed, 0.0)
    }

    @Test
    fun missingUploadSpeedDefaultsToZero() {
        assertEquals(0.0, status("{}").uploadSpeed, 0.0)
        assertEquals(0.0, status("""{"running":true,"paused":false}""").uploadSpeed, 0.0)
    }

    @Test
    fun uploadSpeedAcceptsIntegerAndNumericString() {
        assertEquals(2048.0, status("""{"uploadSpeed":2048}""").uploadSpeed, 0.0)
        assertEquals(512.25, status("""{"uploadSpeed":"512.25"}""").uploadSpeed, 0.0)
    }

    @Test
    fun invalidUploadSpeedFallsBackToZero() {
        assertEquals(0.0, status("""{"uploadSpeed":"fast"}""").uploadSpeed, 0.0)
        assertEquals(0.0, status("""{"uploadSpeed":null}""").uploadSpeed, 0.0)
    }
}
