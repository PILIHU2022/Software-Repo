package com.pengstem.baidunetgo.goapi

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** SSE 增量解析的单元测试：不经过网络，只喂 line。 */
class SseParserTest {

    @Test
    fun dispatchesEventOnBlankLineWithDefaultType() {
        val parser = SseParser()
        assertNull(parser.onLine("data: {\"phase\":\"login\"}"))
        val event = parser.onLine("")
        assertEquals("message", event!!.type)
        assertEquals("login", event.data.jsonString("phase"))
    }

    @Test
    fun joinsMultipleDataLinesAndKeepsEventType() {
        val parser = SseParser()
        parser.onLine("event: notice")
        parser.onLine("data: {\"level\":\"info\",")
        parser.onLine("data: \"text\":\"hi\"}")
        val event = parser.onLine("")!!
        assertEquals("notice", event.type)
        assertEquals("info", event.data.jsonString("level"))
        assertEquals("hi", event.data.jsonString("text"))
    }

    @Test
    fun ignoresCommentsAndUnknownFields() {
        val parser = SseParser()
        assertNull(parser.onLine(": keep-alive"))
        assertNull(parser.onLine("id: 7"))
        assertNull(parser.onLine("retry: 500"))
        assertNull(parser.onLine("event: status"))
        // A blank line without data dispatches nothing and clears the type.
        assertNull(parser.onLine(""))
        parser.onLine("data: {\"ok\":true}")
        val event = parser.onLine("")!!
        assertEquals("message", event.type)
        assertEquals("true", event.data.jsonString("ok"))
    }

    @Test
    fun badJsonBecomesEmptyObject() {
        val parser = SseParser()
        parser.onLine("event: status")
        parser.onLine("data: not json")
        val event = parser.onLine("")!!
        assertEquals("status", event.type)
        assertTrue(event.data.isEmpty())
    }

    @Test
    fun jsonScalarOrArrayDataBecomesEmptyObject() {
        val parser = SseParser()
        parser.onLine("data: [1,2,3]")
        val event = parser.onLine("")!!
        assertTrue(event.data.isEmpty())
    }

    @Test
    fun eventAfterDispatchStartsFresh() {
        val parser = SseParser()
        parser.onLine("event: status")
        parser.onLine("data: {\"phase\":\"ready\"}")
        assertEquals("status", parser.onLine("")!!.type)
        parser.onLine("data: {\"phase\":\"login\"}")
        val next = parser.onLine("")!!
        assertEquals("message", next.type)
        assertEquals("login", next.data.jsonString("phase"))
    }
}
