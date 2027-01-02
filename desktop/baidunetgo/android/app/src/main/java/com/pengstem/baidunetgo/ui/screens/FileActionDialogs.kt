@file:OptIn(ExperimentalMaterial3ExpressiveApi::class)

package com.pengstem.baidunetgo.ui.screens

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.pengstem.baidunetgo.R
import com.pengstem.baidunetgo.ui.FileConflictPolicy
import com.pengstem.baidunetgo.ui.FileTransferKind
import com.pengstem.baidunetgo.ui.PendingFileConflict
import com.pengstem.baidunetgo.ui.components.ExpressiveDialog

/**
 * One entry's action, shared by the search-result menu and the details dialog
 * so both offer exactly the same set (save/download, share, rename, copy path,
 * move, copy, delete). 文件's listing rows have no per-row menu: a long press
 * starts a selection instead.
 */
internal enum class FileEntryAction {
    Open,
    Details,
    Download,
    ShareLink,
    Rename,
    CopyPath,
    Move,
    CopyTo,
    Delete,
}

/**
 * 重命名 dialog: the same name rules as the 新建文件夹 / 新建文件 dialog (not
 * empty, no `/`), but prefilled with the current name and refusing an unchanged
 * value so a stray 保存 cannot fire a no-op request.
 */
@Composable
internal fun RenameDialog(
    title: String,
    initialName: String,
    onConfirm: (String) -> Unit,
    onDismiss: () -> Unit,
) {
    var value by rememberSaveable(initialName) { mutableStateOf(initialName) }
    val trimmed = value.trim()
    val valid = trimmed.isNotEmpty() && !trimmed.contains("/")
    val changed = trimmed != initialName.trim()
    ExpressiveDialog(
        onDismissRequest = onDismiss,
        title = { Text(title) },
        text = {
            OutlinedTextField(
                value = value,
                onValueChange = { value = it },
                singleLine = true,
                label = { Text(stringResource(R.string.files_name_label)) },
                placeholder = { Text(stringResource(R.string.files_name_hint)) },
                isError = value.isNotEmpty() && (!valid || !changed),
                supportingText = if (value.isNotEmpty() && !valid) {
                    { Text(stringResource(R.string.files_name_invalid)) }
                } else if (value.isNotEmpty() && !changed) {
                    { Text(stringResource(R.string.files_rename_unchanged)) }
                } else {
                    null
                },
                modifier = Modifier.fillMaxWidth(),
            )
        },
        confirmButton = {
            TextButton(
                enabled = valid && changed,
                onClick = { onConfirm(trimmed) },
            ) {
                Text(stringResource(R.string.action_save))
            }
        },
        dismissButton = {
            TextButton(onClick = onDismiss) { Text(stringResource(R.string.action_cancel)) }
        },
    )
}

/** How many conflicting names the policy dialog lists before collapsing to a count. */
private const val CONFLICT_PREVIEW_LIMIT = 6

/**
 * 覆盖 / 保留两者 / 跳过 for a move or copy whose destination already has
 * same-name entries. The chosen value goes straight back to the Go core as its
 * `conflict` field: [FileConflictPolicy.REPLACE], [FileConflictPolicy.RENAME]
 * or [FileConflictPolicy.SKIP].
 */
@Composable
internal fun FileConflictPolicyDialog(
    pending: PendingFileConflict,
    onChoose: (String) -> Unit,
    onDismiss: () -> Unit,
) {
    val title = when (pending.kind) {
        FileTransferKind.Move -> stringResource(R.string.files_conflict_title_move)
        FileTransferKind.Copy -> stringResource(R.string.files_conflict_title_copy)
        FileTransferKind.Upload -> stringResource(R.string.files_conflict_title_upload)
    }
    ExpressiveDialog(
        onDismissRequest = onDismiss,
        title = { Text(title) },
        text = {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .heightIn(max = 440.dp)
                    .verticalScroll(rememberScrollState()),
                verticalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                Text(
                    text = stringResource(R.string.files_conflict_message, pending.conflicts.size),
                    style = MaterialTheme.typography.bodyMedium,
                )
                pending.conflicts.take(CONFLICT_PREVIEW_LIMIT).forEach { name ->
                    Text(
                        text = "· $name",
                        style = MaterialTheme.typography.bodySmall.copy(fontFamily = FontFamily.Monospace),
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
                if (pending.conflicts.size > CONFLICT_PREVIEW_LIMIT) {
                    Text(
                        text = stringResource(R.string.files_conflict_more, pending.conflicts.size),
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                }
                Spacer(Modifier.height(2.dp))
                ConflictPolicyOption(
                    title = stringResource(R.string.files_conflict_rename),
                    description = stringResource(R.string.files_conflict_rename_desc),
                    onClick = { onChoose(FileConflictPolicy.RENAME) },
                )
                ConflictPolicyOption(
                    title = stringResource(R.string.files_conflict_replace),
                    description = stringResource(R.string.files_conflict_replace_desc),
                    onClick = { onChoose(FileConflictPolicy.REPLACE) },
                )
                ConflictPolicyOption(
                    title = stringResource(R.string.files_conflict_skip),
                    description = stringResource(R.string.files_conflict_skip_desc),
                    onClick = { onChoose(FileConflictPolicy.SKIP) },
                )
            }
        },
        // The three options above are the choices; 取消 only backs out.
        confirmButton = {},
        dismissButton = {
            TextButton(onClick = onDismiss) { Text(stringResource(R.string.action_cancel)) }
        },
    )
}

/** One tappable conflict policy: a title and a one-line explanation. */
@Composable
private fun ConflictPolicyOption(
    title: String,
    description: String,
    onClick: () -> Unit,
) {
    val shape = RoundedCornerShape(16.dp)
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .clip(shape)
            .clickable(onClick = onClick)
            .background(MaterialTheme.colorScheme.surfaceContainerHigh, shape)
            .padding(horizontal = 14.dp, vertical = 10.dp),
        verticalArrangement = Arrangement.spacedBy(2.dp),
    ) {
        Text(
            text = title,
            style = MaterialTheme.typography.titleSmall,
        )
        Text(
            text = description,
            style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
        )
    }
}

/**
 * The one-shot link a 分享文件 action produced. It is shown whole (monospaced and
 * selectable) instead of being squeezed into a snackbar, with a copy button
 * that puts the full URL on the clipboard before closing. The state lives in
 * [com.pengstem.baidunetgo.ui.AppUiState.shareLink] until
 * [com.pengstem.baidunetgo.ui.AppViewModel.dismissShareLink] drops it.
 */
@Composable
internal fun ShareLinkDialog(
    link: String,
    onDismiss: () -> Unit,
) {
    val context = LocalContext.current
    val url = shareLinkUrl(link)
    ExpressiveDialog(
        onDismissRequest = onDismiss,
        title = { Text(stringResource(R.string.files_share_link_title)) },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                Text(
                    text = stringResource(R.string.files_share_link_message),
                    style = MaterialTheme.typography.bodyMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
                Surface(
                    shape = RoundedCornerShape(16.dp),
                    color = MaterialTheme.colorScheme.surfaceContainerHigh,
                    modifier = Modifier.fillMaxWidth(),
                ) {
                    SelectionContainer {
                        Text(
                            text = url,
                            style = MaterialTheme.typography.bodyMedium.copy(
                                fontFamily = FontFamily.Monospace,
                            ),
                            modifier = Modifier.padding(horizontal = 12.dp, vertical = 10.dp),
                        )
                    }
                }
            }
        },
        confirmButton = {
            TextButton(
                onClick = {
                    copyTextToClipboard(context, "share", url)
                    onDismiss()
                },
            ) {
                Text(stringResource(R.string.files_share_link_copy))
            }
        },
        dismissButton = {
            TextButton(onClick = onDismiss) { Text(stringResource(R.string.action_close)) }
        },
    )
}

/**
 * The full share URL for what the Go core returned from `/api/shares`: either a
 * bare code (`1Abc…`) or an already complete `https://pan.baidu.com/s/…` link.
 * Mirrors how the 更多 page displays its share rows.
 */
internal fun shareLinkUrl(link: String): String {
    val trimmed = link.trim()
    return when {
        trimmed.isEmpty() -> ""
        trimmed.startsWith("http://", ignoreCase = true) ||
            trimmed.startsWith("https://", ignoreCase = true) -> trimmed
        else -> "https://pan.baidu.com/s/$trimmed"
    }
}
