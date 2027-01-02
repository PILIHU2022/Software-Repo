package com.pengstem.baidunetgo.data

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * JVM tests for the per-item encrypted-backup scope: the persisted
 * `encryptedFolders`/`encryptedAlbums` arrays and the helpers the backup runner
 * and the UI use to ask what a run encrypts. They need no Android APIs.
 */
class EncryptedScopeTest {

    private val treeA = FolderEntry(uri = "content://tree/a", name = "相机")
    private val treeB = FolderEntry(uri = "content://tree/b", name = "文档")

    @Test
    fun defaultNullScopeIsNotWrittenAndRoundTrips() {
        val settings = AppSettings(
            folderEncrypt = true,
            albumEncrypt = true,
            folders = listOf(treeA),
            selectedAlbums = setOf(7L),
        )
        val encoded = SecureJson.encodeSettings(settings)
        // An absent key is the "everything" default, so nothing is written.
        assertFalse(encoded.contains("encryptedFolders"))
        assertFalse(encoded.contains("encryptedAlbums"))
        val decoded = SecureJson.decodeSettings(encoded)
        assertEquals(settings, decoded)
        assertNull(decoded.encryptedFolders)
        assertNull(decoded.encryptedAlbums)
    }

    @Test
    fun explicitSubsetRoundTrips() {
        val settings = AppSettings(
            folderEncrypt = true,
            albumEncrypt = true,
            folders = listOf(treeB, treeA),
            selectedAlbums = setOf(7L, 42L),
            encryptedFolders = setOf(treeA.uri),
            encryptedAlbums = setOf(42L),
        )
        val decoded = SecureJson.decodeSettings(SecureJson.encodeSettings(settings))
        assertEquals(settings, decoded)
        assertEquals(setOf(treeA.uri), decoded.encryptedFolders)
        assertEquals(setOf(42L), decoded.encryptedAlbums)
    }

    @Test
    fun explicitEmptyScopeRoundTrips() {
        val settings = AppSettings(
            folderEncrypt = true,
            albumEncrypt = true,
            folders = listOf(treeA),
            selectedAlbums = setOf(7L),
            encryptedFolders = emptySet(),
            encryptedAlbums = emptySet(),
        )
        val encoded = SecureJson.encodeSettings(settings)
        // The empty array must be persisted: it is what distinguishes "none"
        // from the legacy "all" (null) meaning of a missing key.
        assertTrue(encoded.contains("\"encryptedFolders\":[]"))
        assertTrue(encoded.contains("\"encryptedAlbums\":[]"))
        val decoded = SecureJson.decodeSettings(encoded)
        assertEquals(settings, decoded)
        assertEquals(emptySet<String>(), decoded.encryptedFolders)
        assertEquals(emptySet<Long>(), decoded.encryptedAlbums)
    }

    @Test
    fun scopeArraysAreWrittenSorted() {
        val encoded = SecureJson.encodeSettings(
            AppSettings(
                folders = listOf(treeB, treeA),
                encryptedFolders = setOf(treeB.uri, treeA.uri),
                encryptedAlbums = setOf(42L, 7L),
            ),
        )
        assertTrue(encoded.contains("\"encryptedFolders\":[\"${treeA.uri}\",\"${treeB.uri}\"]"))
        assertTrue(encoded.contains("\"encryptedAlbums\":[7,42]"))
    }

    @Test
    fun legacyJsonWithoutScopeKeysDecodesToNull() {
        val decoded = SecureJson.decodeSettings(
            """{"version":1,"dest":"/d","folderEncrypt":true,"albumEncrypt":true,"selectedAlbums":[7]}""",
        )
        assertNull(decoded.encryptedFolders)
        assertNull(decoded.encryptedAlbums)
    }

    @Test
    fun folderScopeTruthTable() {
        // Switched off: nothing is encrypted, even if a scope is persisted, so
        // turning encryption off and on again keeps the per-tree choice.
        val off = AppSettings(
            folderEncrypt = false,
            folders = listOf(treeA, treeB),
            encryptedFolders = setOf(treeA.uri),
        )
        assertFalse(off.encryptsFolder(treeA.uri))
        assertFalse(off.anyFolderEncrypted())

        // Default null scope: every configured tree, including one added later.
        val all = AppSettings(folderEncrypt = true, folders = listOf(treeA, treeB))
        assertTrue(all.encryptsFolder(treeA.uri))
        assertTrue(all.encryptsFolder("content://tree/new"))
        assertTrue(all.anyFolderEncrypted())
        // Nothing configured means a folder run encrypts nothing.
        assertFalse(AppSettings(folderEncrypt = true).anyFolderEncrypted())

        // A subset encrypts only the trees it lists.
        val subset = AppSettings(
            folderEncrypt = true,
            folders = listOf(treeA, treeB),
            encryptedFolders = setOf(treeA.uri),
        )
        assertTrue(subset.encryptsFolder(treeA.uri))
        assertFalse(subset.encryptsFolder(treeB.uri))
        assertTrue(subset.anyFolderEncrypted())

        // An explicit empty set encrypts nothing.
        val none = AppSettings(
            folderEncrypt = true,
            folders = listOf(treeA, treeB),
            encryptedFolders = emptySet(),
        )
        assertFalse(none.encryptsFolder(treeA.uri))
        assertFalse(none.anyFolderEncrypted())
    }

    @Test
    fun albumScopeTruthTable() {
        val off = AppSettings(
            albumEncrypt = false,
            selectedAlbums = setOf(7L),
            encryptedAlbums = setOf(7L),
        )
        assertFalse(off.encryptsAlbum(7L))
        assertFalse(off.anyAlbumEncrypted())

        val all = AppSettings(albumEncrypt = true, selectedAlbums = setOf(7L, 42L))
        assertTrue(all.encryptsAlbum(7L))
        assertTrue(all.encryptsAlbum(42L))
        assertTrue(all.anyAlbumEncrypted())
        assertFalse(AppSettings(albumEncrypt = true).anyAlbumEncrypted())

        val subset = AppSettings(
            albumEncrypt = true,
            selectedAlbums = setOf(7L, 42L),
            encryptedAlbums = setOf(42L),
        )
        assertFalse(subset.encryptsAlbum(7L))
        assertTrue(subset.encryptsAlbum(42L))
        assertTrue(subset.anyAlbumEncrypted())

        // A scope bit for an album that is no longer selected encrypts nothing:
        // only selected albums are backed up at all.
        val stale = AppSettings(
            albumEncrypt = true,
            selectedAlbums = setOf(7L),
            encryptedAlbums = setOf(42L),
        )
        assertFalse(stale.anyAlbumEncrypted())

        val none = AppSettings(
            albumEncrypt = true,
            selectedAlbums = setOf(7L),
            encryptedAlbums = emptySet(),
        )
        assertFalse(none.encryptsAlbum(7L))
        assertFalse(none.anyAlbumEncrypted())
    }

    @Test
    fun albumOverridesWinOverGlobalAndScope() {
        val optIn = AppSettings(
            albumEncrypt = false,
            selectedAlbums = setOf(7L),
            albumEncryptOverrides = mapOf(7L to true),
        )
        assertTrue(optIn.encryptsAlbum(7L))
        assertTrue(optIn.anyAlbumEncrypted())

        val optOut = AppSettings(
            albumEncrypt = true,
            selectedAlbums = setOf(7L, 42L),
            encryptedAlbums = setOf(7L, 42L),
            albumEncryptOverrides = mapOf(7L to false, 42L to false),
        )
        assertFalse(optOut.encryptsAlbum(7L))
        assertFalse(optOut.encryptsAlbum(42L))
        assertFalse(optOut.anyAlbumEncrypted())

        val unselectedOverride = AppSettings(
            albumEncrypt = false,
            selectedAlbums = setOf(7L),
            albumEncryptOverrides = mapOf(42L to true),
        )
        assertFalse(unselectedOverride.encryptsAlbum(7L))
        assertFalse(unselectedOverride.anyAlbumEncrypted())
    }

    @Test
    fun albumDestinationUsesPerAlbumOverrideThenGlobalLayout() {
        val settings = AppSettings(
            dest = "/备份",
            albumDest = "/相册",
            albumDestOverrides = mapOf(42L to " /旧照片 ", 43L to "   "),
        )
        assertEquals("/旧照片", settings.albumDestination(42L))
        assertEquals("/相册", settings.albumDestination(7L))
        assertEquals("/相册", settings.albumDestination(43L))

        val legacy = AppSettings(dest = "/备份")
        assertEquals("/备份/相册", legacy.albumDestination())
        assertEquals("/备份/相册", legacy.albumDestination(7L))
    }
}
