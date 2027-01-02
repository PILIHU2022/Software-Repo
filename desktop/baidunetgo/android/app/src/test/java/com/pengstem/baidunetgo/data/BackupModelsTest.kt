package com.pengstem.baidunetgo.data

import com.pengstem.baidunetgo.goapi.BackupConflict as GoBackupConflict
import com.pengstem.baidunetgo.goapi.BackupFolder
import com.pengstem.baidunetgo.goapi.BackupStatus as GoBackupStatus
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.jsonObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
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
        localCreated: String = "2024-05-06T07:08:09+08:00",
        remoteCreated: String = "2024-05-07T08:09:10Z",
    ) = GoBackupConflict(
        folder = folder,
        local = "$folder/$rel",
        rel = rel,
        remote = "/备份/相机/$rel.gpg",
        localSize = 3_000_000L,
        remoteSize = 4_500_000L,
        localMod = "2024-05-06T07:08:09+08:00",
        remoteMod = "2024-05-07T08:09:10Z",
        localCreated = localCreated,
        remoteCreated = remoteCreated,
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
        // Go reports all four times (modified and the optional creation time)
        // as RFC 3339 wall-clock text.
        assertEquals(1_714_950_489_000L, mapped.localModified)
        assertEquals(1_715_069_350_000L, mapped.remoteModified)
        assertEquals(1_714_950_489_000L, mapped.localCreated)
        assertEquals(1_715_069_350_000L, mapped.remoteCreated)
        assertEquals("0123456789abcdef0123456789abcdef", mapped.localMd5)
        assertEquals("fedcba9876543210fedcba9876543210", mapped.remoteMd5)
        assertFalse(mapped.encrypted)
    }

    @Test
    fun encryptedFlagSurvivesTheMapping() {
        assertTrue(goConflict(encrypted = true).toBackupConflict().encrypted)
    }

    @Test
    fun missingOrInvalidCreatedTimesMapToZero() {
        val missing = goConflict(localCreated = "", remoteCreated = "not a time").toBackupConflict()
        assertEquals("unknown creation times stay 0", 0L, missing.localCreated)
        assertEquals(0L, missing.remoteCreated)
        // The other fields still map normally.
        assertEquals("2024/照片.jpg", missing.relativePath)
        assertEquals(1_714_950_489_000L, missing.localModified)
    }

    @Test
    fun backupStatusParsesPendingConflictsAndTheirRunId() {
        val status = GoBackupStatus.fromJson(
            parseObject(
                """
                {
                  "running": true,
                  "conflictRunId": 42,
                  "pendingConflicts": [
                    {
                      "folder": "/照片",
                      "local": "/照片/a.jpg",
                      "rel": "2024/a.jpg",
                      "remote": "/备份/照片/a.jpg",
                      "localSize": 10,
                      "remoteSize": 20,
                      "localMod": "2024-05-06T07:08:09+08:00",
                      "remoteMod": "2024-05-07T08:09:10Z",
                      "localCreated": "2024-05-01T00:00:00Z",
                      "remoteCreated": "",
                      "localMd5": "0123456789abcdef0123456789abcdef",
                      "remoteMd5": "0123456789ABCDEF0123456789ABCDEF",
                      "encrypted": false
                    }
                  ]
                }
                """.trimIndent(),
            ),
        )
        assertEquals(42L, status.conflictRunId)
        assertEquals(1, status.pendingConflicts.size)
        val conflict = status.pendingConflicts.single()
        assertEquals("/照片", conflict.folder)
        assertEquals("2024/a.jpg", conflict.rel)
        assertEquals("2024-05-01T00:00:00Z", conflict.localCreated)
        assertEquals("", conflict.remoteCreated)
        // The same fields reach the dialog model, with the times parsed.
        val mapped = conflict.toBackupConflict()
        assertEquals("2024/a.jpg", mapped.relativePath)
        assertTrue("the local creation time is parsed to millis", mapped.localCreated > 0L)
        assertEquals("a blank remote creation time stays 0", 0L, mapped.remoteCreated)
        assertEquals("0123456789abcdef0123456789abcdef", mapped.localMd5)
        assertEquals("0123456789ABCDEF0123456789ABCDEF", mapped.remoteMd5)
    }

    @Test
    fun statusWithoutPendingConflictFieldsDefaultsToEmptyAndZero() {
        val status = GoBackupStatus.fromJson(parseObject("{}"))
        assertTrue(status.pendingConflicts.isEmpty())
        assertEquals(0L, status.conflictRunId)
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

    private fun parseObject(text: String): JsonObject =
        Json.parseToJsonElement(text).jsonObject

    @Test
    fun backupFolderDeleteRemovedIsSentOnlyWhenOn() {
        val on = BackupFolder(
            local = "/data/saf/a/相机",
            remote = "相机",
            dest = "/备份/照片",
            deleteRemoved = true,
        )
        val onJson = on.toJson()
        assertEquals("true", (onJson["delete_removed"] as JsonPrimitive).content)
        // Same payload reads back as the same folder.
        assertEquals(on, BackupFolder.fromJson(onJson))

        val off = BackupFolder(local = "/data/saf/a/相机", remote = "相机", dest = "/备份/照片")
        assertNull("default false is omitted like Go's omitempty", off.toJson()["delete_removed"])
        assertFalse(BackupFolder.fromJson(off.toJson()).deleteRemoved)
    }

    @Test
    fun backupFolderDeleteRemovedParsesTrueFalseAndMissing() {
        assertTrue(
            BackupFolder.fromJson(parseObject("""{"local":"/x","delete_removed":true}""")).deleteRemoved,
        )
        assertFalse(
            BackupFolder.fromJson(parseObject("""{"local":"/x","delete_removed":false}""")).deleteRemoved,
        )
        assertFalse(BackupFolder.fromJson(parseObject("""{"local":"/x"}""")).deleteRemoved)
    }

    @Test
    fun backupStatusParsesDeletedCountAndDefaultsToZero() {
        assertEquals(3, GoBackupStatus.fromJson(parseObject("""{"deleted":3}""")).deleted)
        assertEquals(2, GoBackupStatus.fromJson(parseObject("""{"deleted":"2"}""")).deleted)
        assertEquals(0, GoBackupStatus.fromJson(parseObject("{}")).deleted)
    }

    @Test
    fun backupStatusParsesAggregateSpeedAndDefaultsToZero() {
        assertEquals(
            1_234_567.5,
            GoBackupStatus.fromJson(parseObject("""{"speed":1234567.5}""")).speed,
            1e-9,
        )
        // An older core has no speed field, and a malformed one is ignored.
        assertEquals(0.0, GoBackupStatus.fromJson(parseObject("{}")).speed, 1e-9)
        assertEquals(0.0, GoBackupStatus.fromJson(parseObject("""{"speed":null}""")).speed, 1e-9)
        assertEquals(0.0, GoBackupStatus.fromJson(parseObject("""{"speed":"fast"}""")).speed, 1e-9)
    }
}
