package com.pengstem.baidunetgo.data

import java.io.IOException
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * JVM tests for [GoSettingsStore]: the GET→merge→PATCH save, and the
 * non-fatal degradation when the Go core is unavailable or its call fails.
 * A fake transport stands in for the HTTP client, so no `.so` is loaded.
 */
class GoSettingsStoreTest {

    private val json = Json { ignoreUnknownKeys = true }

    private class FakeTransport(
        var document: JsonObject = JsonObject(emptyMap()),
        var failRead: Boolean = false,
        var failWrite: Boolean = false,
    ) : GoSettingsTransport {
        var reads = 0
        var writes = 0
        var lastWritten: JsonObject? = null

        override suspend fun read(): JsonObject {
            reads++
            if (failRead) throw IOException("无法连接本机核心")
            return document
        }

        override suspend fun write(settings: JsonObject): JsonObject {
            writes++
            if (failWrite) throw IOException("无法连接本机核心")
            lastWritten = settings
            document = settings
            return settings
        }
    }

    private fun parse(text: String): JsonObject = json.parseToJsonElement(text).jsonObject

    @Test
    fun loadMapsTheGoDocument() = runBlocking {
        val transport = FakeTransport(
            parse(
                """
                {
                  "wifi_only": false,
                  "theme": "dark",
                  "threads": 8,
                  "parallel": 3,
                  "parallel_upload": 4,
                  "backup": {
                    "auto": true,
                    "dest": "/我的备份",
                    "interval": 60,
                    "encrypt": true,
                    "encrypt_mode": "both",
                    "saf_folders": [{"uri": "content://tree/a", "name": "相机"}]
                  }
                }
                """.trimIndent(),
            ),
        )
        val store = GoSettingsStore(transport)
        assertTrue(store.available)

        val settings = store.load()
        assertEquals("/我的备份", settings.dest)
        assertTrue(settings.autoFolder)
        assertTrue(settings.autoAlbum)
        assertEquals(60, settings.intervalMinutes)
        assertTrue(settings.folderEncrypt)
        assertTrue(settings.albumEncrypt)
        assertEquals(ThemeMode.Dark, settings.theme)
        assertFalse(settings.wifiOnly)
        assertEquals("parallel_upload wins over parallel", 4, settings.concurrency)
        assertEquals(1, settings.folders.size)
        assertEquals("content://tree/a", settings.folders[0].uri)
        assertEquals(1, transport.reads)
        assertEquals(0, transport.writes)
    }

    @Test
    fun saveReadsTheBaseMergesAndWritesTheWholeDocument() = runBlocking {
        val controller = FakeTransport(
            parse(
                """
                {
                  "download_dir": "/storage/emulated/0/Download",
                  "future_top": {"keep": true},
                  "theme": "system",
                  "backup": {
                    "dest": "/旧备份",
                    "interval": 15,
                    "album_encrypt": {"7": false, "42": true},
                    "album_dest": {"42": "/旧相册"},
                    "folders": [{"local": "/staged/相机", "remote": "相机"}],
                    "future_backup": "keep me"
                  }
                }
                """.trimIndent(),
            ),
        )
        val store = GoSettingsStore(controller)
        val next = AppSettings(
            dest = "/新备份",
            albumDest = "/新相册",
            autoFolder = true,
            autoAlbum = false,
            intervalMinutes = 360,
            folderEncrypt = true,
            albumEncrypt = false,
            folders = listOf(FolderEntry(uri = "content://tree/a", name = "相机", dir = "/新备份/照片")),
            wifiOnly = false,
            concurrency = 3,
            // download_dir is a mapped Kotlin field now (not an unknown key),
            // so the settings under test name the base document's directory.
            downloadDir = "/storage/emulated/0/Download",
            theme = ThemeMode.Dark,
            selectedAlbums = setOf(42L),
            notificationAsked = true,
            encryptMode = EncryptMode.Keys,
            sign = true,
            autoCheckUpdates = false,
            ignoredVersionCode = 804,
            launcherIcon = LauncherIcon.Svip,
            encryptedFolders = setOf("content://tree/a"),
            encryptedAlbums = setOf(42L),
        )

        assertTrue("save should succeed against the fake core", store.save(next))
        assertEquals(1, controller.reads)
        assertEquals(1, controller.writes)
        val written = controller.lastWritten ?: error("save wrote nothing")

        // Flutter fields and Go/Kotlin unknown keys are kept.
        assertEquals("/storage/emulated/0/Download", written["download_dir"]!!.jsonPrimitive.content)
        assertNotNull(written["future_top"])
        val backup = written["backup"]!!.jsonObject
        assertNotNull(backup["album_encrypt"])
        assertNotNull(backup["album_dest"])
        assertNotNull(backup["folders"])
        assertEquals("keep me", backup["future_backup"]!!.jsonPrimitive.content)

        // Unknown keys are not just kept, the new Kotlin values are there too:
        // decoding what was written gives back exactly the saved settings, and
        // the next load reads it from the core.
        assertEquals(next, SettingsMapper.decode(written))
        assertEquals(next, store.load())
        assertEquals(2, controller.reads)
    }

    @Test
    fun failedReadFallsBackToDefaultsAndSaveDoesNotWrite() = runBlocking {
        val controller = FakeTransport(failRead = true)
        val store = GoSettingsStore(controller)

        assertEquals("a failed read must not throw", AppSettings(), store.load())
        assertFalse("save cannot work without reading the base document", store.save(AppSettings(dest = "/新备份")))
        assertEquals(0, controller.writes)
        assertNull(controller.lastWritten)
    }

    @Test
    fun failedWriteReturnsFalseAndKeepsTheCoreDocument() = runBlocking {
        val original = parse("""{"backup":{"dest":"/旧备份"}}""")
        val controller = FakeTransport(document = original, failWrite = true)
        val store = GoSettingsStore(controller)

        assertFalse(store.save(AppSettings(dest = "/新备份")))
        assertEquals(1, controller.writes)
        assertEquals("the core's document must be left as it was", original, controller.document)
        assertEquals("/旧备份", store.load().dest)
    }

    @Test
    fun unavailableCoreUsesDefaultsAndWritesNothing() = runBlocking {
        val store = GoSettingsStore(null as com.pengstem.baidunetgo.goapi.BngApi?)
        assertFalse(store.available)
        assertEquals(AppSettings(), store.load())
        assertFalse(store.save(AppSettings(dest = "/新备份")))
    }

    @Test
    fun launcherIconPresenceDistinguishesMissingKeyFromExplicitChoice() = runBlocking {
        val missing = GoSettingsStore(FakeTransport(parse("""{"theme":"dark"}""")))
        assertEquals(false, missing.hasExplicitLauncherIcon())

        val explicit = GoSettingsStore(
            FakeTransport(parse("""{"theme":"dark","launcher_icon":"svip"}""")),
        )
        assertEquals(true, explicit.hasExplicitLauncherIcon())

        val broken = GoSettingsStore(FakeTransport(failRead = true))
        assertNull(broken.hasExplicitLauncherIcon())

        val unavailable = GoSettingsStore(null as com.pengstem.baidunetgo.goapi.BngApi?)
        assertNull(unavailable.hasExplicitLauncherIcon())
    }
}
