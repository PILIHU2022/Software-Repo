@file:OptIn(
    ExperimentalMaterial3ExpressiveApi::class,
    ExperimentalMaterial3Api::class,
)

package com.pengstem.baidunetgo.ui.screens

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LoadingIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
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
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import com.pengstem.baidunetgo.R
import com.pengstem.baidunetgo.data.RemoteFile
import com.pengstem.baidunetgo.ui.components.NetdiskBreadcrumb
import com.pengstem.baidunetgo.ui.icons.MageIcons
import kotlinx.coroutines.CancellationException

/**
 * 移动 / 复制的目标文件夹选择器：大窗口 file picker。可以进入、返回上一级，
 * 右上角「使用此文件夹」把当前目录交给 [onConfirm]。根目录是 `/`，不能继续
 * 返回上级。普通文件只作上下文展示，不可进入。
 *
 * [listFolders] 由调用方（AppViewModel）提供：对话框自己不创建客户端，也不会
 * 读写文件页的列表状态或在途请求，取消后文件页保持原样。[listEntries] 为 null
 * 时沿用 [listFolders]（仅文件夹）；传了完整列表时文件也一并展示。
 */
@Composable
internal fun NetdiskDirPickerDialog(
    title: String,
    initialPath: String,
    /** Lists the folders of a netdisk path; may throw and the error is shown inline. */
    listFolders: suspend (String) -> List<RemoteFile>,
    onConfirm: (String) -> Unit,
    onDismiss: () -> Unit,
    /** Full listing (folders and files) when the caller can provide it. */
    listEntries: (suspend (String) -> List<RemoteFile>)? = null,
) {
    var path by remember { mutableStateOf(normaliseNetdiskDir(initialPath)) }
    var folders by remember { mutableStateOf<List<RemoteFile>>(emptyList()) }
    var files by remember { mutableStateOf<List<RemoteFile>>(emptyList()) }
    var loading by remember { mutableStateOf(true) }
    var error by remember { mutableStateOf<String?>(null) }
    var filter by remember { mutableStateOf("") }
    // Incremented by 重试: re-runs the load for the same path.
    var attempt by remember { mutableIntStateOf(0) }

    LaunchedEffect(path, attempt) {
        loading = true
        error = null
        try {
            val all = listEntries?.invoke(path) ?: listFolders(path)
            folders = all.filter { it.isDir }.sortedBy { it.name.lowercase() }
            files = if (listEntries != null) {
                all.filterNot { it.isDir }.sortedBy { it.name.lowercase() }
            } else {
                emptyList()
            }
            loading = false
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            error = e.message?.takeIf { it.isNotBlank() } ?: e.javaClass.simpleName
            loading = false
        }
    }

    val trimmedFilter = filter.trim()
    val visibleFolders = if (trimmedFilter.isEmpty()) {
        folders
    } else {
        folders.filter { it.name.contains(trimmedFilter, ignoreCase = true) }
    }
    val visibleFiles = if (trimmedFilter.isEmpty()) {
        files
    } else {
        files.filter { it.name.contains(trimmedFilter, ignoreCase = true) }
    }
    val firstLoading = loading && folders.isEmpty() && files.isEmpty()

    FolderPickerFrame(
        title = title,
        confirmEnabled = !loading && error == null,
        onConfirm = { onConfirm(path) },
        onDismiss = onDismiss,
    ) {
        CurrentPathRow(
            path = path,
            onNavigate = { path = it },
            onUp = { path = parentNetdiskDir(path) },
        )
        OutlinedTextField(
            value = filter,
            onValueChange = { filter = it },
            singleLine = true,
            placeholder = { Text(stringResource(R.string.files_dir_picker_filter)) },
            modifier = Modifier.fillMaxWidth(),
        )
        Box(
            modifier = Modifier
                .weight(1f)
                .fillMaxWidth(),
            contentAlignment = Alignment.Center,
        ) {
            when {
                firstLoading -> LoadingIndicator()

                error != null -> Column(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.spacedBy(4.dp),
                ) {
                    Text(
                        text = error.orEmpty(),
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.error,
                        textAlign = TextAlign.Center,
                    )
                    TextButton(onClick = { attempt++ }) {
                        Text(stringResource(R.string.files_dir_picker_retry))
                    }
                }

                visibleFolders.isEmpty() && visibleFiles.isEmpty() -> Text(
                    text = stringResource(
                        if (trimmedFilter.isNotEmpty()) {
                            R.string.files_dir_picker_filter_empty
                        } else {
                            R.string.files_dir_picker_empty
                        },
                    ),
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )

                else -> LazyColumn(modifier = Modifier.fillMaxSize()) {
                    items(
                        items = visibleFolders,
                        key = { folder -> "dir:${folder.fsId}:${folder.path}:${folder.name}" },
                    ) { folder ->
                        PickerFolderRow(
                            name = folder.name,
                            onClick = {
                                path = normaliseNetdiskDir(
                                    folder.path.ifBlank { childNetdiskPath(path, folder.name) },
                                )
                            },
                        )
                    }
                    if (visibleFiles.isNotEmpty()) {
                        if (visibleFolders.isNotEmpty()) {
                            item(key = "files-divider") {
                                HorizontalDivider(Modifier.padding(start = 40.dp))
                            }
                        }
                        items(
                            items = visibleFiles,
                            key = { file -> "file:${file.fsId}:${file.path}:${file.name}" },
                        ) { file ->
                            PickerFileRow(
                                name = file.name,
                                sizeLabel = pickerSizeLabel(file.size),
                            )
                        }
                    }
                }
            }
        }
        Text(
            text = stringResource(R.string.files_dir_picker_hint),
            style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
        )
    }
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
internal fun parentNetdiskDir(path: String): String {
    val clean = normaliseNetdiskDir(path)
    if (clean == "/") return "/"
    return clean.substringBeforeLast('/').ifBlank { "/" }
}

/** A child's netdisk path under a normalised [dir]. */
private fun childNetdiskPath(dir: String, name: String): String {
    val clean = normaliseNetdiskDir(dir)
    return if (clean == "/") "/$name" else "$clean/$name"
}
