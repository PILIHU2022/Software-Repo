package com.pengstem.baidunetgo

import android.app.Application
import android.os.Build
import android.util.Log
import coil3.ImageLoader
import coil3.SingletonImageLoader
import coil3.disk.DiskCache
import coil3.memory.MemoryCache
import com.pengstem.baidunetgo.data.AppContainer
import com.pengstem.baidunetgo.data.GoCoreBootstrap
import com.pengstem.baidunetgo.data.GoCoreStatus
import com.pengstem.baidunetgo.service.BackupNotifications
import okio.Path.Companion.toOkioPath

/**
 * Owns the process-wide [AppContainer] and the Coil image loader used for
 * album thumbnails (memory + disk cache).
 *
 * The in-process Go core is started here, before the container is built, so
 * every consumer (ViewModel, foreground service, WorkManager worker) sees the
 * same client. A failure to start it is logged and recorded on the container
 * ([AppContainer.goCore]); it never crashes launch, and the app continues with
 * default settings and a signed-out UI until the core is available.
 */
class BaiduNetGoApplication : Application() {

    lateinit var container: AppContainer
        private set

    override fun onCreate() {
        super.onCreate()
        container = AppContainer(this, startGoCore())
        BackupNotifications.ensureChannel(this)
        // Old versions posted notifications with ColorOS's replaced smallIcon
        // and a right-hand largeIcon; a result notification survives an
        // in-place upgrade and would keep showing the old art. The ongoing
        // foreground notification (if a service is still attached to it) is
        // left alone and refreshed by its service.
        BackupNotifications.clearStaleNotifications(this, includeProgress = false)
        configureImageLoader()
    }

    /**
     * Starts the Go core in background mode: its own automatic-backup timer
     * stays off because Android's WorkManager (and the foreground service)
     * drive the runs. `fake` is false for the real client; the Go core still
     * honours its own `BAIDUNETGO_FAKE` environment hook if a debug setup
     * sets it. `BuildConfig.VERSION_NAME` is what /api/status reports.
     */
    private fun startGoCore(): GoCoreStatus {
        if (isRobolectricTest()) {
            // JVM unit tests (Robolectric) run the real Application on a host
            // where the Android .so cannot load; when a caller points
            // -Dbngcore.library.dir at the desktop build, leaving this alone
            // would also let the process's single Go core be started by a
            // screenshot test and race GoCoreHostTest's assertions. Tests get
            // the same non-fatal "not started" state as a failed start.
            return GoCoreStatus.NotStarted
        }
        val status = GoCoreBootstrap.start(
            dataDir = filesDir,
            cacheDir = cacheDir,
            version = BuildConfig.VERSION_NAME,
            fake = false,
            background = true,
        )
        if (status is GoCoreStatus.Failed) {
            Log.w(
                TAG,
                "Go core did not start; continuing with default settings and a signed-out UI: ${status.message}",
            )
        }
        return status
    }

    private fun isRobolectricTest(): Boolean =
        Build.FINGERPRINT == "robolectric" || Build.HARDWARE == "robolectric"

    private fun configureImageLoader() {
        // Album covers are MediaStore content:// URIs, so no network fetcher is
        // needed; the memory and disk caches keep the grid smooth.
        SingletonImageLoader.setSafe { context ->
            ImageLoader.Builder(context)
                .memoryCache {
                    MemoryCache.Builder()
                        .maxSizePercent(context, MEMORY_CACHE_FRACTION)
                        .build()
                }
                .diskCache {
                    DiskCache.Builder()
                        .directory(cacheDir.resolve("image_cache").toOkioPath())
                        .maxSizeBytes(DISK_CACHE_BYTES)
                        .build()
                }
                .build()
        }
    }

    companion object {
        private const val TAG = "BaiduNetGo"
        private const val MEMORY_CACHE_FRACTION = 0.15
        private const val DISK_CACHE_BYTES = 256L * 1024 * 1024
    }
}
