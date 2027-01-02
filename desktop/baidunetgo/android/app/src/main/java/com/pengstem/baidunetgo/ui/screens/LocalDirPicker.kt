@file:OptIn(
    ExperimentalMaterial3ExpressiveApi::class,
    ExperimentalMaterial3Api::class,
)

package com.pengstem.baidunetgo.ui.screens

import androidx.compose.foundation.horizontalScroll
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
import androidx.compose.foundation.rememberScrollState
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
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.pengstem.baidunetgo.R
import com.pengstem.baidunetgo.goapi.LocalListing
import com.pengstem.baidunetgo.ui.icons.MageIcons
import kotlinx.coroutines.CancellationException

/**
 * 本机目录大窗口选择器：通过 Go 核心 `/api/localfs` 浏览普通文件系统目录，
 * 右上角「使用此文件夹」把当前目录（绝对路径）交给 [onConfirm]。
 *
 * 普通文件与网盘选择器一样只作上下文展示，快捷位置、上一级与当前目录筛选
 * 都可用。Android 上选择 SAF 树（`content://`）仍由系统 `ACTION_OPEN_DOCUMENT_TREE`
 * 完成；本组件用于可被 Go 核心直接读取的普通路径浏览。
 */
@Composable
internal fun LocalDirPickerDialog(
    title: String,
    initialPath: String = "",
    /** Lists a local path; [files] is always true here so files show as context. */
    listLocal: suspend (String, Boolean) -> LocalListing,
    onConfirm: (String) -> Unit,
    onDismiss: () -> Unit,
) {
    var path by remember { mutableStateOf(initialPath) }
    var listing by remember { mutableStateOf<LocalListing?>(null) }
    var loading by remember { mutableStateOf(true) }
    var error by remember { mutableStateOf<String?>(null) }
    var filter by remember { mutableStateOf("") }
    // Incremented by 重试: re-runs the load for the same path.
    var attempt by remember { mutableIntStateOf(0) }

    LaunchedEffect(path, attempt) {
        loading = true
        error = null
        try {
            listing = listLocal(path, true)
            loading = false
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            error = e.message?.takeIf { it.isNotBlank() } ?: e.javaClass.simpleName
            loading = false
        }
    }

    val current = listing
    val trimmedFilter = filter.trim()
    val visibleDirs = current?.dirs.orEmpty().let { dirs ->
        if (trimmedFilter.isEmpty()) {
            dirs
        } else {
            dirs.filter { it.name.contains(trimmedFilter, ignoreCase = true) }
        }
    }
    val visibleFiles = current?.files.orEmpty().let { files ->
        if (trimmedFilter.isEmpty()) {
            files
        } else {
            files.filter { it.name.contains(trimmedFilter, ignoreCase = true) }
        }
    }
    val firstLoading = loading && current == null

    FolderPickerFrame(
        title = title,
        confirmEnabled = !loading && error == null && current != null,
        onConfirm = { current?.let { onConfirm(it.path) } },
        onDismiss = onDismiss,
    ) {
        LocalPathRow(
            path = current?.path ?: path,
            canGoUp = !current?.parent.isNullOrBlank(),
            onUp = {
                current?.parent?.takeIf { parent -> parent.isNotBlank() }?.let { path = it }
            },
        )
        val places = current?.places.orEmpty()
        if (places.isNotEmpty()) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .horizontalScroll(rememberScrollState()),
                horizontalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                places.forEach { place ->
                    TextButton(onClick = { path = place.path }) {
                        Text(place.name)
                    }
                }
            }
        }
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

                visibleDirs.isEmpty() && visibleFiles.isEmpty() -> Text(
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
                        items = visibleDirs,
                        key = { dir -> "dir:${dir.path}:${dir.name}" },
                    ) { dir ->
                        PickerFolderRow(
                            name = dir.name,
                            onClick = { path = dir.path },
                        )
                    }
                    if (visibleFiles.isNotEmpty()) {
                        if (visibleDirs.isNotEmpty()) {
                            item(key = "files-divider") {
                                HorizontalDivider(Modifier.padding(start = 40.dp))
                            }
                        }
                        items(
                            items = visibleFiles,
                            key = { file -> "file:${file.path}:${file.name}" },
                        ) { file ->
                            PickerFileRow(name = file.name)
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

/** The current local path above the list, with a 上一级 button on the right. */
@Composable
private fun LocalPathRow(
    path: String,
    canGoUp: Boolean,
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
            Text(
                text = path.ifBlank { "…" },
                style = MaterialTheme.typography.bodyMedium,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.weight(1f),
            )
            IconButton(
                onClick = onUp,
                enabled = canGoUp,
            ) {
                Icon(
                    painter = painterResource(MageIcons.ArrowLeft),
                    contentDescription = stringResource(R.string.files_dir_picker_up),
                )
            }
        }
    }
}
