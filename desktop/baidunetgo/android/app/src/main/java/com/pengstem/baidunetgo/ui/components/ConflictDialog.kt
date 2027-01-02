package com.pengstem.baidunetgo.ui.components

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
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
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import com.pengstem.baidunetgo.R
import com.pengstem.baidunetgo.data.BackupConflict
import com.pengstem.baidunetgo.data.ConflictAction
import com.pengstem.baidunetgo.data.PendingConflicts
import com.pengstem.baidunetgo.ui.AppFormat
import com.pengstem.baidunetgo.ui.ConflictDialogModel
import com.pengstem.baidunetgo.ui.icons.MageIcons

/**
 * 备份冲突: the backup engine found files whose cloud copy is not this app's
 * last upload and waits for the user's decision (the run is suspended
 * meanwhile, see [com.pengstem.baidunetgo.data.ConflictBridge]).
 *
 * Every row starts on 跳过 (keep the cloud version) and can be switched to 覆盖;
 * 全部覆盖 / 全部跳过 set every row at once, 开始上传 hands the list back to the
 * engine, and 取消（停止本次备份） stops the whole run. Dismissing the dialog by
 * back press or outside tap is treated as 取消: leaving it unanswered would keep
 * the foreground service waiting.
 *
 * The layout is built for narrow screens: long file names and paths wrap, the
 * 覆盖/跳过 choice has its own row, every timestamp and both complete MD5
 * checksums get their own line, and all button rows wrap instead of clipping.
 * The batch itself is kept in the bridge's disk cache, so sending the app to
 * the background and coming back re-opens the same question with the choices
 * still to be made.
 */
@OptIn(ExperimentalLayoutApi::class)
@Composable
fun ConflictDialog(
    pending: PendingConflicts,
    onAnswer: (List<ConflictAction>) -> Unit,
    onCancel: () -> Unit,
) {
    val conflicts = pending.conflicts
    // Choices are local to one batch: a new request (new id) starts from the
    // defaults again; a restored batch keeps its id, so coming back to it does
    // not silently reset a selection the user already made in this process.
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
                // Bulk actions wrap onto a second row on narrow screens instead
                // of pushing 全部跳过 off the dialog.
                FlowRow(
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    verticalArrangement = Arrangement.spacedBy(4.dp),
                ) {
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
    val sameMd5 = ConflictDialogModel.isSameMd5(conflict)
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .padding(vertical = 6.dp),
        verticalArrangement = Arrangement.spacedBy(3.dp),
    ) {
        // Full-width title: long file names wrap instead of being squeezed by
        // the 覆盖/跳过 buttons, which sit on their own row below.
        Text(
            text = ConflictDialogModel.fileName(conflict),
            style = MaterialTheme.typography.titleSmall,
        )
        // Only nested files get the path line: for a top-level file it would
        // repeat the name above it. The path may wrap too.
        ConflictDialogModel.subtitle(conflict)?.let { path ->
            Text(
                text = path,
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
        }
        // The choice lives on its own line and stays right-aligned, so it is
        // always fully visible even next to a very long file name.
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
                .align(Alignment.End)
                .padding(top = 2.dp)
                .width(160.dp),
        )
        // Sizes on one line; every time and MD5 on its own line below so a
        // long value wraps within its own row instead of running into the next.
        Text(
            text = stringResource(
                R.string.conflict_size_line,
                ConflictDialogModel.sizeLabel(conflict.localSize),
                ConflictDialogModel.sizeLabel(conflict.remoteSize),
            ),
            style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
        )
        ConflictDetailLine(
            R.string.conflict_local_modified,
            AppFormat.time(conflict.localModified),
        )
        if (conflict.localCreated > 0L) {
            ConflictDetailLine(
                R.string.conflict_local_created,
                AppFormat.time(conflict.localCreated),
            )
        }
        ConflictDetailLine(
            R.string.conflict_remote_modified,
            AppFormat.time(conflict.remoteModified),
        )
        if (conflict.remoteCreated > 0L) {
            ConflictDetailLine(
                R.string.conflict_remote_created,
                AppFormat.time(conflict.remoteCreated),
            )
        }
        // The complete 32-character MD5, each side on its own monospace row;
        // softWrap lets it break on a narrow screen rather than truncate.
        ConflictMd5Line(
            label = stringResource(R.string.conflict_local_md5_label),
            md5 = conflict.localMd5,
        )
        ConflictMd5Line(
            label = stringResource(R.string.conflict_remote_md5_label),
            md5 = conflict.remoteMd5,
        )
        if (sameMd5) {
            // The two hashes match: the content is identical even though the
            // cloud copy is not the app's recorded upload (another device wrote
            // the same bytes, or the metadata differs), so skipping is safe.
            Surface(
                shape = CircleShape,
                color = MaterialTheme.colorScheme.primaryContainer,
                contentColor = MaterialTheme.colorScheme.onPrimaryContainer,
            ) {
                Text(
                    text = stringResource(R.string.conflict_md5_same),
                    style = MaterialTheme.typography.labelSmall,
                    modifier = Modifier.padding(horizontal = 8.dp, vertical = 2.dp),
                )
            }
            Text(
                text = stringResource(R.string.conflict_md5_same_hint),
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.primary,
            )
        }
        if (conflict.encrypted) {
            Text(
                text = stringResource(R.string.conflict_encrypted),
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.tertiary,
            )
        }
        if (conflict.remoteMd5.isBlank()) {
            Text(
                text = stringResource(R.string.conflict_remote_md5_missing),
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.tertiary,
            )
        }
        HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.4f))
    }
}

/** One metadata/time line of a conflict row; long text wraps on its own row. */
@Composable
private fun ConflictDetailLine(labelRes: Int, value: String) {
    Text(
        text = stringResource(labelRes, value),
        style = MaterialTheme.typography.bodySmall,
        color = MaterialTheme.colorScheme.onSurfaceVariant,
        softWrap = true,
    )
}

/**
 * One complete MD5 on its own line: label in the normal font, checksum in a
 * monospace font so the user can compare it character by character, with the
 * full value (never a prefix) wrapping when the row is narrow. A missing hash
 * reads 未提供.
 */
@Composable
private fun ConflictMd5Line(label: String, md5: String) {
    val value = ConflictDialogModel.md5Label(md5)
        ?: stringResource(R.string.conflict_md5_unspecified)
    Text(
        text = buildAnnotatedString {
            append(label)
            append(' ')
            withStyle(SpanStyle(fontFamily = FontFamily.Monospace)) { append(value) }
        },
        style = MaterialTheme.typography.bodySmall,
        color = MaterialTheme.colorScheme.onSurfaceVariant,
        softWrap = true,
    )
}
