package com.pengstem.baidunetgo.ui.screens

import android.content.Intent
import android.net.Uri
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.AnimatedVisibility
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
import androidx.compose.material3.Button
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.ListItem
import androidx.compose.material3.ListItemDefaults
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import com.pengstem.baidunetgo.R
import com.pengstem.baidunetgo.data.EncryptMode
import com.pengstem.baidunetgo.data.FolderEntry
import com.pengstem.baidunetgo.data.RunKind
import com.pengstem.baidunetgo.data.anyFolderEncrypted
import com.pengstem.baidunetgo.data.encryptsFolder
import com.pengstem.baidunetgo.data.folderDestination
import com.pengstem.baidunetgo.ui.AppFormat
import com.pengstem.baidunetgo.ui.AppUiState
import com.pengstem.baidunetgo.ui.BackupEncryptRow
import com.pengstem.baidunetgo.ui.FolderUi
import com.pengstem.baidunetgo.ui.AppViewModel
import com.pengstem.baidunetgo.ui.backupEncryptRows
import com.pengstem.baidunetgo.ui.components.ConfirmDialog
import com.pengstem.baidunetgo.ui.components.DestDialog
import com.pengstem.baidunetgo.ui.components.EmptyState
import com.pengstem.baidunetgo.ui.components.EncryptScopeDialog
import com.pengstem.baidunetgo.ui.components.EncryptScopeItem
import com.pengstem.baidunetgo.ui.components.ExpressiveDialog
import com.pengstem.baidunetgo.ui.components.IntervalDialog
import com.pengstem.baidunetgo.ui.components.LastResultCard
import com.pengstem.baidunetgo.ui.components.PassphraseDialog
import com.pengstem.baidunetgo.ui.components.RecipientsDialog
import com.pengstem.baidunetgo.ui.components.RunProgressCard
import com.pengstem.baidunetgo.ui.components.SegmentedActionRow
import com.pengstem.baidunetgo.ui.components.SegmentedChoiceRow
import com.pengstem.baidunetgo.ui.components.SegmentedGroup
import com.pengstem.baidunetgo.ui.components.SegmentedRadioGroup
import com.pengstem.baidunetgo.ui.components.SegmentedSwitchRow
import com.pengstem.baidunetgo.ui.components.SignerDialog
import com.pengstem.baidunetgo.ui.components.TonalCard
import com.pengstem.baidunetgo.ui.components.intervalLabel
import com.pengstem.baidunetgo.ui.icons.MageIcons
import com.pengstem.baidunetgo.ui.theme.ExpressiveMotion

/** 自动备份被跳过时那行说明的字符串资源；reason 是 Go 的 backupStatus.autoBlocked。 */
internal fun autoBlockedTextRes(reason: String): Int =
    if (reason == "power-save") R.string.backup_auto_blocked_power_save
    else R.string.backup_auto_blocked_mobile

/**
 * 备份并发数 choices: how many files the run compares and uploads at once.
 * Go accepts 1..16; the page offers the useful steps instead of a 16-row list.
 */
private val BACKUP_PARALLEL_OPTIONS = listOf(1, 2, 4, 6, 8, 12, 16)

/** 备份线程数 choices: how many connections one file upload opens. */
private val BACKUP_THREADS_OPTIONS = listOf(1, 2, 4, 8, 12, 16)

/** Expressive spring enter/placement/exit animation for a backup folder row. */
private fun LazyItemScope.backupItemModifier(): Modifier = Modifier.animateItem(
    fadeInSpec = ExpressiveMotion.defaultEffects(),
    placementSpec = ExpressiveMotion.defaultSpatial(),
    fadeOutSpec = ExpressiveMotion.fastEffects(),
)

/**
 * 备份 (folder auto-backup): destination, interval, SAF trees, encryption and
 * a live run card. All actions go through [AppViewModel]; nothing here touches
 * disk or the network.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun BackupScreen(
    state: AppUiState,
    vm: AppViewModel,
    modifier: Modifier = Modifier,
) {
    val settings = state.settings
    val folderRun = state.folderRun
    val lastResult = state.lastFolderResult
    val context = LocalContext.current
    var showDestDialog by rememberSaveable { mutableStateOf(false) }
    var showIntervalDialog by rememberSaveable { mutableStateOf(false) }
    var showParallelDialog by rememberSaveable { mutableStateOf(false) }
    var showThreadsDialog by rememberSaveable { mutableStateOf(false) }
    var showPassphraseDialog by rememberSaveable { mutableStateOf(false) }
    var showScopeDialog by rememberSaveable { mutableStateOf(false) }
    var showRecipientsDialog by rememberSaveable { mutableStateOf(false) }
    var showSignerDialog by rememberSaveable { mutableStateOf(false) }
    var removeTarget by remember { mutableStateOf<FolderUi?>(null) }
    // The tree whose own 目录 is being edited; null keeps the dialog closed. The
    // dialog looks the entry up again by URI, so a settings change while it is
    // open is what it shows and what its buttons work from.
    var destTarget by remember { mutableStateOf<FolderEntry?>(null) }

    // 加密范围: null means every configured folder is encrypted; a set lists the
    // chosen tree URIs. The row's value and the dialog read the same intersection.
    val folderUris = settings.folders.map { it.uri }
    val encryptedScope = settings.encryptedFolders
    val scopeUris = if (encryptedScope == null) {
        folderUris.toSet()
    } else {
        folderUris.filter { it in encryptedScope }.toSet()
    }
    val scopeValue = when {
        encryptedScope == null -> stringResource(R.string.encrypt_scope_all, folderUris.size)
        scopeUris.isEmpty() -> stringResource(R.string.encrypt_scope_none)
        else -> stringResource(R.string.encrypt_scope_partial, scopeUris.size, folderUris.size)
    }
    // Only the 加密备份 switch shows by itself; the rows below appear once it is
    // on, and the passphrase / recipients rows follow the chosen encrypt mode.
    val encryptRows = backupEncryptRows(
        folderEncrypt = settings.folderEncrypt,
        mode = settings.encryptMode,
        sign = settings.sign,
    )

    val folderPicker = rememberLauncherForActivityResult(
        ActivityResultContracts.OpenDocumentTree(),
    ) { uri: Uri? ->
        if (uri != null) {
            // Persist the grant so backups still work after a reboot.
            runCatching {
                context.contentResolver.takePersistableUriPermission(
                    uri,
                    Intent.FLAG_GRANT_READ_URI_PERMISSION,
                )
            }
            vm.addFolder(uri)
        }
    }

    PullToRefreshBox(
        isRefreshing = state.foldersRefreshing,
        onRefresh = vm::refreshFolderStatuses,
        modifier = modifier.fillMaxSize(),
    ) {
        LazyColumn(
            modifier = Modifier.fillMaxSize(),
            contentPadding = PaddingValues(16.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp),
        ) {
            item(key = "schedule") {
                SegmentedGroup(title = stringResource(R.string.backup_section_plan)) {
                    item(key = "auto") {
                        SegmentedSwitchRow(
                            title = stringResource(R.string.backup_auto),
                            description = stringResource(R.string.backup_auto_desc),
                            checked = settings.autoFolder,
                            onCheckedChange = vm::setFolderAuto,
                        )
                    }
                    item(key = "dest") {
                        SegmentedActionRow(
                            title = stringResource(R.string.backup_dest),
                            description = stringResource(R.string.backup_dest_desc),
                            leading = MageIcons.Folder,
                            value = settings.dest,
                            onClick = { showDestDialog = true },
                        )
                    }
                    item(key = "interval") {
                        SegmentedActionRow(
                            title = stringResource(R.string.backup_interval),
                            description = stringResource(R.string.backup_interval_desc),
                            leading = MageIcons.Clock,
                            value = intervalLabel(settings.intervalMinutes),
                            onClick = { showIntervalDialog = true },
                        )
                    }
                    item(key = "backup-parallel") {
                        SegmentedActionRow(
                            title = stringResource(R.string.backup_parallel),
                            description = stringResource(R.string.backup_parallel_desc),
                            leading = MageIcons.Exchange,
                            value = stringResource(
                                R.string.backup_parallel_value,
                                settings.backupParallel,
                            ),
                            onClick = { showParallelDialog = true },
                        )
                    }
                    item(key = "backup-threads") {
                        SegmentedActionRow(
                            title = stringResource(R.string.backup_threads),
                            description = stringResource(R.string.backup_threads_desc),
                            leading = MageIcons.Upload,
                            value = stringResource(
                                R.string.backup_threads_value,
                                settings.backupThreads,
                            ),
                            onClick = { showThreadsDialog = true },
                        )
                    }
                }
            }

            if (state.backupAutoBlocked.isNotEmpty()) {
                item(key = "auto-blocked") {
                    Text(
                        text = stringResource(autoBlockedTextRes(state.backupAutoBlocked)),
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.error,
                        modifier = Modifier.padding(horizontal = 4.dp),
                    )
                }
            }

            if (settings.autoFolder && settings.intervalMinutes == 0) {
                item(key = "interval-hint") {
                    Text(
                        text = stringResource(R.string.backup_interval_manual_hint),
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.error,
                        modifier = Modifier.padding(horizontal = 4.dp),
                    )
                }
            }

            item(key = "encryption") {
                SegmentedGroup(title = stringResource(R.string.backup_section_encrypt)) {
                    item(key = "encrypt") {
                        SegmentedSwitchRow(
                            title = stringResource(R.string.backup_encrypt),
                            description = stringResource(R.string.backup_encrypt_desc),
                            checked = settings.folderEncrypt,
                            onCheckedChange = vm::setFolderEncrypt,
                        )
                    }
                    if (BackupEncryptRow.Scope in encryptRows) {
                        item(key = "scope") {
                            SegmentedActionRow(
                                title = stringResource(R.string.encrypt_scope),
                                description = stringResource(R.string.encrypt_scope_desc),
                                leading = MageIcons.Lock,
                                value = scopeValue,
                                onClick = { showScopeDialog = true },
                            )
                        }
                    }
                    if (BackupEncryptRow.Mode in encryptRows) {
                        item(key = "mode") {
                            SegmentedChoiceRow(
                                title = stringResource(R.string.encrypt_mode),
                                description = stringResource(R.string.encrypt_mode_desc),
                                leading = MageIcons.SecurityShield,
                                options = listOf(
                                    stringResource(R.string.encrypt_mode_passphrase),
                                    stringResource(R.string.encrypt_mode_keys),
                                    stringResource(R.string.encrypt_mode_both),
                                ),
                                selectedIndex = when (settings.encryptMode) {
                                    EncryptMode.Passphrase -> 0
                                    EncryptMode.Keys -> 1
                                    EncryptMode.Both -> 2
                                },
                                onSelect = { index ->
                                    val mode = EncryptMode.entries[index]
                                    vm.setEncryptMode(mode)
                                    // Entering a key-based mode with no recipient yet
                                    // opens the management dialog right away. The mode
                                    // row only exists while encryption is on, so this
                                    // never fires with 加密备份 off.
                                    if (settings.folderEncrypt &&
                                        mode != EncryptMode.Passphrase &&
                                        state.recipients.isEmpty()
                                    ) {
                                        showRecipientsDialog = true
                                    }
                                },
                            )
                        }
                    }
                    if (BackupEncryptRow.Passphrase in encryptRows) {
                        item(key = "passphrase") {
                            SegmentedActionRow(
                                title = stringResource(R.string.backup_passphrase),
                                description = stringResource(R.string.backup_passphrase_desc),
                                leading = MageIcons.Lock,
                                value = stringResource(
                                    if (state.passphraseSet) R.string.backup_passphrase_set
                                    else R.string.backup_passphrase_unset,
                                ),
                                onClick = { showPassphraseDialog = true },
                            )
                        }
                    }
                    if (BackupEncryptRow.Recipients in encryptRows) {
                        item(key = "recipients") {
                            SegmentedActionRow(
                                title = stringResource(R.string.recipients),
                                description = stringResource(R.string.recipients_desc),
                                leading = MageIcons.Users,
                                value = if (state.recipients.isEmpty()) {
                                    stringResource(R.string.recipients_none)
                                } else {
                                    stringResource(R.string.recipients_count, state.recipients.size)
                                },
                                onClick = { showRecipientsDialog = true },
                            )
                        }
                    }
                    if (BackupEncryptRow.Sign in encryptRows) {
                        item(key = "sign") {
                            SegmentedSwitchRow(
                                title = stringResource(R.string.sign),
                                description = stringResource(R.string.sign_desc),
                                leading = MageIcons.VerifiedCheck,
                                checked = settings.sign,
                                onCheckedChange = vm::setSign,
                            )
                        }
                    }
                    if (BackupEncryptRow.Signer in encryptRows) {
                        item(key = "signer") {
                            SegmentedActionRow(
                                title = stringResource(R.string.signer),
                                description = stringResource(R.string.signer_desc),
                                leading = MageIcons.Key,
                                value = state.signer?.let { signer ->
                                    signer.userId ?: AppFormat.shortFingerprint(signer.fingerprint)
                                } ?: stringResource(R.string.signer_none),
                                onClick = { showSignerDialog = true },
                            )
                        }
                    }
                }
            }

            // 加密备份 is on but nothing is in scope: every file goes up as-is.
            if (settings.folderEncrypt && !settings.anyFolderEncrypted()) {
                item(key = "encrypt-scope-hint") {
                    Text(
                        text = stringResource(R.string.encrypt_scope_none_hint),
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.error,
                        modifier = Modifier.padding(horizontal = 4.dp),
                    )
                }
            }

            item(key = "folders-header") {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Text(
                        text = stringResource(R.string.backup_folders),
                        style = MaterialTheme.typography.titleSmall,
                        color = MaterialTheme.colorScheme.primary,
                        modifier = Modifier.weight(1f),
                    )
                    TextButton(onClick = { folderPicker.launch(null) }) {
                        Icon(
                            painter = painterResource(MageIcons.Plus),
                            contentDescription = null,
                            modifier = Modifier.size(18.dp),
                        )
                        Spacer(Modifier.width(6.dp))
                        Text(stringResource(R.string.backup_add_folder))
                    }
                }
            }

            if (state.folders.isEmpty()) {
                item(key = "folders-empty") {
                    TonalCard {
                        EmptyState(
                            icon = MageIcons.FolderOpen,
                            title = stringResource(R.string.backup_no_folders),
                            hint = stringResource(R.string.backup_no_folders_hint),
                            actionLabel = stringResource(R.string.backup_add_folder),
                            onAction = { folderPicker.launch(null) },
                        )
                    }
                }
            } else {
                items(items = state.folders, key = { it.entry.uri }) { folder ->
                    FolderCard(
                        modifier = backupItemModifier(),
                        folder = folder,
                        // The parent directory the tree lands in, and the
                        // button that gives it one of its own.
                        destination = settings.folderDestination(folder.entry),
                        onChangeDestination = { destTarget = folder.entry },
                        // 同步删除云端文件: per-tree opt-in, executed by Go after
                        // comparing its local backup state database with the cloud.
                        onToggleDeleteRemoved = { vm.setFolderDeleteRemoved(folder.entry, it) },
                        // A light note of what this folder's next run will do:
                        // encryption (and therefore signing) is per folder now.
                        cryptoNote = buildList {
                            if (settings.encryptsFolder(folder.entry.uri) && settings.encryptMode != EncryptMode.Passphrase) {
                                add(stringResource(R.string.status_keyed))
                            }
                            if (settings.encryptsFolder(folder.entry.uri) && settings.sign) {
                                add(stringResource(R.string.status_signed))
                            }
                        }.joinToString(" · ").ifEmpty { null },
                        onRemove = { removeTarget = it },
                    )
                }
            }

            item(key = "progress") {
                AnimatedVisibility(visible = folderRun != null) {
                    folderRun?.let { run ->
                        RunProgressCard(
                            snapshot = run,
                            kindLabel = stringResource(R.string.backup_running),
                            onCancel = { vm.cancelRun(RunKind.Folder) },
                        )
                    }
                }
            }
            if (lastResult != null) {
                item(key = "last-result") { LastResultCard(result = lastResult) }
            }

            item(key = "actions") {
                TonalCard {
                    Column(
                        modifier = Modifier.padding(16.dp),
                        verticalArrangement = Arrangement.spacedBy(12.dp),
                    ) {
                        Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                            Button(
                                onClick = vm::startFolderBackup,
                                enabled = !state.running,
                            ) {
                                Icon(
                                    painter = painterResource(MageIcons.BoxUpload),
                                    contentDescription = null,
                                    modifier = Modifier.size(18.dp),
                                )
                                Spacer(Modifier.width(8.dp))
                                Text(stringResource(R.string.backup_run_now))
                            }
                            if (folderRun != null) {
                                OutlinedButton(onClick = { vm.cancelRun(RunKind.Folder) }) {
                                    Text(stringResource(R.string.backup_cancel))
                                }
                            }
                        }
                        Text(
                            text = stringResource(R.string.backup_excluded_note),
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                        Text(
                            text = stringResource(R.string.backup_scan_limit),
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                    }
                }
            }
        }
    }

    if (showDestDialog) {
        DestDialog(
            initial = settings.dest,
            listFolders = vm::listFolders,
            listEntries = vm::listFolderEntries,
            onSave = vm::setDest,
            onDismiss = { showDestDialog = false },
        )
    }
    if (showIntervalDialog) {
        IntervalDialog(
            selected = settings.intervalMinutes,
            onSelect = vm::setInterval,
            onDismiss = { showIntervalDialog = false },
        )
    }
    if (showParallelDialog) {
        BackupChoiceDialog(
            title = stringResource(R.string.backup_parallel),
            description = stringResource(R.string.backup_parallel_desc),
            options = BACKUP_PARALLEL_OPTIONS,
            selected = settings.backupParallel,
            label = { stringResource(R.string.backup_parallel_value, it) },
            onSelect = vm::setBackupParallel,
            onDismiss = { showParallelDialog = false },
        )
    }
    if (showThreadsDialog) {
        BackupChoiceDialog(
            title = stringResource(R.string.backup_threads),
            description = stringResource(R.string.backup_threads_desc),
            options = BACKUP_THREADS_OPTIONS,
            selected = settings.backupThreads,
            label = { stringResource(R.string.backup_threads_value, it) },
            onSelect = vm::setBackupThreads,
            onDismiss = { showThreadsDialog = false },
        )
    }
    if (showPassphraseDialog) {
        PassphraseDialog(
            title = stringResource(
                if (state.passphraseSet) R.string.passphrase_change_title
                else R.string.passphrase_set_title,
            ),
            warning = if (state.passphraseSet) stringResource(R.string.passphrase_change_warning) else null,
            onSave = vm::setPassphrase,
            onClear = if (state.passphraseSet) vm::clearPassphrase else null,
            onDismiss = { showPassphraseDialog = false },
        )
    }
    if (showScopeDialog) {
        EncryptScopeDialog(
            title = stringResource(R.string.encrypt_scope_title_folder),
            description = stringResource(R.string.encrypt_scope_desc),
            items = settings.folders.map { folder ->
                EncryptScopeItem(id = folder.uri, label = folder.name)
            },
            selectedIds = scopeUris,
            emptyText = stringResource(R.string.encrypt_scope_empty_folder),
            allLabel = stringResource(R.string.encrypt_scope_select_all),
            noneLabel = stringResource(R.string.encrypt_scope_select_none),
            doneLabel = stringResource(R.string.encrypt_scope_done),
            onToggle = vm::toggleFolderEncryption,
            onSelectAll = vm::selectAllFolderEncryption,
            onSelectNone = vm::selectNoFolderEncryption,
            onDismiss = { showScopeDialog = false },
        )
    }
    if (showRecipientsDialog) {
        RecipientsDialog(
            recipients = state.recipients,
            onRemove = { vm.removeRecipient(it.keyId) },
            onAdd = { text, onResult -> vm.addRecipients(text, onResult) },
            onDismiss = { showRecipientsDialog = false },
        )
    }
    if (showSignerDialog) {
        SignerDialog(
            signer = state.signer,
            onImport = { armored, passphrase, onResult -> vm.importSigner(armored, passphrase, onResult) },
            onGenerate = { name, email, passphrase, algorithm, onResult ->
                vm.generateSigner(name, email, passphrase, algorithm, onResult)
            },
            onRemove = vm::removeSigner,
            onDismiss = { showSignerDialog = false },
        )
    }
    removeTarget?.let { target ->
        ConfirmDialog(
            title = stringResource(R.string.backup_remove_title),
            message = stringResource(R.string.backup_remove_message, target.entry.name),
            confirmLabel = stringResource(R.string.action_remove),
            destructive = true,
            onConfirm = { vm.removeFolder(target.entry) },
            onDismiss = { removeTarget = null },
        )
    }
    destTarget?.let { target ->
        // Re-read the entry from settings so the dialog shows what is stored now,
        // not the copy taken when the button was pressed.
        val entry = settings.folders.firstOrNull { it.uri == target.uri } ?: target
        DestDialog(
            initial = settings.folderDestination(entry),
            listFolders = vm::listFolders,
            listEntries = vm::listFolderEntries,
            title = stringResource(R.string.backup_folder_dest_title, entry.name),
            hint = stringResource(R.string.backup_folder_dest_hint, entry.name),
            onSave = { dir -> vm.setFolderDir(entry, dir) },
            // Only a tree with its own directory can go back to following 备份到;
            // one that already follows it has nothing to reset, so it gets no
            // label and the dialog shows no 跟随 button.
            followLabel = if (entry.dir != null) {
                stringResource(R.string.backup_folder_dest_follow)
            } else {
                null
            },
            onFollow = { vm.setFolderDir(entry, null) },
            onDismiss = { destTarget = null },
        )
    }
}

/**
 * 备份并发数 / 备份线程数 picker: a single-choice radio list in the same
 * [ExpressiveDialog] style as [IntervalDialog]. [selected] is merged into the
 * offered values so a number written by another client (or a hand-edited
 * settings.json) is shown and can be kept; picking a row saves at once and
 * closes the dialog, exactly like the interval picker.
 */
@Composable
private fun BackupChoiceDialog(
    title: String,
    description: String,
    options: List<Int>,
    selected: Int,
    label: @Composable (Int) -> String,
    onSelect: (Int) -> Unit,
    onDismiss: () -> Unit,
) {
    val values = (options + selected).distinct().sorted()
    val labels = values.map { label(it) }
    val selectedIndex = values.indexOf(selected).coerceAtLeast(0)
    ExpressiveDialog(
        onDismissRequest = onDismiss,
        title = { Text(title) },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                Text(
                    text = description,
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
                SegmentedRadioGroup(
                    options = labels,
                    selectedIndex = selectedIndex,
                    onSelect = { index ->
                        onSelect(values[index])
                        onDismiss()
                    },
                )
            }
        },
        confirmButton = {
            TextButton(onClick = onDismiss) { Text(stringResource(R.string.action_close)) }
        },
    )
}

@Composable
private fun FolderCard(
    folder: FolderUi,
    destination: String,
    onChangeDestination: () -> Unit,
    onToggleDeleteRemoved: (Boolean) -> Unit,
    cryptoNote: String?,
    onRemove: (FolderUi) -> Unit,
    modifier: Modifier = Modifier,
) {
    val status = folder.status
    val summary = if (status != null) {
        stringResource(
            R.string.backup_progress_counts,
            status.uploaded,
            status.skipped,
            status.failed,
        )
    } else {
        ""
    }
    val baseLine = if (status == null || status.lastBackupAt == 0L) {
        stringResource(R.string.backup_folder_never)
    } else {
        stringResource(
            R.string.backup_folder_status,
            AppFormat.time(status.lastBackupAt),
            status.files,
            summary,
        )
    }
    val statusLine = if (cryptoNote != null) "$baseLine · $cryptoNote" else baseLine
    TonalCard(modifier = modifier.fillMaxWidth()) {
        Column {
            ListItem(
                colors = ListItemDefaults.colors(containerColor = Color.Transparent),
                leadingContent = {
                    Icon(
                        painter = painterResource(MageIcons.FolderOpen),
                        contentDescription = null,
                        tint = MaterialTheme.colorScheme.primary,
                    )
                },
                headlineContent = { Text(folder.entry.name) },
                supportingContent = {
                    Column {
                        Text(statusLine, style = MaterialTheme.typography.bodySmall)
                        if (status != null && status.errors.isNotEmpty()) {
                            Text(
                                text = stringResource(R.string.backup_folder_errors, status.errors.size),
                                style = MaterialTheme.typography.bodySmall,
                                color = MaterialTheme.colorScheme.error,
                            )
                        }
                    }
                },
                trailingContent = {
                    IconButton(onClick = { onRemove(folder) }) {
                        Icon(
                            painter = painterResource(MageIcons.Trash),
                            contentDescription = stringResource(R.string.action_remove),
                        )
                    }
                },
            )
            // The netdisk parent this tree's files go into: the whole folder is
            // created inside it, under its own name.
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(start = 16.dp, end = 8.dp, bottom = 8.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Column(modifier = Modifier.weight(1f)) {
                    Text(
                        text = stringResource(R.string.backup_folder_dest),
                        style = MaterialTheme.typography.labelMedium,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                    Text(
                        text = destination,
                        style = MaterialTheme.typography.bodyMedium,
                        color = MaterialTheme.colorScheme.primary,
                    )
                    Text(
                        text = stringResource(R.string.backup_folder_dest_desc),
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                    // Without a directory of its own the value shown is the
                    // global 备份到, so the card says where it came from.
                    if (folder.entry.dir == null) {
                        Text(
                            text = stringResource(R.string.backup_folder_dest_follow),
                            style = MaterialTheme.typography.labelSmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                    }
                }
                TextButton(onClick = onChangeDestination) {
                    Text(stringResource(R.string.backup_folder_dest_change))
                }
            }
            // 同步删除云端文件: only files this app uploaded and that are still
            // unchanged in the cloud are removed, after Go compares the local
            // backup state database with the remote listing.
            SegmentedSwitchRow(
                title = stringResource(R.string.backup_folder_delete_removed),
                description = stringResource(R.string.backup_folder_delete_removed_desc),
                checked = folder.entry.deleteRemoved,
                onCheckedChange = onToggleDeleteRemoved,
            )
        }
    }
}
