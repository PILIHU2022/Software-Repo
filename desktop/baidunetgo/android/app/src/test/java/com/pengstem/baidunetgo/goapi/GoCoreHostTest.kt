package com.pengstem.baidunetgo.goapi

import java.nio.file.Files
import java.nio.file.Path
import kotlinx.coroutines.flow.take
import kotlinx.coroutines.flow.toList
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test

/**
 * 端到端验证 Kotlin → JNI → Go 核心 → 本机 HTTP/SSE：
 *
 *   1. `GoCore.start` 调 nativeStart，拿到 port / token；
 *   2. `BngApi` 带 X-BNG-Token 访问 /api/ping、/api/status；
 *   3. `events()` 解析 /api/events 的首个 status 帧；
 *   4. `GoCore.stop` 关闭核心。
 *
 * 需要一个带 JNI 导出的宿主 libbngcore.so，通过 `-Dbngcore.library.dir=<目录>`
 * 传入。宿主库可以这样构建（不污染仓库，JNI 头来自 JDK）：
 *
 *   CGO_CFLAGS="-I$JAVA_HOME/include -I$JAVA_HOME/include/linux" \
 *     go build -buildmode=c-shared -trimpath -tags jni -ldflags "-s -w" \
 *     -o .cache/bngcore-host/libbngcore.so ./cmd/bngcorelib
 *
 * 普通单元测试不传这个属性时会自动跳过，不依赖 .so。
 */
class GoCoreHostTest {

    @Test
    fun startCoreThroughJniPingStatusAndSse() = runBlocking {
        assumeTrue(
            "set -Dbngcore.library.dir to a host build of libbngcore.so with JNI exports",
            System.getProperty("bngcore.library.dir") != null,
        )
        val dataDir = Files.createTempDirectory("bngcore-goapi-data")
        val cacheDir = Files.createTempDirectory("bngcore-goapi-cache")
        var acquired = 0
        try {
            val endpoint = GoCore.start(
                dataDir = dataDir.toString(),
                cacheDir = cacheDir.toString(),
                fake = true,
                version = "goapi-test",
            )
            acquired += 1
            try {
                assertTrue(GoCore.isStarted)
                assertTrue(endpoint.port > 0)
                assertTrue(endpoint.token.isNotEmpty())
                assertEquals("goapi-test", endpoint.version)
                assertEquals("http://127.0.0.1:${endpoint.port}", endpoint.baseUrl)

                val api = BngApi(endpoint)

                val ping = withTimeout(15_000) { api.ping() }
                assertTrue("ping should answer ok", ping.ok)
                assertEquals("goapi-test", ping.version)

                val status = withTimeout(15_000) { api.status() }
                assertTrue(status.fake)
                assertEquals("goapi-test", status.version)

                // /api/events 连接后先发 status 与 index 两帧，验证首帧解析。
                val events = withTimeout(15_000) {
                    api.events(reconnect = false, retryDelayMillis = 50).take(2).toList()
                }
                assertEquals(listOf("status", "index"), events.map { it.type })
                assertEquals(status.phase.wire, events[0].data.jsonString("phase"))
                assertTrue(events[0].data.jsonBool("fake"))
                assertTrue(events[1].data.containsKey("files"))

                // 已启动时重复 start 返回同一地址，不会启动第二个核心。
                val again = GoCore.start(dataDir.toString(), cacheDir.toString(), fake = true, version = "ignored")
                acquired += 1
                assertEquals(endpoint, again)

                // 每次 start 都是一个引用：释放一个后核心仍在，最后一个引用
                // 释放（finally）才真正停止。
                GoCore.stop()
                acquired -= 1
                assertTrue(GoCore.isStarted)
            } finally {
                repeat(acquired) { GoCore.stop() }
            }
            assertFalse(GoCore.isStarted)
            assertNull(GoCore.endpoint)
        } finally {
            deleteRecursively(dataDir)
            deleteRecursively(cacheDir)
        }
    }

    private fun deleteRecursively(dir: Path) {
        if (!Files.exists(dir)) return
        Files.walk(dir).use { paths ->
            paths.sorted(Comparator.reverseOrder()).forEach { runCatching { Files.deleteIfExists(it) } }
        }
    }
}
