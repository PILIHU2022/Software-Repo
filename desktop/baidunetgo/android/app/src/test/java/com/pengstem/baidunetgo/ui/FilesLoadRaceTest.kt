package com.pengstem.baidunetgo.ui

import android.app.Application
import android.content.Context
import android.os.Looper
import androidx.activity.ComponentActivity
import androidx.activity.OnBackPressedDispatcher
import androidx.compose.material3.SnackbarHostState
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.semantics.SemanticsNode
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.onRoot
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.swipeUp
import androidx.compose.ui.test.click
import androidx.test.core.app.ApplicationProvider
import com.pengstem.baidunetgo.BaiduNetGoApplication
import com.pengstem.baidunetgo.data.AppContainer
import com.pengstem.baidunetgo.data.GoCoreStatus
import com.pengstem.baidunetgo.goapi.GoCoreEndpoint
import com.pengstem.baidunetgo.ui.theme.BaiduNetGoTheme
import com.sun.net.httpserver.HttpExchange
import com.sun.net.httpserver.HttpServer
import java.net.InetSocketAddress
import java.net.URLDecoder
import java.nio.charset.StandardCharsets
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.ConcurrentLinkedQueue
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/**
 * End-to-end race checks for the 文件 browser with the real [AppViewModel] and
 * the real shell, wired to a loopback fake Go core:
 *
 *  1. 进入一个尚未加载完的子目录 → 点几下底部「文件」Tab → 返回上一级：
 *     the parent listing must return to the position it left while the slow
 *     child request is still in flight, and the late response must not
 *     overwrite the parent once it lands.
 *  2. Enter a slow folder, go back and open another folder before the slow
 *     response lands: the late response must not replace the newer folder's
 *     listing (the "slow response overwrites state.files" race).
 */
@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [33], qualifiers = "w411dp-h891dp-xhdpi")
class FilesLoadRaceTest {

    @get:Rule
    val compose = createAndroidComposeRule<ComponentActivity>()

    private lateinit var server: FakeCoreServer
    private lateinit var viewModel: AppViewModel

    private val application: BaiduNetGoApplication
        get() = ApplicationProvider.getApplicationContext()

    @Before
    fun setUp() {
        server = FakeCoreServer().also { it.start() }
        val endpoint = GoCoreEndpoint(
            port = server.port,
            token = "test-token",
            version = "test",
        )
        val container = AppContainer(application, GoCoreStatus.Running(endpoint))
        val field = BaiduNetGoApplication::class.java.getDeclaredField("container")
        field.isAccessible = true
        field.set(application, container)
        viewModel = AppViewModel(application)
    }

    @After
    fun tearDown() {
        server.stop()
    }

    // ---------------------------------------------------------------- helpers

    private fun mountApp() {
        compose.setContent {
            val state by viewModel.uiState.collectAsState()
            BaiduNetGoTheme(darkTheme = false, dynamicColor = false) {
                BaiduNetGoApp(
                    state = state,
                    vm = viewModel,
                    snackbarHostState = remember { SnackbarHostState() },
                )
            }
        }
        compose.waitForIdle()
    }

    private fun pump() {
        compose.waitForIdle()
    }

    private fun await(timeoutMs: Long = 8_000, condition: () -> Boolean) {
        val deadline = System.currentTimeMillis() + timeoutMs
        while (true) {
            pump()
            if (condition()) return
            if (System.currentTimeMillis() > deadline) {
                throw AssertionError(
                    "condition not met in ${timeoutMs}ms: path=${viewModel.uiState.value.files.path} " +
                        "loading=${viewModel.uiState.value.files.loading} " +
                        "rows=${visibleRows().map { it.first }}",
                )
            }
            Thread.sleep(20)
        }
    }

    private fun visibleRows(): List<Pair<String, Float>> {
        val out = mutableListOf<Pair<String, Float>>()
        fun walk(node: SemanticsNode) {
            val texts = node.config.getOrNull(SemanticsProperties.Text)?.map { it.text }.orEmpty()
            val bounds = node.boundsInRoot
            // The path bar's breadcrumb also shows a folder name (e.g. "Dir 11");
            // only nodes below the bar are listing rows.
            if (bounds.width > 0f && bounds.height > 0f && bounds.top > LIST_TOP) {
                texts.filter { ROW_NAME.matches(it) }.forEach { out += it to bounds.top }
            }
            node.children.forEach(::walk)
        }
        walk(compose.onRoot(useUnmergedTree = true).fetchSemanticsNode())
        return out.sortedBy { it.second }
    }

    private fun topRow(): String? = visibleRows().firstOrNull()?.first

    private fun pressBack() {
        compose.activityRule.scenario.onActivity { activity: ComponentActivity ->
            activity.onBackPressedDispatcher.onBackPressed()
        }
        pump()
    }

    private fun tapVisibleRow(name: String) {
        compose.onNodeWithText(name).performTouchInput { click() }
        pump()
    }

    /** Scrolls root until a folder row (Dir xx) is at the top; returns its name. */
    private fun scrollRootToFolderAnchor(): String {
        repeat(4) {
            compose.onRoot().performTouchInput {
                swipeUp(startY = centerY + 450f, endY = centerY - 450f, durationMillis = 400)
            }
            pump()
            val top = topRow()
            if (top != null && top.startsWith("Dir ")) return top
        }
        throw AssertionError("no folder row at the top after scrolling: ${visibleRows().map { it.first }}")
    }

    // ------------------------------------------------------------------ tests

    @Test
    fun slowChildStillLoading_tapFilesTab_thenBack_restoresParentAnchor_andLateReplyIsIgnored() {
        mountApp()
        await { viewModel.uiState.value.files.loaded && topRow() == "Dir 01" }

        val anchor = scrollRootToFolderAnchor()
        val folder = "/$anchor"
        server.gateDir(folder)

        tapVisibleRow(anchor)
        await { viewModel.uiState.value.files.path == folder && viewModel.uiState.value.files.loading }
        // The slow child's request is held open by the fake core; the page is
        // on its loading placeholder.
        assertTrue("the child is still loading", visibleRows().isEmpty())

        // 点击几下底部「文件」Tab (already selected: must be a no-op).
        repeat(5) {
            compose.onNode(hasText("文件").and(hasClickAction())).performClick()
            pump()
        }
        assertTrue(server.requested(folder))
        assertEquals(folder, viewModel.uiState.value.files.path)

        // 返回上一级 while the child is still loading.
        pressBack()
        await { viewModel.uiState.value.files.path == "/" && !viewModel.uiState.value.files.loading }
        await { topRow() == anchor }

        // The late child response must not overwrite the parent listing.
        server.release(folder)
        await { server.served(folder) }
        Thread.sleep(200)
        pump()
        assertEquals("/", viewModel.uiState.value.files.path)
        assertEquals(anchor, topRow())
        assertTrue(
            "only the root rows may show: ${visibleRows().map { it.first }}",
            visibleRows().all { it.first.startsWith("Dir ") || it.first.startsWith("File ") },
        )
    }

    @Test
    fun slowFolderReplyAfterOpeningAnotherFolder_cannotOverwriteIt() {
        mountApp()
        await { viewModel.uiState.value.files.loaded && topRow() == "Dir 01" }

        val slow = scrollRootToFolderAnchor()
        val slowFolder = "/$slow"
        server.gateDir(slowFolder)
        tapVisibleRow(slow)
        await { viewModel.uiState.value.files.path == slowFolder && viewModel.uiState.value.files.loading }

        pressBack()
        await { viewModel.uiState.value.files.path == "/" && !viewModel.uiState.value.files.loading }
        await { topRow() == slow }

        // Open the next visible folder while the slow reply is still pending.
        val next = visibleRows().map { it.first }.firstOrNull { it.startsWith("Dir ") && it != slow }
        assertNotNull("a second folder row must be visible", next)
        val nextFolder = "/$next"
        tapVisibleRow(next!!)
        await { viewModel.uiState.value.files.path == nextFolder && topRow() == "Fast 01" }

        // Now let the old folder's response land: it must not replace the newer
        // folder's listing (path and entries must both still belong to next).
        server.release(slowFolder)
        await { server.served(slowFolder) }
        Thread.sleep(200)
        pump()
        assertEquals(nextFolder, viewModel.uiState.value.files.path)
        assertEquals("Fast 01", topRow())
        assertTrue(
            "a slow reply leaked into the newer folder: ${visibleRows().map { it.first }}",
            visibleRows().all { it.first.startsWith("Fast ") },
        )
    }

    // ------------------------------------------------------------ fake core

    /**
     * Minimal loopback stand-in for the Go core: answers /api/list for root and
     * child folders (child listings can be gated), rejects the SSE stream so the
     * ViewModel's event collector stops, and answers everything else with `{}`
     * (the bootstrap treats unreadable responses as defaults).
     */
    private class FakeCoreServer {
        private val http: HttpServer = HttpServer.create(InetSocketAddress("127.0.0.1", 0), 0)
        private val gates = ConcurrentHashMap<String, CountDownLatch>()
        private val gated = ConcurrentHashMap.newKeySet<String>()
        private val requested = ConcurrentLinkedQueue<String>()
        private val served = ConcurrentLinkedQueue<String>()
        private val pool = Executors.newCachedThreadPool()

        val port: Int get() = http.address.port

        fun start() {
            http.executor = pool
            http.createContext("/api/list") { exchange -> handleList(exchange) }
            http.createContext("/") { exchange ->
                respond(exchange, 200, "{}")
            }
            http.start()
        }

        fun stop() {
            http.stop(0)
            gates.values.forEach { it.countDown() }
            pool.shutdownNow()
        }

        /** Hold the listing of [dir] open until [release] is called. */
        fun gateDir(dir: String) {
            gated += dir
            gates[dir] = CountDownLatch(1)
        }

        fun release(dir: String) {
            gates[dir]?.countDown()
        }

        fun requested(dir: String): Boolean = requested.contains(dir)

        fun served(dir: String): Boolean = served.contains(dir)

        private fun handleList(exchange: HttpExchange) {
            val dir = query(exchange, "dir") ?: "/"
            requested += dir
            gates[dir]?.await(6, TimeUnit.SECONDS)
            val files = when {
                dir == "/" -> buildList {
                    (1..20).forEach { i ->
                        val name = "Dir " + i.toString().padStart(2, '0')
                        add(entry(name, dir, true, 1_000L + i))
                    }
                    (1..5).forEach { i ->
                        val name = "File " + i.toString().padStart(2, '0')
                        add(entry(name, dir, false, 2_000L + i))
                    }
                }
                // A gated folder answers with "Slow" rows once released; every
                // other child folder answers at once with "Fast" rows.
                gated.contains(dir) -> (1..6).map { i ->
                    entry("Slow " + i.toString().padStart(2, '0'), dir, true, 4_000L + i)
                }
                else -> (1..6).map { i ->
                    entry("Fast " + i.toString().padStart(2, '0'), dir, true, 4_000L + i)
                }
            }
            served += dir
            respond(exchange, 200, "{\"files\":[${files.joinToString(",")}]}")
        }

        private fun entry(name: String, dir: String, isDir: Boolean, fsId: Long): String {
            val path = if (dir == "/") "/$name" else "$dir/$name"
            return "{\"name\":\"$name\",\"path\":\"$path\",\"isDir\":$isDir," +
                "\"size\":0,\"mtime\":0,\"ctime\":0,\"fsId\":$fsId}"
        }

        private fun query(exchange: HttpExchange, key: String): String? {
            val raw = exchange.requestURI.rawQuery ?: return null
            return raw.split('&').firstOrNull { it.startsWith("$key=") }
                ?.substringAfter('=')
                ?.let { URLDecoder.decode(it, StandardCharsets.UTF_8) }
        }

        private fun respond(exchange: HttpExchange, code: Int, body: String) {
            try {
                val bytes = body.toByteArray(StandardCharsets.UTF_8)
                exchange.responseHeaders.add("Content-Type", "application/json; charset=utf-8")
                exchange.sendResponseHeaders(code, bytes.size.toLong())
                exchange.responseBody.use { it.write(bytes) }
            } catch (_: Exception) {
                // The client went away (cancelled request): nothing to do.
            } finally {
                exchange.close()
            }
        }
    }

    private companion object {
        val ROW_NAME = Regex("^(Dir|File|Fast|Slow) \\d{2}$")

        /** Rows are laid out below the title and path bar (px at xhdpi). */
        const val LIST_TOP = 360f
    }
}
