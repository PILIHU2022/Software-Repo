@file:OptIn(ExperimentalMaterial3ExpressiveApi::class)

package com.pengstem.baidunetgo.ui.screens

import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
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
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Button
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.Icon
import androidx.compose.material3.LoadingIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.pengstem.baidunetgo.R
import com.pengstem.baidunetgo.data.DedupGroup
import com.pengstem.baidunetgo.ui.AppFormat
import com.pengstem.baidunetgo.ui.AppUiState
import com.pengstem.baidunetgo.ui.AppViewModel
import com.pengstem.baidunetgo.ui.DedupUi
import com.pengstem.baidunetgo.ui.components.ConfirmDialog
import com.pengstem.baidunetgo.ui.components.EmptyState
import com.pengstem.baidunetgo.ui.components.ExpressiveButtonGroup
import com.pengstem.baidunetgo.ui.components.TonalCard
import com.pengstem.baidunetgo.ui.dedup.DedupModel
import com.pengstem.baidunetgo.ui.icons.MageIcons
import com.pengstem.baidunetgo.ui.theme.ExpressiveMotion

/** Expressive spring enter/placement/exit animation for a dedup row. */
private fun LazyItemScope.dedupItemModifier(): Modifier = Modifier.animateItem(
    fadeInSpec = ExpressiveMotion.defaultEffects(),
    placementSpec = ExpressiveMotion.defaultSpatial(),
    fadeOutSpec = ExpressiveMotion.fastEffects(),
)

/**
 * 查重: finds files that hold the same content and moves spare copies to the
 * recycle bin. Mirrors the desktop page: the whole netdisk (or a chosen folder)
 * is scanned, the results show either by duplicate group or by folder, both
 * foldable, and the chosen copies are rechecked against the netdisk before the
 * delete.
 */
@Composable
fun DedupScreen(
    state: AppUiState,
    vm: AppViewModel,
    modifier: Modifier = Modifier,
) {
    val dedup = state.dedup

    // Entering the tab starts the scan by itself, as the desktop page does; a
    // scan in flight, a failed one or an existing result leaves it to the user.
    LaunchedEffect(Unit) {
        if (!dedup.loaded && !dedup.scanning && dedup.error == null) {
            vm.startDedupScan(dedup.root)
        }
    }

    Column(modifier = modifier.fillMaxSize()) {
        LazyColumn(
            modifier = Modifier
                .weight(1f)
                .fillMaxWidth(),
            contentPadding = PaddingValues(16.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            item(key = "dedup-header") { DedupHeader(dedup = dedup, vm = vm) }

            when {
                dedup.error != null -> item(key = "dedup-error") {
                    EmptyState(
                        icon = MageIcons.ExclamationCircle,
                        title = stringResource(R.string.dedup_error_title),
                        hint = dedup.error,
                        actionLabel = stringResource(R.string.dedup_retry),
                        onAction = { vm.startDedupScan(dedup.root) },
                    )
                }

                dedup.scanning -> item(key = "dedup-scanning") { DedupProgress(dedup) }

                // Idle before the first scan and after a cancelled one: offer
                // to scan rather than showing a spinner that never ends.
                !dedup.loaded -> item(key = "dedup-idle") {
                    EmptyState(
                        icon = MageIcons.Copy,
                        title = stringResource(R.string.dedup_idle_title),
                        hint = stringResource(R.string.dedup_idle_hint),
                        actionLabel = stringResource(R.string.dedup_start),
                        onAction = { vm.startDedupScan(dedup.root) },
                    )
                }

                dedup.groups.isEmpty() -> item(key = "dedup-empty") {
                    EmptyState(
                        icon = MageIcons.Copy,
                        title = stringResource(R.string.dedup_empty_title),
                        hint = stringResource(R.string.dedup_empty_hint),
                    )
                }

                else -> {
                    val rows = if (dedup.view == 1) {
                        DedupModel.folderRows(dedup.groups, dedup.root, dedup.foldersFolded)
                    } else {
                        DedupModel.groupRows(dedup.groups, dedup.groupsFolded)
                    }
                    val folders = if (dedup.view == 1) dedup.dirs else emptyList()
                    items(items = rows, key = { row -> rowKey(row, dedup, folders) }) { row ->
                        Box(modifier = dedupItemModifier()) {
                            DedupRowView(row = row, dedup = dedup, folders = folders, vm = vm)
                        }
                    }
                }
            }
        }

        if (dedup.loaded && dedup.groups.isNotEmpty()) {
            DedupBar(dedup = dedup, vm = vm)
        }
    }

    if (dedup.confirmDelete) {
        ConfirmDialog(
            title = stringResource(R.string.dedup_confirm_title),
            message = stringResource(
                R.string.dedup_confirm_message,
                dedup.selCount,
                AppFormat.bytes(dedup.selBytes),
            ),
            confirmLabel = stringResource(R.string.dedup_confirm_action),
            destructive = true,
            onConfirm = vm::confirmDedupDelete,
            onDismiss = vm::cancelDedupDelete,
        )
    }
}

// ------------------------------------------------------------------ header

@Composable
private fun DedupHeader(dedup: DedupUi, vm: AppViewModel) {
    TonalCard(modifier = Modifier.fillMaxWidth()) {
        Column(
            modifier = Modifier.padding(16.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Icon(
                    painter = painterResource(MageIcons.Copy),
                    contentDescription = null,
                    tint = MaterialTheme.colorScheme.primary,
                )
                Spacer(Modifier.width(10.dp))
                Column(modifier = Modifier.weight(1f)) {
                    Text(
                        text = stringResource(R.string.dedup_scope),
                        style = MaterialTheme.typography.labelSmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                    Text(
                        text = if (dedup.root.isBlank() || dedup.root == "/") {
                            stringResource(R.string.dedup_scope_whole)
                        } else {
                            dedup.root
                        },
                        style = MaterialTheme.typography.titleSmall,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
                if (dedup.scanning) {
                    OutlinedButton(onClick = vm::cancelDedupScan) {
                        Text(stringResource(R.string.dedup_cancel))
                    }
                } else {
                    Button(
                        onClick = { vm.startDedupScan(dedup.root) },
                        enabled = !dedup.busy,
                    ) {
                        Icon(
                            painter = painterResource(MageIcons.Refresh),
                            contentDescription = null,
                            modifier = Modifier.size(18.dp),
                        )
                        Spacer(Modifier.width(6.dp))
                        Text(
                            stringResource(
                                if (dedup.loaded) R.string.dedup_rescan else R.string.dedup_start,
                            ),
                        )
                    }
                }
            }

            if (dedup.loaded && dedup.groups.isNotEmpty()) {
                ExpressiveButtonGroup(
                    options = listOf(
                        stringResource(R.string.dedup_view_groups),
                        stringResource(R.string.dedup_view_folders),
                    ),
                    selectedIndex = dedup.view,
                    onSelect = vm::setDedupView,
                    modifier = Modifier.fillMaxWidth(),
                )
            }

            Text(
                text = if (dedup.loaded) {
                    stringResource(
                        R.string.dedup_stats,
                        dedup.scannedDirs,
                        dedup.scannedFiles,
                        dedup.groups.size,
                        AppFormat.bytes(dedup.totalReclaim),
                    )
                } else {
                    stringResource(R.string.dedup_progress, dedup.scannedDirs, dedup.scannedFiles)
                },
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
            if (dedup.skipped > 0) {
                Text(
                    text = stringResource(R.string.dedup_stats_skipped, dedup.skipped),
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
            if (dedup.failed > 0) {
                Text(
                    text = stringResource(R.string.dedup_stats_failed, dedup.failed),
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.error,
                )
            }
            if (dedup.truncated) {
                Text(
                    text = stringResource(R.string.dedup_stats_truncated),
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.error,
                )
            }
            if (dedup.loaded && dedup.groups.isNotEmpty()) {
                Text(
                    text = stringResource(
                        if (dedup.view == 1) R.string.dedup_hint_folders else R.string.dedup_hint_groups,
                    ),
                    style = MaterialTheme.typography.labelSmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
        }
    }
}

@Composable
private fun DedupProgress(dedup: DedupUi) {
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .padding(vertical = 40.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        LoadingIndicator()
        Text(
            text = stringResource(R.string.dedup_scanning),
            style = MaterialTheme.typography.titleMedium,
        )
        Text(
            text = stringResource(R.string.dedup_progress, dedup.scannedDirs, dedup.scannedFiles),
            style = MaterialTheme.typography.bodyMedium,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
        )
        if (dedup.currentDir.isNotBlank()) {
            Text(
                text = stringResource(R.string.dedup_current_dir, dedup.currentDir),
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
        Text(
            text = stringResource(R.string.dedup_scan_note),
            style = MaterialTheme.typography.labelSmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
        )
    }
}

// -------------------------------------------------------------------- rows

@Composable
private fun DedupRowView(
    row: DedupModel.Row,
    dedup: DedupUi,
    folders: List<DedupModel.Folder>,
    vm: AppViewModel,
) {
    when (row.kind) {
        DedupModel.RowKind.GroupHeading -> {
            val group = dedup.groups[row.group]
            GroupHeadingRow(group = group, gi = row.group, folded = row.folded, vm = vm)
        }

        DedupModel.RowKind.FolderHeading -> {
            val folder = folders[row.dir]
            FolderHeadingRow(folder = folder, folded = row.folded, vm = vm)
        }

        DedupModel.RowKind.File -> {
            val group = dedup.groups[row.group]
            val file = group.files[row.file]
            val note = if (row.dir >= 0) DedupModel.groupNote(group, folders[row.dir].path) else null
            FileRow(
                name = file.name,
                path = file.path,
                size = file.size,
                modified = file.modified,
                kept = row.file == 0,
                checked = file.path in dedup.chosen,
                indented = row.dir >= 0,
                note = note,
                onToggle = { vm.toggleDedupFile(file.path) },
            )
        }
    }
}

@Composable
private fun GroupHeadingRow(
    group: DedupGroup,
    gi: Int,
    folded: Boolean,
    vm: AppViewModel,
) {
    Column(modifier = Modifier.fillMaxWidth()) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .clip(RoundedCornerShape(12.dp))
                .clickable { vm.toggleGroupFold(group.key) }
                .padding(horizontal = 8.dp, vertical = 6.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            FoldChevron(folded)
            Icon(
                painter = painterResource(MageIcons.Copy),
                contentDescription = null,
                tint = MaterialTheme.colorScheme.onSurfaceVariant,
                modifier = Modifier.size(18.dp),
            )
            Spacer(Modifier.width(8.dp))
            Text(
                text = stringResource(R.string.dedup_group_heading, group.files.size),
                style = MaterialTheme.typography.titleSmall,
                modifier = Modifier.weight(1f),
            )
            // A separate action: keeping one must not fold the group.
            TextButton(onClick = { vm.dedupKeepOne(gi) }) {
                Text(stringResource(R.string.dedup_keep_one))
            }
        }
        Text(
            text = stringResource(
                R.string.dedup_group_detail,
                AppFormat.bytes(group.size),
                AppFormat.bytes(group.total),
                AppFormat.bytes(group.reclaim),
            ),
            style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            modifier = Modifier.padding(start = 34.dp, end = 8.dp, bottom = 4.dp),
        )
    }
}

@Composable
private fun FolderHeadingRow(
    folder: DedupModel.Folder,
    folded: Boolean,
    vm: AppViewModel,
) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(12.dp))
            .clickable { vm.toggleFolderFold(folder.path) }
            .padding(horizontal = 8.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        FoldChevron(folded)
        Icon(
            painter = painterResource(MageIcons.FolderOpen),
            contentDescription = null,
            tint = MaterialTheme.colorScheme.primary,
            modifier = Modifier.size(18.dp),
        )
        Spacer(Modifier.width(8.dp))
        Text(
            text = folder.label,
            style = MaterialTheme.typography.titleSmall,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.weight(1f),
        )
        Text(
            text = stringResource(
                R.string.dedup_folder_detail,
                folder.files.size,
                AppFormat.bytes(folder.reclaim),
            ),
            style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
        )
    }
}

@Composable
private fun FileRow(
    name: String,
    path: String,
    size: Long,
    modified: Long,
    kept: Boolean,
    checked: Boolean,
    indented: Boolean,
    note: String?,
    onToggle: () -> Unit,
) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clickable(onClick = onToggle)
            .padding(
                start = if (indented) 26.dp else 10.dp,
                end = 8.dp,
                top = 6.dp,
                bottom = 6.dp,
            ),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        CheckBox(checked)
        Spacer(Modifier.width(10.dp))
        Column(modifier = Modifier.weight(1f)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(
                    text = name,
                    style = MaterialTheme.typography.bodyMedium,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f, fill = false),
                )
                if (kept) {
                    Spacer(Modifier.width(6.dp))
                    Chip(stringResource(R.string.dedup_keep_chip))
                }
                if (note != null) {
                    Spacer(Modifier.width(6.dp))
                    Chip(note)
                }
            }
            Text(
                text = path,
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
        Spacer(Modifier.width(8.dp))
        Column(horizontalAlignment = Alignment.End) {
            Text(
                text = AppFormat.bytes(size),
                style = MaterialTheme.typography.labelSmall,
            )
            Text(
                text = AppFormat.time(modified * 1000L),
                style = MaterialTheme.typography.labelSmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
        }
    }
}

@Composable
private fun FoldChevron(folded: Boolean) {
    // One chevron that springs between closed (pointing right) and open
    // (pointing down), so folding a group reads as a motion, not a swap.
    val rotation by animateFloatAsState(
        targetValue = if (folded) -90f else 0f,
        animationSpec = ExpressiveMotion.fastSpatial(),
        label = "dedupChevron",
    )
    Icon(
        painter = painterResource(MageIcons.ChevronDown),
        contentDescription = null,
        tint = MaterialTheme.colorScheme.onSurfaceVariant,
        modifier = Modifier
            .size(20.dp)
            .rotate(rotation),
    )
    Spacer(Modifier.width(4.dp))
}

/** The accent check box the desktop page draws for a copy. */
@Composable
private fun CheckBox(checked: Boolean) {
    val shape = RoundedCornerShape(5.dp)
    val fill by animateColorAsState(
        targetValue = if (checked) MaterialTheme.colorScheme.primary else Color.Transparent,
        animationSpec = ExpressiveMotion.fastSpatial(),
        label = "dedupBoxFill",
    )
    val borderColor by animateColorAsState(
        targetValue = if (checked) {
            MaterialTheme.colorScheme.primary
        } else {
            MaterialTheme.colorScheme.outline
        },
        animationSpec = ExpressiveMotion.fastSpatial(),
        label = "dedupBoxBorder",
    )
    val checkAlpha by animateFloatAsState(
        targetValue = if (checked) 1f else 0f,
        animationSpec = ExpressiveMotion.fastEffects(),
        label = "dedupCheckAlpha",
    )
    Box(
        modifier = Modifier
            .size(18.dp)
            .clip(shape)
            .background(fill)
            .border(width = 1.dp, color = borderColor, shape = shape),
        contentAlignment = Alignment.Center,
    ) {
        Icon(
            painter = painterResource(MageIcons.Check),
            contentDescription = null,
            tint = MaterialTheme.colorScheme.onPrimary.copy(alpha = checkAlpha),
            modifier = Modifier.size(13.dp),
        )
    }
}

@Composable
private fun Chip(text: String) {
    Surface(
        shape = RoundedCornerShape(6.dp),
        color = MaterialTheme.colorScheme.surfaceContainerHigh,
    ) {
        Text(
            text = text,
            style = MaterialTheme.typography.labelSmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.padding(horizontal = 6.dp, vertical = 1.dp),
        )
    }
}

// --------------------------------------------------------------- action bar

@Composable
private fun DedupBar(dedup: DedupUi, vm: AppViewModel) {
    Surface(color = MaterialTheme.colorScheme.surfaceContainerHigh) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 16.dp, vertical = 10.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(
                    text = stringResource(
                        R.string.dedup_chosen_summary,
                        dedup.selCount,
                        AppFormat.bytes(dedup.selBytes),
                    ),
                    style = MaterialTheme.typography.labelLarge,
                    modifier = Modifier.weight(1f),
                )
                TextButton(onClick = vm::dedupSelectAll, enabled = !dedup.busy) {
                    Text(stringResource(R.string.dedup_select_all))
                }
                TextButton(onClick = vm::dedupClearSelection, enabled = !dedup.busy) {
                    Text(stringResource(R.string.dedup_select_none))
                }
            }
            Row {
                Button(
                    onClick = vm::requestDedupDelete,
                    enabled = !dedup.busy && dedup.selCount > 0,
                    modifier = Modifier.fillMaxWidth(),
                ) {
                    if (dedup.busy) {
                        LoadingIndicator(
                            modifier = Modifier.size(18.dp),
                            color = MaterialTheme.colorScheme.onPrimary,
                        )
                    } else {
                        Icon(
                            painter = painterResource(MageIcons.Trash2),
                            contentDescription = null,
                            modifier = Modifier.size(18.dp),
                        )
                    }
                    Spacer(Modifier.width(8.dp))
                    Text(stringResource(R.string.dedup_delete))
                }
            }
            if (dedup.actError != null) {
                Text(
                    text = dedup.actError,
                    style = MaterialTheme.typography.labelSmall,
                    color = MaterialTheme.colorScheme.error,
                )
            }
        }
    }
}

/**
 * A stable key for a result row, so folds do not rebuild unrelated rows. The
 * folder list is passed in rather than read from `dedup.dirs`, whose getter
 * rebuilds every folder — that must not happen once per row.
 */
private fun rowKey(row: DedupModel.Row, dedup: DedupUi, folders: List<DedupModel.Folder>): Any =
    when (row.kind) {
        DedupModel.RowKind.GroupHeading -> {
            val key = dedup.groups[row.group].key
            "group:${key.size}:${key.md5}"
        }

        DedupModel.RowKind.FolderHeading -> "folder:${folders[row.dir].path}"

        DedupModel.RowKind.File -> dedup.groups[row.group].files[row.file].path
    }
