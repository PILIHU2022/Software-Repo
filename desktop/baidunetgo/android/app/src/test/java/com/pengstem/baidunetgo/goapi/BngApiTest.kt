package com.pengstem.baidunetgo.goapi

import com.sun.net.httpserver.HttpExchange
import com.sun.net.httpserver.HttpServer
import java.net.InetSocketAddress
import java.net.URLDecoder
import java.util.concurrent.Executors
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.toList
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * 用 JDK 自带的 HttpServer 起一个假的本机核心（不新增测试依赖），验证
 * BngApi 的令牌头、GET/POST/PATCH、JSON 解析、错误类型与 SSE 首帧解析。
 */
class BngApiTest {

    /** 返回 JSON 或 SSE 的假核心。 */
    private class FakeCore(private val handler: (HttpExchange) -> Unit) : AutoCloseable {
        private val executor = Executors.newCachedThreadPool()
        private val server: HttpServer = HttpServer.create(InetSocketAddress("127.0.0.1", 0), 0).also { s ->
            s.createContext("/") { exchange ->
                try {
                    handler(exchange)
                } catch (e: Throwable) {
                    runCatching { exchange.sendResponseHeaders(500, -1) }
                } finally {
                    exchange.close()
                }
            }
            s.executor = executor
            s.start()
        }
        val endpoint = GoCoreEndpoint(port = server.address.port, token = "secret-token", version = "test")
        val api = BngApi(endpoint)

        override fun close() {
            server.stop(0)
            executor.shutdownNow()
        }
    }

    private fun HttpExchange.respond(code: Int, body: String, contentType: String = "application/json; charset=utf-8") {
        val bytes = body.toByteArray(Charsets.UTF_8)
        responseHeaders.set("Content-Type", contentType)
        sendResponseHeaders(code, bytes.size.toLong())
        responseBody.use { it.write(bytes) }
    }

    private fun HttpExchange.readBody(): String =
        requestBody.use { it.readBytes().toString(Charsets.UTF_8) }

    private fun HttpExchange.query(): Map<String, String> =
        requestURI.rawQuery.orEmpty()
            .split('&')
            .filter { it.isNotEmpty() }
            .associate { part ->
                val eq = part.indexOf('=')
                val key = if (eq < 0) part else part.substring(0, eq)
                val value = if (eq < 0) "" else part.substring(eq + 1)
                URLDecoder.decode(key, Charsets.UTF_8) to URLDecoder.decode(value, Charsets.UTF_8)
            }

    @Test
    fun pingNeedsNoTokenAndStatusCarriesToken() = runBlocking {
        FakeCore { exchange ->
            when (exchange.requestURI.path) {
                "/api/ping" -> exchange.respond(200, """{"ok":true,"version":"0.16.1.17.1"}""")
                "/api/status" -> {
                    assertEquals("GET", exchange.requestMethod)
                    assertEquals("secret-token", exchange.requestHeaders.getFirst("X-BNG-Token"))
                    exchange.respond(
                        200,
                        """{"phase":"ready","fake":true,"version":"0.16.1.17.1",""" +
                            """"user":{"uid":42,"name":"tester","vip":1,"vipLabel":"VIP"},""" +
                            """"quota":{"used":10,"total":100}}""",
                    )
                }
                else -> exchange.respond(404, """{"error":"not found"}""")
            }
        }.use { core ->
            val ping = core.api.ping()
            assertTrue(ping.ok)
            assertEquals("0.16.1.17.1", ping.version)

            val status = core.api.status()
            assertEquals(CorePhase.Ready, status.phase)
            assertTrue(status.fake)
            assertTrue(status.isReady)
            assertEquals(42L, status.user!!.uid)
            assertEquals("VIP", status.user!!.vipLabel)
            assertEquals(0.1, status.quota!!.fraction, 1e-9)
        }
    }

    @Test
    fun listAndSearchEncodeQueryAndParseFiles() = runBlocking {
        FakeCore { exchange ->
            when (exchange.requestURI.path) {
                "/api/list" -> {
                    assertEquals("secret-token", exchange.requestHeaders.getFirst("X-BNG-Token"))
                    val query = exchange.query()
                    assertEquals("/我的文件", query["dir"])
                    assertEquals("name", query["by"])
                    assertEquals("1", query["desc"])
                    exchange.respond(
                        200,
                        """{"dir":"/我的文件","files":[""" +
                            """{"name":"a.jpg","path":"/我的文件/a.jpg","isDir":false,"size":123,"fsId":9,"md5":"abc"},""" +
                            """{"name":"sub","path":"/我的文件/sub","isDir":true,"size":0,"fsId":10}]}""",
                    )
                }
                "/api/search" -> {
                    val query = exchange.query()
                    assertEquals("/我的文件", query["dir"])
                    assertEquals("a.jpg", query["q"])
                    exchange.respond(
                        200,
                        """{"files":[{"name":"a.jpg","path":"/我的文件/a.jpg","isDir":false,"size":123}],""" +
                            """"more":true,"source":"cache","indexed":5,"indexing":false,"stale":true,"crawledAt":"2026-12-25T00:00:00Z"}""",
                    )
                }
                else -> exchange.respond(404, """{"error":"not found"}""")
            }
        }.use { core ->
            val files = core.api.list("/我的文件", desc = true)
            assertEquals(2, files.size)
            assertEquals("a.jpg", files[0].name)
            assertEquals("image", files[0].kind)
            assertEquals("abc", files[0].md5)
            assertTrue(files[1].isDir)
            assertEquals("folder", files[1].kind)

            val outcome = core.api.search("/我的文件", "a.jpg")
            assertEquals(1, outcome.files.size)
            assertTrue(outcome.fromCache)
            assertTrue(outcome.more)
            assertTrue(outcome.stale)
            assertEquals(5, outcome.indexed)
            assertEquals("2026-12-25T00:00:00Z", outcome.crawledAt)
        }
    }

    @Test
    fun settingsRoundTripPatchesRawJsonAndKeepsUnknownKeys() = runBlocking {
        var patchedBody: JsonObject? = null
        FakeCore { exchange ->
            when (exchange.requestURI.path) {
                "/api/settings" -> when (exchange.requestMethod) {
                    "GET" -> exchange.respond(
                        200,
                        """{"download_dir":"/sdcard/Download","threads":4,"parallel":2,""" +
                            """"wifi_only":false,"backup":{"auto":true,"interval":30,"dest":"/备份"},"unknown_future":7}""",
                    )
                    "PATCH" -> {
                        assertEquals("secret-token", exchange.requestHeaders.getFirst("X-BNG-Token"))
                        assertTrue(
                            exchange.requestHeaders.getFirst("Content-Type").orEmpty()
                                .startsWith("application/json"),
                        )
                        patchedBody = BngJson.parseToJsonElement(exchange.readBody()) as JsonObject
                        exchange.respond(200, patchedBody.toString())
                    }
                    else -> exchange.respond(405, """{"error":"method not allowed"}""")
                }
                else -> exchange.respond(404, """{"error":"not found"}""")
            }
        }.use { core ->
            val current = core.api.settings()
            assertEquals("/sdcard/Download", current.downloadDir)
            assertEquals(4, current.threads)
            assertEquals(2, current.parallelDown)
            assertFalse(current.wifiOnly)
            assertTrue(current.autoUpdate) // 缺键读成开启，和 Flutter 一致
            assertTrue(current.backupAuto)
            assertEquals("/备份", current.backupDest)

            val next = current
                .withValue("threads", JsonPrimitive(6))
                .withValue("wifi_only", null)
            val saved = core.api.saveSettings(next)
            assertEquals(6, saved.threads)
            assertTrue(saved.wifiOnly) // 删掉键后的默认值
            assertEquals(JsonPrimitive(7), saved.raw["unknown_future"])
            assertNull(patchedBody!!["wifi_only"])
            assertEquals(JsonPrimitive(6), patchedBody!!["threads"])
            assertEquals(JsonPrimitive(7), patchedBody!!["unknown_future"])
        }
    }

    @Test
    fun transfersAndBackupParseGoShapes() = runBlocking {
        FakeCore { exchange ->
            when (exchange.requestURI.path) {
                "/api/transfers" -> exchange.respond(
                    200,
                    """{"tasks":[{"id":11,"kind":"download","state":"running","name":"a.bin",""" +
                        """"remote":"/a.bin","local":"/tmp/a.bin","size":1000,"done":250,"speed":12.5,"retries":1},""" +
                        """{"id":12,"kind":"upload","state":"failed","name":"b.bin","err":"网络错误"}],""" +
                        """"down":1,"up":0,"queued":0,"speed":12.5,"down_speed":12.5,"up_speed":0,""" +
                        """"threads":8,"upload_conns":2,"parallel_down":2,"parallel_up":1}""",
                )
                "/api/backup" -> exchange.respond(
                    200,
                    """{"running":true,"paused":false,"phase":"upload","note":"正在上传","phaseSeconds":3,""" +
                        """"progress":{"folder":"照片","file":"a.jpg","done":5,"total":10,"files":1,"uploaded":0,"skipped":0,"failed":0,"encrypted":true},""" +
                        """"files":[{"folder":"照片","file":"a.jpg","remote":"/备份/照片/a.jpg","done":5,"total":10,"speed":2.5,"encrypted":true,"state":"uploading"}],""" +
                        """"plan":9,"remaining":8,"speed":123456.5,"lastRun":"2026-12-25T00:00:00Z","uploaded":1,"skipped":2,"failed":0,"bytes":12345,""" +
                        """"lastError":"","errors":[],"conflicts":0,"nextRun":"","autoBlocked":"mobile","entries":4,"passSet":true,""" +
                        """"conflictRunId":77,"pendingConflicts":[{"folder":"/照片","local":"/照片/a.jpg","rel":"a.jpg","remote":"/备份/照片/a.jpg","localSize":5,"remoteSize":10,"localMod":"2026-12-24T00:00:00Z","remoteMod":"2026-12-25T00:00:00Z","localCreated":"2026-12-20T00:00:00Z","remoteCreated":"2026-12-21T00:00:00Z","localMd5":"0123456789abcdef0123456789abcdef","remoteMd5":"fedcba9876543210fedcba9876543210","encrypted":false}],""" +
                        """"recipients":[{"id":"k1","name":"A","email":"a@example.com"}],"signer":{"id":"k2"}}""",
                )
                "/api/backup/run" -> {
                    assertEquals("POST", exchange.requestMethod)
                    val body = BngJson.parseToJsonElement(exchange.readBody()) as JsonObject
                    assertEquals(1, body["folders"]!!.let { (it as kotlinx.serialization.json.JsonArray).size })
                    exchange.respond(200, """{"running":true,"phase":"index","progress":{"done":0,"total":0}}""")
                }
                else -> exchange.respond(404, """{"error":"not found"}""")
            }
        }.use { core ->
            val transfers = core.api.transfers()
            assertEquals(2, transfers.tasks.size)
            assertEquals(1, transfers.down)
            assertEquals(12.5, transfers.speed, 1e-9)
            assertEquals("网络错误", transfers.tasks[1].error)
            assertTrue(transfers.tasks[0].isActive)
            assertTrue(transfers.tasks[1].isFailed)
            assertFalse(transfers.tasks[1].isPending)
            assertEquals(0.25, transfers.tasks[0].progress, 1e-9)
            assertEquals(8, transfers.threads)

            val backup = core.api.backupStatus()
            assertTrue(backup.running)
            assertEquals("upload", backup.phase)
            assertEquals("照片", backup.progress.folder)
            assertTrue(backup.progress.encrypted)
            assertEquals(1, backup.files.size)
            assertEquals("a.jpg", backup.files[0].name)
            assertEquals("uploading", backup.files[0].state)
            assertEquals(9, backup.plan)
            assertEquals(8, backup.remaining)
            assertEquals(123456.5, backup.speed, 1e-9)
            assertEquals(77L, backup.conflictRunId)
            assertEquals(1, backup.pendingConflicts.size)
            val pending = backup.pendingConflicts.single()
            assertEquals("a.jpg", pending.rel)
            assertEquals("2026-12-20T00:00:00Z", pending.localCreated)
            assertEquals("2026-12-21T00:00:00Z", pending.remoteCreated)
            assertEquals("0123456789abcdef0123456789abcdef", pending.localMd5)
            assertEquals("fedcba9876543210fedcba9876543210", pending.remoteMd5)
            assertEquals(12_345L, backup.bytes)
            assertEquals("mobile", backup.autoBlocked)
            assertTrue(backup.passSet)
            assertEquals("A", backup.recipients[0].name)
            assertEquals("k2", backup.signer!!.id)

            val started = core.api.runBackup(listOf(buildJsonObject { put("local", "/照片"); put("dest", "/备份/照片") }))
            assertTrue(started.running)
            assertEquals("index", started.phase)
        }
    }

    @Test
    fun non2xxJsonErrorBecomesBngApiException() = runBlocking {
        FakeCore { exchange ->
            if (exchange.requestURI.path == "/api/status") {
                exchange.respond(403, """{"error":"forbidden"}""")
            } else {
                exchange.respond(500, "boom", "text/plain")
            }
        }.use { core ->
            val forbidden = runCatching { core.api.status() }.exceptionOrNull()
            assertTrue(forbidden is BngApiException)
            assertEquals(403, (forbidden as BngApiException).statusCode)
            assertEquals("forbidden", forbidden.message)

            val bare = runCatching { core.api.settings() }.exceptionOrNull()
            assertTrue(bare is BngApiException)
            assertEquals(500, (bare as BngApiException).statusCode)
            assertEquals("boom", bare.message)
        }
    }

    @Test
    fun malformedSuccessBodyBecomesBngApiException() = runBlocking {
        FakeCore { exchange -> exchange.respond(200, "not json") }.use { core ->
            val error = runCatching { core.api.list() }.exceptionOrNull()
            assertTrue(error is BngApiException)
            assertEquals(200, (error as BngApiException).statusCode)
            assertTrue(error.message!!.contains("JSON"))
        }
    }

    @Test
    fun connectionFailureBecomesBngApiExceptionWithZeroStatus() = runBlocking {
        var endpoint: GoCoreEndpoint? = null
        FakeCore { exchange -> exchange.respond(200, "{}") }.use { core ->
            endpoint = core.endpoint
        }
        val error = runCatching { BngApi(endpoint!!).status() }.exceptionOrNull()
        assertTrue(error is BngApiException)
        assertEquals(0, (error as BngApiException).statusCode)
        assertTrue(error.message!!.contains("无法连接本机核心"))
    }

    @Test
    fun eventsStreamsParsedFramesWithToken() = runBlocking {
        FakeCore { exchange ->
            assertEquals("/api/events", exchange.requestURI.path)
            assertEquals("secret-token", exchange.requestHeaders.getFirst("X-BNG-Token"))
            assertEquals("text/event-stream", exchange.requestHeaders.getFirst("Accept"))
            exchange.responseHeaders.set("Content-Type", "text/event-stream; charset=utf-8")
            exchange.sendResponseHeaders(200, 0)
            exchange.responseBody.use { out ->
                out.write(": keep-alive\n\n".toByteArray(Charsets.UTF_8))
                out.write(
                    "event: status\ndata: {\"phase\":\"login\",\"fake\":true,\"version\":\"1.2.3\"}\n\n"
                        .toByteArray(Charsets.UTF_8),
                )
                out.write(
                    "event: index\ndata: {\"dirs\":3,\"files\":9}\n\n"
                        .toByteArray(Charsets.UTF_8),
                )
                out.flush()
            }
        }.use { core ->
            val events = withTimeout(10_000) { core.api.events(reconnect = false).toList() }
            assertEquals(listOf("status", "index"), events.map { it.type })
            assertEquals("login", events[0].data.jsonString("phase"))
            assertTrue(events[0].data.jsonBool("fake"))
            assertEquals(3, events[1].data.jsonInt("dirs"))
            assertEquals(9, events[1].data.jsonInt("files"))
        }
    }

    @Test
    fun eventsRejectNon200InsteadOfSilentlyReconnecting() = runBlocking {
        FakeCore { exchange -> exchange.respond(403, """{"error":"forbidden"}""") }.use { core ->
            val error = runCatching {
                withTimeout(10_000) { core.api.events(reconnect = true).first() }
            }.exceptionOrNull()
            assertTrue(error is BngApiException)
            assertEquals(403, (error as BngApiException).statusCode)
            assertEquals("forbidden", error.message)
        }
    }

    @Test
    fun runBackupCarriesBackgroundFlag() = runBlocking {
        var seen = ""
        FakeCore { exchange ->
            if (exchange.requestURI.path == "/api/backup/run") {
                val body = BngJson.parseToJsonElement(exchange.readBody()) as JsonObject
                seen = (body["background"] as JsonPrimitive).content
                exchange.respond(200, """{"running":true,"phase":"index"}""")
            } else {
                exchange.respond(404, """{"error":"not found"}""")
            }
        }.use { core ->
            val status = core.api.runBackup(background = true)
            assertTrue(status.running)
            assertEquals("true", seen)
        }
    }

    @Test
    fun resolveBackupConflictsPostsRunIdAndDecisionsAndSurfacesTheGoneError() = runBlocking {
        var body: JsonObject? = null
        var gone = false
        FakeCore { exchange ->
            when (exchange.requestURI.path) {
                "/api/backup/conflicts" -> {
                    assertEquals("POST", exchange.requestMethod)
                    body = BngJson.parseToJsonElement(exchange.readBody()) as JsonObject
                    if (gone) {
                        exchange.respond(400, """{"error":"这次备份已经没有在等待选择"}""")
                    } else {
                        exchange.respond(200, """{"ok":true}""")
                    }
                }
                else -> exchange.respond(404, """{"error":"not found"}""")
            }
        }.use { core ->
            val result = core.api.resolveBackupConflicts(42L, listOf(0, 1, 2))
            assertTrue(result.ok)
            assertEquals("42", (body!!["runId"] as JsonPrimitive).content)
            assertEquals(
                listOf(0, 1, 2),
                (body!!["decisions"] as JsonArray).map { (it as JsonPrimitive).content.toInt() },
            )

            // A finished run answers 400 with Go's wording; the ViewModel swallows
            // exactly this message and clears the restored batch.
            gone = true
            val error = runCatching { core.api.resolveBackupConflicts(42L, listOf(1)) }.exceptionOrNull()
            assertTrue("expected BngApiException, got $error", error is BngApiException)
            assertEquals(400, (error as BngApiException).statusCode)
            assertTrue(error.message.orEmpty().contains("这次备份已经没有在等待选择"))
        }
    }

    @Test
    fun mediaUrlMatchesEndpoint() {
        val api = BngApi(GoCoreEndpoint(port = 4321, token = "t"))
        val url = api.mediaUrl("/api/thumb", mapOf("path" to "/a b.png"))
        assertTrue(url.startsWith("http://127.0.0.1:4321/api/thumb?"))
        assertTrue(url.contains("token=t"))
        assertTrue(url.contains("path="))
    }

    @Test
    fun generateBackupKeyForwardsAlgorithmWithPqcDefault() = runBlocking {
        val bodies = mutableListOf<JsonObject>()
        FakeCore { exchange ->
            if (exchange.requestURI.path == "/api/backup/keys/generate") {
                assertEquals("POST", exchange.requestMethod)
                bodies += BngJson.parseToJsonElement(exchange.readBody()) as JsonObject
                exchange.respond(200, """{"public":"-----BEGIN PGP PUBLIC KEY BLOCK-----","status":{}}""")
            } else {
                exchange.respond(404, """{"error":"not found"}""")
            }
        }.use { core ->
            // No algorithm argument: the default profile must still be sent.
            core.api.generateBackupKey("昵称", "a@example.com", "secret-pass")
            core.api.generateBackupKey("昵称", "a@example.com", "secret-pass", "rsa3072")
        }
        assertEquals(2, bodies.size)
        assertEquals("pqc", (bodies[0]["algorithm"] as JsonPrimitive).content)
        assertEquals("rsa3072", (bodies[1]["algorithm"] as JsonPrimitive).content)
        assertEquals("昵称", (bodies[0]["name"] as JsonPrimitive).content)
        assertEquals("a@example.com", (bodies[0]["email"] as JsonPrimitive).content)
    }

    @Test
    fun signingKeyEndpointsUseFullFingerprintAndParseSignerList() = runBlocking {
        val fingerprint = "0123456789ABCDEF0123456789ABCDEF01234567"
        val importBodies = mutableListOf<JsonObject>()
        val managementBodies = mutableMapOf<String, JsonObject>()
        val statusJson =
            """
            {
              "signers": [{
                "id": "01234567",
                "fingerprint": "$fingerprint",
                "name": "Alice",
                "email": "alice@example.com",
                "label": "工作密钥",
                "trusted": true,
                "canSign": true,
                "selected": true
              }],
              "signer": {
                "id": "01234567",
                "fingerprint": "$fingerprint",
                "name": "Alice",
                "email": "alice@example.com",
                "label": "工作密钥",
                "trusted": true,
                "canSign": true,
                "selected": true
              }
            }
            """.trimIndent()

        FakeCore { exchange ->
            val body = BngJson.parseToJsonElement(exchange.readBody()) as JsonObject
            val recognized = when (exchange.requestURI.path) {
                "/api/backup/keys/import" -> {
                    assertEquals("POST", exchange.requestMethod)
                    importBodies += body
                    true
                }
                "/api/backup/keys/select",
                "/api/backup/keys/label",
                "/api/backup/keys/trust",
                "/api/backup/keys/remove",
                -> {
                    assertEquals("POST", exchange.requestMethod)
                    managementBodies[exchange.requestURI.path] = body
                    true
                }
                else -> false
            }
            if (recognized) {
                exchange.respond(200, statusJson)
            } else {
                exchange.respond(404, """{"error":"not found"}""")
            }
        }.use { core ->
            val imported = core.api.importBackupKey(
                "signer",
                "-----BEGIN PGP PRIVATE KEY BLOCK-----",
                "secret-pass",
                "工作密钥",
            )
            core.api.importBackupKey(
                "signer",
                "-----BEGIN PGP PRIVATE KEY BLOCK-----",
                "secret-pass",
            )
            core.api.selectBackupKey(fingerprint)
            core.api.labelBackupKey(fingerprint, "工作密钥")
            core.api.trustBackupKey(fingerprint, false)
            core.api.removeBackupKey("signer", fingerprint)

            assertEquals("工作密钥", imported.signers.single().label)
            assertTrue(imported.signers.single().selected)
            assertEquals(fingerprint, imported.signer?.fingerprint)
        }

        assertEquals(2, importBodies.size)
        assertEquals("signer", (importBodies[0]["kind"] as JsonPrimitive).content)
        assertEquals("工作密钥", (importBodies[0]["label"] as JsonPrimitive).content)
        assertNull(importBodies[1]["label"])

        val select = managementBodies.getValue("/api/backup/keys/select")
        val label = managementBodies.getValue("/api/backup/keys/label")
        val trust = managementBodies.getValue("/api/backup/keys/trust")
        val remove = managementBodies.getValue("/api/backup/keys/remove")
        assertEquals(fingerprint, (select["id"] as JsonPrimitive).content)
        assertEquals(fingerprint, (label["id"] as JsonPrimitive).content)
        assertEquals("工作密钥", (label["label"] as JsonPrimitive).content)
        assertEquals(fingerprint, (trust["id"] as JsonPrimitive).content)
        assertEquals("false", (trust["trusted"] as JsonPrimitive).content)
        assertEquals("signer", (remove["kind"] as JsonPrimitive).content)
        assertEquals(fingerprint, (remove["id"] as JsonPrimitive).content)
    }
}
