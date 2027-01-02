package com.pengstem.baidunetgo.data

import android.content.Context
import com.pengstem.baidunetgo.goapi.BngApi
import com.pengstem.baidunetgo.goapi.GoCoreEndpoint
import java.io.File

/**
 * Small manual dependency container owned by
 * [com.pengstem.baidunetgo.BaiduNetGoApplication].
 *
 * One instance per process: the ViewModel, the foreground service and the
 * WorkManager workers all share it, so they share the same HTTP client for the
 * in-process Go core, the same UI display caches and the same Go core. The
 * netdisk session, settings, backup keys and backup/transfer state are the Go
 * core's own files (`session.enc`, `settings.json`, `backup-state.json`,
 * `transfers.json`); the old Kotlin `*.json.enc` documents are never read or
 * written.
 *
 * [goCore] is the outcome of starting the Go core at launch. When it failed,
 * [bngApi] is null, settings fall back to the Kotlin defaults and the UI stays
 * signed out; nothing here throws for a missing core.
 */
class AppContainer(
    context: Context,
    val goCore: GoCoreStatus = GoCoreStatus.NotStarted,
) {

    val appContext: Context = context.applicationContext

    /** The Go core's address, or null when it is not running. */
    val bngEndpoint: GoCoreEndpoint? = (goCore as? GoCoreStatus.Running)?.endpoint

    /** HTTP/JSON + SSE client for the Go core; null when it is not running. */
    val bngApi: BngApi? = bngEndpoint?.let { BngApi(it) }

    /** Settings authority: the Go core's settings.json (read/write via [bngApi]). */
    val goSettings = GoSettingsStore(bngApi)

    // Display caches for the 备份 / 传输 pages. They are not the authority:
    // the Go core owns backup-state.json and transfers.json.
    val statusStore = BackupStatusStore(appContext)
    val transferStore = TransferHistoryStore(appContext)
    val mediaScanner = MediaStoreScanner(appContext)

    /**
     * Where a foreground backup run asks the UI about files the cloud already
     * holds with different content. One instance per process; the service
     * publishes, the Compose dialog answers. Background workers never use it
     * (they skip conflicts silently and remember nothing). The directory keeps
     * the pending batch (`pending_batch.json`) across the Activity/process
     * going away, so the question can be shown again and an answer still finds
     * its run; the bridge deletes it once the batch is answered or the run ends.
     */
    val conflicts = ConflictBridge(
        cacheDir = File(appContext.filesDir, CONFLICT_CACHE_DIR),
    )

    val runner = BackupRunner(appContext, this)

    private companion object {
        const val CONFLICT_CACHE_DIR = "backup-conflicts"
    }
}
