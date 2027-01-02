package com.pengstem.baidunetgo.data

import android.content.Context
import com.pengstem.baidunetgo.R
import com.pengstem.baidunetgo.goapi.BackupConflictsEvent
import com.pengstem.baidunetgo.goapi.BackupFileProgress
import com.pengstem.baidunetgo.goapi.BackupFolder
import com.pengstem.baidunetgo.goapi.BackupProgress
import com.pengstem.baidunetgo.goapi.BackupStatus as GoBackupStatus
import com.pengstem.baidunetgo.goapi.BngApi
import com.pengstem.baidunetgo.goapi.BngEventTypes
import com.pengstem.baidunetgo.goapi.CorePhase
import java.io.File
import java.io.IOException
import java.security.MessageDigest
import java.util.UUID
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicLong
import java.util.concurrent.atomic.AtomicReference
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull

/**
 * Runs folder and album backups through the Go core's HTTP + SSE interface.
 *
 * Shared by the foreground service (user-initiated runs) and the WorkManager
 * workers (periodic runs). The Go core is the only backup engine: it walks the
 * local directories, applies the backup state in `backup-state.json`, uploads,
 * encrypts and asks about conflicts. This class only prepares the Android side
 * (SAF trees are staged under `filesDir/saf`, albums become their MediaStore
 * `DATA` parent directory), subscribes to `GET /api/events` before starting the
 * run so no `backup-conflicts` event is missed, answers conflict batches via
 * the caller's resolver, polls `GET /api/backup` for progress, and maps the
 * final status to the app's [TransferRecord] / [BackupStatus] display caches.
 * All selected folders or albums of one invocation are submitted in a single
 * Go run; the engine works through them in order, uploading the files of one
 * tree concurrently before starting the next tree.
 *
 * A foreground run (`runFolder` / `runAlbum`) passes the resolver from
 * [ConflictBridge]; a scheduled run (`runBackground`) starts the Go run with
 * `background: true`, so Go skips conflicts without asking and never remembers
 * a skip. All work happens on [Dispatchers.IO].
 */
class BackupRunner(
    private val context: Context,
    private val container: AppContainer,
) {

    /**
     * Backs up every configured folder (SAF trees and local paths) in one Go
     * run, then records the aggregate result and per-folder display cache.
     *
     * Encryption is per tree: each Go folder entry carries
     * [AppSettings.encryptsFolder] for its tree, so one run can mix encrypted
     * and plain folders. A tree that cannot be read (or staged) is reported in
     * the record's errors and left out of the run; if nothing can be read the
     * run fails instead of reporting a fake success.
     *
     * Conflicts go to [resolveConflicts] (foreground service passes
     * [ConflictBridge.resolve]). A `null` answer — UI hidden, timeout, or no
     * resolver — is sent to Go as decision 2 (`SkipUnremembered`) for every
     * conflict: the run still skips those files, it never waits forever, and
     * the next foreground run asks again (the old Kotlin engine's semantics).
     * An explicit [ConflictAction.Skip] is decision 1 and is remembered in
     * `backup-state.json`; [ConflictAction.Overwrite] is 0.
     */
    suspend fun runFolder(
        settings: AppSettings,
        resolveConflicts: (suspend (List<BackupConflict>) -> List<ConflictAction>?)? = null,
        onProgress: (RunSnapshot) -> Unit,
    ): TransferRecord = gated {
        if (settings.folders.isEmpty()) throw IOException(context.getString(R.string.error_no_folders))
        withContext(Dispatchers.IO) {
            val api = requireApi()
            val prepared = prepareFolderRun(settings)
            if (prepared.items.isEmpty()) {
                throw IOException(emptyRunMessage(prepared.errors, "没有可读取的文件夹"))
            }
            val record = runForeground(api, RunKind.Folder, prepared, resolveConflicts, onProgress)
            val full = record.prependErrors(prepared.errors)
            finishRecord(full, BackupStatusStore.KIND_FOLDER)
            full
        }
    }

    /**
     * Backs up the selected albums of both media kinds. The album list is
     * scanned fresh here so a background run sees photos taken since the app
     * last looked; each album becomes a Go folder whose local path is the
     * MediaStore `DATA` parent directory (a staged SAF tree is not needed for
     * albums). An album without a usable path is reported and skipped.
     *
     * As in [runFolder], encryption is per album
     * ([AppSettings.encryptsAlbum]) and the destination is
     * [AppSettings.albumDestination] for each album; conflicts and cancellation
     * follow the same rules.
     *
     * All selected albums are submitted in one Go backup run; the engine
     * processes the albums in order, uploading one album's files concurrently
     * before starting the next album. The notification keeps the fixed
     * 相册备份 title and never rotates the album name.
     */
    suspend fun runAlbum(
        settings: AppSettings,
        resolveConflicts: (suspend (List<BackupConflict>) -> List<ConflictAction>?)? = null,
        onProgress: (RunSnapshot) -> Unit,
    ): TransferRecord = gated {
        withContext(Dispatchers.IO) {
            if (!MediaPermissions.granted(context)) {
                throw IOException(context.getString(R.string.error_no_media_permission))
            }
            val api = requireApi()
            val prepared = prepareAlbumRun(settings)
            if (prepared.items.isEmpty()) {
                throw IOException(
                    emptyRunMessage(prepared.errors, "选中的相册都没有可备份的目录"),
                )
            }
            val record = runForeground(api, RunKind.Album, prepared, resolveConflicts, onProgress)
            val full = record.prependErrors(prepared.errors)
            finishRecord(full, BackupStatusStore.KIND_ALBUM)
            full
        }
    }

    /**
     * Scheduled (WorkManager) run over folders or albums. Starts the Go run
     * with `background: true`: Go applies its network / power gate, skips
     * conflicts without asking (and without remembering the skip), and returns
     * quickly with `running = false` when the run is blocked or a paused run is
     * waiting to be resumed.
     *
     * Returns the recorded result when a run actually happened, or `null` when
     * nothing ran (autoBlocked, paused, or nothing configured) so the worker
     * treats the attempt as a quiet success without writing a fake history
     * entry. Errors (not logged in, missing passphrase/keys, unreadable
     * folders, Go core unavailable) are thrown to the worker.
     */
    suspend fun runBackground(
        kind: RunKind,
        settings: AppSettings,
        onProgress: (RunSnapshot) -> Unit = {},
    ): TransferRecord? = gated {
        withContext(Dispatchers.IO) {
            when (kind) {
                RunKind.Folder -> if (settings.folders.isEmpty()) return@withContext null
                RunKind.Album -> {
                    if (settings.selectedAlbums.isEmpty()) return@withContext null
                    if (!MediaPermissions.granted(context)) {
                        throw IOException(context.getString(R.string.error_no_media_permission))
                    }
                }
            }
            val api = requireApi()
            val prepared = when (kind) {
                RunKind.Folder -> prepareFolderRun(settings)
                RunKind.Album -> prepareAlbumRun(settings)
            }
            if (prepared.items.isEmpty()) {
                // All configured entries failed to prepare: report it, do not
                // pretend that a backup ran.
                throw IOException(
                    emptyRunMessage(
                        prepared.errors,
                        if (kind == RunKind.Folder) {
                            context.getString(R.string.error_no_folders)
                        } else {
                            "选中的相册都没有可备份的目录"
                        },
                    ),
                )
            }
            val record = runBackgroundRun(api, kind, prepared, onProgress) ?: return@withContext null
            val full = record.prependErrors(prepared.errors)
            finishRecord(full, kindKey(kind))
            full
        }
    }

    /**
     * Whether a run currently holds the backup gate. The UI uses it to skip
     * starting the automatic launch backup while a periodic worker is running.
     */
    fun isBusy(): Boolean = runGate.availablePermits() == 0

    /**
     * Only one backup may drive the Go core at a time: a periodic worker and a
     * user-initiated service run can overlap otherwise. Go also rejects a
     * concurrent run ("备份正在进行"); this gate keeps the Kotlin side from
     * starting one just to fail.
     */
    private suspend fun <T> gated(block: suspend () -> T): T {
        if (!runGate.tryAcquire()) throw IOException(context.getString(R.string.error_busy))
        try {
            return block()
        } finally {
            runGate.release()
        }
    }

    // ------------------------------------------------------------ preparation

    /** A Go folder plus the identity the app's display caches key it by. */
    private data class RunItem(
        /** SAF tree URI (or carried-over local path) for a folder; null for an album. */
        val key: String?,
        /** MediaStore bucket id for an album; null for a folder. */
        val bucketId: Long?,
        val label: String,
        /** Absolute local root exactly as Go reports it in `progress.folder`. */
        val localRoot: String,
        val folder: BackupFolder,
    )

    private data class PreparedRun(
        val items: List<RunItem>,
        val errors: List<String>,
    )

    private suspend fun prepareFolderRun(settings: AppSettings): PreparedRun {
        val job = currentCoroutineContext()[Job]
        val staged = SafStaging.stageFolders(context, settings.folders) { job?.isActive == false }
        currentCoroutineContext().ensureActive()
        val errors = mutableListOf<String>()
        val items = staged.mapNotNull { stagedFolder ->
            val path = stagedFolder.path
            if (path == null) {
                errors += "${stagedFolder.entry.name}: ${stagedFolder.error ?: "无法读取文件夹"}"
                return@mapNotNull null
            }
            val local = normalizeLocalPath(path)
            RunItem(
                key = stagedFolder.entry.uri,
                bucketId = null,
                label = stagedFolder.entry.name,
                localRoot = local,
                folder = BackupFolder(
                    local = local,
                    remote = safeRemoteSegment(stagedFolder.entry.name, "文件夹"),
                    dest = settings.folderDestination(stagedFolder.entry),
                    // Always explicit: Go treats null as "follow the global
                    // switch", while the Kotlin scope also covers per-tree
                    // opt-outs (an empty scope means nothing is encrypted).
                    encrypt = settings.encryptsFolder(stagedFolder.entry.uri),
                    // 相册不带这个开关，只有文件夹备份会同步删除云端文件。
                    deleteRemoved = stagedFolder.entry.deleteRemoved,
                ),
            )
        }
        return PreparedRun(items, errors)
    }

    private fun prepareAlbumRun(settings: AppSettings): PreparedRun {
        val albums = container.mediaScanner.scanBlocking()
            .filter { it.bucketId in settings.selectedAlbums && it.itemCount > 0 }
        if (albums.isEmpty()) throw IOException(context.getString(R.string.error_no_albums))
        val errors = mutableListOf<String>()
        val items = albums.mapNotNull { album ->
            val rawPath = album.path.trim()
            if (!rawPath.startsWith("/") || isTrashPath(rawPath)) {
                // Go can only read a local directory; never report a fake
                // success for an album whose DATA path the provider hid.
                errors += "${album.displayName}: 没有可读的相册目录"
                return@mapNotNull null
            }
            val local = normalizeLocalPath(rawPath)
            RunItem(
                key = null,
                bucketId = album.bucketId,
                label = album.displayName,
                localRoot = local,
                folder = BackupFolder(
                    local = local,
                    remote = safeRemoteSegment(album.displayName, "未命名相册"),
                    // The album's own override, else `<dest>/相册` unless 相册备份
                    // has its own destination; the album makes a `<album name>`
                    // folder inside it, matching the Kotlin UI and Flutter.
                    dest = settings.albumDestination(album.bucketId),
                    encrypt = settings.encryptsAlbum(album.bucketId),
                ),
            )
        }
        return PreparedRun(items, errors)
    }

    private fun emptyRunMessage(errors: List<String>, fallback: String): String =
        if (errors.isEmpty()) fallback else "$fallback：${errors.first()}"

    private fun normalizeLocalPath(path: String): String = try {
        if (path.isBlank()) "" else File(path).toPath().normalize().toString()
    } catch (_: Exception) {
        path
    }

    // ------------------------------------------------------------- foreground

    /**
     * One foreground Go run with a live SSE subscription. The subscription is
     * established before `POST /api/backup/run`; the first event confirms the
     * stream is connected. `backup` events update the per-item tracker, while
     * `backup-conflicts` events are resolved through [resolveConflicts] and
     * answered with `POST /api/backup/conflicts`.
     *
     * The polling loop emits progress about every [POLL_INTERVAL_MS] and ends
     * when Go reports `running = false`. Cancellation (user 停止 / 取消) cancels
     * the Go run and rethrows [CancellationException] so [BackupService] keeps
     * its existing cancelled-record handling.
     */
    private suspend fun runForeground(
        api: BngApi,
        kind: RunKind,
        prepared: PreparedRun,
        resolveConflicts: (suspend (List<BackupConflict>) -> List<ConflictAction>?)?,
        onProgress: (RunSnapshot) -> Unit,
    ): TransferRecord = coroutineScope {
        val items = prepared.items
        val tracker = RunItemTracker(items)
        // One monotonic overall percentage per run: SSE events and the polling
        // loop can report the same run out of order, and the plan may still be
        // settled; the bar must never move backwards while the run is going.
        val progressGate = BackupProgressGate()
        val sseError = AtomicReference<Throwable?>(null)
        val cancelledByConflict = AtomicBoolean(false)
        val conflictError = AtomicReference<Throwable?>(null)
        // Run id of the conflict question this run was asked (0 until one
        // arrives): scopes the end-of-run cache cleanup to this run only.
        val conflictRunId = AtomicLong(0L)
        val collecting = AtomicBoolean(false)
        val ready = CompletableDeferred<Unit>()
        // `backup` SSE events and the polling loop both update the snapshot,
        // but onProgress is emitted at most about twice a second.
        val emitLock = Any()
        var lastEmitNanos = 0L
        fun emitIfDue(status: GoBackupStatus) {
            synchronized(emitLock) {
                val now = System.nanoTime()
                if (lastEmitNanos != 0L && now - lastEmitNanos < PROGRESS_INTERVAL_NANOS) return
                lastEmitNanos = now
                emitProgress(kind, items, tracker, progressGate, status, onProgress)
            }
        }

        val eventsJob = launch {
            try {
                api.events(reconnect = true).collect { event ->
                    ready.complete(Unit)
                    when (event.type) {
                        BngEventTypes.BACKUP -> if (collecting.get()) {
                            runCatching { event.backupStatus() }
                                .getOrNull()
                                ?.let {
                                    tracker.observe(it)
                                    emitIfDue(it)
                                }
                        }
                        BngEventTypes.BACKUP_CONFLICTS -> if (collecting.get()) {
                            val payload = runCatching { event.backupConflicts() }.getOrNull()
                            if (payload == null) {
                                if (conflictError.compareAndSet(null, IOException("冲突事件无法解析"))) {
                                    withContext(NonCancellable) {
                                        runCatching { api.cancelBackup() }
                                    }
                                }
                            } else {
                                handleConflicts(
                                    api = api,
                                    event = payload,
                                    resolveConflicts = resolveConflicts,
                                    cancelledByConflict = cancelledByConflict,
                                    conflictError = conflictError,
                                    conflictRunId = conflictRunId,
                                )
                            }
                        }
                    }
                }
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                if (ready.isActive) {
                    ready.completeExceptionally(e)
                } else {
                    sseError.compareAndSet(null, e)
                    withContext(NonCancellable) { runCatching { api.cancelBackup() } }
                }
            }
        }

        var runStarted = false
        try {
            val connected = try {
                withTimeoutOrNull(SSE_CONNECT_TIMEOUT_MS) { ready.await() }
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                throw IOException(
                    "无法订阅本机核心事件流，备份未开始：${e.displayMessage()}",
                    e,
                )
            }
            if (connected == null) {
                throw IOException("无法订阅本机核心事件流，备份未开始")
            }

            collecting.set(true)
            val started = try {
                api.runBackupFolders(items.map { it.folder }, background = false)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                throw e.toBackupError()
            }
            runStarted = true
            tracker.observe(started)
            emitIfDue(started)
            var status = started

            while (status.running) {
                if (cancelledByConflict.get()) {
                    throw CancellationException(ConflictBridge.CANCELLED_MESSAGE)
                }
                conflictError.get()?.let {
                    throw IOException("冲突选择发送失败：${it.displayMessage()}", it)
                }
                sseError.get()?.let {
                    throw IOException("本机核心事件流中断，备份已取消：${it.displayMessage()}", it)
                }
                delay(POLL_INTERVAL_MS)
                status = pollBackupStatus(api)
                tracker.observe(status)
                emitIfDue(status)
            }

            if (cancelledByConflict.get()) {
                throw CancellationException(ConflictBridge.CANCELLED_MESSAGE)
            }
            conflictError.get()?.let {
                throw IOException("冲突选择发送失败：${it.displayMessage()}", it)
            }
            // A pause is not a cancellation: Go has already wound the run down
            // and keeps the pause flag so 继续 can pick up from the uploaded
            // files. Keep the typed exception out of the API-cancel path below
            // and let BackupService end the run without a cancelled record.
            if (status.paused) throw BackupPausedException()
            finishRun(kind, items, status, tracker)
        } catch (e: CancellationException) {
            // The service cancels the job for 取消; also stop the Go run so it
            // does not keep uploading after the notification/service is gone.
            // This also runs for a cancellation that arrives while the POST is
            // in flight, where Go may already have accepted the run.
            withContext(NonCancellable) { runCatching { api.cancelBackup() } }
            throw e
        } catch (e: BackupPausedException) {
            // Go already stopped the run; /api/backup/cancel would be a no-op
            // while paused and must not clear the pause flag 继续 depends on.
            throw e
        } catch (e: Exception) {
            if (runStarted) {
                withContext(NonCancellable) { runCatching { api.cancelBackup() } }
            }
            throw e
        } finally {
            collecting.set(false)
            eventsJob.cancel()
            // Backstop: the conflict question and its disk cache never outlive
            // the run that asked it. Scoped to this run's id: a run that never
            // asked (or failed to start) must not drop another run's question.
            // A waiting resolve was already released by cancelling eventsJob;
            // answer/cancel and the timeout clear the cache first.
            conflictRunId.get().takeIf { it > 0L }?.let { container.conflicts.finishRun(it) }
        }
    }

    /**
     * Answers one `backup-conflicts` batch. Go waits for exactly one decision
     * per conflict (0 覆盖 / 1 记忆跳过 / 2 不记忆跳过, same order). A missing
     * resolver or a `null` answer becomes decision 2 so Go cannot wait forever
     * and still asks again next run. 取消 from the dialog
     * ([ConflictBridge.cancel]) makes the resolver throw [CancellationException];
     * this cancels the Go run and remembers that the run was cancelled so the
     * polling loop stops.
     */
    private suspend fun handleConflicts(
        api: BngApi,
        event: BackupConflictsEvent,
        resolveConflicts: (suspend (List<BackupConflict>) -> List<ConflictAction>?)?,
        cancelledByConflict: AtomicBoolean,
        conflictError: AtomicReference<Throwable?>,
        conflictRunId: AtomicLong,
    ) {
        val conflicts = event.conflicts.map { it.toBackupConflict() }
        if (conflicts.isEmpty()) return
        if (event.runId > 0L) conflictRunId.set(event.runId)
        if (resolveConflicts != null) {
            // The resolver lambda carries only the conflicts; hand it the run id
            // so ConflictBridge caches the batch against the right run.
            container.conflicts.noteRun(event.runId)
        }
        val actions: List<ConflictAction>? = if (resolveConflicts == null) {
            null
        } else {
            try {
                resolveConflicts(conflicts)
            } catch (e: CancellationException) {
                cancelledByConflict.set(true)
                withContext(NonCancellable) { runCatching { api.cancelBackup() } }
                return
            } catch (e: Exception) {
                conflictError.compareAndSet(null, e)
                withContext(NonCancellable) { runCatching { api.cancelBackup() } }
                return
            }
        }
        val decisions = conflictDecisions(actions, conflicts.size)
        try {
            api.resolveBackupConflicts(event.runId, decisions)
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            conflictError.compareAndSet(null, e)
            withContext(NonCancellable) { runCatching { api.cancelBackup() } }
        }
    }

    // ------------------------------------------------------------- background

    /**
     * One scheduled Go run (`background: true`). Go never asks about conflicts
     * for a background run, so no SSE stream is needed; the status is polled
     * until `running = false`. Returns null when Go did not start a run
     * (autoBlocked, paused) so the worker does not write a fake history item.
     */
    private suspend fun runBackgroundRun(
        api: BngApi,
        kind: RunKind,
        prepared: PreparedRun,
        onProgress: (RunSnapshot) -> Unit,
    ): TransferRecord? {
        val items = prepared.items
        val tracker = RunItemTracker(items)
        val progressGate = BackupProgressGate()
        val started = try {
            api.runBackupFolders(items.map { it.folder }, background = true)
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            throw e.toBackupError()
        }
        if (!started.running) {
            if (started.paused || started.autoBlocked.isNotEmpty()) return null
            // Go finished so fast that the reply already says running = false
            // (an empty tree, say). Treat it as the final status.
            tracker.observe(started)
            return finishRun(kind, items, started, tracker)
        }
        tracker.observe(started)
        emitProgress(kind, items, tracker, progressGate, started, onProgress)
        var status = started
        try {
            while (status.running) {
                delay(POLL_INTERVAL_MS)
                status = pollBackupStatus(api)
                tracker.observe(status)
                emitProgress(kind, items, tracker, progressGate, status, onProgress)
            }
            if (status.paused) return null
            return finishRun(kind, items, status, tracker)
        } catch (e: CancellationException) {
            withContext(NonCancellable) { runCatching { api.cancelBackup() } }
            throw e
        } catch (e: Exception) {
            withContext(NonCancellable) { runCatching { api.cancelBackup() } }
            throw e
        }
    }

    // --------------------------------------------------------------- result

    /**
     * Builds the finished [TransferRecord] from Go's final status and updates
     * the per-folder / per-album [BackupStatusStore] cache.
     *
     * Go reports one aggregate result for the whole run, including the local
     * bytes uploaded. A single-item run therefore gets exact counts; for a
     * multi-item run the tracker attributes the run's file counters to the
     * folder Go was working on (`progress.folder`), which is an approximation
     * for the display cache only — `backup-state.json` in Go remains the
     * authority.
     */
    private fun finishRun(
        kind: RunKind,
        items: List<RunItem>,
        finalStatus: GoBackupStatus,
        tracker: RunItemTracker,
    ): TransferRecord {
        tracker.finish(finalStatus)
        val finishedAt = System.currentTimeMillis()
        val errors = finalErrors(finalStatus)
        val record = TransferRecord(
            id = UUID.randomUUID().toString(),
            kind = if (kind == RunKind.Folder) KIND_FOLDER else KIND_ALBUM,
            label = context.getString(
                if (kind == RunKind.Folder) R.string.notify_title_folder else R.string.notify_title_album,
            ),
            finishedAt = finishedAt,
            uploaded = finalStatus.uploaded,
            skipped = finalStatus.skipped,
            failed = finalStatus.failed,
            bytes = finalStatus.bytes,
            cancelled = false,
            errors = errors.take(MAX_ERRORS),
        )
        updateItemStatuses(kind, items, finalStatus, tracker, finishedAt)
        return record
    }

    private fun updateItemStatuses(
        kind: RunKind,
        items: List<RunItem>,
        finalStatus: GoBackupStatus,
        tracker: RunItemTracker,
        finishedAt: Long,
    ) {
        val single = items.size == 1
        items.forEachIndexed { index, item ->
            val status = BackupStatus(
                lastBackupAt = finishedAt,
                uploaded = if (single) finalStatus.uploaded else tracker.uploaded(index),
                skipped = if (single) finalStatus.skipped else tracker.skipped(index),
                failed = if (single) finalStatus.failed else tracker.failed(index),
                bytes = if (single) finalStatus.bytes else 0,
                files = if (single) finalStatus.plan else tracker.files(index),
                errors = itemErrors(finalStatus, item, single).take(ERRORS_PER_ITEM),
            )
            when (kind) {
                RunKind.Folder -> item.key?.let { container.statusStore.updateFolder(it, status) }
                RunKind.Album -> item.bucketId?.let { container.statusStore.updateAlbum(it, status) }
            }
        }
    }

    private fun finalErrors(status: GoBackupStatus): List<String> = buildList {
        if (status.lastError.isNotBlank()) add(status.lastError)
        addAll(status.errors)
    }.distinct()

    /**
     * Errors that belong to one item. Go's file errors start with `backup
     * <absolute local path>`, so the item whose local root is a prefix can be
     * picked out; a generic run-level error (e.g. a conflict failure) goes to
     * the single item only.
     */
    private fun itemErrors(
        status: GoBackupStatus,
        item: RunItem,
        single: Boolean,
    ): List<String> {
        val fileErrors = if (single) {
            status.errors
        } else {
            status.errors.filter { it.contains(item.localRoot) }
        }
        val withLast = if (status.lastError.isNotBlank() &&
            (single || status.lastError.contains(item.localRoot))
        ) {
            listOf(status.lastError) + fileErrors
        } else {
            fileErrors
        }
        return withLast.distinct()
    }

    private fun finishRecord(record: TransferRecord, kind: String) {
        container.transferStore.add(record)
        container.statusStore.setLastResult(
            LastResult(
                finishedAt = record.finishedAt,
                kind = kind,
                uploaded = record.uploaded,
                skipped = record.skipped,
                failed = record.failed,
                bytes = record.bytes,
                errors = record.errors,
                cancelled = record.cancelled,
            ),
        )
    }

    private fun TransferRecord.prependErrors(extra: List<String>): TransferRecord =
        if (extra.isEmpty()) {
            this
        } else {
            copy(errors = (extra + errors).distinct().take(MAX_ERRORS))
        }

    private fun kindKey(kind: RunKind): String =
        if (kind == RunKind.Folder) BackupStatusStore.KIND_FOLDER else BackupStatusStore.KIND_ALBUM

    // ------------------------------------------------------------- progress

    /**
     * Emits the current run as a [RunSnapshot] for the service/notification:
     * the label follows `progress.folder` (the folder Go is on), the file,
     * bytes come from `progress` and Go's `files` list, the speed is the run's
     * aggregate upload speed ([backupUploadSpeed]), and the counters are the
     * run's current progress counters. [RunSnapshot.percent] is the run's
     * overall progress ([backupOverallFraction] through [BackupProgressGate]),
     * not the current file's; [RunSnapshot.done] / [RunSnapshot.total] stay the
     * current file's bytes. The Go run is one segment in this UI, so step is
     * 1 / 1.
     */
    private fun emitProgress(
        kind: RunKind,
        items: List<RunItem>,
        tracker: RunItemTracker,
        gate: BackupProgressGate,
        status: GoBackupStatus,
        onProgress: (RunSnapshot) -> Unit,
    ) {
        val progress = status.progress
        val currentFile = currentFile(status, progress)
        val file = progress.file.ifBlank { currentFile?.file.orEmpty() }
        val done = if (progress.total > 0) progress.done else currentFile?.done ?: 0L
        val total = if (progress.total > 0) progress.total else currentFile?.total ?: 0L
        val percent = gate.percent(status)
        val label = tracker.currentIndex()?.let { items.getOrNull(it)?.label }
            ?: items.singleOrNull()?.label
            ?: context.getString(
                if (kind == RunKind.Folder) R.string.notify_title_folder else R.string.notify_title_album,
            )
        val uploaded = if (status.running) progress.uploaded else status.uploaded
        val skipped = if (status.running) progress.skipped else status.skipped
        val failed = if (status.running) progress.failed else status.failed
        onProgress(
            RunSnapshot(
                kind = kind,
                label = label,
                file = file,
                percent = percent,
                done = done,
                total = total,
                uploaded = uploaded,
                skipped = skipped,
                failed = failed,
                // Aggregate of every uploading file, not just the current
                // one: the progress card and notification show the run's
                // whole upload bandwidth.
                bytesPerSecond = backupUploadSpeed(status),
                stepIndex = 1,
                stepCount = 1,
            ),
        )
    }

    private fun currentFile(
        status: GoBackupStatus,
        progress: BackupProgress,
    ): BackupFileProgress? {
        if (progress.remote.isNotEmpty()) {
            status.files.firstOrNull { it.remote == progress.remote }?.let { return it }
        }
        if (progress.file.isNotEmpty()) {
            status.files.firstOrNull { it.file == progress.file }?.let { return it }
        }
        return status.files.firstOrNull { it.state == "uploading" }
    }

    // -------------------------------------------------------------- Go core

    /**
     * Resolves the shared Go client and verifies the core is signed in.
     *
     * There is no fallback to the old Kotlin engine: a missing core and a
     * logged-out core (`phase = login`) are explicit Chinese errors. While the
     * core is still booting (or its loopback port just came up), the call waits
     * a few seconds before giving up.
     */
    private suspend fun requireApi(): BngApi {
        val api = container.bngApi ?: throw IOException(CORE_UNAVAILABLE)
        val deadline = System.nanoTime() + CORE_READY_WAIT_MS * 1_000_000L
        var connectionError: Throwable? = null
        while (true) {
            val status = try {
                api.status()
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                connectionError = e
                null
            }
            if (status != null) {
                connectionError = null
                when (status.phase) {
                    CorePhase.Ready -> return api
                    CorePhase.Login -> throw IOException(context.getString(R.string.backup_need_login))
                    CorePhase.Booting -> Unit
                }
            }
            if (System.nanoTime() >= deadline) {
                connectionError?.let {
                    throw IOException("无法连接本机 Go 核心：${it.displayMessage()}", it)
                }
                throw IOException("Go 核心尚未就绪，请稍后再试")
            }
            delay(CORE_READY_POLL_MS)
        }
    }

    /** Polls `GET /api/backup`, retrying a transient loopback failure a few times. */
    private suspend fun pollBackupStatus(api: BngApi): GoBackupStatus {
        var last: Throwable? = null
        for (attempt in 0 until POLL_RETRIES) {
            try {
                return api.backupStatus()
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                last = e
            }
            if (attempt < POLL_RETRIES - 1) delay(POLL_RETRY_DELAY_MS)
        }
        throw IOException("无法读取备份进度：${last?.displayMessage() ?: "未知错误"}", last)
    }

    private fun Throwable.toBackupError(): IOException =
        if (this is IOException) this else IOException(displayMessage(), this)

    private fun Throwable.displayMessage(): String =
        message?.takeIf { it.isNotBlank() } ?: javaClass.simpleName

    /** A single netdisk path segment: no separators, no blank names. */
    private fun safeRemoteSegment(raw: String, fallback: String): String =
        raw.trim().replace('/', '_').replace('\\', '_').ifBlank { fallback }

    // -------------------------------------------------------------- tracker

    /**
     * Attributes Go's aggregate run counters to the folder/album that was being
     * worked on. Go walks and uploads folders in order and every report carries
     * `Folder`, so the deltas between two observations belong to that item.
     * Sampling can coalesce a folder boundary, which is acceptable for the
     * display cache; a one-item run uses Go's final counters directly instead.
     */
    private class RunItemTracker(private val items: List<RunItem>) {
        private val indexByRoot: Map<String, Int> = items.withIndex().associate { (index, item) ->
            item.localRoot to index
        }
        private val uploaded = IntArray(items.size)
        private val skipped = IntArray(items.size)
        private val failed = IntArray(items.size)
        private val files = IntArray(items.size)
        private val lock = Any()
        private var lastUploaded = 0
        private var lastSkipped = 0
        private var lastFailed = 0
        private var lastFiles = 0
        private var current = -1

        fun observe(status: GoBackupStatus) {
            synchronized(lock) { observeLocked(status) }
        }

        fun finish(status: GoBackupStatus) {
            synchronized(lock) {
                observeLocked(status)
                val target = when {
                    items.size == 1 -> 0
                    current >= 0 -> current
                    else -> 0
                }
                attribute(
                    index = target,
                    up = status.uploaded - lastUploaded,
                    skip = status.skipped - lastSkipped,
                    fail = status.failed - lastFailed,
                    found = status.plan - lastFiles,
                )
                lastUploaded = maxOf(lastUploaded, status.uploaded)
                lastSkipped = maxOf(lastSkipped, status.skipped)
                lastFailed = maxOf(lastFailed, status.failed)
                lastFiles = maxOf(lastFiles, status.plan)
            }
        }

        /** Index of the item Go most recently reported working on, if any. */
        fun currentIndex(): Int? = synchronized(lock) { current.takeIf { it >= 0 } }

        fun uploaded(index: Int): Int = synchronized(lock) { uploaded.getOrElse(index) { 0 } }

        fun skipped(index: Int): Int = synchronized(lock) { skipped.getOrElse(index) { 0 } }

        fun failed(index: Int): Int = synchronized(lock) { failed.getOrElse(index) { 0 } }

        fun files(index: Int): Int = synchronized(lock) { files.getOrElse(index) { 0 } }

        private fun observeLocked(status: GoBackupStatus) {
            val progress = status.progress
            val reported = indexOf(progress.folder)
            if (reported >= 0) current = reported
            val target = when {
                reported >= 0 -> reported
                current >= 0 -> current
                items.size == 1 -> 0
                else -> -1
            }
            if (target < 0) return
            attribute(
                index = target,
                up = progress.uploaded - lastUploaded,
                skip = progress.skipped - lastSkipped,
                fail = progress.failed - lastFailed,
                found = progress.files - lastFiles,
            )
            lastUploaded = maxOf(lastUploaded, progress.uploaded)
            lastSkipped = maxOf(lastSkipped, progress.skipped)
            lastFailed = maxOf(lastFailed, progress.failed)
            lastFiles = maxOf(lastFiles, progress.files)
        }

        private fun indexOf(root: String): Int {
            if (root.isBlank()) return -1
            return indexByRoot[root] ?: indexByRoot[normalize(root)] ?: -1
        }

        private fun normalize(path: String): String = try {
            File(path).toPath().normalize().toString()
        } catch (_: Exception) {
            path
        }

        private fun attribute(index: Int, up: Int, skip: Int, fail: Int, found: Int) {
            if (index !in items.indices) return
            uploaded[index] += up.coerceAtLeast(0)
            skipped[index] += skip.coerceAtLeast(0)
            failed[index] += fail.coerceAtLeast(0)
            files[index] += found.coerceAtLeast(0)
        }
    }

    private val runGate = java.util.concurrent.Semaphore(1)

    companion object {
        const val KIND_FOLDER = "folder"
        const val KIND_ALBUM = "album"

        /** How often the foreground polling loop emits progress (~2 per second). */
        private const val POLL_INTERVAL_MS = 500L
        private const val PROGRESS_INTERVAL_NANOS = 500_000_000L

        /** Go sends status + index as soon as the SSE stream opens. */
        private const val SSE_CONNECT_TIMEOUT_MS = 15_000L

        private const val POLL_RETRIES = 3
        private const val POLL_RETRY_DELAY_MS = 300L
        private const val CORE_READY_WAIT_MS = 5_000L
        private const val CORE_READY_POLL_MS = 200L
        private const val ERRORS_PER_ITEM = 5
        private const val MAX_ERRORS = 40
        private const val CORE_UNAVAILABLE = "Go 核心未运行，无法备份"

        /** Stable, filesystem-safe key for a tree/album identity. */
        internal fun digest(value: String): String {
            val bytes = MessageDigest.getInstance("SHA-256")
                .digest(value.toByteArray(Charsets.UTF_8))
            return bytes.take(12).joinToString("") { "%02x".format(it) }
        }
    }
}
