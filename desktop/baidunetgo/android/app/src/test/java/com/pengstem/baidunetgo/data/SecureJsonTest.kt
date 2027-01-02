package com.pengstem.baidunetgo.data

import com.pengstem.baidunetgo.ui.AppFormat
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * JVM tests for the pure logic in `:app`: the encrypted JSON documents and the
 * netdisk path rules. They need no emulator (no Android APIs are called).
 */
class SecureJsonTest {

    @Test
    fun settingsRoundTrip() {
        val settings = AppSettings(
            dest = "/备份/手机",
            autoFolder = true,
            autoAlbum = false,
            intervalMinutes = 60,
            backupParallel = 6,
            backupThreads = 8,
            folderEncrypt = true,
            albumEncrypt = true,
            folders = listOf(
                FolderEntry(uri = "content://tree/a", name = "相机"),
                FolderEntry(uri = "content://tree/b", name = "文档"),
            ),
            wifiOnly = false,
            concurrency = 4,
            theme = ThemeMode.Dark,
            selectedAlbums = setOf(7L, 42L),
            notificationAsked = true,
            encryptMode = EncryptMode.Both,
            sign = true,
            launcherIcon = LauncherIcon.Svip,
        )
        val encoded = SecureJson.encodeSettings(settings)
        val decoded = SecureJson.decodeSettings(encoded)
        assertEquals(settings, decoded)
    }

    @Test
    fun settingsLauncherIconFallbacksToClassic() {
        val decoded = SecureJson.decodeSettings("""{"launcherIcon":"NoSuchIcon"}""")
        assertEquals(LauncherIcon.Classic, decoded.launcherIcon)
    }

    @Test
    fun settingsDefaultWhenMissingOrCorrupt() {
        assertEquals(AppSettings(), SecureJson.decodeSettings(null))
        assertEquals(AppSettings(), SecureJson.decodeSettings(""))
        assertEquals(AppSettings(), SecureJson.decodeSettings("{not json"))
        assertEquals(AppSettings(), SecureJson.decodeSettings("[]"))
    }

    @Test
    fun settingsPerFolderDirAndAlbumDestRoundTrip() {
        val settings = AppSettings(
            dest = "/备份",
            albumDest = "/照片存档",
            folders = listOf(
                FolderEntry(uri = "content://tree/a", name = "相机", dir = "/备份/照片"),
                // A tree that follows 备份到 writes no key at all.
                FolderEntry(uri = "content://tree/b", name = "文档"),
            ),
        )
        val encoded = SecureJson.encodeSettings(settings)
        // Both keys are written for the entries that carry one; the round trip
        // below proves the values survived.
        assertTrue(encoded.contains("\"dir\""))
        assertTrue(encoded.contains("\"albumDest\""))
        val decoded = SecureJson.decodeSettings(encoded)
        assertEquals(settings, decoded)
        assertEquals("/备份/照片", decoded.folders[0].dir)
        assertNull(decoded.folders[1].dir)
        assertEquals("/照片存档", decoded.albumDest)
    }

    @Test
    fun settingsWithoutDirKeysKeepTheLegacyMeaning() {
        // A document written before per-folder directories existed has neither
        // key: every tree follows 备份到 and albums stay in `<dest>/相册`, so
        // nothing on the netdisk moves for an existing install.
        val decoded = SecureJson.decodeSettings(
            """{"version":1,"dest":"/备份","folders":[{"uri":"content://tree/a","name":"相机"}]}""",
        )
        assertEquals("/备份", decoded.dest)
        assertNull(decoded.folders.single().dir)
        assertNull(decoded.albumDest)
        assertEquals("/备份", decoded.folderDestination(decoded.folders.single()))
        assertEquals("/备份/相册", decoded.albumDestination())
        // Nothing legacy is invented into the document either.
        val encoded = SecureJson.encodeSettings(decoded)
        assertFalse(encoded.contains("\"dir\""))
        assertFalse(encoded.contains("\"albumDest\""))
    }

    @Test
    fun folderAndAlbumDestinationsResolveAsDocumented() {
        val follows = FolderEntry(uri = "content://tree/a", name = "相机")
        val own = FolderEntry(uri = "content://tree/b", name = "文档", dir = "/备份/工作")
        val defaults = AppSettings(dest = "/备份", folders = listOf(follows, own))
        // Unset follows the global 备份到, so a later global change carries it.
        assertEquals("/备份", defaults.folderDestination(follows))
        // An explicit directory wins over the global one.
        assertEquals("/备份/工作", defaults.folderDestination(own))
        assertEquals("/备份/相册", defaults.albumDestination())

        val global = defaults.copy(dest = "/手机备份")
        assertEquals("/手机备份", global.folderDestination(follows))
        assertEquals("/备份/工作", global.folderDestination(own))
        assertEquals("/手机备份/相册", global.albumDestination())

        // An explicit album directory is the album's parent: no 相册 segment.
        assertEquals("/照片", defaults.copy(albumDest = "/照片").albumDestination())
        // The netdisk root as 备份到 still yields a single-leaf 相册 folder.
        assertEquals("/相册", defaults.copy(dest = "/").albumDestination())
    }

    @Test
    fun settingsIgnoresUnknownFieldsAndClampsConcurrency() {
        val decoded = SecureJson.decodeSettings(
            """{"dest":"/d","concurrency":9,"theme":"Unknown","unknown":1}""",
        )
        assertEquals("/d", decoded.dest)
        assertEquals(4, decoded.concurrency)
        assertEquals(ThemeMode.System, decoded.theme)
    }

    @Test
    fun settingsClampsBackupParallelAndThreads() {
        // 0 / negative follow the Go default (2 and 4); above 16 is capped.
        val decoded = SecureJson.decodeSettings(
            """{"dest":"/d","backupParallel":99,"backupThreads":0,"unknown":1}""",
        )
        assertEquals(16, decoded.backupParallel)
        assertEquals(4, decoded.backupThreads)
        assertEquals(2, SecureJson.decodeSettings("""{"backupParallel":-2}""").backupParallel)
        assertEquals(3, SecureJson.decodeSettings("""{"backupThreads":3}""").backupThreads)
        // Encoding normalises too, so a hand-built value cannot be persisted
        // outside Go's accepted range.
        val encoded = SecureJson.encodeSettings(AppSettings(backupParallel = 99, backupThreads = -1))
        assertTrue(encoded.contains("\"backupParallel\":16"))
        assertTrue(encoded.contains("\"backupThreads\":4"))
    }

    @Test
    fun settingsLegacyJsonWithoutEncryptionKeysKeepsDefaults() {
        // A settings document written before encryptMode/sign existed must
        // decode to the passphrase-only, unsigned behaviour.
        val decoded = SecureJson.decodeSettings(
            """{"dest":"/d","folderEncrypt":true,"notificationAsked":true}""",
        )
        assertEquals("/d", decoded.dest)
        assertEquals(true, decoded.folderEncrypt)
        assertEquals(EncryptMode.Passphrase, decoded.encryptMode)
        assertFalse(decoded.sign)
        // An unknown mode name falls back to the default instead of crashing.
        val badMode = SecureJson.decodeSettings("""{"encryptMode":"whatever"}""")
        assertEquals(EncryptMode.Passphrase, badMode.encryptMode)
    }

    @Test
    fun netdiskDestIsNormalisedAndValidated() {
        assertEquals("/备份", AppFormat.normaliseDest(""))
        assertEquals("/备份", AppFormat.normaliseDest("备份"))
        assertEquals("/备份/相册", AppFormat.normaliseDest("/备份/相册/"))
        assertEquals("/备份", AppFormat.normaliseDest("//备份//"))
        assertTrue(AppFormat.isValidDest("/备份"))
        assertTrue(AppFormat.isValidDest("备份"))
        assertFalse(AppFormat.isValidDest(""))
        assertFalse(AppFormat.isValidDest("/"))
    }

    @Test
    fun byteFormatting() {
        assertEquals("0 B", AppFormat.bytes(0))
        assertEquals("1.5 MB", AppFormat.bytes(1_572_864))
        assertEquals("—", AppFormat.speed(0))
    }
}
