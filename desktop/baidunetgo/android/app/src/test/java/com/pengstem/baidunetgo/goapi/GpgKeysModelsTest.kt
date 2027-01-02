package com.pengstem.baidunetgo.goapi

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** JSON contract for the signer list added to `GET /api/backup`. */
class GpgKeysModelsTest {

    private fun status(json: String): BackupStatus =
        BackupStatus.fromJson(Json.parseToJsonElement(json).jsonObject)

    @Test
    fun signerListParsesLabelsTrustAndSelection() {
        val parsed = status(
            """
            {
              "signers": [
                {
                  "id": "89ABCDEF",
                  "fingerprint": "0123456789ABCDEF0123456789ABCDEF01234567",
                  "name": "Alice",
                  "email": "alice@example.com",
                  "label": "工作密钥",
                  "trusted": false,
                  "canSign": false,
                  "selected": true
                }
              ],
              "signer": {
                "id": "89ABCDEF",
                "fingerprint": "0123456789ABCDEF0123456789ABCDEF01234567",
                "name": "Alice",
                "email": "alice@example.com",
                "label": "工作密钥",
                "trusted": false,
                "canSign": false,
                "selected": true
              }
            }
            """.trimIndent(),
        )

        assertEquals(1, parsed.signers.size)
        val key = parsed.signers.single()
        assertEquals("89ABCDEF", key.id)
        assertEquals("0123456789ABCDEF0123456789ABCDEF01234567", key.fingerprint)
        assertEquals("Alice", key.name)
        assertEquals("alice@example.com", key.email)
        assertEquals("工作密钥", key.label)
        assertFalse(key.trusted)
        assertFalse(key.canSign)
        assertTrue(key.selected)
        assertEquals(key, parsed.signer)
        assertEquals("工作密钥", key.displayTitle)
    }

    @Test
    fun omittedOptionalSignerFieldsUseContractDefaults() {
        val key = status(
            """
            {"signers":[{"id":"89ABCDEF","fingerprint":"0123456789ABCDEF0123456789ABCDEF01234567"}]}
            """.trimIndent(),
        ).signers.single()

        assertEquals("", key.label)
        assertTrue(key.trusted)
        assertTrue(key.canSign)
        assertFalse(key.selected)
        assertEquals("01234567", key.displayTitle)
    }

    @Test
    fun missingSignerListFallsBackToLegacySignerObject() {
        val parsed = status(
            """
            {"signer":{"id":"89ABCDEF","fingerprint":"0123456789ABCDEF0123456789ABCDEF01234567","name":"Alice"}}
            """.trimIndent(),
        )

        assertEquals(1, parsed.signers.size)
        assertEquals("Alice", parsed.signers.single().name)
    }

    @Test
    fun presentEmptySignerListIsNotReplacedByLegacySigner() {
        val parsed = status(
            """
            {"signers":[],"signer":{"id":"89ABCDEF","fingerprint":"0123456789ABCDEF0123456789ABCDEF01234567"}}
            """.trimIndent(),
        )

        assertTrue(parsed.signers.isEmpty())
        assertEquals("89ABCDEF", parsed.signer?.id)
    }

    @Test
    fun displayTitleFallsBackFromLabelToNameEmailAndShortFingerprint() {
        assertEquals(
            "Alice",
            BackupKey(name = "Alice", email = "alice@example.com").displayTitle,
        )
        assertEquals(
            "alice@example.com",
            BackupKey(email = "alice@example.com").displayTitle,
        )
        assertEquals(
            "01234567",
            BackupKey(
                fingerprint = "0123456789ABCDEF0123456789ABCDEF01234567",
            ).displayTitle,
        )
        assertEquals("89ABCDEF", BackupKey(id = "89ABCDEF").displayTitle)
    }

    @Test
    fun userIdDisplayDoesNotRepeatEmailAlreadyInFullUserId() {
        assertEquals(
            "ADB <adb@example.org>",
            BackupKey(
                name = "ADB <adb@example.org>",
                email = "adb@example.org",
            ).userIdDisplay,
        )
        assertEquals(
            "Alice <alice@example.com>",
            BackupKey(name = "Alice", email = "alice@example.com").userIdDisplay,
        )
        assertEquals("alice@example.com", BackupKey(email = "alice@example.com").userIdDisplay)
        assertEquals("Alice", BackupKey(name = "Alice").userIdDisplay)
        assertEquals("", BackupKey().userIdDisplay)
    }
}
