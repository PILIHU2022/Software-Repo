package com.pengstem.baidunetgo.data

import com.pengstem.baidunetgo.goapi.GoCore
import com.pengstem.baidunetgo.goapi.GoCoreEndpoint
import java.io.File

/**
 * What happened when the application tried to start the in-process Go core
 * (`libbngcore.so`) at launch.
 *
 * A failure is non-fatal: the app shows the Kotlin defaults for settings and
 * stays signed out instead of crashing at launch; all data operations then
 * report that the core is unavailable.
 */
sealed interface GoCoreStatus {
    /** The core was not started (tests, previews). */
    data object NotStarted : GoCoreStatus

    /** The core is up; [endpoint] is its port and token. */
    data class Running(val endpoint: GoCoreEndpoint) : GoCoreStatus

    /** The core could not be started; [message] is for the log. */
    data class Failed(val message: String) : GoCoreStatus
}

/**
 * Starts the Go core once at application launch.
 *
 * `background = true` tells the Go core that Android's WorkManager (and the
 * Kotlin foreground service) drive automatic backup runs, so its own
 * `time.AfterFunc` timer stays off while manual and background runs still
 * work. `fake` is false for the real client; the Go core still honours its own
 * `BAIDUNETGO_FAKE` environment hook if a debug build sets it.
 *
 * [start] never throws: a missing or broken native library becomes
 * [GoCoreStatus.Failed] so the app can carry on. The lambda parameter is the
 * seam JVM tests use to simulate a failing core without loading a `.so`.
 */
object GoCoreBootstrap {
    const val DEFAULT_VERSION = "android"

    fun start(
        dataDir: File,
        cacheDir: File,
        version: String,
        fake: Boolean = false,
        background: Boolean = true,
        start: (String, String, Boolean, String, Boolean) -> GoCoreEndpoint = { dataDirPath, cacheDirPath, fakeCore, coreVersion, backgroundCore ->
            GoCore.start(
                dataDir = dataDirPath,
                cacheDir = cacheDirPath,
                fake = fakeCore,
                version = coreVersion.ifBlank { DEFAULT_VERSION },
                background = backgroundCore,
            )
        },
    ): GoCoreStatus = try {
        GoCoreStatus.Running(start(dataDir.absolutePath, cacheDir.absolutePath, fake, version, background))
    } catch (e: Throwable) {
        // A failing core must never crash launch. GoCoreClient already wraps
        // JNI / library errors in GoCoreException; this also catches a
        // LinkageError from a missing or wrong-ABI .so.
        GoCoreStatus.Failed(e.message ?: e.javaClass.simpleName)
    }
}
