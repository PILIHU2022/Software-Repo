package com.pengstem.baidunetgo.ui

import com.pengstem.baidunetgo.data.BackupConflict
import com.pengstem.baidunetgo.data.ConflictAction
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The pure model of the 备份冲突 dialog: everything defaults to 跳过, 全部覆盖 /
 * 全部跳过 replace every row, a single row can be switched, and the row labels
 * never crash on missing data. No Robolectric — plain JVM.
 */
class ConflictDialogModelTest {

    private fun conflict(path: String, md5: String = "abcdef0123456789abcdef0123456789") =
        BackupConflict(
            label = "相册",
            relativePath = path,
            remote = "/备份/相册/$path",
            localSize = 3_000_000,
            localModified = 1_700_000_000_000L,
            localCreated = 1_600_000_000_000L,
            localMd5 = md5,
            remoteSize = 4_500_000,
            remoteModified = 1_710_000_000_000L,
            remoteCreated = 1_590_000_000_000L,
            remoteMd5 = md5,
            encrypted = false,
        )

    @Test
    fun everythingDefaultsToSkip() {
        val conflicts = listOf(conflict("a.jpg"), conflict("b.jpg"), conflict("c.jpg"))
        val actions = ConflictDialogModel.defaults(conflicts)

        assertEquals(3, actions.size)
        assertEquals(List(3) { ConflictAction.Skip }, actions)
        assertEquals(0, ConflictDialogModel.overwriteCount(actions))
        assertEquals(3, ConflictDialogModel.skipCount(actions))
    }

    @Test
    fun selectAllOverwriteAndSelectAllSkip() {
        assertEquals(
            List(2) { ConflictAction.Overwrite },
            ConflictDialogModel.overwriteAll(2),
        )
        assertEquals(
            List(2) { ConflictAction.Skip },
            ConflictDialogModel.skipAll(2),
        )
        // Bulk toggles keep the batch length, whatever it was.
        val mixed = listOf(ConflictAction.Overwrite, ConflictAction.Skip, ConflictAction.Overwrite)
        assertEquals(
            List(3) { ConflictAction.Overwrite },
            ConflictDialogModel.overwriteAll(mixed.size),
        )
        assertEquals(0, ConflictDialogModel.overwriteAll(0).size)
    }

    @Test
    fun oneRowCanBeSwitchedBothWays() {
        var actions = ConflictDialogModel.defaults(listOf(conflict("a"), conflict("b")))

        actions = ConflictDialogModel.withAction(actions, 1, ConflictAction.Overwrite)
        assertEquals(listOf(ConflictAction.Skip, ConflictAction.Overwrite), actions)

        actions = ConflictDialogModel.withAction(actions, 1, ConflictAction.Skip)
        assertEquals(listOf(ConflictAction.Skip, ConflictAction.Skip), actions)
    }

    @Test
    fun outOfRangeRowsAreIgnored() {
        val actions = listOf(ConflictAction.Skip)
        assertEquals(actions, ConflictDialogModel.withAction(actions, -1, ConflictAction.Overwrite))
        assertEquals(actions, ConflictDialogModel.withAction(actions, 1, ConflictAction.Overwrite))
    }

    @Test
    fun rowLabelsNameTheFileAndKeepTheFullHash() {
        val nested = conflict("2024/旅行/照片.jpg")
        assertEquals("照片.jpg", ConflictDialogModel.fileName(nested))
        // Nested files get a path line; a top-level file must not repeat its name.
        assertEquals("2024/旅行/照片.jpg", ConflictDialogModel.subtitle(nested))
        assertNull(ConflictDialogModel.subtitle(conflict("说明.txt")))
        // The dialog shows the complete checksum, never a prefix: two different
        // hashes that share their first 12 characters must not look identical.
        assertEquals("abcdef0123456789abcdef0123456789", ConflictDialogModel.md5Label(nested.localMd5))
        assertEquals(
            "0123456789abcdef0123456789abcdef",
            ConflictDialogModel.md5Label("  0123456789abcdef0123456789abcdef  "),
        )
        assertNull("a missing hash is shown as 未提供 by the dialog", ConflictDialogModel.md5Label(""))
        assertNull(ConflictDialogModel.md5Label("   "))
        // Sizes go through the shared byte formatter; unknown ones read "—".
        assertEquals(AppFormat.bytes(3_000_000), ConflictDialogModel.sizeLabel(3_000_000))
        assertEquals("—", ConflictDialogModel.sizeLabel(-1))
    }

    @Test
    fun sameMd5IgnoresCaseAndSpacesButNotEncryptionOrMissingHashes() {
        val base = conflict("a.jpg")
        // Same content: the two hashes only differ in case / surrounding spaces.
        assertTrue(ConflictDialogModel.isSameMd5(base))
        assertTrue(
            ConflictDialogModel.isSameMd5(
                base.copy(remoteMd5 = "ABCDEF0123456789ABCDEF0123456789"),
            ),
        )
        assertTrue(
            ConflictDialogModel.isSameMd5(
                base.copy(remoteMd5 = "  abcdef0123456789abcdef0123456789  "),
            ),
        )
        assertTrue(
            ConflictDialogModel.isSameMd5(
                base.copy(
                    localMd5 = " ABCDEF0123456789ABCDEF0123456789 ",
                    remoteMd5 = "abcdef0123456789abcdef0123456789",
                ),
            ),
        )
        // A real content difference is a different hash.
        assertFalse(
            ConflictDialogModel.isSameMd5(
                base.copy(remoteMd5 = "abcdef0123456789abcdef0123456788"),
            ),
        )
        // Encrypted runs compare the plaintext's MD5 with the .gpg ciphertext's,
        // so equal-looking hashes there are not a content match either.
        assertFalse(ConflictDialogModel.isSameMd5(base.copy(encrypted = true)))
        // Missing hashes cannot prove the content is the same (a cloud copy may
        // not report one, and a local hash can be absent).
        assertFalse(ConflictDialogModel.isSameMd5(base.copy(localMd5 = "")))
        assertFalse(ConflictDialogModel.isSameMd5(base.copy(localMd5 = "   ")))
        assertFalse(ConflictDialogModel.isSameMd5(base.copy(remoteMd5 = "")))
        assertFalse(ConflictDialogModel.isSameMd5(base.copy(remoteMd5 = "   ")))
    }
}
