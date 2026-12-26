package com.pengstem.baidunetgo.data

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
 */
data class PendingConflicts(
    val id: Long,
    val kind: RunKind,
    val conflicts: List<BackupConflict>,
)

/**
 * The bridge between the Go backup run driven by [BackupRunner] inside
 * [com.pengstem.baidunetgo.service.BackupService] and the Compose dialog that
 * lets the user decide what to do with same-name-but-different-content files.
 *
 * The Go run suspends in [resolve] until the UI answers ([answer]), the user
 * cancels the whole run ([cancel]) or the timeout elapses. A missing answer
 * (invisible UI, timeout, a superseded batch) returns `null`; [BackupRunner]
 * translates that into Go's *unremembered* skip (decision 2,
 * `SkipUnremembered`), so the Go core never waits forever and the next
 * foreground run still asks about the same conflict. An explicit
 * [ConflictAction.Skip] is sent as a remembered skip (decision 1).
 * [cancel] instead makes [resolve] throw a [CancellationException]; the runner
 * then cancels the Go run — pressing 取消（停止本次备份） must not let the rest of
 * the run upload.
 *
 * Visibility is tracked from the activity's `onResume`/`onPause`. A run that
 * reaches a conflict while the UI is not visible (the user left the app, or a
 * background worker runs) is skipped at once instead of waiting for a dialog
 * nobody can see — that is what makes background runs silent, and why they do
 * not remember their skips.
 *
 * [BackupWorker] runs the Go backup with `background = true` and never gets a
 * conflict question; the foreground service passes [resolve].
 */
class ConflictBridge(
    /** How long a visible UI gets to answer before the engine skips the files. */
    private val timeoutMillis: Long = DEFAULT_TIMEOUT_MILLIS,
) {

    private data class Request(
        val id: Long,
        val kind: RunKind,
        val deferred: CompletableDeferred<List<ConflictAction>?>,
    )

    /** Guards [request], [visible] and the publication of [_pending]. */
    private val lock = Any()

    private var nextId = 1L
    private var request: Request? = null

    @Volatile
    private var visible = false

    private val _pending = MutableStateFlow<PendingConflicts?>(null)

    /** The batch waiting for the user, or null when nothing is being asked. */
    val pending: StateFlow<PendingConflicts?> = _pending.asStateFlow()

    /**
     * The activity became visible / went away. Hiding abandons a waiting batch
     * (the engine skips those files, without remembering), so a dialog that is
     * no longer on screen can never keep a run waiting.
     */
    fun setVisible(value: Boolean) {
        val abandoned: CompletableDeferred<List<ConflictAction>?>?
        synchronized(lock) {
            visible = value
            if (value) {
                abandoned = null
            } else {
                abandoned = request?.deferred
                request = null
                _pending.value = null
            }
        }
        abandoned?.complete(null)
    }

    fun isVisible(): Boolean = visible

    /**
     * Suspends until the user decides, then returns one action per conflict (in
     * the same order as [conflicts]). Returns null when the engine should skip
     * the files without recording anything: the UI is not visible, there is
     * nothing to ask, the timeout elapsed, the UI went away or the batch was
     * superseded. Throws a [CancellationException] when the user pressed
     * 取消（停止本次备份） ([cancel]), which aborts the whole run before uploads.
     */
    suspend fun resolve(kind: RunKind, conflicts: List<BackupConflict>): List<ConflictAction>? {
        val deferred = CompletableDeferred<List<ConflictAction>?>()
        val id: Long
        val superseded: CompletableDeferred<List<ConflictAction>?>?
        synchronized(lock) {
            if (!visible || conflicts.isEmpty()) return null
            // A batch still waiting (the engine only asks once at a time, but a
            // superseded run must not hang) is dropped.
            superseded = request?.deferred
            id = nextId++
            request = Request(id, kind, deferred)
            _pending.value = PendingConflicts(id = id, kind = kind, conflicts = conflicts)
        }
        superseded?.complete(null)

        return try {
            withTimeoutOrNull(timeoutMillis) { deferred.await() }
        } finally {
            synchronized(lock) {
                if (request?.id == id) {
                    request = null
                    _pending.value = null
                }
            }
        }
    }

    /** The user pressed 开始上传: [actions] is one entry per conflict. */
    fun answer(id: Long, actions: List<ConflictAction>) {
        detach(id)?.complete(actions)
    }

    /**
     * The user pressed 取消（停止本次备份）: the waiting [resolve] throws a
     * [CancellationException] instead of returning `null`, so the engine's
     * conflict callback aborts the run at once — before the non-conflicting
     * files are uploaded and their state saved. A `null` answer would mean
     * "just skip the conflicts and keep going", which is not what 取消 means.
     */
    fun cancel(id: Long) {
        detach(id)?.completeExceptionally(CancellationException(CANCELLED_MESSAGE))
    }

    /** Removes batch [id] (when it is the current one) and returns its deferred. */
    private fun detach(id: Long): CompletableDeferred<List<ConflictAction>?>? =
        synchronized(lock) {
            val current = request
            if (current != null && current.id == id) {
                request = null
                _pending.value = null
                current.deferred
            } else {
                null
            }
        }

    companion object {
        /** The [CancellationException] message a cancelled batch carries. */
        const val CANCELLED_MESSAGE = "备份冲突已取消"

        /**
         * Ten minutes: long enough for a user who left the dialog open to come
         * back, short enough that a lost answer cannot block a foreground
         * service forever.
         */
        const val DEFAULT_TIMEOUT_MILLIS = 10L * 60_000L
    }
}
