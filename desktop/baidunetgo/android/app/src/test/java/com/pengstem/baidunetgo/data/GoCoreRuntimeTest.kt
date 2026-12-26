package com.pengstem.baidunetgo.data

import com.pengstem.baidunetgo.goapi.GoCoreEndpoint
import com.pengstem.baidunetgo.goapi.GoCoreException
import java.io.File
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * JVM tests for the launch-time Go core start: a missing or broken native core
 * must become a non-fatal [GoCoreStatus.Failed] instead of crashing the app,
 * and the launch configuration must carry the Kotlin client's choices
 * (data/cache dirs, version, background mode) to `BngStart`.
 */
class GoCoreRuntimeTest {

    @Test
    fun failingCoreIsReportedWithoutThrowing() {
        val status = GoCoreBootstrap.start(
            dataDir = File("/data/user/0/com.pengstem.baidunetgo/files"),
            cacheDir = File("/data/user/0/com.pengstem.baidunetgo/cache"),
            version = "0.16.1.18.1",
            start = { _, _, _, _, _ ->
                throw GoCoreException("无法加载 Go 核心库 libbngcore.so：no bngcore in java.library.path")
            },
        )
        assertTrue(status is GoCoreStatus.Failed)
        assertEquals(
            "无法加载 Go 核心库 libbngcore.so：no bngcore in java.library.path",
            (status as GoCoreStatus.Failed).message,
        )
    }

    @Test
    fun linkageErrorIsAlsoNonFatal() {
        // A wrong-ABI or missing .so surfaces as LinkageError from JNI; it must
        // not escape and kill the app at launch.
        val status = GoCoreBootstrap.start(
            dataDir = File("/files"),
            cacheDir = File("/cache"),
            version = "v",
            start = { _, _, _, _, _ -> throw UnsatisfiedLinkError("libbngcore.so not found") },
        )
        assertTrue(status is GoCoreStatus.Failed)
        assertEquals("libbngcore.so not found", (status as GoCoreStatus.Failed).message)
    }

    @Test
    fun successfulStartReturnsTheEndpointAndPassesBackgroundMode() {
        val endpoint = GoCoreEndpoint(port = 4321, token = "tok", version = "0.16.1.18.1")
        var seen: List<Any> = emptyList()
        val status = GoCoreBootstrap.start(
            dataDir = File("/data/user/0/com.pengstem.baidunetgo/files"),
            cacheDir = File("/data/user/0/com.pengstem.baidunetgo/cache"),
            version = "0.16.1.18.1",
            fake = false,
            background = true,
            start = { dataDir, cacheDir, fake, version, background ->
                seen = listOf(dataDir, cacheDir, fake, version, background)
                endpoint
            },
        )
        assertEquals(GoCoreStatus.Running(endpoint), status)
        assertEquals("/data/user/0/com.pengstem.baidunetgo/files", seen[0])
        assertEquals("/data/user/0/com.pengstem.baidunetgo/cache", seen[1])
        assertEquals(false, seen[2])
        assertEquals("0.16.1.18.1", seen[3])
        assertEquals(true, seen[4])
    }

    @Test
    fun defaultStartArgumentsUseBackgroundTrueAndFakeFalse() {
        // Guard the defaults the Application relies on: a fake netdisk or a
        // Go-owned automatic timer would both be wrong for the phone client.
        var seen: List<Any> = emptyList()
        GoCoreBootstrap.start(
            dataDir = File("/files"),
            cacheDir = File("/cache"),
            version = "v",
            start = { dataDir, cacheDir, fake, version, background ->
                seen = listOf(dataDir, cacheDir, fake, version, background)
                GoCoreEndpoint(port = 1, token = "t")
            },
        )
        assertEquals(false, seen[2])
        assertEquals(true, seen[4])
    }
}
