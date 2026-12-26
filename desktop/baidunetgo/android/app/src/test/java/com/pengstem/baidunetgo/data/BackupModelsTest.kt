package com.pengstem.baidunetgo.data

import com.pengstem.baidunetgo.goapi.BackupConflict as GoBackupConflict
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Mapping between the Go core's `backup-conflicts` payload and the data model
 * the 备份冲突 dialog draws. Pure JVM: no Android and no HTTP involved.
 */
class BackupModelsTest {

    private fun goConflict(
        folder: String = "/data/user/0/com.pengstem.baidunetgo/files/saf/abc/相机",
        rel: String = "2024/照片.jpg",
        encrypted: Boolean = false,
    ) = GoBackupConflict(
        folder = folder,
        local = "$folder/$rel",
        rel = rel,
        remote = "/备份/相机/$rel.gpg",
        localSize = 3_000_000L,
        remoteSize = 4_500_000L,
        localMod = "2024-05-06T07:08:09+08:00",
        remoteMod = "2024-05-07T08:09:10Z",
        localMd5 = "0123456789abcdef0123456789abcdef",
        remoteMd5 = "fedcba9876543210fedcba9876543210",
        encrypted = encrypted,
    )

    @Test
    fun goConflictMapsToTheDialogModel() {
        val mapped = goConflict().toBackupConflict()

        assertEquals("/data/user/0/com.pengstem.baidunetgo/files/saf/abc/相机", mapped.label)
        assertEquals("2024/照片.jpg", mapped.relativePath)
        assertEquals("/备份/相机/2024/照片.jpg.gpg", mapped.remote)
        assertEquals(3_000_000L, mapped.localSize)
        assertEquals(4_500_000L, mapped.remoteSize)
        // Go reports RFC 3339 wall-clock times; the dialog's creation fields
        // have no counterpart in Go and stay 0.
        assertEquals(1_714_950_489_000L, mapped.localModified)
        assertEquals(1_715_069_350_000L, mapped.remoteModified)
        assertEquals(0L, mapped.localCreated)
        assertEquals(0L, mapped.remoteCreated)
        assertEquals("0123456789abcdef0123456789abcdef", mapped.localMd5)
        assertEquals("fedcba9876543210fedcba9876543210", mapped.remoteMd5)
        assertFalse(mapped.encrypted)
    }

    @Test
    fun encryptedFlagSurvivesTheMapping() {
        assertTrue(goConflict(encrypted = true).toBackupConflict().encrypted)
    }

    @Test
    fun timestampsAcceptOffsetsZAndRejectGarbage() {
        assertEquals(1_714_950_489_000L, parseRfc3339Millis("2024-05-06T07:08:09+08:00"))
        assertEquals(1_714_950_489_000L, parseRfc3339Millis("2024-05-05T23:08:09Z"))
        assertEquals(0L, parseRfc3339Millis(""))
        assertEquals(0L, parseRfc3339Millis("   "))
        assertEquals(0L, parseRfc3339Millis("not a time"))
    }

    @Test
    fun decisionsMapOverwriteToZeroAndSkipToOne() {
        val actions = listOf(
            ConflictAction.Overwrite,
            ConflictAction.Skip,
            ConflictAction.Overwrite,
        )
        assertEquals(listOf(0, 1, 0), conflictDecisions(actions, actions.size))
    }

    @Test
    fun missingAnswersAreSentAsUnrememberedSkipSoGoNeverWaits() {
        assertEquals(listOf(2, 2, 2), conflictDecisions(null, 3))
        assertEquals(listOf(2, 2, 2), conflictDecisions(emptyList(), 3))
        // A short answer (or one from a superseded batch) must still give Go
        // exactly one decision per conflict. A missing answer must not be
        // remembered, so Go asks again on the next run.
        assertEquals(listOf(0, 2, 2), conflictDecisions(listOf(ConflictAction.Overwrite), 3))
        assertEquals(listOf(0, 1), conflictDecisions(listOf(ConflictAction.Overwrite, ConflictAction.Skip, ConflictAction.Skip), 2))
        assertEquals(emptyList<Int>(), conflictDecisions(null, 0))
    }
}
