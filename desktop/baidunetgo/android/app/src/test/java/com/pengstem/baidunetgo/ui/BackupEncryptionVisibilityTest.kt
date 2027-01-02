package com.pengstem.baidunetgo.ui

import com.pengstem.baidunetgo.data.EncryptMode
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Visibility of the backup encryption sub-rows: turning encryption off must hide
 * every child row, and the passphrase / recipients rows must follow the chosen
 * [EncryptMode]. Plain JVM, no Robolectric.
 */
class BackupEncryptionVisibilityTest {

    @Test
    fun encryptionOffHidesEveryChildRow() {
        for (mode in EncryptMode.entries) {
            for (sign in listOf(false, true)) {
                assertTrue(
                    "folderEncrypt=false must hide every row ($mode, sign=$sign)",
                    backupEncryptRows(folderEncrypt = false, mode = mode, sign = sign).isEmpty(),
                )
            }
            assertEquals(
                "albumEncrypt=false must hide every row ($mode)",
                emptyList<BackupEncryptRow>(),
                galleryEncryptRows(albumEncrypt = false, mode = mode),
            )
        }
    }

    @Test
    fun passphraseModeShowsOnlyThePassphraseRow() {
        assertEquals(
            listOf(
                BackupEncryptRow.Scope,
                BackupEncryptRow.Mode,
                BackupEncryptRow.Passphrase,
                BackupEncryptRow.Sign,
            ),
            backupEncryptRows(
                folderEncrypt = true,
                mode = EncryptMode.Passphrase,
                sign = false,
            ),
        )
    }

    @Test
    fun keysModeShowsOnlyTheRecipientsRow() {
        assertEquals(
            listOf(
                BackupEncryptRow.Scope,
                BackupEncryptRow.Mode,
                BackupEncryptRow.Recipients,
                BackupEncryptRow.Sign,
            ),
            backupEncryptRows(
                folderEncrypt = true,
                mode = EncryptMode.Keys,
                sign = false,
            ),
        )
    }

    @Test
    fun bothModeShowsPassphraseAndRecipients() {
        assertEquals(
            listOf(
                BackupEncryptRow.Scope,
                BackupEncryptRow.Mode,
                BackupEncryptRow.Passphrase,
                BackupEncryptRow.Recipients,
                BackupEncryptRow.Sign,
            ),
            backupEncryptRows(
                folderEncrypt = true,
                mode = EncryptMode.Both,
                sign = false,
            ),
        )
    }

    @Test
    fun signerRowOnlyAppearsWhileSigningIsOn() {
        // The visibility helper does not take the existing signer as an input:
        // a configured signer cannot keep the row visible while sign=false.
        for (mode in EncryptMode.entries) {
            val signingOff = backupEncryptRows(folderEncrypt = true, mode = mode, sign = false)
            assertFalse(BackupEncryptRow.Signer in signingOff)

            val signingOn = backupEncryptRows(folderEncrypt = true, mode = mode, sign = true)
            assertTrue(BackupEncryptRow.Signer in signingOn)
            assertEquals(BackupEncryptRow.Signer, signingOn.last())
        }
    }

    @Test
    fun albumRowsFollowEncryptionSwitchAndMode() {
        assertEquals(
            listOf(BackupEncryptRow.Scope, BackupEncryptRow.Passphrase),
            galleryEncryptRows(albumEncrypt = true, mode = EncryptMode.Passphrase),
        )
        assertEquals(
            listOf(BackupEncryptRow.Scope, BackupEncryptRow.Passphrase),
            galleryEncryptRows(albumEncrypt = true, mode = EncryptMode.Both),
        )
        assertEquals(
            listOf(BackupEncryptRow.Scope),
            galleryEncryptRows(albumEncrypt = true, mode = EncryptMode.Keys),
        )
    }

    @Test
    fun perAlbumEncryptionShowsRowsWhenGlobalSwitchIsOff() {
        assertEquals(
            listOf(BackupEncryptRow.Scope, BackupEncryptRow.Passphrase),
            galleryEncryptRows(
                albumEncrypt = false,
                mode = EncryptMode.Passphrase,
                anyAlbumEncrypted = true,
            ),
        )
        assertEquals(
            listOf(BackupEncryptRow.Scope, BackupEncryptRow.Passphrase),
            galleryEncryptRows(
                albumEncrypt = false,
                mode = EncryptMode.Both,
                anyAlbumEncrypted = true,
            ),
        )
        assertEquals(
            listOf(BackupEncryptRow.Scope),
            galleryEncryptRows(
                albumEncrypt = false,
                mode = EncryptMode.Keys,
                anyAlbumEncrypted = true,
            ),
        )
    }

    @Test
    fun albumNeverOffersModeSignOrRecipientRows() {
        for (mode in EncryptMode.entries) {
            val rows = galleryEncryptRows(albumEncrypt = true, mode = mode)
            for (hidden in listOf(
                BackupEncryptRow.Mode,
                BackupEncryptRow.Recipients,
                BackupEncryptRow.Sign,
                BackupEncryptRow.Signer,
            )) {
                assertFalse("$hidden must not appear on the album screen", hidden in rows)
            }
        }
    }
}
