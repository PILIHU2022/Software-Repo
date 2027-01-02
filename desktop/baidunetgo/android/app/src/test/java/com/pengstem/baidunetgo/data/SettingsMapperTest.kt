package com.pengstem.baidunetgo.data

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonNull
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
 * JVM tests for [SettingsMapper]: the bridge between the Kotlin [AppSettings]
 * and the Go core's shared settings.json. Pure JSON, no Android APIs.
 */
class SettingsMapperTest {

    private val json = Json { ignoreUnknownKeys = true }

    private fun parse(text: String): JsonObject = json.parseToJsonElement(text).jsonObject

    private fun JsonObject.obj(key: String): JsonObject = this[key] as JsonObject

    private fun JsonObject.text(key: String): String = (this[key] as JsonPrimitive).content

    // ---- reading a Flutter profile --------------------------------------

    @Test
    fun decodeFlutterProfileRestoresKotlinFields() {
        // The shape the current Flutter APK writes: its own keys, per-album
        // maps and staged local paths in backup.folders.
        val raw = parse(
            """
            {
              "download_dir": "/storage/emulated/0/Download",
              "download_tree_uri": "content://com.android.externalstorage.documents/tree/primary%3ADownload",
              "threads": 8,
              "parallel": 3,
              "parallel_upload": 4,
              "wifi_only": false,
              "lowest_on_cellular": false,
              "no_backup_on_power_save": false,
              "auto_update": false,
              "theme": "dark",
              "future_top": {"keep": true},
              "backup": {
                "auto": true,
                "dest": "/我的备份",
                "interval": 60,
                "encrypt": true,
                "encrypt_mode": "both",
                "sign": true,
                "folders": [
                  {"local": "/data/user/0/com.pengstem.baidunetgo/files/saf/abc/相机", "remote": "相机", "dest": "/我的备份/相机", "encrypt": false},
                  {"local": "/data/user/0/com.pengstem.baidunetgo/files/saf/def/文档"},
                  {"local": "/data/user/0/com.pengstem.baidunetgo/files/saf/ghi/下载"}
                ],
                "album_encrypt": {"7": false, "42": true},
                "album_dest": {"42": "/我的备份/旧照片"},
                "future_backup": "keep me"
              }
            }
            """.trimIndent(),
        )
        val settings = SettingsMapper.decode(raw)

        assertEquals("/我的备份", settings.dest)
        assertNull(settings.albumDest)
        assertTrue(settings.autoFolder)
        assertTrue("auto_album is absent in a Flutter profile, so the Kotlin default is on", settings.autoAlbum)
        assertEquals(60, settings.intervalMinutes)
        assertTrue(settings.folderEncrypt)
        assertTrue("albumEncrypt follows Flutter's 加密备份 when its own key is absent", settings.albumEncrypt)
        assertEquals(3, settings.folders.size)
        assertEquals(
            "/data/user/0/com.pengstem.baidunetgo/files/saf/abc/相机",
            settings.folders[0].uri,
        )
        assertEquals("相机", settings.folders[0].name)
        assertEquals("/我的备份/相机", settings.folders[0].dir)
        assertEquals("文档", settings.folders[1].name)
        assertNull(settings.folders[1].dir)
        assertEquals("下载", settings.folders[2].name)
        assertFalse(settings.wifiOnly)
        assertEquals("parallel_upload wins over parallel", 4, settings.concurrency)
        // The transfer / download / network keys the Flutter profile carries
        // map as well; parallel_download is absent, so it stays on Go's fallback.
        assertEquals("/storage/emulated/0/Download", settings.downloadDir)
        assertEquals(
            "content://com.android.externalstorage.documents/tree/primary%3ADownload",
            settings.downloadTreeUri,
        )
        assertEquals("", settings.downloadTreeName)
        assertEquals(8, settings.threads)
        assertEquals(0, settings.parallelDown)
        assertEquals(0, settings.upload)
        assertEquals(0, settings.downLimit)
        assertEquals(0, settings.upLimit)
        assertFalse(settings.lowestOnCellular)
        assertFalse(settings.noBackupOnPowerSave)
        assertEquals("", settings.accentColor)
        assertEquals("", settings.updateUrl)
        assertEquals(ThemeMode.Dark, settings.theme)
        assertTrue(settings.selectedAlbums.isEmpty())
        assertFalse(settings.notificationAsked)
        assertEquals(EncryptMode.Both, settings.encryptMode)
        assertTrue(settings.sign)
        assertTrue("auto_check_updates is absent, so the Kotlin default is on", settings.autoCheckUpdates)
        assertEquals(0, settings.ignoredVersionCode)
        assertEquals(LauncherIcon.Classic, settings.launcherIcon)

        // Flutter's per-folder encrypt flags: 加密备份 is on, 相机 opts out,
        // the other two follow the global switch. The Kotlin model keeps the
        // effective result: folderEncrypt on, scope = the two encrypted trees.
        assertEquals(setOf(settings.folders[1].uri, settings.folders[2].uri), settings.encryptedFolders)
        assertNull("Flutter has no per-album scope array in this profile", settings.encryptedAlbums)
        assertEquals(mapOf(7L to false, 42L to true), settings.albumEncryptOverrides)
        assertEquals(mapOf(42L to "/我的备份/旧照片"), settings.albumDestOverrides)
    }

    @Test
    fun decodeMissingOrMalformedValuesUsesKotlinDefaults() {
        assertEquals(AppSettings(), SettingsMapper.decode(JsonObject(emptyMap())))
        assertEquals(AppSettings(), SettingsMapper.decode(parse("{}")))
        val malformed = parse(
            """
            {
              "theme": "neon",
              "wifi_only": "maybe",
              "parallel_upload": "many",
              "threads": "many",
              "parallel_download": "many",
              "upload": "many",
              "down_limit": "fast",
              "up_limit": "fast",
              "lowest_on_cellular": "maybe",
              "no_backup_on_power_save": "maybe",
              "download_dir": {},
              "download_tree_uri": [],
              "download_tree_name": null,
              "accent_color": {},
              "update_url": [],
              "backup": {
                "auto": "yes",
                "auto_album": "no",
                "interval": "soon",
                "encrypt": "on",
                "encrypt_mode": "xor",
                "sign": "sure",
                "folders": "not-a-list",
                "saf_folders": {"uri": "not-a-list"},
                "selected_albums": [1, "2", "x", null],
                "encrypted_albums": "not-a-list",
                "dest": ""
              }
            }
            """.trimIndent(),
        )
        val settings = SettingsMapper.decode(malformed)
        assertEquals(AppSettings.DEFAULT_DEST, settings.dest)
        assertEquals(ThemeMode.System, settings.theme)
        assertTrue(settings.wifiOnly)
        assertEquals(2, settings.concurrency)
        assertEquals(0, settings.threads)
        assertEquals(0, settings.parallelDown)
        assertEquals(0, settings.upload)
        assertEquals(0, settings.downLimit)
        assertEquals(0, settings.upLimit)
        assertTrue(settings.lowestOnCellular)
        assertTrue(settings.noBackupOnPowerSave)
        assertEquals("", settings.downloadDir)
        assertEquals("", settings.downloadTreeUri)
        assertEquals("", settings.downloadTreeName)
        assertEquals("", settings.accentColor)
        assertEquals("", settings.updateUrl)
        assertFalse(settings.autoFolder)
        assertTrue(settings.autoAlbum)
        assertEquals(0, settings.intervalMinutes)
        assertFalse(settings.folderEncrypt)
        assertFalse(settings.albumEncrypt)
        assertFalse(settings.sign)
        assertEquals(EncryptMode.Passphrase, settings.encryptMode)
        assertTrue(settings.folders.isEmpty())
        assertEquals(setOf(1L, 2L), settings.selectedAlbums)
        assertNull(settings.encryptedAlbums)
        assertNull(settings.encryptedFolders)
    }

    // ---- saving: round trip, unknown keys, wire names -------------------

    @Test
    fun encodeRoundTripsEveryKotlinFieldOnTopOfTheBaseDocument() {
        val base = parse(
            """
            {
              "download_dir": "/storage/emulated/0/Download",
              "download_tree_uri": "content://tree/old",
              "download_tree_name": "旧下载",
              "threads": 8,
              "parallel": 3,
              "parallel_download": 2,
              "upload": 2,
              "down_limit": 1,
              "up_limit": 1,
              "wifi_only": true,
              "lowest_on_cellular": true,
              "no_backup_on_power_save": true,
              "accent_color": "#5B8DEF",
              "update_url": "https://old.example/update.json",
              "theme": "system",
              "auto_update": false,
              "future_top": {"keep": true},
              "backup": {
                "auto": false,
                "dest": "/old",
                "interval": 15,
                "parallel": 6,
                "threads": 8,
                "encrypt": false,
                "encrypt_mode": "passphrase",
                "sign": false,
                "folders": [{"local": "/staged/相机", "remote": "相机"}],
                "album_encrypt": {"7": false, "42": true},
                "album_dest": {"42": "/旧相册"},
                "future_backup": "keep me"
              }
            }
            """.trimIndent(),
        )
        val settings = AppSettings(
            dest = "/备份/手机",
            albumDest = "/照片存档",
            albumDestOverrides = mapOf(42L to "/旧相册"),
            albumEncryptOverrides = mapOf(7L to false, 42L to true),
            autoFolder = true,
            autoAlbum = false,
            intervalMinutes = 360,
            backupParallel = 6,
            backupThreads = 8,
            folderEncrypt = true,
            albumEncrypt = true,
            folders = listOf(
                FolderEntry(uri = "content://tree/a", name = "相机", dir = "/备份/照片"),
                FolderEntry(uri = "content://tree/b", name = "文档"),
            ),
            wifiOnly = false,
            concurrency = 3,
            downloadDir = "/storage/emulated/0/Download",
            downloadTreeUri = "content://tree/downloads",
            downloadTreeName = "下载",
            threads = 8,
            parallelDown = 5,
            upload = 6,
            downLimit = 10,
            upLimit = 20,
            lowestOnCellular = false,
            noBackupOnPowerSave = false,
            accentColor = "#7C5CFC",
            updateUrl = "https://example.com/baidunetgo.json",
            theme = ThemeMode.Dark,
            selectedAlbums = setOf(7L, 42L),
            notificationAsked = true,
            encryptMode = EncryptMode.Both,
            sign = true,
            autoCheckUpdates = false,
            ignoredVersionCode = 804,
            launcherIcon = LauncherIcon.Svip,
            encryptedFolders = setOf("content://tree/a"),
            encryptedAlbums = setOf(42L),
        )

        val encoded = SettingsMapper.encode(settings, base)
        val backup = encoded.obj("backup")

        // Keys the mapper does not own are copied from the base document:
        // Flutter fields and unknown keys at both levels.
        assertEquals("/storage/emulated/0/Download", encoded.text("download_dir"))
        assertEquals("8", encoded.text("threads"))
        assertEquals("3", encoded.text("parallel"))
        assertTrue(base["future_top"] == encoded["future_top"])
        assertTrue(base.obj("backup")["folders"] == backup["folders"])
        assertTrue(base.obj("backup")["album_encrypt"] == backup["album_encrypt"])
        assertTrue(base.obj("backup")["album_dest"] == backup["album_dest"])
        assertEquals("keep me", backup.text("future_backup"))
        assertEquals("false", encoded.text("auto_update"))

        // Wire names and values.
        assertEquals("dark", encoded.text("theme"))
        assertEquals("svip", encoded.text("launcher_icon"))
        assertEquals("true", encoded.text("notification_asked"))
        assertEquals("804", encoded.text("ignored_version_code"))
        assertEquals("false", encoded.text("auto_check_updates"))
        assertEquals("false", encoded.text("wifi_only"))
        assertEquals("3", encoded.text("parallel_upload"))
        assertEquals("false", encoded.text("lowest_on_cellular"))
        assertEquals("false", encoded.text("no_backup_on_power_save"))
        assertEquals("content://tree/downloads", encoded.text("download_tree_uri"))
        assertEquals("下载", encoded.text("download_tree_name"))
        assertEquals("5", encoded.text("parallel_download"))
        assertEquals("6", encoded.text("upload"))
        assertEquals("10", encoded.text("down_limit"))
        assertEquals("20", encoded.text("up_limit"))
        assertEquals("#7C5CFC", encoded.text("accent_color"))
        assertEquals("https://example.com/baidunetgo.json", encoded.text("update_url"))
        assertEquals("/备份/手机", backup.text("dest"))
        assertEquals("true", backup.text("auto"))
        assertEquals("false", backup.text("auto_album"))
        assertEquals("360", backup.text("interval"))
        assertEquals("6", backup.text("parallel"))
        assertEquals("8", backup.text("threads"))
        assertEquals("true", backup.text("encrypt"))
        assertEquals("true", backup.text("album_encrypt_default"))
        assertEquals("both", backup.text("encrypt_mode"))
        assertEquals("true", backup.text("sign"))
        assertEquals("/照片存档", backup.text("album_dest_default"))

        // The Kotlin list is authoritative: it lands in saf_folders, with the
        // per-tree encrypt flag only where the user narrowed the scope.
        val saf = backup["saf_folders"] as JsonArray
        assertEquals(2, saf.size)
        val first = saf[0] as JsonObject
        assertEquals("content://tree/a", first.text("uri"))
        assertEquals("相机", first.text("name"))
        assertEquals("/备份/照片", first.text("dest"))
        assertEquals("true", first.text("encrypt"))
        val second = saf[1] as JsonObject
        assertEquals("content://tree/b", second.text("uri"))
        assertEquals("文档", second.text("name"))
        assertNull(second["dest"])
        assertEquals("false", second.text("encrypt"))

        // Scopes are JSON arrays of numbers/strings; absent means everything.
        assertEquals(
            listOf("7", "42"),
            (backup["selected_albums"] as JsonArray).map { (it as JsonPrimitive).content },
        )
        assertEquals(
            listOf("content://tree/a"),
            (backup["encrypted_folders"] as JsonArray).map { (it as JsonPrimitive).content },
        )
        assertEquals(
            listOf("42"),
            (backup["encrypted_albums"] as JsonArray).map { (it as JsonPrimitive).content },
        )

        // And the document decodes back to exactly the same settings.
        assertEquals(settings, SettingsMapper.decode(encoded))
    }

    @Test
    fun decodePerAlbumOverridesIgnoresBadKeysAndValues() {
        val raw = parse(
            """
            {
              "backup": {
                "album_encrypt": {"7": "true", "8": "0", "x": true, "9": null, "10": "maybe", "11": "TRUE"},
                "album_dest": {"42": " /我的备份/旧照片 ", "43": "", "x": "/bad", "44": null, "45": "   "}
              }
            }
            """.trimIndent(),
        )
        val settings = SettingsMapper.decode(raw)
        assertEquals(mapOf(7L to true, 8L to false, 11L to true), settings.albumEncryptOverrides)
        assertEquals(mapOf(42L to "/我的备份/旧照片"), settings.albumDestOverrides)
    }

    @Test
    fun encodeWritesPerAlbumOverridesSortedAndClearsWithJsonNull() {
        val base = parse(
            """
            {
              "backup": {
                "album_encrypt": {"7": false, "42": true},
                "album_dest": {"42": "/旧相册"},
                "future_backup": "keep me"
              }
            }
            """.trimIndent(),
        )
        val settings = AppSettings(
            albumDestOverrides = mapOf(42L to " /b ", 7L to "/a"),
            albumEncryptOverrides = mapOf(42L to false, 7L to true),
        )
        val backup = SettingsMapper.encode(settings, base).obj("backup")
        val destMap = backup["album_dest"] as JsonObject
        assertEquals(listOf("7", "42"), destMap.keys.toList())
        assertEquals("/a", destMap.text("7"))
        assertEquals("/b", destMap.text("42"))
        val encryptMap = backup["album_encrypt"] as JsonObject
        assertEquals(listOf("7", "42"), encryptMap.keys.toList())
        assertEquals("true", encryptMap.text("7"))
        assertEquals("false", encryptMap.text("42"))
        assertEquals("keep me", backup.text("future_backup"))
        // encode/decode trim override paths, so the round-trip compares
        // against the normalised value rather than the raw " /b " input.
        assertEquals(
            settings.copy(albumDestOverrides = mapOf(7L to "/a", 42L to "/b")),
            SettingsMapper.decode(SettingsMapper.encode(settings, base)),
        )

        val cleared = SettingsMapper.encode(AppSettings(), base).obj("backup")
        assertTrue(cleared["album_dest"] is JsonNull)
        assertTrue(cleared["album_encrypt"] is JsonNull)
        assertTrue(SettingsMapper.decode(SettingsMapper.encode(AppSettings(), base)).albumDestOverrides.isEmpty())
        assertTrue(SettingsMapper.decode(SettingsMapper.encode(AppSettings(), base)).albumEncryptOverrides.isEmpty())
    }

    @Test
    fun encodeClearsNullableKeysWithJsonNull() {
        // Go's PATCH merges backup key by key, so clearing a key must send
        // JSON null; a removed key would let the old value survive.
        val base = parse(
            """
            {
              "backup": {
                "album_dest_default": "/旧相册",
                "album_dest": {"42": "/旧相册"},
                "album_encrypt": {"42": true},
                "selected_albums": [7, 42],
                "encrypted_folders": ["content://tree/a"],
                "encrypted_albums": [42],
                "folders": [{"local": "/staged/相机"}]
              }
            }
            """.trimIndent(),
        )
        val settings = AppSettings(
            albumDest = null,
            folders = emptyList(),
            selectedAlbums = emptySet(),
            encryptedFolders = null,
            encryptedAlbums = null,
        )
        val backup = SettingsMapper.encode(settings, base).obj("backup")
        for (key in listOf(
            "album_dest_default",
            "album_dest",
            "album_encrypt",
            "selected_albums",
            "encrypted_folders",
            "encrypted_albums",
        )) {
            assertTrue("$key should be JSON null to clear the old value, was ${backup[key]}", backup[key] is JsonNull)
        }
        // An empty saf_folders array is authoritative: it is not null, so a
        // decoder falls back to backup.folders only when saf_folders is absent.
        assertTrue(backup["saf_folders"] is JsonArray)
        assertTrue((backup["saf_folders"] as JsonArray).isEmpty())
        // The Flutter list is left in place (old fields are not lost).
        assertNotNull(backup["folders"])

        val decoded = SettingsMapper.decode(SettingsMapper.encode(settings, base))
        assertEquals(settings, decoded)
        // The Flutter folders are not resurrected by the empty Kotlin list.
        assertTrue(decoded.folders.isEmpty())
    }

    @Test
    fun encodeWritesEmptyScopeArraysNotAbsentOnes() {
        val settings = AppSettings(
            folderEncrypt = true,
            albumEncrypt = true,
            folders = listOf(FolderEntry(uri = "content://tree/a", name = "相机")),
            selectedAlbums = setOf(7L),
            encryptedFolders = emptySet(),
            encryptedAlbums = emptySet(),
        )
        val backup = SettingsMapper.encode(settings).obj("backup")
        assertTrue("encrypted_folders must be [] (nothing), not absent (everything)", backup["encrypted_folders"] is JsonArray)
        assertTrue((backup["encrypted_folders"] as JsonArray).isEmpty())
        assertTrue(backup["encrypted_albums"] is JsonArray)
        assertTrue((backup["encrypted_albums"] as JsonArray).isEmpty())
        // With an explicit scope, the per-tree flag says whether the tree is
        // encrypted (nothing is, for an empty scope).
        val saf = (backup["saf_folders"] as JsonArray)[0] as JsonObject
        assertEquals("false", saf.text("encrypt"))

        val decoded = SettingsMapper.decode(SettingsMapper.encode(settings))
        assertEquals(settings, decoded)
        assertEquals(emptySet<String>(), decoded.encryptedFolders)
        assertEquals(emptySet<Long>(), decoded.encryptedAlbums)
    }

    // ---- folders: saf_folders wins, Flutter fallback, empty is authoritative

    @Test
    fun safFoldersWinOverFlutterFoldersWhenPresent() {
        val raw = parse(
            """
            {
              "backup": {
                "folders": [{"local": "/staged/flutter", "remote": "旧"}],
                "saf_folders": [{"uri": "content://tree/new", "name": "新"}]
              }
            }
            """.trimIndent(),
        )
        val folders = SettingsMapper.decode(raw).folders
        assertEquals(1, folders.size)
        assertEquals("content://tree/new", folders[0].uri)
        assertEquals("新", folders[0].name)
    }

    @Test
    fun explicitEmptySafFoldersDoesNotFallBackToFlutterFolders() {
        val raw = parse(
            """
            {
              "backup": {
                "folders": [{"local": "/staged/flutter", "remote": "旧"}],
                "saf_folders": []
              }
            }
            """.trimIndent(),
        )
        assertTrue(SettingsMapper.decode(raw).folders.isEmpty())
    }

    @Test
    fun missingOrNullSafFoldersFallsBackToFlutterFolders() {
        val missing = parse("""{"backup":{"folders":[{"local":"/staged/a/相机","dest":"/备份/相机"}]}}""")
        val folders = SettingsMapper.decode(missing).folders
        assertEquals(1, folders.size)
        assertEquals("/staged/a/相机", folders[0].uri)
        assertEquals("相机", folders[0].name)
        assertEquals("/备份/相机", folders[0].dir)

        val nullValue = parse("""{"backup":{"folders":[{"local":"/staged/a/相机"}],"saf_folders":null}}""")
        assertEquals(1, SettingsMapper.decode(nullValue).folders.size)
    }

    @Test
    fun flutterFolderWithoutEncryptOverrideLeavesScopeEverything() {
        val raw = parse(
            """
            {"backup":{"encrypt":true,"folders":[{"local":"/staged/a/相机"},{"local":"/staged/b/文档"}]}}
            """.trimIndent(),
        )
        val settings = SettingsMapper.decode(raw)
        assertTrue(settings.folderEncrypt)
        assertNull("no per-tree override, so everything stays in scope", settings.encryptedFolders)
        assertTrue(settings.encryptsFolder(settings.folders[0].uri))
        assertTrue(settings.encryptsFolder(settings.folders[1].uri))
    }

    @Test
    fun flutterPerFolderOptInWithGlobalOffIsPreservedAsNarrowedScope() {
        val raw = parse(
            """
            {"backup":{"encrypt":false,"folders":[
              {"local":"/staged/a/相机","encrypt":true},
              {"local":"/staged/b/文档","encrypt":false}
            ]}}
            """.trimIndent(),
        )
        val settings = SettingsMapper.decode(raw)
        // The effective choice is what matters: 相机 encrypted, 文档 not.
        assertTrue(settings.folderEncrypt)
        assertEquals(setOf("/staged/a/相机"), settings.encryptedFolders)
        assertTrue(settings.encryptsFolder("/staged/a/相机"))
        assertFalse(settings.encryptsFolder("/staged/b/文档"))
    }

    // ---- enums, theme and concurrency -----------------------------------

    @Test
    fun enumsRoundTripAndTolerateCaseAndUnknownNames() {
        val settings = AppSettings(
            theme = ThemeMode.Light,
            encryptMode = EncryptMode.Keys,
            launcherIcon = LauncherIcon.NewYear,
        )
        val encoded = SettingsMapper.encode(settings)
        assertEquals("light", encoded.text("theme"))
        assertEquals("keys", encoded.obj("backup").text("encrypt_mode"))
        assertEquals("newyear", encoded.text("launcher_icon"))
        assertEquals(settings, SettingsMapper.decode(encoded))

        assertEquals(
            ThemeMode.Light,
            SettingsMapper.decode(parse("""{"theme":"Light"}""")).theme,
        )
        assertEquals(
            ThemeMode.System,
            SettingsMapper.decode(parse("""{"theme":"system"}""")).theme,
        )
        assertEquals(
            ThemeMode.Dark,
            SettingsMapper.decode(parse("""{"theme":"DARK"}""")).theme,
        )
        assertEquals(
            ThemeMode.System,
            SettingsMapper.decode(parse("""{"theme":"amoled"}""")).theme,
        )
        assertEquals(
            EncryptMode.Passphrase,
            SettingsMapper.decode(parse("""{"backup":{"encrypt_mode":"passphrase"}}""")).encryptMode,
        )
        assertEquals(
            EncryptMode.Keys,
            SettingsMapper.decode(parse("""{"backup":{"encrypt_mode":"Keys"}}""")).encryptMode,
        )
        assertEquals(
            EncryptMode.Passphrase,
            SettingsMapper.decode(parse("""{"backup":{"encrypt_mode":"xor"}}""")).encryptMode,
        )
        assertEquals(
            LauncherIcon.NewYear,
            SettingsMapper.decode(parse("""{"launcher_icon":"new_year"}""")).launcherIcon,
        )
        assertEquals(
            LauncherIcon.Svip,
            SettingsMapper.decode(parse("""{"launcher_icon":"Svip"}""")).launcherIcon,
        )
        assertEquals(
            LauncherIcon.Classic,
            SettingsMapper.decode(parse("""{"launcher_icon":"no-such-icon"}""")).launcherIcon,
        )
    }

    @Test
    fun concurrencyPrefersParallelUploadThenParallelAndClamps() {
        assertEquals(3, SettingsMapper.decode(parse("""{"parallel":3}""")).concurrency)
        assertEquals(4, SettingsMapper.decode(parse("""{"parallel_upload":4,"parallel":3}""")).concurrency)
        assertEquals(3, SettingsMapper.decode(parse("""{"parallel_upload":0,"parallel":3}""")).concurrency)
        assertEquals(2, SettingsMapper.decode(parse("""{}""")).concurrency)
        assertEquals(4, SettingsMapper.decode(parse("""{"parallel_upload":9}""")).concurrency)
        // Non-positive values mean "unset" (Go's *OrDefault fallback), so the
        // Kotlin default 2 is used rather than being clamped to 1.
        assertEquals(2, SettingsMapper.decode(parse("""{"parallel":-1,"parallel_upload":-2}""")).concurrency)
    }

    // ---- backup parallel / threads (backup.parallel / backup.threads) ----

    @Test
    fun backupParallelAndThreadsMapBothWaysWithGoDefaultsAndCaps() {
        // Missing keys mean the Go defaults: 2 files at once, 4 connections.
        val defaults = SettingsMapper.decode(parse("""{"backup":{}}"""))
        assertEquals(2, defaults.backupParallel)
        assertEquals(4, defaults.backupThreads)
        // They are independent of the manual-transfer keys: top-level parallel,
        // parallel_upload and threads do not feed them.
        assertEquals(2, AppSettings().backupParallel)
        assertEquals(4, AppSettings().backupThreads)
        assertEquals(2, SettingsMapper.decode(parse("""{"parallel":9,"threads":12}""")).backupParallel)
        assertEquals(4, SettingsMapper.decode(parse("""{"parallel":9,"threads":12}""")).backupThreads)

        // Explicit values round-trip, and 12 is legal: the old 4-file cap of
        // the transfer concurrency must not clamp the backup values.
        val raw = parse("""{"backup":{"parallel":12,"threads":16,"future_backup":"keep me"}}""")
        val decoded = SettingsMapper.decode(raw)
        assertEquals(12, decoded.backupParallel)
        assertEquals(16, decoded.backupThreads)
        val written = SettingsMapper.encode(decoded, raw).obj("backup")
        assertEquals("12", written.text("parallel"))
        assertEquals("16", written.text("threads"))
        assertEquals("keep me", written.text("future_backup"))
        assertEquals(decoded, SettingsMapper.decode(SettingsMapper.encode(decoded, raw)))

        // 0 and negative values mean "follow the Go default", as Go's
        // *OrDefault helpers do; values above 16 are capped at 16.
        val zeros = SettingsMapper.decode(parse("""{"backup":{"parallel":0,"threads":0}}"""))
        assertEquals(2, zeros.backupParallel)
        assertEquals(4, zeros.backupThreads)
        val negative = SettingsMapper.decode(parse("""{"backup":{"parallel":-4,"threads":-1}}"""))
        assertEquals(2, negative.backupParallel)
        assertEquals(4, negative.backupThreads)
        val huge = SettingsMapper.decode(parse("""{"backup":{"parallel":99,"threads":120}}"""))
        assertEquals(16, huge.backupParallel)
        assertEquals(16, huge.backupThreads)

        // Encoding clamps out-of-range values too, so a hand-built AppSettings
        // can never write a value Go would reject or clamp differently.
        val clamped = SettingsMapper.encode(
            AppSettings(backupParallel = 99, backupThreads = -3),
        ).obj("backup")
        assertEquals("16", clamped.text("parallel"))
        assertEquals("4", clamped.text("threads"))

        // And switching back to the default writes the concrete number, not an
        // absent key, so the PATCH replaces a previous 12 instead of keeping it.
        val back = SettingsMapper.encode(AppSettings(), raw).obj("backup")
        assertEquals("2", back.text("parallel"))
        assertEquals("4", back.text("threads"))
    }

    // ---- transfer / download / network / appearance / update ------------

    @Test
    fun transferDownloadNetworkAppearanceAndUpdateFieldsRoundTrip() {
        val raw = parse(
            """
            {
              "download_dir": "/data/user/0/com.pengstem.baidunetgo/files/downloads",
              "download_tree_uri": "content://tree/downloads",
              "download_tree_name": "下载",
              "threads": 12,
              "parallel_download": 6,
              "upload": 3,
              "down_limit": 8,
              "up_limit": 4,
              "lowest_on_cellular": false,
              "no_backup_on_power_save": false,
              "accent_color": "#7C5CFC",
              "update_url": "https://example.com/baidunetgo.json"
            }
            """.trimIndent(),
        )
        val decoded = SettingsMapper.decode(raw)
        assertEquals("/data/user/0/com.pengstem.baidunetgo/files/downloads", decoded.downloadDir)
        assertEquals("content://tree/downloads", decoded.downloadTreeUri)
        assertEquals("下载", decoded.downloadTreeName)
        assertEquals(12, decoded.threads)
        assertEquals(6, decoded.parallelDown)
        assertEquals(3, decoded.upload)
        assertEquals(8, decoded.downLimit)
        assertEquals(4, decoded.upLimit)
        assertFalse(decoded.lowestOnCellular)
        assertFalse(decoded.noBackupOnPowerSave)
        assertEquals("#7C5CFC", decoded.accentColor)
        assertEquals("https://example.com/baidunetgo.json", decoded.updateUrl)

        // Encoding on top of the same document and from scratch both round-trip.
        assertEquals(decoded, SettingsMapper.decode(SettingsMapper.encode(decoded, raw)))
        assertEquals(decoded, SettingsMapper.decode(SettingsMapper.encode(decoded)))
    }

    @Test
    fun unsetTransferDownloadNetworkAndUpdateValuesEncodeAsNullOrDefaults() {
        val base = parse(
            """
            {
              "download_dir": "/old/downloads",
              "download_tree_uri": "content://old/tree",
              "download_tree_name": "旧文件夹",
              "threads": 8,
              "parallel": 3,
              "parallel_download": 5,
              "upload": 6,
              "down_limit": 10,
              "up_limit": 20,
              "lowest_on_cellular": false,
              "no_backup_on_power_save": false,
              "accent_color": "#7C5CFC",
              "update_url": "https://old.example/update.json"
            }
            """.trimIndent(),
        )
        val encoded = SettingsMapper.encode(AppSettings(), base)
        // 0 / blank mean "unset": JSON null clears the old value so Go's
        // *OrDefault fallback applies instead of pinning today's number.
        for (key in listOf(
            "download_dir",
            "download_tree_uri",
            "download_tree_name",
            "threads",
            "parallel_download",
            "upload",
            "down_limit",
            "up_limit",
            "accent_color",
            "update_url",
        )) {
            assertTrue(
                "$key should be JSON null to clear the old value, was ${encoded[key]}",
                encoded[key] is JsonNull,
            )
        }
        // The shared Flutter key is not owned by the mapper and stays as it was.
        assertEquals("3", encoded.text("parallel"))
        // The three switches read as on by default, so they are written true.
        assertEquals("true", encoded.text("lowest_on_cellular"))
        assertEquals("true", encoded.text("no_backup_on_power_save"))
        assertEquals(AppSettings(), SettingsMapper.decode(encoded))
    }

    @Test
    fun transferAndNetworkDefaultsMatchGoAndFlutter() {
        val decoded = SettingsMapper.decode(
            parse(
                """
                {
                  "threads": 0,
                  "parallel_download": -1,
                  "upload": "many",
                  "down_limit": -5,
                  "up_limit": "fast",
                  "download_dir": "  ",
                  "accent_color": "  ",
                  "update_url": "  "
                }
                """.trimIndent(),
            ),
        )
        assertEquals(0, decoded.threads)
        assertEquals(0, decoded.parallelDown)
        assertEquals(0, decoded.upload)
        assertEquals(0, decoded.downLimit)
        assertEquals(0, decoded.upLimit)
        // Missing keys read as on, matching Go's *OrDefault helpers.
        assertTrue(decoded.lowestOnCellular)
        assertTrue(decoded.noBackupOnPowerSave)
        assertEquals("", decoded.downloadDir)
        assertEquals("", decoded.accentColor)
        assertEquals("", decoded.updateUrl)
        // parallel_download does not borrow the concurrency value: concurrency
        // has its own parallel_upload → parallel chain (tested separately).
        assertEquals(2, decoded.concurrency)
    }

    @Test
    fun accentColorAndUpdateFeedUrlHelpers() {
        assertEquals("#7C5CFC", normalizeAccentColor(" #7c5cfc "))
        assertEquals("", normalizeAccentColor("   "))
        assertNull("invalid colours are ignored, not turned into a blank choice", normalizeAccentColor("blue"))
        assertNull(normalizeAccentColor("#12345"))

        assertTrue("blank uses the built-in feed", isValidUpdateFeedUrl(""))
        assertTrue(isValidUpdateFeedUrl("   "))
        assertTrue(isValidUpdateFeedUrl("https://example.com/baidunetgo.json"))
        assertTrue(isValidUpdateFeedUrl("http://192.168.1.2:8080/update.json"))
        assertFalse("only http(s) feeds are accepted", isValidUpdateFeedUrl("ftp://example.com/feed.json"))
        assertFalse("a bare path is not a feed", isValidUpdateFeedUrl("example.com/feed.json"))
        assertFalse("a feed needs a host", isValidUpdateFeedUrl("https://"))
        assertFalse("spaces are not a valid URL", isValidUpdateFeedUrl("https://example.com/feed .json"))
    }

    @Test
    fun folderDeleteRemovedRoundTripsAndIsOmittedWhenOff() {
        val settings = AppSettings(
            folders = listOf(
                FolderEntry(uri = "content://tree/a", name = "相机", deleteRemoved = true),
                FolderEntry(uri = "content://tree/b", name = "文档"),
            ),
        )

        val encoded = SettingsMapper.encode(settings)
        val saf = (encoded.obj("backup"))["saf_folders"] as JsonArray
        val on = saf[0] as JsonObject
        val off = saf[1] as JsonObject
        // On is written as the Go field name; off is omitted like omitempty.
        assertEquals("true", on.text("delete_removed"))
        assertNull("false must not be written", off["delete_removed"])

        val decoded = SettingsMapper.decode(encoded)
        assertTrue(decoded.folders[0].deleteRemoved)
        assertFalse(decoded.folders[1].deleteRemoved)
        assertEquals(settings, decoded)
    }

    @Test
    fun folderDeleteRemovedDecodeTreatsFalseAndMissingAsOff() {
        val decoded = SettingsMapper.decode(
            parse(
                """
                {
                  "backup": {
                    "saf_folders": [
                      {"uri": "content://tree/a", "name": "相机", "delete_removed": true},
                      {"uri": "content://tree/b", "name": "文档", "delete_removed": false},
                      {"uri": "content://tree/c", "name": "下载"}
                    ]
                  }
                }
                """.trimIndent(),
            ),
        )
        assertEquals(listOf(true, false, false), decoded.folders.map { it.deleteRemoved })
    }
}
