package com.pengstem.baidunetgo.data

import java.io.File
import java.nio.file.Files
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The backup-conflict bridge: the batch is written to a local cache before it
 * is shown, survives the UI going to the background, is still there when a
 * new process restores it, and is deleted when answered, cancelled, timed out
 * or when the run ends. A new batch that arrives while the UI is hidden is
 * still skipped without remembering, and 取消 still aborts the engine with a
 * [CancellationException].
 *
 * Pure JVM: [ConflictBridge] / [ConflictCacheStore] are plain kotlinx
 * coroutines + JSON against a temporary directory, no Android involved.
 */
class ConflictBridgeTest {

    private fun conflict(
        path: String,
        remoteMd5: String = "fedcba9876543210fedcba9876543210",
        encrypted: Boolean = false,
    ) = BackupConflict(
        label = "相机",
        relativePath = path,
        remote = "/备份/相机/$path",
        localSize = 1024,
        localModified = 1_000L,
        localCreated = 900L,
        localMd5 = "0123456789abcdef0123456789abcdef",
        remoteSize = 2048,
        remoteModified = 2_000L,
        remoteCreated = 800L,
        remoteMd5 = remoteMd5,
        encrypted = encrypted,
    )

    private fun cacheFile(dir: File): File = File(dir, ConflictCacheStore.FILE_NAME)

    private fun withCacheDir(block: (File) -> Unit) {
        val dir = Files.createTempDirectory("conflict-bridge-test").toFile()
        try {
            block(dir)
        } finally {
            dir.deleteRecursively()
        }
    }

    /**
     * Runs [ConflictBridge.resolve] on another thread and returns its outcome.
     * The result is wrapped so a cancellation raised by 取消 does not cancel the
     * test coroutine before the assertion runs.
     */
    private fun CoroutineScope.startResolve(
        bridge: ConflictBridge,
        conflicts: List<BackupConflict>,
        kind: RunKind = RunKind.Folder,
        runId: Long = 0L,
    ): CompletableDeferred<Result<List<ConflictAction>?>> {
        val outcome = CompletableDeferred<Result<List<ConflictAction>?>>()
        launch(Dispatchers.Default) {
            outcome.complete(runCatching { bridge.resolve(kind, conflicts, runId) })
        }
        return outcome
    }

    @Test
    fun invisibleUiSkipsAtOnceWithoutPublishing() = runBlocking {
        val bridge = ConflictBridge()
        val conflicts = listOf(conflict("a.jpg"))

        assertNull(bridge.resolve(RunKind.Folder, conflicts))
        assertNull(bridge.pending.value)
    }

    @Test
    fun newBatchWhileHiddenIsSkippedAndNotCached() = withCacheDir { dir ->
        runBlocking {
            val bridge = ConflictBridge(cacheDir = dir)
            // A foreground run that reaches its first conflict while the app is
            // already in the background stays silent: skip without remembering,
            // no dialog and nothing written to the cache.
            assertNull(bridge.resolve(RunKind.Folder, listOf(conflict("a.jpg")), runId = 42L))
            assertNull(bridge.pending.value)
            assertFalse(cacheFile(dir).isFile)
        }
    }

    @Test
    fun emptyBatchIsSkippedWithoutAsking() = runBlocking {
        val bridge = ConflictBridge()
        bridge.setVisible(true)

        assertNull(bridge.resolve(RunKind.Album, emptyList()))
        assertNull(bridge.pending.value)
    }

    @Test
    fun answerReachesTheEngineRowByRowAndClearsTheBatch() = runBlocking {
        val bridge = ConflictBridge()
        bridge.setVisible(true)
        val outcome = startResolve(bridge, listOf(conflict("a.jpg"), conflict("b.jpg")))

        val pending = withTimeout(5_000) { bridge.pending.first { it != null } }!!
        assertEquals(RunKind.Folder, pending.kind)
        assertEquals(2, pending.conflicts.size)
        assertEquals("a.jpg", pending.conflicts[0].relativePath)

        // Per-row answers keep the order of the batch.
        bridge.answer(pending.id, listOf(ConflictAction.Overwrite, ConflictAction.Skip))

        val actions = withTimeout(5_000) { outcome.await() }.getOrThrow()
        assertEquals(listOf(ConflictAction.Overwrite, ConflictAction.Skip), actions)
        assertNull(bridge.pending.value)
    }

    @Test
    fun hidingTheUiKeepsTheBatchCachedUntilAnswered() = withCacheDir { dir ->
        runBlocking {
            val bridge = ConflictBridge(cacheDir = dir)
            bridge.setVisible(true)
            val outcome = startResolve(bridge, listOf(conflict("a.jpg")), runId = 42L)
            val pending = withTimeout(5_000) { bridge.pending.first { it != null } }!!
            assertEquals(42L, pending.runId)
            assertTrue(
                "resolve must write the batch to disk before it is shown",
                cacheFile(dir).isFile,
            )

            // onPause: the dialog goes away, but the question, its waiter and the
            // cache stay so the user can go compare the files and come back.
            bridge.setVisible(false)
            assertEquals(pending.id, bridge.pending.value?.id)
            assertEquals(pending.conflicts, bridge.pending.value?.conflicts)
            assertTrue(bridge.isAwaiting(pending.id))
            assertTrue(cacheFile(dir).isFile)
            assertFalse("the engine must still be waiting for the user", outcome.isCompleted)

            // Returning to the app shows the same question; answering reaches the
            // waiting engine and deletes the cache.
            bridge.setVisible(true)
            bridge.answer(pending.id, listOf(ConflictAction.Overwrite))
            assertEquals(
                listOf(ConflictAction.Overwrite),
                withTimeout(5_000) { outcome.await() }.getOrThrow(),
            )
            assertNull(bridge.pending.value)
            assertFalse("answering deletes the local cache", cacheFile(dir).isFile)
        }
    }

    @Test
    fun cancelAbortsTheEngineAndDeletesTheCache() = withCacheDir { dir ->
        runBlocking {
            val bridge = ConflictBridge(cacheDir = dir)
            bridge.setVisible(true)
            val outcome = startResolve(bridge, listOf(conflict("a.jpg")), runId = 42L)
            val pending = withTimeout(5_000) { bridge.pending.first { it != null } }!!
            assertTrue(cacheFile(dir).isFile)

            bridge.cancel(pending.id)

            // A null answer would only skip the conflicts and keep uploading; 取消
            // must abort the run, so resolve throws instead.
            val failure = withTimeout(5_000) { outcome.await() }.exceptionOrNull()
            assertTrue("expected CancellationException, got $failure", failure is CancellationException)
            assertEquals(ConflictBridge.CANCELLED_MESSAGE, failure?.message)
            assertNull(bridge.pending.value)
            assertFalse("cancelling deletes the local cache", cacheFile(dir).isFile)
        }
    }

    @Test
    fun timeoutSkipsWithoutRememberingAndDeletesTheCache() = withCacheDir { dir ->
        runBlocking {
            val bridge = ConflictBridge(cacheDir = dir, timeoutMillis = 250L)
            bridge.setVisible(true)
            val outcome = startResolve(bridge, listOf(conflict("a.jpg")), runId = 42L)
            val pending = withTimeout(5_000) { bridge.pending.first { it != null } }!!
            assertTrue(cacheFile(dir).isFile)

            assertNull(withTimeout(5_000) { outcome.await() }.getOrThrow())
            assertNull(bridge.pending.value)
            assertFalse("a timed-out batch must not stay cached", cacheFile(dir).isFile)
            assertFalse(bridge.isAwaiting(pending.id))
        }
    }

    @Test
    fun answeringAnUnknownBatchChangesNothing() = withCacheDir { dir ->
        runBlocking {
            val bridge = ConflictBridge(cacheDir = dir)
            bridge.setVisible(true)
            val outcome = startResolve(bridge, listOf(conflict("a.jpg")), runId = 42L)
            val pending = withTimeout(5_000) { bridge.pending.first { it != null } }!!

            bridge.answer(pending.id + 1, listOf(ConflictAction.Overwrite))
            // Still published and still cached: a stale answer must not dismiss
            // the real question or delete its cache.
            assertEquals(pending.id, bridge.pending.value?.id)
            assertTrue(cacheFile(dir).isFile)

            bridge.answer(pending.id, listOf(ConflictAction.Skip))
            assertEquals(
                listOf(ConflictAction.Skip),
                withTimeout(5_000) { outcome.await() }.getOrThrow(),
            )
            assertNull(bridge.pending.value)
            assertFalse(cacheFile(dir).isFile)
        }
    }

    @Test
    fun aNewBatchSupersedesTheOneItReplaces() = runBlocking {
        val bridge = ConflictBridge()
        bridge.setVisible(true)
        val first = startResolve(bridge, listOf(conflict("a.jpg")))
        val firstPending = withTimeout(5_000) { bridge.pending.first { it != null } }!!

        val second = startResolve(bridge, listOf(conflict("b.jpg")))
        val secondPending = withTimeout(5_000) {
            bridge.pending.first { it != null && it.id != firstPending.id }
        }!!

        // The replaced wait is skipped (null); the new batch is the one on screen.
        assertNull(withTimeout(5_000) { first.await() }.getOrThrow())
        assertTrue(secondPending.id > firstPending.id)

        bridge.answer(secondPending.id, listOf(ConflictAction.Overwrite))
        assertEquals(
            listOf(ConflictAction.Overwrite),
            withTimeout(5_000) { second.await() }.getOrThrow(),
        )
    }

    @Test
    fun finishRunClearsARestoredBatchAndItsCache() = withCacheDir { dir ->
        val batch = CachedConflictBatch(
            id = 7L,
            runId = 42L,
            kind = RunKind.Album,
            conflicts = listOf(conflict("a.jpg")),
            savedAt = 123L,
        )
        assertTrue(ConflictCacheStore(dir).save(batch))
        val bridge = ConflictBridge(cacheDir = dir)
        val restored = bridge.pending.value!!
        assertEquals(7L, restored.id)
        assertEquals(42L, restored.runId)
        assertEquals(RunKind.Album, restored.kind)
        assertEquals(batch.conflicts, restored.conflicts)
        assertTrue(restored.restored)

        // The run ended (normal completion, paused, cancelled or failure): the
        // cached question must not outlive it.
        bridge.finishRun()
        assertNull(bridge.pending.value)
        assertFalse(cacheFile(dir).isFile)
    }

    @Test
    fun reconcileWhenTheRunEndedClearsPendingAndCache() = withCacheDir { dir ->
        runBlocking {
            val bridge = ConflictBridge(cacheDir = dir)
            bridge.setVisible(true)
            val job = launch(Dispatchers.Default) {
                runCatching { bridge.resolve(RunKind.Folder, listOf(conflict("a.jpg")), runId = 42L) }
            }
            val pending = withTimeout(5_000) { bridge.pending.first { it != null } }!!
            assertTrue(bridge.isAwaiting(pending.id))
            assertTrue(cacheFile(dir).isFile)

            // Go reports the run is over (running = false): the stale dialog and
            // its cache go away immediately.
            bridge.reconcileBackend(runId = 42L, conflicts = emptyList(), running = false)
            assertNull(bridge.pending.value)
            assertFalse(bridge.isAwaiting(pending.id))
            assertFalse(cacheFile(dir).isFile)
            job.cancelAndJoin()
        }
    }

    @Test
    fun reconcileRunningTruePublishesABackendBatchForAResumedRun() = withCacheDir { dir ->
        val bridge = ConflictBridge(cacheDir = dir)
        // A run resumed through the HTTP API has no BackupRunner waiter; Go's
        // status still asks the question, so the bridge republishes it and caches
        // it for an answer to be posted later.
        bridge.reconcileBackend(runId = 42L, conflicts = listOf(conflict("a.jpg")), running = true)
        val pending = bridge.pending.value!!
        assertEquals(42L, pending.runId)
        assertTrue(pending.backendRestored)
        assertFalse(pending.restored)
        assertFalse(bridge.isAwaiting(pending.id))
        val cached = ConflictCacheStore(dir).load()!!
        assertEquals(42L, cached.runId)
        assertEquals(pending.conflicts, cached.conflicts)

        // The ViewModel posts the decision to Go; at the bridge level answering
        // drops the dialog and the local cache.
        bridge.answer(pending.id, listOf(ConflictAction.Skip))
        assertNull(bridge.pending.value)
        assertFalse(cacheFile(dir).isFile)
    }

    @Test
    fun aBackendBatchIsDroppedWhenGoNoLongerWaits() = withCacheDir { dir ->
        val bridge = ConflictBridge(cacheDir = dir)
        bridge.reconcileBackend(runId = 42L, conflicts = listOf(conflict("a.jpg")), running = true)
        assertTrue(bridge.pending.value != null)
        assertTrue(cacheFile(dir).isFile)

        bridge.reconcileBackend(runId = 42L, conflicts = emptyList(), running = true)
        assertNull(bridge.pending.value)
        assertFalse(cacheFile(dir).isFile)
    }

    @Test
    fun aNewBridgeRestoresTheCachedBatchAndItsAnswerClearsIt() = withCacheDir { dir ->
        runBlocking {
            val first = ConflictBridge(cacheDir = dir)
            first.setVisible(true)
            val job = launch(Dispatchers.Default) {
                runCatching {
                    first.resolve(
                        RunKind.Folder,
                        listOf(conflict("a.jpg"), conflict("b.jpg", encrypted = true)),
                        runId = 42L,
                    )
                }
            }
            val before = withTimeout(5_000) { first.pending.first { it != null } }!!

            // A second bridge on the same directory stands in for the app process
            // restarting / the page being recreated while the batch was pending.
            val restored = ConflictBridge(cacheDir = dir)
            val batch = restored.pending.value!!
            assertEquals(before.id, batch.id)
            assertEquals(42L, batch.runId)
            assertEquals(RunKind.Folder, batch.kind)
            assertEquals(
                "a bridge must restore every field the dialog draws",
                before.conflicts,
                batch.conflicts,
            )
            assertTrue(batch.restored)
            assertFalse(restored.isAwaiting(batch.id))

            // Answering a restored batch has no local waiter: the ViewModel posts
            // the decision to Go. The bridge clears the dialog and the cache.
            restored.answer(batch.id, listOf(ConflictAction.Overwrite, ConflictAction.Skip))
            assertNull(restored.pending.value)
            assertFalse(cacheFile(dir).isFile)
            // A later bridge sees nothing pending any more.
            assertNull(ConflictBridge(cacheDir = dir).pending.value)
            job.cancelAndJoin()
        }
    }

    @Test
    fun reconcileUpgradesARestoredBatchToABackendQuestion() = withCacheDir { dir ->
        runBlocking {
            val first = ConflictBridge(cacheDir = dir)
            first.setVisible(true)
            val job = launch(Dispatchers.Default) {
                runCatching { first.resolve(RunKind.Folder, listOf(conflict("a.jpg")), runId = 42L) }
            }
            withTimeout(5_000) { first.pending.first { it != null } }
            val restored = ConflictBridge(cacheDir = dir)
            val before = restored.pending.value!!
            assertTrue(before.restored)

            // Go's status confirms the same question is still open.
            restored.reconcileBackend(runId = 42L, conflicts = before.conflicts, running = true)
            val after = restored.pending.value!!
            assertEquals("the dialog must not reset to a new batch id", before.id, after.id)
            assertFalse(after.restored)
            assertTrue(after.backendRestored)
            assertEquals(42L, after.runId)
            assertEquals(42L, ConflictCacheStore(dir).load()?.runId)
            job.cancelAndJoin()
        }
    }

    @Test
    fun redeliveringARestoredBatchWhileHiddenStillWaits() = withCacheDir { dir ->
        runBlocking {
            ConflictCacheStore(dir).save(
                CachedConflictBatch(
                    id = 3L,
                    runId = 42L,
                    kind = RunKind.Folder,
                    conflicts = listOf(conflict("a.jpg")),
                    savedAt = 1L,
                ),
            )
            val bridge = ConflictBridge(cacheDir = dir)
            val restored = bridge.pending.value!!
            assertTrue(restored.restored)

            // The same question arrives again while the UI is hidden: it is the
            // cached batch coming back (not a new question), so it keeps waiting
            // under the same id instead of being skipped.
            val outcome = startResolve(bridge, restored.conflicts, runId = 42L)
            val pending = withTimeout(5_000) {
                bridge.pending.first { it != null && it.id == 3L && !it.restored }
            }!!
            assertEquals(3L, pending.id)
            assertFalse(pending.restored)
            assertTrue(bridge.isAwaiting(3L))

            bridge.answer(3L, listOf(ConflictAction.Overwrite))
            assertEquals(
                listOf(ConflictAction.Overwrite),
                withTimeout(5_000) { outcome.await() }.getOrThrow(),
            )
            assertFalse(cacheFile(dir).isFile)
        }
    }

    @Test
    fun theRunnersRunIdIsCachedWithTheBatch() = withCacheDir { dir ->
        runBlocking {
            val bridge = ConflictBridge(cacheDir = dir)
            bridge.setVisible(true)
            // BackupRunner notes the SSE event's runId before asking through the
            // service's resolver lambda (which only carries the conflict list).
            bridge.noteRun(42L)
            val outcome = startResolve(bridge, listOf(conflict("a.jpg")))
            val pending = withTimeout(5_000) { bridge.pending.first { it != null } }!!
            assertEquals(42L, pending.runId)
            assertEquals(42L, ConflictCacheStore(dir).load()?.runId)

            bridge.answer(pending.id, listOf(ConflictAction.Skip))
            withTimeout(5_000) { outcome.await() }.getOrThrow()
            assertFalse(cacheFile(dir).isFile)
        }
    }

    @Test
    fun corruptCacheFileIsIgnoredInsteadOfCrashing() = withCacheDir { dir ->
        cacheFile(dir).writeText("{not json")
        val bridge = ConflictBridge(cacheDir = dir)
        assertNull(bridge.pending.value)
    }

    @Test
    fun onlyTheGoneMessageCountsAsAlreadyAnswered() {
        assertTrue(
            isConflictQuestionGone(
                IllegalStateException("HTTP 400: 这次备份已经没有在等待选择"),
            ),
        )
        assertFalse(isConflictQuestionGone(IllegalStateException("无法连接本机核心")))
        assertFalse(isConflictQuestionGone(IllegalStateException()))
    }
}
