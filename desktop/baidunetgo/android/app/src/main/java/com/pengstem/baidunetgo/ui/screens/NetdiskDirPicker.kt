@file:OptIn(ExperimentalMaterial3ExpressiveApi::class)

package com.pengstem.baidunetgo.ui.screens

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LoadingIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.pengstem.baidunetgo.R
import com.pengstem.baidunetgo.data.RemoteFile
import com.pengstem.baidunetgo.ui.components.ExpressiveDialog
import com.pengstem.baidunetgo.ui.components.NetdiskBreadcrumb
import com.pengstem.baidunetgo.ui.icons.MageIcons
import kotlinx.coroutines.CancellationException

/**
 * 移动 / 复制的目标文件夹选择器：只读取当前目录的子文件夹，可以进入、返回上一级，
 * 最后把当前目录交给 [onConfirm]。根目录是 `/`，不能继续返回上级。
 *
 * [listFolders] 由调用方（AppViewModel）提供：对话框自己不创建客户端，也不会
 * 读写文件页的列表状态或在途请求，取消后文件页保持原样。
 */
@Composable
internal fun NetdiskDirPickerDialog(
    title: String,
    initialPath: String,
    /** Lists the folders of a netdisk path; may throw and the error is shown inline. */
    listFolders: suspend (String) -> List<RemoteFile>,
    onConfirm: (String) -> Unit,
    onDismiss: () -> Unit,
) {
    var path by remember { mutableStateOf(normaliseNetdiskDir(initialPath)) }
    var folders by remember { mutableStateOf<List<RemoteFile>>(emptyList()) }
    var loading by remember { mutableStateOf(true) }
    var error by remember { mutableStateOf<String?>(null) }
    // Incremented by 重试: re-runs the load for the same path.
    var attempt by remember { mutableIntStateOf(0) }

    LaunchedEffect(path, attempt) {
        loading = true
        error = null
        folders = emptyList()
        try {
            folders = listFolders(path)
            loading = false
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            error = e.message?.takeIf { it.isNotBlank() } ?: e.javaClass.simpleName
            loading = false
        }
    }

    ExpressiveDialog(
        onDismissRequest = onDismiss,
        title = { Text(title) },
        text = {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .heightIn(max = 440.dp),
                verticalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                CurrentPathRow(
                    path = path,
                    onNavigate = { path = it },
                    onUp = { path = parentNetdiskDir(path) },
                )
                when {
                    loading -> Box(
                        modifier = Modifier
                            .fillMaxWidth()
                            .height(160.dp),
                        contentAlignment = Alignment.Center,
                    ) {
                        LoadingIndicator()
                    }

                    error != null -> Column(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalAlignment = Alignment.CenterHorizontally,
                        verticalArrangement = Arrangement.spacedBy(4.dp),
                    ) {
                        Text(
                            text = error.orEmpty(),
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.error,
                        )
                        TextButton(onClick = { attempt++ }) {
                            Text(stringResource(R.string.files_dir_picker_retry))
                        }
                    }

                    folders.isEmpty() -> Box(
                        modifier = Modifier
                            .fillMaxWidth()
                            .height(120.dp),
                        contentAlignment = Alignment.Center,
                    ) {
                        Text(
                            text = stringResource(R.string.files_dir_picker_empty),
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                    }

                    else -> LazyColumn(
                        modifier = Modifier
                            .fillMaxWidth()
                            .heightIn(max = 300.dp),
                        verticalArrangement = Arrangement.spacedBy(2.dp),
                    ) {
                        items(
                            items = folders,
                            key = { folder -> "dir:${folder.fsId}:${folder.name}" },
                        ) { folder ->
                            FolderRow(
                                name = folder.name,
                                onClick = {
                                    path = normaliseNetdiskDir(
                                        folder.path.ifBlank { childNetdiskPath(path, folder.name) },
                                    )
                                },
                            )
                        }
                    }
                }
                Text(
                    text = stringResource(R.string.files_dir_picker_hint),
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
        },
        confirmButton = {
            TextButton(onClick = { onConfirm(path) }) {
                Text(stringResource(R.string.files_dir_picker_confirm))
            }
        },
        dismissButton = {
            TextButton(onClick = onDismiss) {
                Text(stringResource(R.string.action_cancel))
            }
        },
    )
}

/**
 * The folder shown above the list: its clickable breadcrumb, plus 上一级
 * (disabled at the root). Ancestors navigate directly, like the file page's bar.
 */
@Composable
private fun CurrentPathRow(
    path: String,
    onNavigate: (String) -> Unit,
    onUp: () -> Unit,
) {
    Surface(
        shape = MaterialTheme.shapes.large,
        color = MaterialTheme.colorScheme.surfaceContainerHigh,
        modifier = Modifier.fillMaxWidth(),
    ) {
        Row(
            modifier = Modifier.padding(start = 12.dp, end = 4.dp, top = 4.dp, bottom = 4.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Icon(
                painter = painterResource(MageIcons.FolderOpen),
                contentDescription = null,
                tint = MaterialTheme.colorScheme.primary,
                modifier = Modifier.size(20.dp),
            )
            Spacer(Modifier.width(8.dp))
            NetdiskBreadcrumb(
                path = path,
                rootLabel = stringResource(R.string.files_root_label),
                onNavigate = onNavigate,
                modifier = Modifier.weight(1f),
            )
            IconButton(
                onClick = onUp,
                enabled = path != "/",
            ) {
                Icon(
                    painter = painterResource(MageIcons.ArrowLeft),
                    contentDescription = stringResource(R.string.files_dir_picker_up),
                )
            }
        }
    }
}

/** One subfolder of the picker: tap to enter it. */
@Composable
private fun FolderRow(
    name: String,
    onClick: () -> Unit,
) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(12.dp))
            .clickable(onClick = onClick)
            .padding(horizontal = 10.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Icon(
            painter = painterResource(MageIcons.FolderOpen),
            contentDescription = null,
            tint = MaterialTheme.colorScheme.primary,
            modifier = Modifier.size(20.dp),
        )
        Spacer(Modifier.width(10.dp))
        Text(
            text = name,
            style = MaterialTheme.typography.bodyLarge,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.weight(1f),
        )
        Icon(
            painter = painterResource(MageIcons.ChevronRight),
            contentDescription = stringResource(R.string.files_folder),
            tint = MaterialTheme.colorScheme.onSurfaceVariant,
        )
    }
}

/**
 * Netdisk path normal form: leading slash, collapsed repeated slashes, no
 * trailing slash except for the root `/`. Blank means the root.
 */
internal fun normaliseNetdiskDir(path: String): String {
    val trimmed = path.trim().ifEmpty { "/" }
    val withSlash = if (trimmed.startsWith("/")) trimmed else "/$trimmed"
    val collapsed = withSlash.replace(Regex("/+"), "/")
    return if (collapsed.length > 1 && collapsed.endsWith("/")) collapsed.dropLast(1) else collapsed
}

/** The parent of a normalised netdisk path; the parent of `/` is `/`. */
private fun parentNetdiskDir(path: String): String {
    val clean = normaliseNetdiskDir(path)
    if (clean == "/") return "/"
    return clean.substringBeforeLast('/').ifBlank { "/" }
}

/** A child's netdisk path under a normalised [dir]. */
private fun childNetdiskPath(dir: String, name: String): String {
    val clean = normaliseNetdiskDir(dir)
    return if (clean == "/") "/$name" else "$clean/$name"
}
