package com.pengstem.baidunetgo.data

import com.pengstem.baidunetgo.goapi.BackupFileProgress
import com.pengstem.baidunetgo.goapi.BackupProgress
import com.pengstem.baidunetgo.goapi.BackupStatus as GoBackupStatus
import org.junit.Assert.assertEquals
import org.junit.Test

/**
 * Whole-run progress and upload speed derived from the Go core's backup
 * status. Pure JVM: no Android and no HTTP involved.
 */
class BackupProgressTest {

    private fun status(
        plan: Int = 0,
        remaining: Int = 0,
        running: Boolean = true,
        paused: Boolean = false,
        uploaded: Int = 0,
        skipped: Int = 0,
        failed: Int = 0,
        speed: Double = 0.0,
        uploadSpeed: Double = 0.0,
        files: List<BackupFileProgress> = emptyList(),
        progress: BackupProgress = BackupProgress(),
    ) = GoBackupStatus(
        running = running,
        paused = paused,
        plan = plan,
        remaining = remaining,
        uploaded = uploaded,
        skipped = skipped,
        failed = failed,
        speed = speed,
        uploadSpeed = uploadSpeed,
        files = files,
        progress = progress,
    )

    private fun uploadingFile(speed: Double) = BackupFileProgress(state = "uploading", speed = speed)

    @Test
    fun planAndRemainingGiveTheOverallShare() {
        // Walk found 10 files and 4 are still to come: 6/10 done.
        assertEquals(0.6f, backupOverallFraction(status(plan = 10, remaining = 4)), DELTA)
        // 1 of 3 done.
        assertEquals(1f / 3f, backupOverallFraction(status(plan = 3, remaining = 2)), DELTA)
        // The live counters do not change the plan-based share.
        assertEquals(
            0.6f,
            backupOverallFraction(
                status(
                    plan = 10,
                    remaining = 4,
                    progress = BackupProgress(uploaded = 99, skipped = 99, failed = 99, files = 200),
                ),
            ),
            DELTA,
        )
    }

    @Test
    fun nothingFinishedIsZero() {
        assertEquals(0f, backupOverallFraction(status(plan = 8, remaining = 8)), DELTA)
    }

    @Test
    fun nothingRemainingIsOne() {
        // Running with the last file just finished.
        assertEquals(1f, backupOverallFraction(status(plan = 8, remaining = 0)), DELTA)
        // Finished (or canceled) run: running = false, remaining = 0.
        assertEquals(
            1f,
            backupOverallFraction(status(plan = 8, remaining = 0, running = false, uploaded = 8)),
            DELTA,
        )
    }

    @Test
    fun endedRunIsCompleteEvenWithLaggingCounters() {
        // running = false and paused = false means the run finished (or was
        // canceled): display is 100%, even if a lagging remaining counter has
        // not caught up yet or an older core never sent a plan.
        assertEquals(
            1f,
            backupOverallFraction(status(plan = 8, remaining = 4, running = false)),
            DELTA,
        )
        assertEquals(1f, backupOverallFraction(status(plan = 0, running = false)), DELTA)
    }

    @Test
    fun pausedRunKeepsTheFinishedShare() {
        // A paused run is running = false, paused = true: it keeps the share it
        // had, because the paused files still count as remaining.
        assertEquals(
            0.5f,
            backupOverallFraction(status(plan = 8, remaining = 4, running = false, paused = true, uploaded = 4)),
            DELTA,
        )
        // Paused before any plan exists: nothing known is finished yet.
        assertEquals(
            0f,
            backupOverallFraction(status(plan = 0, running = false, paused = true)),
            DELTA,
        )
    }

    @Test
    fun outOfRangeOrNegativeRemainingIsClamped() {
        // remaining > plan: nothing done yet, never negative.
        assertEquals(0f, backupOverallFraction(status(plan = 10, remaining = 25)), DELTA)
        // Negative remaining: more than everything done, never above 1.
        assertEquals(1f, backupOverallFraction(status(plan = 10, remaining = -3)), DELTA)
        // Extreme values cannot overflow past the clamp.
        assertEquals(1f, backupOverallFraction(status(plan = 10, remaining = Int.MIN_VALUE)), DELTA)
        assertEquals(0f, backupOverallFraction(status(plan = 10, remaining = Int.MAX_VALUE)), DELTA)
    }

    @Test
    fun scanningStaysAtZeroUntilThePlanIsKnown() {
        // During the walk plan is 0. The walk's own counters (files walked so
        // far, skipped counted early) must not produce a share: the bar starts
        // at 0 and only moves once the real plan arrives.
        assertEquals(
            0f,
            backupOverallFraction(
                status(
                    plan = 0,
                    running = true,
                    progress = BackupProgress(files = 8, uploaded = 2, skipped = 1, failed = 1),
                ),
            ),
            DELTA,
        )
        // The old fallback (7 finished / 10 walked) would have shown 70%.
        assertEquals(
            0f,
            backupOverallFraction(
                status(
                    plan = 0,
                    running = true,
                    progress = BackupProgress(files = 10, uploaded = 7, skipped = 3),
                ),
            ),
            DELTA,
        )
        // Top-level finished counters do not leak in either.
        assertEquals(
            0f,
            backupOverallFraction(
                status(
                    plan = 0,
                    running = true,
                    uploaded = 9,
                    skipped = 9,
                    failed = 9,
                    progress = BackupProgress(files = 10, uploaded = 9, skipped = 9, failed = 9),
                ),
            ),
            DELTA,
        )
        // Once the plan is known, the same counters give the real share.
        assertEquals(
            0.5f,
            backupOverallFraction(
                status(
                    plan = 10,
                    remaining = 5,
                    running = true,
                    progress = BackupProgress(files = 10, uploaded = 2, skipped = 2, failed = 1),
                ),
            ),
            DELTA,
        )
    }

    @Test
    fun countersAboveTheWalkedFilesDoNotShowAsCompleteBeforeThePlan() {
        // Counters above the walked file list (a stale/partial list) must not
        // show 100% before the plan exists.
        assertEquals(
            0f,
            backupOverallFraction(
                status(
                    plan = 0,
                    running = true,
                    progress = BackupProgress(files = 3, uploaded = 2, skipped = 3, failed = 1),
                ),
            ),
            DELTA,
        )
        // Negative counters cannot pull the bar below 0% either.
        assertEquals(
            0f,
            backupOverallFraction(
                status(
                    plan = 0,
                    running = true,
                    progress = BackupProgress(files = 4, uploaded = -2, skipped = 0, failed = 1),
                ),
            ),
            DELTA,
        )
    }

    @Test
    fun currentFileBytesDoNotMoveTheOverallProgress() {
        val before = status(
            plan = 10,
            remaining = 3,
            progress = BackupProgress(files = 10, uploaded = 7, done = 100, total = 9_000),
        )
        val after = status(
            plan = 10,
            remaining = 3,
            progress = BackupProgress(files = 10, uploaded = 7, done = 8_500, total = 9_000),
        )
        assertEquals(0.7f, backupOverallFraction(before), DELTA)
        assertEquals(backupOverallFraction(before), backupOverallFraction(after), DELTA)
    }

    @Test
    fun progressGateNeverMovesBackwards() {
        val gate = BackupProgressGate()
        // Walk phase: 0, even though files are already reported finished.
        assertEquals(
            0f,
            gate.percent(
                status(
                    plan = 0,
                    running = true,
                    progress = BackupProgress(files = 10, uploaded = 4, skipped = 3),
                ),
            ),
            DELTA,
        )
        // Plan known: 4 of 10 done.
        assertEquals(0.4f, gate.percent(status(plan = 10, remaining = 6)), DELTA)
        // A stale snapshot with an older share must not move the bar back.
        assertEquals(0.4f, gate.percent(status(plan = 10, remaining = 8)), DELTA)
        // A revised plan (10 -> 12) with the same finished count becomes 0.5.
        assertEquals(0.5f, gate.percent(status(plan = 12, remaining = 6)), DELTA)
        // A larger plan revision would be lower (4 of 14); the gate holds the
        // share already shown instead of dropping.
        assertEquals(0.5f, gate.percent(status(plan = 14, remaining = 10)), DELTA)
        // Real progress still advances.
        assertEquals(0.9f, gate.percent(status(plan = 10, remaining = 1)), DELTA)
        // An out-of-order 'still scanning' status keeps the last share.
        assertEquals(0.9f, gate.percent(status(plan = 0, running = true)), DELTA)
        // The ended run is complete.
        assertEquals(1f, gate.percent(status(plan = 10, remaining = 0, running = false)), DELTA)
    }

    @Test
    fun progressGateStartsAtZeroForEachNewRun() {
        val first = BackupProgressGate()
        assertEquals(0.7f, first.percent(status(plan = 10, remaining = 3)), DELTA)
        // A fresh gate (the next run) starts at 0 and climbs from there.
        val next = BackupProgressGate()
        assertEquals(
            0f,
            next.percent(
                status(
                    plan = 0,
                    running = true,
                    progress = BackupProgress(files = 10, uploaded = 9, skipped = 1),
                ),
            ),
            DELTA,
        )
        assertEquals(0.3f, next.percent(status(plan = 10, remaining = 7)), DELTA)
    }

    @Test
    fun uploadSpeedPrefersTheGoAggregateAndFallsBackToUploadingFiles() {
        // Go's aggregate top-level speed is the run's bandwidth while uploading.
        assertEquals(
            1_500_000L,
            backupUploadSpeed(
                status(
                    plan = 10,
                    remaining = 8,
                    speed = 1_500_000.0,
                    files = listOf(
                        uploadingFile(200_000.0),
                        BackupFileProgress(state = "hashing", speed = 900_000.0),
                    ),
                ),
            ),
        )
        // Go also reports the same aggregate as uploadSpeed: a non-zero one is
        // used when speed is absent/zero, even if per-file speeds disagree.
        assertEquals(
            2_400_000L,
            backupUploadSpeed(
                status(
                    plan = 10,
                    remaining = 8,
                    uploadSpeed = 2_400_000.0,
                    files = listOf(uploadingFile(100_000.0)),
                ),
            ),
        )
        assertEquals(
            1_700_000L,
            backupUploadSpeed(
                status(
                    plan = 10,
                    remaining = 8,
                    speed = Double.NaN,
                    uploadSpeed = 1_700_000.0,
                    files = listOf(uploadingFile(100_000.0)),
                ),
            ),
        )
        // An older core (or a status before the aggregate lands) reports 0:
        // only the files actually uploading contribute, and a bad value is
        // ignored instead of dragging the sum down or producing NaN.
        assertEquals(
            3_000_000L,
            backupUploadSpeed(
                status(
                    plan = 10,
                    remaining = 8,
                    files = listOf(
                        uploadingFile(1_000_000.0),
                        uploadingFile(2_000_000.0),
                        BackupFileProgress(state = "hashing", speed = 5_000_000.0),
                        BackupFileProgress(state = "paused", speed = 7_000_000.0),
                        BackupFileProgress(state = "skipped", speed = 8_000_000.0),
                        uploadingFile(-1.0),
                    ),
                ),
            ),
        )
        // Nothing uploading: no speed rather than a stale one.
        assertEquals(
            0L,
            backupUploadSpeed(
                status(
                    running = false,
                    files = listOf(BackupFileProgress(state = "paused", speed = 42.0)),
                ),
            ),
        )
        // A non-finite speed can never leak into the snapshot.
        assertEquals(
            0L,
            backupUploadSpeed(
                status(
                    plan = 10,
                    remaining = 8,
                    speed = Double.NaN,
                    files = listOf(uploadingFile(Double.POSITIVE_INFINITY)),
                ),
            ),
        )
    }

    private companion object {
        const val DELTA = 1e-6f
    }
}
