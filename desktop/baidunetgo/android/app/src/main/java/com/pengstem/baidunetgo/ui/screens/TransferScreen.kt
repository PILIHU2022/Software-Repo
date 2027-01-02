@file:OptIn(ExperimentalMaterial3ExpressiveApi::class)

package com.pengstem.baidunetgo.ui.screens

import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyItemScope
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.Icon
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.LinearWavyProgressIndicator
import androidx.compose.material3.ListItem
import androidx.compose.material3.ListItemDefaults
import androidx.compose.material3.LoadingIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalResources
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.pengstem.baidunetgo.BaiduNetGoApplication
import com.pengstem.baidunetgo.R
import com.pengstem.baidunetgo.data.RunKind
import com.pengstem.baidunetgo.data.RunSnapshot
import com.pengstem.baidunetgo.data.TransferRecord
import com.pengstem.baidunetgo.data.backupOverallFraction
import com.pengstem.baidunetgo.data.backupUploadSpeed
import com.pengstem.baidunetgo.goapi.BackupFileProgress
import com.pengstem.baidunetgo.goapi.BackupStatus
import com.pengstem.baidunetgo.goapi.BngApi
import com.pengstem.baidunetgo.goapi.TransferState
import com.pengstem.baidunetgo.goapi.TransferTask
import com.pengstem.baidunetgo.ui.AppFormat
import com.pengstem.baidunetgo.ui.AppUiState
import com.pengstem.baidunetgo.ui.AppViewModel
import com.pengstem.baidunetgo.ui.components.ConfirmDialog
import com.pengstem.baidunetgo.ui.components.EmptyState
import com.pengstem.baidunetgo.ui.components.ExpressiveSegmentedRow
import com.pengstem.baidunetgo.ui.components.RunProgressCard
import com.pengstem.baidunetgo.ui.components.TonalCard
import com.pengstem.baidunetgo.ui.icons.MageIcons
import com.pengstem.baidunetgo.ui.isPreviewableName
import com.pengstem.baidunetgo.ui.theme.ExpressiveMotion
import com.pengstem.baidunetgo.ui.theme.softProgressIndicatorColor
import com.pengstem.baidunetgo.ui.theme.softProgressTrackColor
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlin.math.ceil

private val CompactButtonPadding = PaddingValues(horizontal = 8.dp, vertical = 4.dp)
private const val MAX_BACKUP_FILE_ROWS = 8

/** Expressive spring enter/placement/exit animation for a transfer card. */
private fun LazyItemScope.transferItemModifier(): Modifier = Modifier.animateItem(
    fadeInSpec = ExpressiveMotion.defaultEffects(),
    placementSpec = ExpressiveMotion.defaultSpatial(),
    fadeOutSpec = ExpressiveMotion.fastEffects(),
)

/**
 * 传输: the live transfer queue and the running backup, polled straight from
 * the Go core while the page is on screen, followed by the recent backup
 * history persisted by the ViewModel.
 *
 * The page owns its polling (one request pair a second, both endpoints at
 * once). A failed request keeps the previous values and reports the error in
 * the card corner; the poll stops when another tab replaces this screen. The
 * backup controls talk to the `/api/backup/` endpoints; a foreground BackupService run is
 * still the owner of its notification and history record, so 取消备份 signals
 * the service when the BackupBus snapshot says a run is active.
 */
@Composable
fun TransferScreen(
    state: AppUiState,
    vm: AppViewModel,
    modifier: Modifier = Modifier,
) {
    val context = LocalContext.current
    val resources = LocalResources.current
    // The container is built in Application.onCreate; the runCatching keeps
    // previews and tests (where the Application is not the app's own) on the
    // graceful "core unavailable" path instead of throwing.
    val api = remember(context) {
        runCatching {
            (context.applicationContext as BaiduNetGoApplication).container.bngApi
        }.getOrNull()
    }
    val scope = rememberCoroutineScope()

    var live by remember(api) { mutableStateOf(TransferLiveSnapshot()) }
    var mutationCount by remember(api) { mutableIntStateOf(0) }
    var busy by remember(api) { mutableStateOf(false) }
    var actionError by remember(api) { mutableStateOf<String?>(null) }
    var actionNotice by remember(api) { mutableStateOf<String?>(null) }
    var noticeTick by remember(api) { mutableIntStateOf(0) }
    var filter by rememberSaveable { mutableStateOf(0) }
    var showCancelBackup by remember { mutableStateOf(false) }

    // Poll while the page is composed. The first round runs immediately; a
    // round whose result was overtaken by a user action is dropped instead of
    // overwriting the fresh state the action returned.
    LaunchedEffect(api) {
        val client = api ?: return@LaunchedEffect
        while (isActive) {
            val epoch = mutationCount
            val next = fetchTransferLive(client, live)
            if (epoch == mutationCount) {
                live = next
                delay(TRANSFER_POLL_INTERVAL_MS)
            }
        }
    }

    // Success notices disappear after a moment; errors stay until the next
    // action so a failed button never flashes by unread.
    LaunchedEffect(noticeTick) {
        if (noticeTick > 0) {
            delay(3_000)
            actionNotice = null
        }
    }

    fun launchAction(noticeRes: Int, block: suspend (BngApi) -> Unit) {
        val client = api ?: return
        if (busy) return
        busy = true
        actionError = null
        actionNotice = null
        scope.launch {
            try {
                block(client)
                mutationCount += 1
                actionNotice = resources.getString(noticeRes)
                noticeTick += 1
                live = fetchTransferLive(client, live)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                actionError = resources.getString(R.string.error_generic, transferErrorMessage(e))
            } finally {
                busy = false
            }
        }
    }

    fun queueAction(noticeRes: Int, block: suspend (BngApi) -> TransferState) {
        launchAction(noticeRes) { client ->
            val next = block(client)
            live = live.copy(transfers = next, loaded = true, transfersError = null)
        }
    }

    fun backupAction(noticeRes: Int, block: suspend (BngApi) -> BackupStatus) {
        launchAction(noticeRes) { client ->
            val next = block(client)
            live = live.copy(backup = next, loaded = true, backupError = null)
        }
    }

    fun taskAction(action: String, taskId: Long) {
        val noticeRes = when (action) {
            "pause" -> R.string.transfer_notice_paused
            "resume" -> R.string.transfer_notice_resumed
            "retry" -> R.string.transfer_notice_retried
            "cancel" -> R.string.transfer_notice_cancelled
            "remove" -> R.string.transfer_notice_removed
            else -> R.string.transfer_notice_updated
        }
        queueAction(noticeRes) { client -> client.transferAction(action, listOf(taskId)) }
    }

    fun cancelBackup() {
        val activeKind = state.folderRun?.kind ?: state.albumRun?.kind
        if (activeKind != null) {
            // A foreground BackupService run owns its notification and its
            // cancelled history record. Cancelling it through the service lets
            // its runner post /api/backup/cancel; calling the API here first
            // would let the service's 500 ms poll see running=false and record
            // the interrupted run as finished instead of cancelled.
            if (busy) return
            busy = true
            actionError = null
            actionNotice = null
            scope.launch {
                try {
                    mutationCount += 1
                    vm.cancelRun(activeKind)
                    actionNotice = resources.getString(R.string.transfer_notice_backup_cancelled)
                    noticeTick += 1
                    // Let the runner post the cancel and unwind, then read the
                    // core's status again; the 1 s poll also catches up.
                    delay(400)
                    val client = api ?: return@launch
                    live = fetchTransferLive(client, live)
                } catch (e: CancellationException) {
                    throw e
                } catch (e: Exception) {
                    actionError = resources.getString(R.string.error_generic, transferErrorMessage(e))
                } finally {
                    busy = false
                }
            }
        } else {
            // A background / resumed Go run has no BackupService: cancel it
            // straight through the core.
            backupAction(R.string.transfer_notice_backup_cancelled) { it.cancelBackup() }
        }
    }

    val transfers = live.transfers
    val backup = live.backup
    val allTasks = transfers.tasks
    val visibleTasks = when (filter) {
        1 -> allTasks.filter { it.isActive || it.isQueued || it.isPaused }
        2 -> allTasks.filter { it.isDone }
        3 -> allTasks.filter { it.isFailed }
        else -> allTasks
    }
    val backupFilesBusy = backup.files.any { file ->
        file.state.isEmpty() ||
            file.state == "uploading" ||
            file.state == "hashing" ||
            file.state == "paused"
    }
    val runningSnapshots = buildList {
        state.folderRun?.let { add(it to R.string.transfer_source_folder) }
        state.albumRun?.let { add(it to R.string.transfer_source_album) }
    }
    val goBackupActive = api != null && (backup.running || backup.paused)
    val showRunningSnapshots = runningSnapshots.isNotEmpty() && !goBackupActive
    val overviewError = live.transfersError ?: live.backupError

    LazyColumn(
        modifier = modifier.fillMaxSize(),
        contentPadding = PaddingValues(16.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        if (api == null) {
            item(key = "core-unavailable") { CoreUnavailableCard() }
        } else {
            item(key = "live-overview") {
                TransferOverviewCard(
                    transfers = transfers,
                    loaded = live.loaded,
                    error = overviewError,
                    busy = busy,
                    onPauseAll = {
                        queueAction(R.string.transfer_notice_pause_all) { it.pauseAllTransfers() }
                    },
                    onResumeAll = {
                        queueAction(R.string.transfer_notice_resume_all) { it.resumeAllTransfers() }
                    },
                    onClearFinished = {
                        // Go clears only the finished tasks; the local backup
                        // history below keeps its own 清除已完成 action.
                        queueAction(R.string.transfer_cleared) { it.clearTransfers() }
                    },
                )
            }
            if (actionError != null || actionNotice != null) {
                item(key = "action-feedback") {
                    ActionFeedbackCard(
                        message = actionError ?: actionNotice.orEmpty(),
                        isError = actionError != null,
                    )
                }
            }
        }

        // Fallback to the BackupBus snapshots while the Go core is unavailable
        // (or its status does not show a run yet): the existing RunProgressCard
        // still shows the folder / album run and can cancel it through the
        // ViewModel's service path.
        if (showRunningSnapshots) {
            item(key = "running-header") {
                Text(
                    text = stringResource(R.string.transfer_running),
                    style = MaterialTheme.typography.titleSmall,
                    color = MaterialTheme.colorScheme.primary,
                )
            }
            items(items = runningSnapshots, key = { "run-${it.first.kind.name}" }) { (snapshot, sourceRes) ->
                RunningCard(
                    modifier = transferItemModifier(),
                    snapshot = snapshot,
                    sourceRes = sourceRes,
                    vm = vm,
                )
            }
        }

        if (api != null) {
            if (backup.running || backup.paused) {
                item(key = "backup-run") {
                    BackupRunCard(
                        backup = backup,
                        fetchError = live.backupError,
                        busy = busy,
                        onPause = {
                            backupAction(R.string.transfer_notice_backup_paused) { it.pauseBackup() }
                        },
                        onResume = {
                            backupAction(R.string.transfer_notice_backup_resumed) {
                                vm.refreshNetworkNow()
                                it.resumeBackup()
                            }
                        },
                        onCancel = { showCancelBackup = true },
                    )
                }
            }
            if (backup.files.isNotEmpty()) {
                item(key = "backup-files") {
                    BackupFilesSection(
                        backup = backup,
                        files = backup.files,
                        busy = busy,
                        onPauseFile = { remote ->
                            backupAction(R.string.transfer_notice_file_paused) {
                                it.pauseBackupFile(remote)
                            }
                        },
                        onResumeFile = { remote ->
                            backupAction(R.string.transfer_notice_file_resumed) {
                                it.resumeBackupFile(remote)
                            }
                        },
                        onCancelFile = { remote ->
                            backupAction(R.string.transfer_notice_file_cancelled) {
                                it.cancelBackupFile(remote)
                            }
                        },
                    )
                }
            }

            item(key = "queue-header") {
                Text(
                    text = stringResource(R.string.transfer_tasks_title),
                    style = MaterialTheme.typography.titleSmall,
                    color = MaterialTheme.colorScheme.primary,
                )
            }
            if (allTasks.isNotEmpty()) {
                item(key = "queue-filter") {
                    ExpressiveSegmentedRow(
                        options = listOf(
                            stringResource(R.string.transfer_filter_all),
                            stringResource(R.string.transfer_filter_active),
                            stringResource(R.string.transfer_filter_done),
                            stringResource(R.string.transfer_filter_failed),
                        ),
                        selectedIndex = filter,
                        onSelect = { filter = it },
                    )
                }
            }
            if (visibleTasks.isEmpty()) {
                item(key = "queue-empty") {
                    TonalCard {
                        EmptyState(
                            icon = MageIcons.Exchange,
                            title = stringResource(
                                if (allTasks.isEmpty()) R.string.transfer_empty
                                else R.string.transfer_filter_empty,
                            ),
                            hint = stringResource(
                                when {
                                    allTasks.isNotEmpty() -> R.string.transfer_filter_empty_hint
                                    backup.files.isNotEmpty() && backupFilesBusy ->
                                        R.string.transfer_queue_empty_hint_backup
                                    backup.files.isNotEmpty() ->
                                        R.string.transfer_queue_empty_hint_backup_recent
                                    else -> R.string.transfer_queue_empty_hint
                                },
                            ),
                        )
                    }
                }
            } else {
                items(items = visibleTasks, key = { "task-${it.id}" }) { task ->
                    TransferTaskCard(
                        modifier = transferItemModifier(),
                        task = task,
                        busy = busy,
                        onAction = { action -> taskAction(action, task.id) },
                        onOpenDownloaded = vm::openDownloadedFile,
                    )
                }
            }
        }

        item(key = "history-header") {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text(
                    text = stringResource(R.string.transfer_history),
                    style = MaterialTheme.typography.titleSmall,
                    color = MaterialTheme.colorScheme.primary,
                    modifier = Modifier.weight(1f),
                )
                if (state.history.isNotEmpty()) {
                    TextButton(onClick = vm::clearHistory) {
                        Text(stringResource(R.string.transfer_clear_done))
                    }
                }
            }
        }

        if (state.history.isEmpty()) {
            item(key = "history-empty") {
                TonalCard {
                    EmptyState(
                        icon = MageIcons.CheckCircle,
                        title = stringResource(R.string.transfer_history),
                        hint = stringResource(R.string.transfer_history_empty_hint),
                    )
                }
            }
        } else {
            items(items = state.history, key = { "history-${it.id}" }) { record ->
                HistoryCard(modifier = transferItemModifier(), record = record)
            }
        }
    }

    if (showCancelBackup) {
        ConfirmDialog(
            title = stringResource(R.string.transfer_backup_cancel_title),
            message = stringResource(R.string.transfer_backup_cancel_message),
            confirmLabel = stringResource(R.string.transfer_backup_cancel_confirm),
            destructive = true,
            onConfirm = { cancelBackup() },
            onDismiss = { showCancelBackup = false },
        )
    }
}

/** Shown when the Go core is not running: the page still offers the history. */
@Composable
private fun CoreUnavailableCard() {
    TonalCard {
        EmptyState(
            icon = MageIcons.BoxCross,
            title = stringResource(R.string.transfer_core_unavailable),
            hint = stringResource(R.string.transfer_core_unavailable_hint),
        )
    }
}

/** A failed or successful action shown until the next action / timeout. */
@Composable
private fun ActionFeedbackCard(message: String, isError: Boolean) {
    val container = if (isError) {
        MaterialTheme.colorScheme.errorContainer
    } else {
        MaterialTheme.colorScheme.secondaryContainer
    }
    val content = if (isError) {
        MaterialTheme.colorScheme.onErrorContainer
    } else {
        MaterialTheme.colorScheme.onSecondaryContainer
    }
    TonalCard(modifier = Modifier.fillMaxWidth(), containerColor = container, contentColor = content) {
        Row(
            modifier = Modifier.padding(horizontal = 16.dp, vertical = 12.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Icon(
                painter = painterResource(if (isError) MageIcons.ExclamationCircle else MageIcons.CheckCircle),
                contentDescription = null,
                tint = content,
                modifier = Modifier.size(18.dp),
            )
            Text(
                text = message,
                style = MaterialTheme.typography.bodyMedium,
                color = content,
            )
        }
    }
}

/** The live queue summary with the all-tasks controls. */
@Composable
private fun TransferOverviewCard(
    transfers: TransferState,
    loaded: Boolean,
    error: String?,
    busy: Boolean,
    onPauseAll: () -> Unit,
    onResumeAll: () -> Unit,
    onClearFinished: () -> Unit,
    modifier: Modifier = Modifier,
) {
    // Go's PauseAll stops running and queued tasks; ResumeAll queues paused and
    // failed ones; ClearTransfers drops the done ones.
    val hasPausable = transfers.anyActive || transfers.tasks.any { it.isActive || it.isQueued }
    val hasResumable = transfers.tasks.any { it.isPaused || it.isFailed }
    val hasFinished = transfers.tasks.any { it.isDone }
    val controlsEnabled = loaded && !busy

    TonalCard(modifier = modifier.fillMaxWidth()) {
        Column(
            modifier = Modifier.padding(16.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(
                    text = stringResource(R.string.transfer_live_title),
                    style = MaterialTheme.typography.titleMedium,
                    color = MaterialTheme.colorScheme.onSurface,
                )
                if (error != null) {
                    Spacer(Modifier.width(12.dp))
                    Text(
                        text = stringResource(R.string.transfer_live_refresh_error, error),
                        style = MaterialTheme.typography.labelSmall,
                        color = MaterialTheme.colorScheme.error,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        textAlign = TextAlign.End,
                        modifier = Modifier.weight(1f),
                    )
                }
            }
            if (!loaded && error == null) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    LoadingIndicator(modifier = Modifier.size(18.dp))
                    Text(
                        text = stringResource(R.string.transfer_live_loading),
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                }
            } else {
                Text(
                    text = stringResource(
                        R.string.transfer_live_counts,
                        transfers.down,
                        transfers.up,
                        transfers.queued,
                    ),
                    style = MaterialTheme.typography.bodyMedium,
                    color = MaterialTheme.colorScheme.onSurface,
                )
                val details = buildList {
                    if (transfers.downSpeed > 0.0) {
                        add(
                            stringResource(
                                R.string.transfer_live_speed_down,
                                AppFormat.speed(transfers.downSpeed.toLong()),
                            ),
                        )
                    }
                    if (transfers.upSpeed > 0.0) {
                        add(
                            stringResource(
                                R.string.transfer_live_speed_up,
                                AppFormat.speed(transfers.upSpeed.toLong()),
                            ),
                        )
                    }
                    if (transfers.anyActive && transfers.downSpeed <= 0.0 && transfers.upSpeed <= 0.0) {
                        add(stringResource(R.string.transfer_live_connecting))
                    }
                    if (transfers.threads > 0) {
                        add(
                            stringResource(
                                R.string.transfer_live_connections_down,
                                transfers.threads,
                                transfers.parallelDown,
                            ),
                        )
                    }
                    if (transfers.uploadConns > 0) {
                        add(
                            stringResource(
                                R.string.transfer_live_connections_up,
                                transfers.uploadConns,
                                transfers.parallelUp,
                            ),
                        )
                    }
                }
                if (details.isNotEmpty()) {
                    Text(
                        text = details.joinToString(" · "),
                        style = MaterialTheme.typography.labelMedium,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                }
            }
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                FilledTonalButton(
                    onClick = onPauseAll,
                    enabled = controlsEnabled && hasPausable,
                    contentPadding = CompactButtonPadding,
                    modifier = Modifier.weight(1f),
                ) {
                    Text(
                        text = stringResource(R.string.transfer_pause_all),
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
                FilledTonalButton(
                    onClick = onResumeAll,
                    enabled = controlsEnabled && hasResumable,
                    contentPadding = CompactButtonPadding,
                    modifier = Modifier.weight(1f),
                ) {
                    Text(
                        text = stringResource(R.string.transfer_resume_all),
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
                FilledTonalButton(
                    onClick = onClearFinished,
                    enabled = controlsEnabled && hasFinished,
                    contentPadding = CompactButtonPadding,
                    modifier = Modifier.weight(1f),
                ) {
                    Text(
                        text = stringResource(R.string.transfer_clear_finished),
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
            }
        }
    }
}

/** The whole-backup run: state, progress, phase, totals and the run buttons. */
@Composable
private fun BackupRunCard(
    backup: BackupStatus,
    fetchError: String?,
    busy: Boolean,
    onPause: () -> Unit,
    onResume: () -> Unit,
    onCancel: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val progress = backup.progress
    val plan = backup.plan
    // Overall progress follows the Go core's plan / remaining (the numbers
    // behind 剩余 N 项): remaining counts paused files as still to come and
    // canceled ones as done, so the finished share is (plan - remaining) / plan.
    // While Go is still scanning (plan == 0) the bar stays at 0% instead of
    // inventing a share from the files walked so far, and a finished run is
    // complete. `peakOverall` keeps the bar from moving backwards while the
    // same run's snapshots arrive (an out-of-order event or a revised plan);
    // this card is only composed for an active or paused run, so the next run
    // starts again from 0.
    // Reset the peak when a fresh run starts after an inactive/paused stretch
    // (paused=true, running=false -> running=true, paused=false): Go treats
    // Resume as a new run starting at 0%, and the card stays composed across
    // the pause. While paused itself the key does not change, so the share
    // shown when pausing is kept.
    var peakOverall by remember(backup.running, backup.paused) { mutableStateOf(0f) }
    val overall = maxOf(peakOverall, backupOverallFraction(backup)).coerceIn(0f, 1f)
    SideEffect { peakOverall = maxOf(peakOverall, overall) }
    val animatedOverall by animateFloatAsState(
        targetValue = overall,
        animationSpec = ExpressiveMotion.defaultEffects(),
        label = "transferBackupProgress",
    )
    val paused = backup.paused
    val running = backup.running
    val phaseText = backupPhaseText(backup)
    val showPhase = running && !paused && phaseText.isNotEmpty()
    val remaining = if (plan > 0 && backup.remaining > 0) backup.remaining else 0
    val processedFiles = if (plan > 0) {
        (plan.toLong() - backup.remaining.toLong()).coerceIn(0L, plan.toLong()).toInt()
    } else {
        0
    }
    val uploadSpeed = backupUploadSpeed(backup)
    val counts = stringResource(
        R.string.transfer_backup_counts,
        progress.uploaded,
        progress.skipped,
        progress.failed,
    )
    val processed = if (plan > 0) {
        stringResource(R.string.transfer_backup_processed, processedFiles, plan)
    } else if (running && !paused && progress.files > 0) {
        // Scanning: the plan (and therefore a percentage) is not known yet, so
        // only report how many candidates the walk has found so far.
        stringResource(R.string.transfer_backup_scanned, progress.files)
    } else {
        null
    }

    TonalCard(
        modifier = modifier.fillMaxWidth(),
        containerColor = MaterialTheme.colorScheme.surfaceContainerHigh,
    ) {
        Column(
            modifier = Modifier.padding(16.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                StatusPill(
                    text = stringResource(
                        if (paused) R.string.transfer_backup_status_paused
                        else R.string.transfer_backup_status_running,
                    ),
                    containerColor = if (paused) {
                        MaterialTheme.colorScheme.tertiaryContainer
                    } else {
                        MaterialTheme.colorScheme.secondaryContainer
                    },
                    contentColor = if (paused) {
                        MaterialTheme.colorScheme.onTertiaryContainer
                    } else {
                        MaterialTheme.colorScheme.onSecondaryContainer
                    },
                )
                if (fetchError != null) {
                    Spacer(Modifier.width(8.dp))
                    Text(
                        text = stringResource(R.string.transfer_live_refresh_error, fetchError),
                        style = MaterialTheme.typography.labelSmall,
                        color = MaterialTheme.colorScheme.error,
                        maxLines = 3,
                        overflow = TextOverflow.Ellipsis,
                        textAlign = TextAlign.End,
                        modifier = Modifier.weight(1f),
                    )
                }
            }
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(
                    text = AppFormat.percent(animatedOverall),
                    style = MaterialTheme.typography.headlineSmall,
                    color = MaterialTheme.colorScheme.primary,
                    modifier = Modifier.weight(1f),
                )
                when {
                    // Go keeps a paused run paused (running=false, paused=true);
                    // 取消 only has an effect while a run is going on.
                    paused -> FilledTonalButton(
                        onClick = onResume,
                        enabled = !busy,
                        contentPadding = CompactButtonPadding,
                    ) {
                        Text(text = stringResource(R.string.transfer_backup_resume), maxLines = 1)
                    }
                    running -> {
                        FilledTonalButton(
                            onClick = onPause,
                            enabled = !busy,
                            contentPadding = CompactButtonPadding,
                        ) {
                            Text(text = stringResource(R.string.transfer_backup_pause), maxLines = 1)
                        }
                        Spacer(Modifier.width(8.dp))
                        TextButton(
                            onClick = onCancel,
                            enabled = !busy,
                            contentPadding = CompactButtonPadding,
                        ) {
                            Text(
                                text = stringResource(R.string.transfer_backup_cancel),
                                color = MaterialTheme.colorScheme.error,
                                maxLines = 1,
                            )
                        }
                    }
                    else -> Unit
                }
            }
            LinearWavyProgressIndicator(
                progress = { animatedOverall },
                modifier = Modifier.fillMaxWidth(),
                color = softProgressIndicatorColor(),
                trackColor = softProgressTrackColor(),
            )
            if (running && !paused && uploadSpeed > 0L) {
                Text(
                    text = stringResource(
                        R.string.backup_upload_speed,
                        AppFormat.speed(uploadSpeed),
                    ),
                    style = MaterialTheme.typography.labelMedium,
                    color = MaterialTheme.colorScheme.primary,
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                )
            }
            if (processed != null) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    Text(
                        text = processed,
                        style = MaterialTheme.typography.labelMedium,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.weight(1f),
                    )
                    if (remaining > 0) {
                        Text(
                            text = stringResource(R.string.transfer_backup_remaining, remaining),
                            style = MaterialTheme.typography.labelMedium,
                            color = MaterialTheme.colorScheme.primary,
                            maxLines = 1,
                        )
                    }
                }
            }
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                Text(
                    text = counts,
                    style = MaterialTheme.typography.labelMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f),
                )
                if (backup.bytes > 0L) {
                    Text(
                        text = stringResource(
                            R.string.transfer_backup_uploaded_bytes,
                            AppFormat.bytes(backup.bytes),
                        ),
                        style = MaterialTheme.typography.labelMedium,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        maxLines = 1,
                    )
                }
            }
            if (showPhase) {
                Text(
                    text = phaseElapsedText(phaseText, backup.phaseSeconds),
                    style = MaterialTheme.typography.labelMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    maxLines = 4,
                    overflow = TextOverflow.Ellipsis,
                )
            }
            if (paused) {
                Text(
                    text = stringResource(R.string.transfer_backup_paused_hint),
                    style = MaterialTheme.typography.labelMedium,
                    color = MaterialTheme.colorScheme.tertiary,
                )
            }
            if (running && !paused && progress.file.isNotEmpty()) {
                Text(
                    text = stringResource(R.string.backup_current_file, progress.file),
                    style = MaterialTheme.typography.labelMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
    }
}

/** The file list of the run in progress, with per-file pause / resume / cancel. */
@Composable
private fun BackupFilesSection(
    backup: BackupStatus,
    files: List<BackupFileProgress>,
    busy: Boolean,
    onPauseFile: (String) -> Unit,
    onResumeFile: (String) -> Unit,
    onCancelFile: (String) -> Unit,
    modifier: Modifier = Modifier,
) {
    val active = backup.running && !backup.paused
    val busyFiles = files.any { file ->
        file.state.isEmpty() ||
            file.state == "uploading" ||
            file.state == "hashing" ||
            file.state == "paused"
    }
    val failedCount = files.count { it.state == "failed" }
    // Every failed file stays visible past the row cap, so a failure never
    // hides behind 还有 N 个文件 while it can still be resumed or cancelled.
    val shown = if (failedCount == 0) {
        files.take(MAX_BACKUP_FILE_ROWS)
    } else {
        val otherBudget = (MAX_BACKUP_FILE_ROWS - failedCount).coerceAtLeast(0)
        var shownOthers = 0
        files.filter { file ->
            when {
                file.state == "failed" -> true
                shownOthers < otherBudget -> {
                    shownOthers += 1
                    true
                }
                else -> false
            }
        }
    }
    val hidden = files.size - shown.size

    Column(
        modifier = modifier.fillMaxWidth(),
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Row(
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            val busyCounts = backupFileBusyCounts(files)
            Icon(
                painter = painterResource(MageIcons.Upload),
                contentDescription = null,
                tint = MaterialTheme.colorScheme.primary,
                modifier = Modifier.size(16.dp),
            )
            Text(
                text = if (busyFiles) {
                    stringResource(
                        R.string.transfer_backup_files_active,
                        files.size,
                        busyCounts.uploading,
                        busyCounts.hashing,
                        busyCounts.paused,
                    )
                } else {
                    stringResource(R.string.transfer_backup_files_recent, files.size)
                },
                style = MaterialTheme.typography.titleSmall,
                color = MaterialTheme.colorScheme.primary,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.weight(1f),
            )
            if (failedCount > 0) {
                Text(
                    text = stringResource(R.string.transfer_backup_files_failed, failedCount),
                    style = MaterialTheme.typography.labelMedium,
                    color = MaterialTheme.colorScheme.error,
                    maxLines = 1,
                )
            }
        }
        TonalCard(
            modifier = Modifier.fillMaxWidth(),
            containerColor = MaterialTheme.colorScheme.surfaceContainerHigh,
        ) {
            Column(
                modifier = Modifier.padding(12.dp),
                verticalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                shown.forEach { file ->
                    BackupFileRow(
                        file = file,
                        active = active,
                        busy = busy,
                        onPause = { onPauseFile(file.remote) },
                        onResume = { onResumeFile(file.remote) },
                        onCancel = { onCancelFile(file.remote) },
                    )
                }
                if (hidden > 0) {
                    Text(
                        text = stringResource(R.string.transfer_backup_files_more, hidden),
                        style = MaterialTheme.typography.labelSmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                }
            }
        }
    }
}

/** One file of the backup run: state, bytes, progress and its file buttons. */
@Composable
private fun BackupFileRow(
    file: BackupFileProgress,
    active: Boolean,
    busy: Boolean,
    onPause: () -> Unit,
    onResume: () -> Unit,
    onCancel: () -> Unit,
) {
    // Go's backup files: hashing / uploading / skipped / failed / paused /
    // canceled; an old core may omit state, which is treated as uploading.
    val uploading = file.state.isEmpty() || file.state == "uploading"
    val hashing = file.state == "hashing"
    val paused = file.state == "paused"
    val failed = file.state == "failed"
    val canceled = file.state == "canceled" || file.state == "cancelled"
    val label = backupFileStateLabel(file.state)
    val controllable = active && file.remote.isNotEmpty() &&
        (uploading || hashing || paused || failed || canceled)
    val icon = when (file.state) {
        "hashing" -> MageIcons.Clock
        "paused" -> MageIcons.Clock
        "skipped" -> MageIcons.Next
        "failed" -> MageIcons.ExclamationCircle
        "canceled", "cancelled" -> MageIcons.Multiply
        else -> MageIcons.BoxUpload
    }
    val tint = when (file.state) {
        "paused" -> MaterialTheme.colorScheme.tertiary
        "skipped" -> MaterialTheme.colorScheme.onSurfaceVariant
        "failed" -> MaterialTheme.colorScheme.error
        "canceled", "cancelled" -> MaterialTheme.colorScheme.onSurfaceVariant
        else -> MaterialTheme.colorScheme.primary
    }
    // The backend note often repeats the state label ("已暂停"); skip that line.
    val note = if (label.isNotEmpty() && file.note.startsWith(label)) "" else file.note
    val bytesText = stringResource(
        R.string.transfer_progress_bytes,
        AppFormat.bytes(file.done),
        AppFormat.bytes(file.total),
    )
    val speedText = if (uploading && file.speed > 0.0) AppFormat.speed(file.speed.toLong()) else ""
    val bytesWithSpeed = if (speedText.isNotEmpty() && speedText != "—") {
        stringResource(
            R.string.transfer_progress_bytes_speed,
            AppFormat.bytes(file.done),
            AppFormat.bytes(file.total),
            speedText,
        )
    } else {
        bytesText
    }

    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Row(verticalAlignment = Alignment.Top) {
            Icon(
                painter = painterResource(icon),
                contentDescription = null,
                tint = tint,
                modifier = Modifier
                    .padding(top = 2.dp)
                    .size(16.dp),
            )
            Spacer(Modifier.width(8.dp))
            Column(
                modifier = Modifier.weight(1f),
                verticalArrangement = Arrangement.spacedBy(2.dp),
            ) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text(
                        text = file.name.ifBlank { file.remote },
                        style = MaterialTheme.typography.bodyMedium,
                        color = MaterialTheme.colorScheme.onSurface,
                        maxLines = 2,
                        softWrap = true,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.weight(1f, fill = false),
                    )
                    if (file.encrypted) {
                        Spacer(Modifier.width(4.dp))
                        Icon(
                            painter = painterResource(MageIcons.Lock),
                            contentDescription = null,
                            tint = MaterialTheme.colorScheme.onSurfaceVariant,
                            modifier = Modifier.size(12.dp),
                        )
                    }
                }
                if (label.isNotEmpty()) {
                    Text(
                        text = label,
                        style = MaterialTheme.typography.labelSmall,
                        color = tint,
                        maxLines = 1,
                    )
                }
                if (uploading || (paused && file.total > 0L)) {
                    Text(
                        text = bytesWithSpeed,
                        style = MaterialTheme.typography.labelSmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
                if (note.isNotEmpty()) {
                    Text(
                        text = note,
                        style = MaterialTheme.typography.labelSmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        maxLines = if (file.state == "failed") 8 else 4,
                        softWrap = true,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
            }
            if (controllable) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    when {
                        uploading || hashing -> TextButton(
                            onClick = onPause,
                            enabled = !busy,
                            contentPadding = CompactButtonPadding,
                        ) {
                            Text(text = stringResource(R.string.transfer_action_pause), maxLines = 1)
                        }
                        paused -> TextButton(
                            onClick = onResume,
                            enabled = !busy,
                            contentPadding = CompactButtonPadding,
                        ) {
                            Text(text = stringResource(R.string.transfer_action_resume), maxLines = 1)
                        }
                        failed || canceled -> TextButton(
                            onClick = onResume,
                            enabled = !busy,
                            contentPadding = CompactButtonPadding,
                        ) {
                            Text(
                                text = stringResource(R.string.transfer_action_resume_upload),
                                maxLines = 1,
                            )
                        }
                    }
                    if (!canceled) {
                        TextButton(
                            onClick = onCancel,
                            enabled = !busy,
                            contentPadding = CompactButtonPadding,
                        ) {
                            Text(
                                text = stringResource(R.string.transfer_action_cancel_upload),
                                color = MaterialTheme.colorScheme.error,
                                maxLines = 1,
                            )
                        }
                    }
                }
            }
        }
        if (uploading || (paused && file.total > 0L)) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(start = 24.dp),
            ) {
                LinearProgressIndicator(
                    progress = { file.progress.toFloat() },
                    modifier = Modifier.weight(1f),
                    color = if (uploading) {
                        softProgressIndicatorColor(MaterialTheme.colorScheme.primary)
                    } else {
                        softProgressIndicatorColor(MaterialTheme.colorScheme.tertiary)
                    },
                    trackColor = softProgressTrackColor(),
                )
                Text(
                    text = AppFormat.percent(file.progress.toFloat()),
                    style = MaterialTheme.typography.labelSmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    maxLines = 1,
                    softWrap = false,
                )
            }
        }
    }
}

/** One upload / download task card with its per-task buttons. */
@Composable
private fun TransferTaskCard(
    task: TransferTask,
    busy: Boolean,
    onAction: (String) -> Unit,
    modifier: Modifier = Modifier,
    onOpenDownloaded: (TransferTask) -> Unit = {},
) {
    val uploading = task.kind == "upload"
    val downloading = task.kind == "download"
    val isDone = task.isDone
    val isFailed = task.isFailed
    val isPaused = task.isPaused
    val isActive = task.isActive || task.isQueued
    // Go only sends queued / running / paused / done / failed; canceled and
    // cancelled are handled defensively (cancel removes the task on Go's side).
    val terminalUnknown = task.state == "canceled" || task.state == "cancelled"
    val kindLabel = stringResource(
        if (uploading) R.string.transfer_kind_upload else R.string.transfer_kind_download,
    )
    val queuedLabel = stringResource(R.string.transfer_state_queued)
    val stateLabel = when (task.state) {
        "running" -> stringResource(
            if (uploading) R.string.transfer_state_uploading else R.string.transfer_state_downloading,
        )
        "queued" -> stringResource(R.string.transfer_state_queued)
        "paused" -> stringResource(R.string.transfer_state_paused)
        "done" -> stringResource(R.string.transfer_done)
        "failed" -> stringResource(R.string.transfer_failed)
        "canceled", "cancelled" -> stringResource(R.string.transfer_cancelled)
        else -> task.state.ifBlank { queuedLabel }
    }
    val speedText = if (task.isActive && task.speed > 0.0) {
        AppFormat.speed(task.speed.toLong())
    } else {
        ""
    }
    val etaText = if (task.isActive && task.speed > 0.0) {
        etaLabel(task.size - task.done, task.speed)
    } else {
        ""
    }
    val detail = buildList {
        add(kindLabel)
        add(stateLabel)
        if (speedText.isNotEmpty() && speedText != "—") add(speedText)
        if (etaText.isNotEmpty()) add(etaText)
        if (!isDone && !isFailed && !terminalUnknown) {
            add(
                stringResource(
                    R.string.transfer_progress_bytes,
                    AppFormat.bytes(task.done),
                    AppFormat.bytes(task.size),
                ),
            )
        }
        if (task.retries > 0) add(stringResource(R.string.transfer_retries, task.retries))
    }.joinToString(" · ")
    val kindColor = if (uploading) {
        MaterialTheme.colorScheme.primary
    } else {
        MaterialTheme.colorScheme.secondary
    }
    val progressColor = when {
        isFailed -> MaterialTheme.colorScheme.error
        isPaused -> MaterialTheme.colorScheme.tertiary
        else -> kindColor
    }
    val showProgress = !isDone && !terminalUnknown
    val unknownName = stringResource(R.string.status_unknown)
    val displayName = task.name
        .ifBlank { task.remote }
        .ifBlank { task.local }
        .ifBlank { unknownName }
    val previewable = isPreviewableName(displayName)
    val canOpen = downloading && isDone && task.local.isNotBlank()

    TonalCard(
        modifier = modifier.fillMaxWidth(),
        onClick = if (canOpen) {
            { onOpenDownloaded(task) }
        } else {
            null
        },
    ) {
        Column(
            modifier = Modifier.padding(14.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Surface(
                    shape = CircleShape,
                    color = kindColor.copy(alpha = 0.14f),
                    contentColor = kindColor,
                ) {
                    Icon(
                        painter = painterResource(if (uploading) MageIcons.BoxUpload else MageIcons.Exchange),
                        contentDescription = kindLabel,
                        modifier = Modifier
                            .padding(10.dp)
                            .size(20.dp),
                    )
                }
                Spacer(Modifier.width(12.dp))
                Column(modifier = Modifier.weight(1f)) {
                    Text(
                        text = displayName,
                        style = MaterialTheme.typography.titleSmall,
                        color = MaterialTheme.colorScheme.onSurface,
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis,
                    )
                    Text(
                        text = detail,
                        style = MaterialTheme.typography.labelSmall,
                        color = if (isFailed) {
                            MaterialTheme.colorScheme.error
                        } else {
                            MaterialTheme.colorScheme.onSurfaceVariant
                        },
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
            }
            if (task.error.isNotBlank()) {
                Text(
                    text = task.error,
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.error,
                    maxLines = 3,
                    overflow = TextOverflow.Ellipsis,
                )
            }
            if (downloading && !previewable) {
                Text(
                    text = stringResource(R.string.files_open_after_download),
                    style = MaterialTheme.typography.labelSmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
            if (task.local.isNotBlank() || task.remote.isNotBlank()) {
                Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                    if (task.local.isNotBlank()) {
                        Text(
                            text = stringResource(R.string.transfer_path_local, task.local),
                            style = MaterialTheme.typography.labelSmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                    if (task.remote.isNotBlank()) {
                        Text(
                            text = stringResource(R.string.transfer_path_remote, task.remote),
                            style = MaterialTheme.typography.labelSmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                }
            }
            if (showProgress) {
                LinearProgressIndicator(
                    progress = { task.progress.toFloat() },
                    modifier = Modifier.fillMaxWidth(),
                    color = softProgressIndicatorColor(progressColor),
                    trackColor = softProgressTrackColor(),
                )
            }
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.End),
            ) {
                if (isActive) {
                    FilledTonalButton(
                        onClick = { onAction("pause") },
                        enabled = !busy,
                        contentPadding = CompactButtonPadding,
                    ) {
                        Text(stringResource(R.string.transfer_action_pause))
                    }
                }
                if (isPaused) {
                    FilledTonalButton(
                        onClick = { onAction("resume") },
                        enabled = !busy,
                        contentPadding = CompactButtonPadding,
                    ) {
                        Text(stringResource(R.string.transfer_action_resume))
                    }
                }
                if (isFailed) {
                    FilledTonalButton(
                        onClick = { onAction("retry") },
                        enabled = !busy,
                        contentPadding = CompactButtonPadding,
                    ) {
                        Text(stringResource(R.string.transfer_action_retry))
                    }
                }
                if (isDone || isFailed || terminalUnknown) {
                    TextButton(
                        onClick = { onAction("remove") },
                        enabled = !busy,
                        contentPadding = CompactButtonPadding,
                    ) {
                        Text(stringResource(R.string.transfer_action_remove))
                    }
                } else {
                    TextButton(
                        onClick = { onAction("cancel") },
                        enabled = !busy,
                        contentPadding = CompactButtonPadding,
                    ) {
                        Text(
                            text = stringResource(R.string.transfer_action_cancel),
                            color = MaterialTheme.colorScheme.error,
                        )
                    }
                }
            }
        }
    }
}

/** Remaining time from bytes left and bytes per second, or "" when unknown. */
@Composable
private fun etaLabel(left: Long, speed: Double): String {
    if (left <= 0L || speed <= 0.0) return ""
    val secs = ceil(left.toDouble() / speed).toLong()
    return when {
        secs < 60L -> stringResource(R.string.transfer_eta_under_minute)
        secs < 3600L -> stringResource(
            R.string.transfer_eta_minutes,
            ((secs + 59L) / 60L).toInt(),
        )
        else -> {
            val hours = (secs / 3600L).toInt()
            val minutes = ((secs % 3600L) / 60L).toInt()
            if (minutes == 0) {
                stringResource(R.string.transfer_eta_hours, hours)
            } else {
                stringResource(R.string.transfer_eta_hours_minutes, hours, minutes)
            }
        }
    }
}

/** Counts of the in-flight backup rows by state (an empty state is uploading). */
internal data class BackupBusyCounts(
    val uploading: Int = 0,
    val hashing: Int = 0,
    val paused: Int = 0,
)

internal fun backupFileBusyCounts(files: List<BackupFileProgress>): BackupBusyCounts {
    var uploading = 0
    var hashing = 0
    var paused = 0
    for (file in files) {
        when (file.state) {
            "", "uploading" -> uploading += 1
            "hashing" -> hashing += 1
            "paused" -> paused += 1
        }
    }
    return BackupBusyCounts(uploading = uploading, hashing = hashing, paused = paused)
}

/** Phase label plus its elapsed time: seconds, minutes (>=1min), hours (>=1h). */
@Composable
internal fun phaseElapsedText(phase: String, seconds: Int): String {
    if (seconds < 2) return phase
    val context = LocalContext.current
    return when {
        seconds >= 3600 -> context.getString(
            R.string.transfer_backup_phase_elapsed_hours,
            phase,
            seconds / 3600,
        )
        seconds >= 60 -> context.getString(
            R.string.transfer_backup_phase_elapsed_minutes,
            phase,
            seconds / 60,
        )
        else -> context.getString(
            R.string.transfer_backup_phase_elapsed,
            phase,
            seconds,
        )
    }
}

/** The run phase as words: the backend's note, or a fallback for the state. */
@Composable
private fun backupPhaseText(backup: BackupStatus): String {
    if (backup.phase.isEmpty()) return ""
    if (backup.note.isNotEmpty()) return backup.note
    return when (backup.phase) {
        "index" -> stringResource(R.string.transfer_phase_index)
        "scan" -> stringResource(R.string.transfer_phase_scan)
        "hash" -> stringResource(R.string.transfer_phase_hash)
        "upload" -> stringResource(R.string.transfer_phase_upload)
        "compare" -> stringResource(R.string.transfer_phase_compare)
        "wait" -> stringResource(R.string.transfer_phase_wait)
        else -> backup.phase
    }
}

/** Label for one state of a backup file; empty for "still uploading". */
@Composable
private fun backupFileStateLabel(state: String): String = when (state) {
    "hashing" -> stringResource(R.string.transfer_file_hashing)
    "paused" -> stringResource(R.string.transfer_file_paused)
    "skipped" -> stringResource(R.string.transfer_file_skipped)
    "failed" -> stringResource(R.string.transfer_file_failed)
    "canceled", "cancelled" -> stringResource(R.string.transfer_file_canceled)
    else -> ""
}

/** A pill-shaped status tag (backup running / paused). */
@Composable
private fun StatusPill(text: String, containerColor: Color, contentColor: Color) {
    Surface(
        shape = CircleShape,
        color = containerColor,
        contentColor = contentColor,
    ) {
        Text(
            text = text,
            style = MaterialTheme.typography.labelMedium,
            modifier = Modifier.padding(horizontal = 10.dp, vertical = 4.dp),
        )
    }
}

/** Fallback backup run card fed by the BackupBus snapshot. */
@Composable
private fun RunningCard(
    snapshot: RunSnapshot,
    sourceRes: Int,
    vm: AppViewModel,
    modifier: Modifier = Modifier,
) {
    Column(modifier = modifier, verticalArrangement = Arrangement.spacedBy(6.dp)) {
        SourceTag(sourceRes)
        RunProgressCard(
            snapshot = snapshot,
            kindLabel = stringResource(
                if (snapshot.kind == RunKind.Folder) R.string.backup_running
                else R.string.album_running,
            ),
            onCancel = { vm.cancelRun(snapshot.kind) },
        )
    }
}

@Composable
private fun HistoryCard(record: TransferRecord, modifier: Modifier = Modifier) {
    val success = record.success
    val cancelled = record.cancelled
    val icon = when {
        cancelled -> MageIcons.ExclamationCircle
        success -> MageIcons.CheckCircle
        else -> MageIcons.ExclamationCircle
    }
    val tint = when {
        cancelled -> MaterialTheme.colorScheme.onSurfaceVariant
        success -> MaterialTheme.colorScheme.primary
        else -> MaterialTheme.colorScheme.error
    }
    TonalCard(modifier = modifier) {
        ListItem(
            colors = ListItemDefaults.colors(containerColor = Color.Transparent),
            leadingContent = {
                Icon(painter = painterResource(icon), contentDescription = null, tint = tint)
            },
            headlineContent = {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text(
                        text = record.label,
                        modifier = Modifier.weight(1f, fill = false),
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                    Spacer(Modifier.width(8.dp))
                    SourceTag(
                        if (record.kind == "folder") R.string.transfer_source_folder
                        else R.string.transfer_source_album,
                    )
                }
            },
            supportingContent = {
                Column {
                    Text(
                        text = when {
                            cancelled -> stringResource(R.string.transfer_cancelled)
                            !success && record.errors.isNotEmpty() -> record.errors.first()
                            success -> stringResource(R.string.transfer_done)
                            else -> stringResource(R.string.transfer_failed)
                        },
                        style = MaterialTheme.typography.bodySmall,
                        color = if (!success && !cancelled) {
                            MaterialTheme.colorScheme.error
                        } else {
                            MaterialTheme.colorScheme.onSurfaceVariant
                        },
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis,
                    )
                    Text(
                        text = stringResource(
                            R.string.transfer_summary,
                            record.uploaded,
                            record.skipped,
                            record.failed,
                        ) + " · " + AppFormat.bytes(record.bytes),
                        style = MaterialTheme.typography.labelSmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                }
            },
            trailingContent = {
                Text(
                    text = AppFormat.time(record.finishedAt),
                    style = MaterialTheme.typography.labelSmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            },
        )
    }
}

/** Small tonal tag for the backup source (folder / album), no interaction. */
@Composable
private fun SourceTag(labelRes: Int) {
    Surface(
        shape = CircleShape,
        color = MaterialTheme.colorScheme.secondaryContainer,
        contentColor = MaterialTheme.colorScheme.onSecondaryContainer,
    ) {
        Text(
            text = stringResource(labelRes),
            style = MaterialTheme.typography.labelSmall,
            modifier = Modifier.padding(horizontal = 10.dp, vertical = 4.dp),
        )
    }
}
