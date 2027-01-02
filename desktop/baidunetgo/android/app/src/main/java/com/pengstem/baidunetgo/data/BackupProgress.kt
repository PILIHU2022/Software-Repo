package com.pengstem.baidunetgo.data

import com.pengstem.baidunetgo.goapi.BackupStatus as GoBackupStatus

/**
 * Overall progress (0..1) of a Go backup run, for the progress bars, the
 * percentage and the notification. It never follows the current file's
 * `done/total` bytes, so it does not jump back and forth as files finish.
 *
 * While Go reports a plan (`plan > 0`), the run's own accounting is the source
 * of truth: `remaining` is how many planned files are not finished yet (a
 * paused file counts as still to come, a canceled one as done), so the
 * finished share is `(plan - remaining) / plan`. The bar therefore starts at
 * 0% when the run starts and only grows with the files that reach a terminal
 * state (uploaded, compared-equal/skipped, failed or canceled).
 *
 * Before Go has a plan (`plan == 0`: still walking / comparing, or an older
 * core), the share is 0. It must not be estimated from the finished counters
 * over `progress.files`: the walk both grows that denominator and counts
 * skipped files early, which used to show a near-100% bar during scanning and
 * then drop it once the real plan arrived.
 *
 * A run that has ended (`running = false` and not `paused`) is complete for
 * display (1), so the last progress frame and the notification never stop at
 * a stale partial share. A paused run keeps the finished share it had; Go
 * keeps `paused = true` and the plan for 继续.
 */
internal fun backupOverallFraction(status: GoBackupStatus): Float {
    if (!status.running && !status.paused) return 1f
    val plan = status.plan
    if (plan <= 0) return 0f
    // Long arithmetic so an out-of-range remaining can neither overflow nor
    // push the result outside 0..1.
    val finished = (plan.toLong() - status.remaining.toLong()).coerceIn(0L, plan.toLong())
    return (finished.toFloat() / plan.toFloat()).coerceIn(0f, 1f)
}

/**
 * Aggregate upload speed (bytes per second) of the run's uploading files.
 *
 * Go reports it on the status top level as `speed` and `uploadSpeed` (the same
 * aggregate value; both are accepted so an older or newer core works). When
 * no aggregate is available yet, the speeds of the files currently in the
 * `uploading` state are summed instead. Hashing, paused, skipped or failed
 * files contribute nothing.
 */
internal fun backupUploadSpeed(status: GoBackupStatus): Long {
    // Go emits both speed and uploadSpeed (the same aggregate value). Prefer
    // whichever aggregate is non-zero, then fall back to summing the files that
    // are actually uploading.
    val aggregate = sequenceOf(status.speed, status.uploadSpeed)
        .firstOrNull { it.isFinite() && it > 0.0 }
        ?: status.files.asSequence()
            .filter { it.state == "uploading" }
            .map { it.speed }
            .filter { it.isFinite() && it > 0.0 }
            .sum()
    return if (aggregate.isFinite() && aggregate > 0.0) aggregate.toLong() else 0L
}

/**
 * Monotonic view of [backupOverallFraction] for one run.
 *
 * The runner's SSE stream and its polling loop can deliver snapshots out of
 * order, and Go may revise the plan while it is walking. A bar that jumps
 * backwards reads as lost work, so the gate keeps the highest share seen for
 * the current run; a new run creates a new gate and starts at 0 again.
 */
internal class BackupProgressGate {
    private var peak = 0f

    fun percent(status: GoBackupStatus): Float {
        val current = backupOverallFraction(status)
        if (current > peak) peak = current
        return peak
    }
}
