package com.pengstem.baidunetgo.ui.components

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.pengstem.baidunetgo.R
import com.pengstem.baidunetgo.data.BackupConflict
import com.pengstem.baidunetgo.data.ConflictAction
import com.pengstem.baidunetgo.data.PendingConflicts
import com.pengstem.baidunetgo.ui.AppFormat
import com.pengstem.baidunetgo.ui.ConflictDialogModel
import com.pengstem.baidunetgo.ui.icons.MageIcons

/**
 * 备份冲突: the backup engine found files whose cloud copy differs from the
 * local one and waits for the user's decision (the run is suspended meanwhile,
 * see [com.pengstem.baidunetgo.data.ConflictBridge]).
 *
 * Every row starts on 跳过 (keep the cloud version) and can be switched to 覆盖;
 * 全部覆盖 / 全部跳过 set every row at once, 开始上传 hands the list back to the
 * engine, and 取消（停止本次备份） stops the whole run. Dismissing the dialog by
 * back press or outside tap is treated as 取消: leaving it unanswered would keep
 * the foreground service waiting.
 */
@Composable
fun ConflictDialog(
    pending: PendingConflicts,
    onAnswer: (List<ConflictAction>) -> Unit,
    onCancel: () -> Unit,
) {
    val conflicts = pending.conflicts
    // Choices are local to one batch: a new request (new id) starts from the
    // defaults again.
    var actions by remember(pending.id) {
        mutableStateOf(ConflictDialogModel.defaults(conflicts))
    }
    val overwrites = ConflictDialogModel.overwriteCount(actions)
    val skips = ConflictDialogModel.skipCount(actions)

    ExpressiveDialog(
        onDismissRequest = onCancel,
        icon = { Icon(painter = painterResource(MageIcons.BoxCross), contentDescription = null) },
        title = { Text(stringResource(R.string.conflict_title)) },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                Text(
                    text = stringResource(R.string.conflict_message, conflicts.size),
                    style = MaterialTheme.typography.bodyMedium,
                )
                Text(
                    text = stringResource(R.string.conflict_count, overwrites, skips),
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    TextButton(
                        onClick = { actions = ConflictDialogModel.overwriteAll(actions.size) },
                    ) {
                        Text(stringResource(R.string.conflict_overwrite_all))
                    }
                    TextButton(
                        onClick = { actions = ConflictDialogModel.skipAll(actions.size) },
                    ) {
                        Text(stringResource(R.string.conflict_skip_all))
                    }
                }
                LazyColumn(
                    modifier = Modifier
                        .fillMaxWidth()
                        .heightIn(max = 320.dp),
                    verticalArrangement = Arrangement.spacedBy(2.dp),
                ) {
                    itemsIndexed(
                        items = conflicts,
                        key = { index, conflict -> "$index:${conflict.relativePath}" },
                    ) { index, conflict ->
                        ConflictRow(
                            conflict = conflict,
                            action = actions.getOrElse(index) { ConflictAction.Skip },
                            onSelect = { chosen ->
                                actions = ConflictDialogModel.withAction(actions, index, chosen)
                            },
                        )
                    }
                }
            }
        },
        confirmButton = {
            TextButton(onClick = { onAnswer(actions) }) {
                Text(stringResource(R.string.conflict_start))
            }
        },
        dismissButton = {
            TextButton(onClick = onCancel) {
                Text(stringResource(R.string.conflict_cancel_run))
            }
        },
    )
}

/** One conflicting file: what it is, both sides' metadata, and 覆盖 / 跳过. */
@Composable
private fun ConflictRow(
    conflict: BackupConflict,
    action: ConflictAction,
    onSelect: (ConflictAction) -> Unit,
) {
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .padding(vertical = 6.dp),
        verticalArrangement = Arrangement.spacedBy(3.dp),
    ) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Column(modifier = Modifier.weight(1f)) {
                Text(
                    text = ConflictDialogModel.fileName(conflict),
                    style = MaterialTheme.typography.titleSmall,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                // Only nested files get the path line: for a top-level file it
                // would repeat the name above it.
                ConflictDialogModel.subtitle(conflict)?.let { path ->
                    Text(
                        text = path,
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
            }
            ExpressiveSegmentedRow(
                options = listOf(
                    stringResource(R.string.conflict_overwrite),
                    stringResource(R.string.conflict_skip),
                ),
                selectedIndex = if (action == ConflictAction.Overwrite) 0 else 1,
                onSelect = { index ->
                    onSelect(if (index == 0) ConflictAction.Overwrite else ConflictAction.Skip)
                },
                modifier = Modifier
                    .width(124.dp)
                    .padding(start = 8.dp),
            )
        }
        Text(
            text = stringResource(
                R.string.conflict_local_line,
                ConflictDialogModel.sizeLabel(conflict.localSize),
                AppFormat.time(conflict.localModified),
                AppFormat.time(conflict.localCreated),
                ConflictDialogModel.md5Prefix(conflict.localMd5),
            ),
            style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
        )
        Text(
            text = stringResource(
                R.string.conflict_remote_line,
                ConflictDialogModel.sizeLabel(conflict.remoteSize),
                AppFormat.time(conflict.remoteModified),
                AppFormat.time(conflict.remoteCreated),
                ConflictDialogModel.md5Prefix(conflict.remoteMd5),
            ),
            style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
        )
        if (conflict.encrypted) {
            Text(
                text = stringResource(R.string.conflict_encrypted),
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.tertiary,
            )
        }
        HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.4f))
    }
}
