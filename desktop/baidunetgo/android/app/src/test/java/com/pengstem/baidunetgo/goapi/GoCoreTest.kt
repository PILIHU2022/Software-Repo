package com.pengstem.baidunetgo.goapi

import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test

/**
 * JVM 测试：nativeStart 返回 JSON 的解析、启动配置的构造，以及 GoCoreClient
 * “线程安全、只启动一次”的状态机。不加载真实的 .so（见 GoCoreHostTest）。
 */
class GoCoreTest {

    @Test
    fun parseStartResultReadsPortTokenVersion() {
        val endpoint = parseStartResult("""{"port":43210,"token":"abc123","version":"0.16.1.17.1"}""")
        assertEquals(43210, endpoint.port)
        assertEquals("abc123", endpoint.token)
        assertEquals("0.16.1.17.1", endpoint.version)
        assertEquals("http://127.0.0.1:43210", endpoint.baseUrl)
    }

    @Test
    fun parseStartResultFallsBackToRequestedVersion() {
        val endpoint = parseStartResult("""{"port":1,"token":"t"}""", fallbackVersion = "android")
        assertEquals("android", endpoint.version)
    }

    @Test
    fun parseStartResultReportsCoreError() {
        val error = runCatching { parseStartResult("""{"error":"配置解析失败：bad json"}""") }.exceptionOrNull()
        assertTrue(error is GoCoreException)
        assertEquals("后端启动失败：配置解析失败：bad json", error!!.message)
    }

    @Test
    fun parseStartResultRejectsMissingAddress() {
        assertTrue(runCatching { parseStartResult("""{"port":0,"token":"t"}""") }.exceptionOrNull() is GoCoreException)
        assertTrue(runCatching { parseStartResult("""{"port":1,"token":""}""") }.exceptionOrNull() is GoCoreException)
        assertTrue(runCatching { parseStartResult("[]") }.exceptionOrNull() is GoCoreException)
        assertTrue(runCatching { parseStartResult("not json") }.exceptionOrNull() is GoCoreException)
    }

    @Test
    fun startConfigJsonEscapesFieldsAndMatchesGoConfig() {
        val raw = startConfigJson(
            dataDir = "/data/user/0/com.pengstem.baidunetgo/files",
            cacheDir = "/data/user/0/com.pengstem.baidunetgo/cache",
            fake = true,
            version = "0.16.1.17.1",
            background = true,
        )
        val json = BngJson.parseToJsonElement(raw) as kotlinx.serialization.json.JsonObject
        assertEquals("/data/user/0/com.pengstem.baidunetgo/files", json.jsonString("dataDir"))
        assertEquals("/data/user/0/com.pengstem.baidunetgo/cache", json.jsonString("cacheDir"))
        assertTrue(json.jsonBool("fake"))
        assertEquals("0.16.1.17.1", json.jsonString("version"))
        // The Android client is a background worker's core: Go's own timer is
        // off, WorkManager drives automatic runs (cmd/bngcorelib reads this).
        assertTrue(json.jsonBool("background"))

        val escaped = startConfigJson("""C:\data\"quoted""", "/cache", fake = false, version = "dev")
        val parsed = BngJson.parseToJsonElement(escaped) as kotlinx.serialization.json.JsonObject
        assertEquals("""C:\data\"quoted""", parsed.jsonString("dataDir"))
        assertFalse(parsed.jsonBool("fake"))
        assertFalse(parsed.jsonBool("background"))
    }

    @Test
    fun endpointMediaUrlCarriesTokenAndQuery() {
        val endpoint = GoCoreEndpoint(port = 9000, token = "tok", version = "v")
        val url = endpoint.mediaUrl("/api/preview", mapOf("path" to "/照片/a b.jpg"))
        assertTrue(url.startsWith("http://127.0.0.1:9000/api/preview?"))
        assertTrue(url.contains("token=tok"))
        assertTrue(url.contains("path=%2F%E7%85%A7%E7%89%87%2Fa+b.jpg") || url.contains("path=%2F%E7%85%A7%E7%89%87%2Fa%20b.jpg"))
    }

    @Test
    fun concurrentStartRunsNativeOnceAndReturnsSameEndpoint() {
        val loads = AtomicInteger()
        val starts = AtomicInteger()
        val entered = CountDownLatch(1)
        val release = CountDownLatch(1)
        val client = GoCoreClient(
            startNative = { config ->
                assertTrue(config.contains("\"dataDir\":\"/d\""))
                entered.countDown()
                assertTrue(release.await(5, TimeUnit.SECONDS))
                starts.incrementAndGet()
                """{"port":5000,"token":"tok","version":"v"}"""
            },
            stopNative = {},
            loadLibrary = { loads.incrementAndGet() },
            defaultVersion = "test",
        )
        val pool = Executors.newFixedThreadPool(8)
        try {
            val tasks = List(8) { pool.submit<GoCoreEndpoint> { client.start("/d", "/c", false, "v") } }
            assertTrue("first start should reach nativeStart", entered.await(5, TimeUnit.SECONDS))
            release.countDown()
            val endpoints = tasks.map { it.get(5, TimeUnit.SECONDS) }
            assertEquals(1, loads.get())
            assertEquals(1, starts.get())
            assertEquals(1, endpoints.toSet().size)
            assertEquals(5000, endpoints.first().port)
            assertTrue(client.isStarted)
        } finally {
            pool.shutdownNow()
        }
    }

    @Test
    fun failedStartDoesNotStickAndCanRetry() {
        val starts = AtomicInteger()
        val client = GoCoreClient(
            startNative = {
                if (starts.incrementAndGet() == 1) """{"error":"boom"}""" else """{"port":7,"token":"t","version":"v"}"""
            },
            stopNative = {},
            loadLibrary = {},
            defaultVersion = "test",
        )
        val error = runCatching { client.start("/d", "/c", false, "v") }.exceptionOrNull()
        assertTrue(error is GoCoreException)
        assertTrue(error!!.message!!.contains("boom"))
        assertFalse(client.isStarted)

        val endpoint = client.start("/d", "/c", false, "v")
        assertEquals(7, endpoint.port)
        assertEquals(2, starts.get())
        assertTrue(client.isStarted)
    }

    @Test
    fun loadFailureIsReportedAndStopIsIdempotent() {
        val starts = AtomicInteger()
        val stopped = AtomicInteger()
        val broken = GoCoreClient(
            startNative = { starts.incrementAndGet(); """{"port":1,"token":"t"}""" },
            stopNative = { stopped.incrementAndGet() },
            loadLibrary = { throw UnsatisfiedLinkError("no libbngcore.so") },
            defaultVersion = "test",
        )
        val error = runCatching { broken.start("/d", "/c", false, "v") }.exceptionOrNull()
        assertTrue(error is GoCoreException)
        assertTrue(error!!.message!!.contains("libbngcore.so"))
        assertEquals(0, starts.get())
        broken.stop()
        assertEquals(0, stopped.get())

        val client = GoCoreClient(
            startNative = { """{"port":1,"token":"t"}""" },
            stopNative = { stopped.incrementAndGet() },
            loadLibrary = {},
            defaultVersion = "test",
        )
        client.stop()
        assertEquals(0, stopped.get())
        client.start("/d", "/c", false, "v")
        client.stop()
        client.stop()
        assertEquals(1, stopped.get())
        assertFalse(client.isStarted)
        // 停止后可以再次启动。
        client.start("/d", "/c", false, "v")
        assertTrue(client.isStarted)
    }

    @Test
    fun repeatedStartsTakeReferencesAndOnlyTheLastStopStops() {
        val starts = AtomicInteger()
        val stops = AtomicInteger()
        val client = GoCoreClient(
            startNative = { starts.incrementAndGet(); """{"port":1,"token":"t","version":"v"}""" },
            stopNative = { stops.incrementAndGet() },
            loadLibrary = {},
            defaultVersion = "test",
        )
        val first = client.start("/d", "/c", false, "v")
        val second = client.start("/d", "/c", false, "v")
        val third = client.start("/d", "/c", false, "v")
        assertEquals(first, second)
        assertEquals(first, third)
        assertEquals(1, starts.get())

        client.stop()
        assertTrue(client.isStarted)
        assertEquals(0, stops.get())
        client.stop()
        assertTrue(client.isStarted)
        assertEquals(0, stops.get())
        client.stop()
        assertFalse(client.isStarted)
        assertEquals(1, stops.get())
        client.stop()
        assertEquals(1, stops.get())

        // 引用归零后再取得，会重新调用 nativeStart。
        client.start("/d", "/c", false, "v")
        assertEquals(2, starts.get())
        client.stop()
        assertEquals(2, stops.get())
    }

    @Test
    fun nativeCrashIsWrappedAsGoCoreException() {
        val client = GoCoreClient(
            startNative = { throw UnsatisfiedLinkError("Java_com_pengstem_baidunetgo_goapi_GoCore_nativeStart") },
            stopNative = {},
            loadLibrary = {},
            defaultVersion = "test",
        )
        try {
            client.start("/d", "/c", false, "v")
            fail("expected GoCoreException")
        } catch (e: GoCoreException) {
            assertTrue(e.message!!.startsWith("Go 核心启动失败："))
            assertTrue(e.cause is UnsatisfiedLinkError)
        }
        assertFalse(client.isStarted)
    }
}
