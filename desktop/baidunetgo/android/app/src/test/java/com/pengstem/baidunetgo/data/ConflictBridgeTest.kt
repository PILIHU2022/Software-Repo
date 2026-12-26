package com.pengstem.baidunetgo.data

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The backup-conflict bridge: an invisible UI (or a timeout) makes the engine
 * skip without remembering, an answer reaches the waiting engine in the same
 * order, and 取消 makes the wait throw a [CancellationException] so the engine
 * aborts before uploading anything. Every path clears the published batch.
 *
 * Pure JVM: [ConflictBridge] is plain kotlinx.coroutines, no Android involved.
 */
class ConflictBridgeTest {

    private fun conflict(path: String, remoteMd5: String = "fedcba9876543210fedcba9876543210") =
        BackupConflict(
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
            encrypted = false,
        )

    /**
     * Runs [ConflictBridge.resolve] on another thread and returns its outcome.
     * The result is wrapped so a cancellation raised by 取消 does not cancel the
     * test coroutine before the assertion runs.
     */
    private fun CoroutineScope.startResolve(
        bridge: ConflictBridge,
        conflicts: List<BackupConflict>,
        kind: RunKind = RunKind.Folder,
    ): CompletableDeferred<Result<List<ConflictAction>?>> {
        val outcome = CompletableDeferred<Result<List<ConflictAction>?>>()
        launch(Dispatchers.Default) {
            outcome.complete(runCatching { bridge.resolve(kind, conflicts) })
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
    fun cancelAbortsTheEngineWithCancellationAndClearsTheBatch() = runBlocking {
        val bridge = ConflictBridge()
        bridge.setVisible(true)
        val outcome = startResolve(bridge, listOf(conflict("a.jpg")))

        val pending = withTimeout(5_000) { bridge.pending.first { it != null } }!!
        bridge.cancel(pending.id)

        // A null answer would only skip the conflicts and keep uploading; 取消
        // must abort the run, so resolve throws instead.
        val failure = withTimeout(5_000) { outcome.await() }.exceptionOrNull()
        assertTrue("expected CancellationException, got $failure", failure is CancellationException)
        assertEquals(ConflictBridge.CANCELLED_MESSAGE, failure?.message)
        assertNull(bridge.pending.value)
    }

    @Test
    fun hidingTheUiAbandonsTheWaitingBatch() = runBlocking {
        val bridge = ConflictBridge()
        bridge.setVisible(true)
        val outcome = startResolve(bridge, listOf(conflict("a.jpg")))
        withTimeout(5_000) { bridge.pending.first { it != null } }

        // onPause: the dialog is gone, the engine skips without remembering.
        bridge.setVisible(false)

        assertNull(withTimeout(5_000) { outcome.await() }.getOrThrow())
        assertNull(bridge.pending.value)
    }

    @Test
    fun timeoutSkipsWithoutRememberingAndClearsTheBatch() = runBlocking {
        val bridge = ConflictBridge(timeoutMillis = 100L)
        bridge.setVisible(true)

        assertNull(bridge.resolve(RunKind.Folder, listOf(conflict("a.jpg"))))
        assertNull(bridge.pending.value)
    }

    @Test
    fun answeringAnUnknownBatchChangesNothing() = runBlocking {
        val bridge = ConflictBridge()
        bridge.setVisible(true)
        val outcome = startResolve(bridge, listOf(conflict("a.jpg")))
        val pending = withTimeout(5_000) { bridge.pending.first { it != null } }!!

        bridge.answer(pending.id + 1, listOf(ConflictAction.Overwrite))
        // Still published: the stale answer must not dismiss the real question.
        assertEquals(pending.id, bridge.pending.value?.id)

        bridge.answer(pending.id, listOf(ConflictAction.Skip))
        assertEquals(
            listOf(ConflictAction.Skip),
            withTimeout(5_000) { outcome.await() }.getOrThrow(),
        )
        assertNull(bridge.pending.value)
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
}
