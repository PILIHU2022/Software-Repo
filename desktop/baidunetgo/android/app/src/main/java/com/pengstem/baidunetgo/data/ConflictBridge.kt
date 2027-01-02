package com.pengstem.baidunetgo.data

import java.io.File
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.withTimeoutOrNull

/**
 * One batch of conflicts the backup engine found and asks the user about.
 *
 * [id] changes for every batch, so the UI can reset its per-row choices when a
 * new batch replaces an old one (the engine asks once per conflicting file
 * group of one run and waits for the answer before continuing).
 *
 * [runId] is the Go run the answer belongs to (0 when an older cache did not
 * record one). [restored] marks a batch loaded from the local disk cache at
 * startup; [backendRestored] marks one rebuilt from Go's `pendingConflicts`
 * status because no in-process coroutine is waiting for it (after a process
 * restart or for a run resumed straight through the HTTP API). Both have no
 * waiting deferred, so answering them is the ViewModel's job to POST.
 */
data class PendingConflicts(
    val id: Long,
    val kind: RunKind,
    val conflicts: List<BackupConflict>,
    val runId: Long = 0L,
    /** Loaded from `pending_batch.json` at construction: no local waiter yet. */
    val restored: Boolean = false,
    /** Rebuilt from `GET /api/backup` `pendingConflicts`: Go is waiting, no local waiter. */
    val backendRestored: Boolean = false,
)

/**
 * The bridge between the Go backup run driven by [BackupRunner] inside
 * [com.pengstem.baidunetgo.service.BackupService] and the Compose dialog that
 * lets the user decide what to do with same-name files whose cloud copy is
 * not this app's last upload.
 *
 * The Go run suspends in [resolve] until the UI answers ([answer]), the user
 * cancels the whole run ([cancel]), the timeout elapses, or the run ends. A
 * missing answer (invisible UI at the moment the question arrives, a timeout,
 * a superseded batch) returns `null`; [BackupRunner] translates that into Go's
 * *unremembered* skip (decision 2, `SkipUnremembered`), so the Go core never
 * waits forever and the next foreground run still asks about the same
 * conflict. An explicit [ConflictAction.Skip] is sent as a remembered skip
 * (decision 1). [cancel] instead makes [resolve] throw a
 * [CancellationException]; the runner then cancels the Go run — pressing
 * 取消（停止本次备份） must not let the rest of the run upload.
 *
 * **The batch survives the UI going away.** OnPause / going to the background
 * ([setVisible] false) no longer abandons a question that was already shown:
 * the conflict is kept both in memory and in the local disk cache
 * (`pending_batch.json`, see [ConflictCacheStore]) so the user can go compare
 * the files and come back to the same dialog; the run waits for that answer
 * (up to [timeoutMillis]). A *new* batch that arrives while the UI is not
 * visible is still skipped at once without publishing — that is what keeps
 * background runs / a backgrounded app silent.
 *
 * The cache is removed as soon as the batch is answered, cancelled, the run
 * ends ([finishRun]) or Go reports the run is over ([reconcileBackend]). A
 * batch left on disk by an earlier process is restored in the constructor and
 * then reconciled with the backend: Go's `pendingConflicts` / `conflictRunId`
 * can upgrade it to a backend-restored question (after a process restart or
 * for a run resumed without a local runner), and a status without that
 * question deletes it so a finished run never leaves a stale dialog.
 */
class ConflictBridge(
    /**
     * Directory for `pending_batch.json`; null keeps everything in memory
     * (used by tests and any caller that does not want a disk cache).
     */
    cacheDir: File? = null,
    /** How long a visible UI gets to answer before the engine skips the files. */
    private val timeoutMillis: Long = DEFAULT_TIMEOUT_MILLIS,
) {

    private data class Request(
        val id: Long,
        val runId: Long,
        val kind: RunKind,
        val deferred: CompletableDeferred<List<ConflictAction>?>,
    )

    /** Guards [request], [visible], [nextId] and the publication of [_pending]. */
    private val lock = Any()

    private val cache = ConflictCacheStore(cacheDir)

    private var nextId = 1L
    private var request: Request? = null
    private var runIdHint = 0L

    @Volatile
    private var visible = false

    private val _pending = MutableStateFlow<PendingConflicts?>(null)

    /** The batch waiting for the user, or null when nothing is being asked. */
    val pending: StateFlow<PendingConflicts?> = _pending.asStateFlow()

    init {
        // A question cached by an earlier process: publish it at once so the
        // dialog is on screen before the first backend status arrives. The
        // ViewModel reconciles it with GET /api/backup: a still-open question
        // stays (upgraded to backendRestored), a finished run removes it.
        val cached = cache.load()
        if (cached != null) {
            synchronized(lock) {
                nextId = maxOf(nextId, cached.id + 1)
                _pending.value = PendingConflicts(
                    id = cached.id,
                    kind = cached.kind,
                    conflicts = cached.conflicts,
                    runId = cached.runId,
                    restored = true,
                )
            }
        }
    }

    /**
     * The activity became visible / went away. Hiding no longer drops a batch
     * that was already shown: the question and its disk cache stay so the user
     * can come back and answer. New batches that arrive while hidden are still
     * skipped immediately in [resolve], so a background run never pops a dialog.
     */
    fun setVisible(value: Boolean) {
        synchronized(lock) { visible = value }
    }

    fun isVisible(): Boolean = visible

    /** Whether an in-process [resolve] coroutine is currently waiting on [id]. */
    fun isAwaiting(id: Long): Boolean = synchronized(lock) { request?.id == id }

    /**
     * Records the run id of the conflict question the runner is about to hand
     * to [resolve]. The service's resolver lambda only receives the conflict
     * list, so the runner notes the event's `runId` here first; [resolve]
     * consumes it for the published batch and its cache entry.
     */
    fun noteRun(runId: Long) {
        synchronized(lock) { runIdHint = if (runId > 0L) runId else 0L }
    }

    /**
     * Suspends until the user decides, then returns one action per conflict (in
     * the same order as [conflicts]). Returns null when the engine should skip
     * the files without recording anything: the UI is not visible when a new
     * batch arrives, there is nothing to ask, the timeout elapsed, the batch was
     * superseded or the run ended. Throws a [CancellationException] when the
     * user pressed 取消（停止本次备份） ([cancel]), which aborts the whole run
     * before uploads.
     *
     * [runId] is the Go run the batch belongs to; it is cached with the batch
     * so an answer that has to be posted later (restored batch) addresses the
     * right run. Every waiting batch is written to the local cache before the
     * flow publishes it and stays there until it is answered, cancelled, times
     * out, or the run ends.
     */
    suspend fun resolve(
        kind: RunKind,
        conflicts: List<BackupConflict>,
        runId: Long = 0L,
    ): List<ConflictAction>? {
        val deferred = CompletableDeferred<List<ConflictAction>?>()
        val id: Long
        val superseded: CompletableDeferred<List<ConflictAction>?>?
        synchronized(lock) {
            if (conflicts.isEmpty()) return null
            val hintedRunId = runId.takeIf { it > 0L } ?: runIdHint
            runIdHint = 0L
            val current = _pending.value
            // Re-delivering the cached/restored question is not a "new batch":
            // keep it (even if the UI is hidden), attach this waiter to its id
            // and keep waiting. A brand-new batch while hidden is skipped below.
            val restoring = current != null &&
                (current.restored || current.backendRestored) &&
                sameConflicts(current.conflicts, conflicts) &&
                (current.runId == 0L || runId == 0L || current.runId == runId)
            if (!visible && !restoring) return null
            // A batch still waiting (the engine only asks once at a time, but a
            // superseded run must not hang) is dropped.
            superseded = request?.deferred
            val effectiveRunId = hintedRunId.takeIf { it > 0L } ?: current?.runId ?: 0L
            id = if (restoring) current!!.id else nextId++
            request = Request(id, effectiveRunId, kind, deferred)
            val batch = PendingConflicts(
                id = id,
                kind = kind,
                conflicts = conflicts,
                runId = effectiveRunId,
            )
            // Cache first, then publish: a UI that reacts to the new batch must
            // already find the question on disk (and answering it must not race
            // a later cache write).
            cacheBatchLocked(batch)
            _pending.value = batch
        }
        superseded?.complete(null)

        return try {
            withTimeoutOrNull(timeoutMillis) { deferred.await() }
        } finally {
            synchronized(lock) {
                if (request?.id == id) {
                    request = null
                    if (_pending.value?.id == id) {
                        cache.clear()
                        _pending.value = null
                    }
                }
            }
        }
    }

    /**
     * The user pressed 开始上传: [actions] is one entry per conflict. A live
     * [resolve] receives them (and posts them to Go itself); a restored /
     * backend-restored batch has no waiter here, so the caller must POST the
     * answer to Go. Either way the published batch and the disk cache go away.
     */
    fun answer(id: Long, actions: List<ConflictAction>) {
        var waiting: CompletableDeferred<List<ConflictAction>?>? = null
        synchronized(lock) {
            val current = request
            when {
                current != null && current.id == id -> {
                    request = null
                    cache.clear()
                    _pending.value = null
                    waiting = current.deferred
                }
                current == null && _pending.value?.id == id -> {
                    // Restored from disk or rebuilt from the backend: no
                    // in-process coroutine is waiting; the caller posts to Go.
                    cache.clear()
                    _pending.value = null
                }
            }
        }
        waiting?.complete(actions)
    }

    /**
     * The user pressed 取消（停止本次备份）: the waiting [resolve] throws a
     * [CancellationException] instead of returning `null`, so the engine's
     * conflict callback aborts the run at once — before the non-conflicting
     * files are uploaded and their state saved. A `null` answer would mean
     * "just skip the conflicts and keep going", which is not what 取消 means.
     * A restored batch has no waiter to throw into; it is dropped together with
     * its cache file and the caller stops the Go run.
     */
    fun cancel(id: Long) {
        var waiting: CompletableDeferred<List<ConflictAction>?>? = null
        synchronized(lock) {
            val current = request
            when {
                current != null && current.id == id -> {
                    request = null
                    cache.clear()
                    _pending.value = null
                    waiting = current.deferred
                }
                current == null && _pending.value?.id == id -> {
                    cache.clear()
                    _pending.value = null
                }
            }
        }
        waiting?.completeExceptionally(CancellationException(CANCELLED_MESSAGE))
    }

    /**
     * Clears the batch and its disk cache when the run that owned it is over
     * (normal completion, paused, cancelled, failure). [runId] scopes the
     * cleanup — 0 means "whatever is pending", a batch of another run is left
     * alone — so a finishing run cannot remove another run's question. The
     * runner calls this from its end-of-run `finally`; a waiting [resolve] is
     * released by the runner cancelling its events job (or by the timeout), not
     * here, so a run that is finishing normally cannot be turned into a
     * conflict error.
     */
    fun finishRun(runId: Long = 0L) {
        synchronized(lock) {
            val current = _pending.value
            val live = request
            val currentRun = current?.runId ?: live?.runId ?: 0L
            if (runId != 0L && currentRun != 0L && currentRun != runId) return
            request = null
            runIdHint = 0L
            cache.clear()
            _pending.value = null
        }
    }

    /**
     * Aligns the bridge with one Go backup status / `backup-conflicts` event.
     *
     * - [running] false, or [conflicts] empty: Go has no open question. A
     *   restored or backend-restored batch is stale and is dropped with its
     *   cache (`running=false` also drops a live batch; the runner's own run-end
     *   path releases the waiter). A live batch with `running=true` and an empty
     *   `pendingConflicts` is left alone, because a transient status sent just
     *   before/after the question must not dismiss the dialog.
     * - [running] true and [conflicts] non-empty: Go is waiting. When a
     *   foreground runner already owns the live waiter, only a missing run id
     *   is filled in. Otherwise the batch becomes [PendingConflicts.backendRestored]
     *   (no in-process waiter) and is written to the cache, so a process that
     *   restarted or a run resumed through the HTTP API still shows the dialog
     *   and knows where to POST the answer.
     */
    fun reconcileBackend(
        runId: Long,
        conflicts: List<BackupConflict>,
        running: Boolean,
        kind: RunKind = RunKind.Folder,
    ) {
        synchronized(lock) {
            val current = _pending.value
            val live = request
            val open = running && conflicts.isNotEmpty()
            if (!open) {
                if (live != null) {
                    if (!running) {
                        // The run is over: forget the batch and its cache. The
                        // waiting resolve is aborted by the runner's events-job
                        // cancellation / timeout, not completed with null here.
                        request = null
                        cache.clear()
                        _pending.value = null
                    }
                } else if (current != null) {
                    cache.clear()
                    _pending.value = null
                }
                return
            }
            if (live != null) {
                // A foreground runner owns the question; keep its id/flags so
                // the dialog does not reset the user's per-row choices.
                if (current != null && current.runId == 0L && runId > 0L &&
                    sameConflicts(current.conflicts, conflicts)
                ) {
                    val updated = current.copy(runId = runId)
                    cacheBatchLocked(updated)
                    _pending.value = updated
                }
                return
            }
            val same = current != null &&
                sameConflicts(current.conflicts, conflicts) &&
                (current.runId == 0L || runId == 0L || current.runId == runId)
            if (same) {
                val updated = current!!.copy(
                    runId = runId.takeIf { it > 0L } ?: current.runId,
                    restored = false,
                    backendRestored = true,
                )
                if (updated != current) {
                    cacheBatchLocked(updated)
                    _pending.value = updated
                }
            } else {
                val id = nextId++
                val batch = PendingConflicts(
                    id = id,
                    kind = kind,
                    conflicts = conflicts,
                    runId = runId,
                    backendRestored = true,
                )
                cacheBatchLocked(batch)
                _pending.value = batch
            }
        }
    }

    /** Writes [batch] to the local cache; callers hold [lock]. */
    private fun cacheBatchLocked(batch: PendingConflicts) {
        cache.save(
            CachedConflictBatch(
                id = batch.id,
                runId = batch.runId,
                kind = batch.kind,
                conflicts = batch.conflicts,
                savedAt = System.currentTimeMillis(),
            ),
        )
    }

    private fun sameConflicts(a: List<BackupConflict>, b: List<BackupConflict>): Boolean =
        a.size == b.size && a.indices.all { a[it] == b[it] }

    companion object {
        /** The [CancellationException] message a cancelled batch carries. */
        const val CANCELLED_MESSAGE = "备份冲突已取消"

        /**
         * Thirty minutes: long enough for the user to leave the dialog, go
         * compare the two files and come back, short enough that a lost answer
         * cannot block a foreground service forever.
         */
        const val DEFAULT_TIMEOUT_MILLIS = 30L * 60_000L

        /** Go's error when `/api/backup/conflicts` arrives after the run ended. */
        const val QUESTION_GONE_MESSAGE = "这次备份已经没有在等待选择"
    }
}

/**
 * Whether a `/api/backup/conflicts` failure only says the run is no longer
 * waiting (it finished or was cancelled while the user was deciding). The
 * ViewModel treats that as already handled and silently drops the stale batch.
 */
internal fun isConflictQuestionGone(error: Throwable): Boolean =
    error.message?.contains(ConflictBridge.QUESTION_GONE_MESSAGE) == true
