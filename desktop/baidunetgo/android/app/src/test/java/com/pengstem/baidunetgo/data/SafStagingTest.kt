package com.pengstem.baidunetgo.data

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Test

/**
 * The pure pieces of SAF staging that decide the stable `filesDir/saf/<hash>`
 * directory. The Android copy/atomic-replace path needs a real ContentResolver
 * and is therefore not covered by this plain JVM test.
 *
 * The hash matches Flutter Android's `SafStaging.hashOf` (first 8 SHA-256
 * bytes as 16 lower-case hex digits), so a profile upgraded from Flutter keeps
 * the same staged paths that `backup-state.json` already records.
 */
class SafStagingTest {

    @Test
    fun hashIsTheFirstEightSha256BytesAsHex() {
        assertEquals("930a1b5ce70e416f", SafStaging.hashOf("content://tree/a"))
        assertEquals("1634308782398007", SafStaging.hashOf("content://tree/b"))
    }

    @Test
    fun hashIsStableAndDistinct() {
        val first = SafStaging.hashOf("content://tree/primary%3ADCIM")
        assertEquals(first, SafStaging.hashOf("content://tree/primary%3ADCIM"))
        assertEquals(16, first.length)
        assertNotEquals(first, SafStaging.hashOf("content://tree/primary%3ADocuments"))
    }
}
