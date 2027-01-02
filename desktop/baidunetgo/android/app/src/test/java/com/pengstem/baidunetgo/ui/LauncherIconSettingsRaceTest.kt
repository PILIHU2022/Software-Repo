package com.pengstem.baidunetgo.ui

import android.os.Looper
import androidx.test.core.app.ApplicationProvider
import com.pengstem.baidunetgo.BaiduNetGoApplication
import com.pengstem.baidunetgo.data.AppContainer
import com.pengstem.baidunetgo.data.GoSettingsStore
import com.pengstem.baidunetgo.data.GoSettingsTransport
import com.pengstem.baidunetgo.data.LauncherIcon
import com.pengstem.baidunetgo.data.LauncherIcons
import com.pengstem.baidunetgo.data.ThemeMode
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicReference
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.jsonObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

/**
 * End-to-end check for the settings write queue with the real [AppViewModel]
 * and a fake [GoSettingsTransport] whose next write can be held open:
 *
 * a theme edit queues a settings snapshot with the old launcher_icon; the
 * user then switches to Svip while that save is still in flight; a later
 * queued snapshot still carries Classic. Consuming it must not write the old
 * launcher_icon back after the switch.
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [33])
class LauncherIconSettingsRaceTest {

    private lateinit var transport: FakeSettingsTransport
    private lateinit var originalSettingsStore: GoSettingsStore
    private lateinit var viewModel: AppViewModel

    private val application: BaiduNetGoApplication
        get() = ApplicationProvider.getApplicationContext()

    @Before
    fun setUp() {
        val container = application.container
        originalSettingsStore = container.goSettings
        transport = FakeSettingsTransport(
            Json.parseToJsonElement("""{"launcher_icon":"classic","theme":"system"}""").jsonObject,
        )
        installSettingsStore(GoSettingsStore(transport))
        viewModel = AppViewModel(application)
        await("bootstrap to finish") { !viewModel.uiState.value.booting }
        assertEquals(LauncherIcon.Classic, viewModel.uiState.value.settings.launcherIcon)
    }

    @After
    fun tearDown() {
        installSettingsStore(originalSettingsStore)
    }

    @Test
    fun queuedSnapshotCannotWriteTheOldLauncherIconAfterTheSwitch() {
        val before = transport.writes.size
        val gate = transport.gateNextWrite()

        // Snapshot A: a theme edit queued before the icon switch. Its save is
        // held open inside the fake transport.
        viewModel.setTheme(ThemeMode.Dark)
        assertTrue("the slow save reaches the transport", gate.entered.await(10, TimeUnit.SECONDS))

        // Snapshot B: another settings edit queued while A is in flight, still
        // carrying the pre-switch Classic icon.
        viewModel.setTheme(ThemeMode.Light)

        // The switch must not be undone by B when the queue drains.
        viewModel.setLauncherIcon(LauncherIcon.Svip)
        // Let the switch reach its lock/save point while A is still held.
        repeat(20) {
            idleMain()
            Thread.sleep(10)
        }
        gate.release.countDown()

        await("the queued saves to land") { transport.writes.size >= before + 3 }
        repeat(10) {
            idleMain()
            Thread.sleep(10)
        }

        assertEquals("svip", transport.storedString("launcher_icon"))
        assertEquals("light", transport.storedString("theme"))
        assertEquals(LauncherIcon.Svip, LauncherIcons.active(application))
        assertEquals(LauncherIcon.Svip, viewModel.uiState.value.settings.launcherIcon)
    }

    // ---------------------------------------------------------------- helpers

    private fun installSettingsStore(store: GoSettingsStore) {
        val field = AppContainer::class.java.getDeclaredField("goSettings")
        field.isAccessible = true
        field.set(application.container, store)
    }

    private fun idleMain() {
        shadowOf(Looper.getMainLooper()).idle()
    }

    private fun await(what: String, timeoutMs: Long = 10_000, condition: () -> Boolean) {
        val deadline = System.currentTimeMillis() + timeoutMs
        while (true) {
            idleMain()
            if (condition()) return
            if (System.currentTimeMillis() > deadline) {
                throw AssertionError(
                    "timed out waiting for $what; writes=${transport.writes.size} " +
                        "settings=${transport.stored()}",
                )
            }
            Thread.sleep(10)
        }
    }

    /**
     * A slow settings core: [read] returns the current document and [write]
     * records the PATCHed document, optionally held open by [gateNextWrite].
     */
    private class FakeSettingsTransport(initial: JsonObject) : GoSettingsTransport {
        private val lock = Any()
        private var stored: JsonObject = initial
        private val gate = AtomicReference<WriteGate?>()
        val writes = CopyOnWriteArrayList<JsonObject>()

        class WriteGate {
            val entered = CountDownLatch(1)
            val release = CountDownLatch(1)
        }

        fun gateNextWrite(): WriteGate = WriteGate().also { gate.set(it) }

        fun stored(): JsonObject = synchronized(lock) { stored }

        fun storedString(key: String): String? =
            (stored()[key] as? JsonPrimitive)?.content

        override suspend fun read(): JsonObject = stored()

        override suspend fun write(settings: JsonObject): JsonObject {
            gate.getAndSet(null)?.let { held ->
                held.entered.countDown()
                held.release.await(10, TimeUnit.SECONDS)
            }
            synchronized(lock) { stored = settings }
            writes += settings
            return settings
        }
    }
}
