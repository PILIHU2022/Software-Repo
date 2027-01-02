@file:OptIn(ExperimentalMaterial3ExpressiveApi::class)

package com.pengstem.baidunetgo.ui.screens

import android.content.ClipboardManager
import android.content.Context
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.Button
import androidx.compose.material3.Checkbox
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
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
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalResources
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import com.pengstem.baidunetgo.R
import com.pengstem.baidunetgo.goapi.BngApi
import com.pengstem.baidunetgo.goapi.BngFile
import com.pengstem.baidunetgo.goapi.OpenedShare
import com.pengstem.baidunetgo.ui.AppFormat
import com.pengstem.baidunetgo.ui.components.ExpressiveDialog
import com.pengstem.baidunetgo.ui.components.NetdiskBreadcrumb
import com.pengstem.baidunetgo.ui.components.TonalCard
import com.pengstem.baidunetgo.ui.icons.MageIcons
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch

/**
 * 打开别人的分享链接：粘贴分享链接（或直接粘贴整段分享文案 / 纯分享码）与提取码，
 * 浏览分享里的目录，勾选文件后转存到自己网盘的某个文件夹。
 *
 * 对应 Flutter 的 `share_open.dart`。Go 的 `POST /api/share/open` 期待一个
 * 干净的 `https://pan.baidu.com/s/<code>` 链接，所以这里先在本地解析（与 Go 的
 * `baidu.ParseShareLink` 同样的规则），再把链接与提取码交给核心。
 */
@Composable
internal fun ShareOpenDialog(
    api: BngApi,
    onDismiss: () -> Unit,
    onSaved: (saved: Int, dir: String) -> Unit,
) {
    val context = LocalContext.current
    val resources = LocalResources.current
    val scope = rememberCoroutineScope()

    var link by rememberSaveable { mutableStateOf("") }
    var pwd by rememberSaveable { mutableStateOf("") }
    var formError by remember { mutableStateOf<String?>(null) }
    var opening by remember { mutableStateOf(false) }
    var share by remember { mutableStateOf<OpenedShare?>(null) }
    var rootFiles by remember { mutableStateOf<List<BngFile>>(emptyList()) }
    var files by remember { mutableStateOf<List<BngFile>>(emptyList()) }
    var dir by remember { mutableStateOf("/") }
    var chosen by remember { mutableStateOf<Map<String, BngFile>>(emptyMap()) }
    var browsing by remember { mutableStateOf(false) }
    var browserError by remember { mutableStateOf<String?>(null) }
    var saving by remember { mutableStateOf(false) }
    var saveError by remember { mutableStateOf<String?>(null) }
    var pickingDest by remember { mutableStateOf(false) }

    fun openLink() {
        if (opening) return
        val (cleanLink, parsedPwd) = parseShareInput(link)
        if (cleanLink.isEmpty()) {
            formError = resources.getString(R.string.more_share_open_missing)
            return
        }
        val finalPwd = pwd.trim().ifEmpty { parsedPwd }
        formError = null
        opening = true
        scope.launch {
            try {
                val opened = api.openShare(cleanLink, finalPwd)
                share = opened
                rootFiles = opened.files
                files = opened.files
                dir = "/"
                chosen = emptyMap()
                browserError = null
                saveError = null
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                formError = apiErrorText(context, e)
            } finally {
                opening = false
            }
        }
    }

    fun pasteFromClipboard() {
        val manager = context.getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager
        val text = manager?.primaryClip
            ?.takeIf { it.itemCount > 0 }
            ?.getItemAt(0)
            ?.coerceToText(context)
            ?.toString()
            ?.trim()
            .orEmpty()
        if (text.isEmpty()) {
            formError = resources.getString(R.string.more_share_clipboard_empty)
            return
        }
        val (_, parsedPwd) = parseShareInput(text)
        link = text
        if (parsedPwd.isNotEmpty()) pwd = parsedPwd
        formError = null
    }

    fun loadDir(target: String) {
        val current = share ?: return
        if (browsing) return
        val next = normalizeRemoteDir(target)
        // The share's root was already read by openShare; going back up to "/"
        // reuses it instead of asking /api/share/list for root=0&dir=/.
        if (next == "/") {
            files = rootFiles
            dir = "/"
            browserError = null
            saveError = null
            return
        }
        browsing = true
        browserError = null
        saveError = null
        scope.launch {
            try {
                val listing = api.shareList(current.token, next)
                files = listing
                dir = next
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                browserError = apiErrorText(context, e)
            } finally {
                browsing = false
            }
        }
    }

    fun toggleFile(file: BngFile) {
        val key = shareFileKey(file, dir)
        chosen = if (key in chosen) chosen - key else chosen + (key to file)
    }

    fun saveTo(target: String) {
        val current = share ?: return
        if (saving) return
        val ids = chosen.values.map { it.fsId }.distinct()
        if (ids.isEmpty()) {
            saveError = resources.getString(R.string.more_share_save_nothing)
            return
        }
        val dest = normalizeRemoteDir(target)
        saveError = null
        saving = true
        scope.launch {
            try {
                val saved = api.saveShare(current.token, ids, dest)
                saving = false
                onSaved(saved, dest)
            } catch (e: CancellationException) {
                saving = false
                throw e
            } catch (e: Exception) {
                saving = false
                saveError = apiErrorText(context, e)
            }
        }
    }

    if (pickingDest) {
        RemoteDirPickerDialog(
            api = api,
            initialDir = "/",
            title = stringResource(R.string.more_share_dest_title),
            confirmLabel = stringResource(R.string.more_share_dest_confirm),
            onPick = { target ->
                pickingDest = false
                saveTo(target)
            },
            onDismiss = { pickingDest = false },
        )
    } else {
        Dialog(
            onDismissRequest = { if (!opening && !saving) onDismiss() },
            properties = DialogProperties(usePlatformDefaultWidth = false),
        ) {
            Box(
                modifier = Modifier
                    .fillMaxSize()
                    .padding(horizontal = 16.dp, vertical = 24.dp),
                contentAlignment = Alignment.Center,
            ) {
                Surface(
                    modifier = Modifier
                        .widthIn(max = 560.dp)
                        .fillMaxWidth()
                        .heightIn(max = 640.dp),
                    shape = MaterialTheme.shapes.extraLarge,
                    color = MaterialTheme.colorScheme.surfaceContainerHigh,
                    tonalElevation = 6.dp,
                ) {
                    Column(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(20.dp),
                    ) {
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Text(
                                text = stringResource(R.string.more_share_open_title),
                                style = MaterialTheme.typography.titleLarge,
                                modifier = Modifier.weight(1f),
                            )
                            IconButton(
                                onClick = onDismiss,
                                enabled = !opening && !saving,
                            ) {
                                Icon(
                                    painter = painterResource(MageIcons.Multiply),
                                    contentDescription = stringResource(R.string.action_close),
                                )
                            }
                        }
                        Spacer(Modifier.height(8.dp))

                        val opened = share
                        if (opened == null) {
                            val errorText = formError
                            Column(
                                modifier = Modifier.fillMaxWidth(),
                                verticalArrangement = Arrangement.spacedBy(10.dp),
                            ) {
                                Text(
                                    text = stringResource(R.string.more_share_open_heading),
                                    style = MaterialTheme.typography.titleMedium,
                                )
                                Text(
                                    text = stringResource(R.string.more_share_open_intro),
                                    style = MaterialTheme.typography.bodySmall,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                                )
                                OutlinedTextField(
                                    value = link,
                                    onValueChange = {
                                        link = it
                                        formError = null
                                    },
                                    modifier = Modifier.fillMaxWidth(),
                                    enabled = !opening,
                                    singleLine = true,
                                    label = { Text(stringResource(R.string.more_share_link_label)) },
                                    placeholder = { Text(stringResource(R.string.more_share_link_hint)) },
                                    isError = errorText != null,
                                )
                                OutlinedTextField(
                                    value = pwd,
                                    onValueChange = { pwd = it.take(4) },
                                    modifier = Modifier.fillMaxWidth(),
                                    enabled = !opening,
                                    singleLine = true,
                                    label = { Text(stringResource(R.string.more_share_pwd_label)) },
                                )
                                if (errorText != null) {
                                    Text(
                                        text = errorText,
                                        style = MaterialTheme.typography.bodySmall,
                                        color = MaterialTheme.colorScheme.error,
                                    )
                                }
                                Row(verticalAlignment = Alignment.CenterVertically) {
                                    TextButton(
                                        onClick = { pasteFromClipboard() },
                                        enabled = !opening,
                                    ) {
                                        Text(stringResource(R.string.more_share_paste))
                                    }
                                    Spacer(Modifier.weight(1f))
                                    Button(
                                        onClick = { openLink() },
                                        enabled = !opening,
                                    ) {
                                        if (opening) {
                                            LoadingIndicator(modifier = Modifier.size(18.dp))
                                        } else {
                                            Text(stringResource(R.string.more_share_open_action))
                                        }
                                    }
                                }
                            }
                        } else {
                            Row(verticalAlignment = Alignment.CenterVertically) {
                                if (dir != "/") {
                                    IconButton(
                                        onClick = { loadDir(parentRemoteDir(dir)) },
                                        enabled = !browsing && !saving,
                                    ) {
                                        Icon(
                                            painter = painterResource(MageIcons.ChevronUp),
                                            contentDescription = stringResource(R.string.more_up),
                                        )
                                    }
                                }
                                val fallbackOwner = stringResource(R.string.more_share_owner_unknown)
                                Column(modifier = Modifier.weight(1f)) {
                                    Text(
                                        text = opened.owner.ifBlank { fallbackOwner },
                                        style = MaterialTheme.typography.titleMedium,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                    )
                                    Text(
                                        text = dir,
                                        style = MaterialTheme.typography.bodySmall,
                                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                    )
                                }
                                Spacer(Modifier.width(8.dp))
                                Text(
                                    text = stringResource(R.string.more_share_selected, chosen.size),
                                    style = MaterialTheme.typography.labelMedium,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                                )
                            }
                            if (browsing) {
                                Box(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .padding(vertical = 6.dp),
                                    contentAlignment = Alignment.Center,
                                ) {
                                    LoadingIndicator(modifier = Modifier.size(22.dp))
                                }
                            }
                            val currentError = browserError
                            if (currentError != null && files.isNotEmpty()) {
                                Row(verticalAlignment = Alignment.CenterVertically) {
                                    Text(
                                        text = currentError.orEmpty(),
                                        style = MaterialTheme.typography.bodySmall,
                                        color = MaterialTheme.colorScheme.error,
                                        modifier = Modifier.weight(1f),
                                    )
                                    TextButton(
                                        onClick = { loadDir(dir) },
                                        enabled = !browsing,
                                    ) {
                                        Text(stringResource(R.string.more_retry))
                                    }
                                }
                            }
                            val currentSaveError = saveError
                            if (currentSaveError != null) {
                                Text(
                                    text = currentSaveError,
                                    style = MaterialTheme.typography.bodySmall,
                                    color = MaterialTheme.colorScheme.error,
                                )
                            }
                            Box(
                                modifier = Modifier
                                    .weight(1f)
                                    .fillMaxWidth(),
                                contentAlignment = Alignment.Center,
                            ) {
                                when {
                                    browsing && files.isEmpty() -> LoadingIndicator()

                                    currentError != null && files.isEmpty() -> Column(
                                        horizontalAlignment = Alignment.CenterHorizontally,
                                        verticalArrangement = Arrangement.spacedBy(8.dp),
                                    ) {
                                        Text(
                                            text = currentError.orEmpty(),
                                            style = MaterialTheme.typography.bodySmall,
                                            color = MaterialTheme.colorScheme.error,
                                            textAlign = TextAlign.Center,
                                            modifier = Modifier.padding(horizontal = 24.dp),
                                        )
                                        TextButton(onClick = { loadDir(dir) }) {
                                            Text(stringResource(R.string.more_retry))
                                        }
                                    }

                                    files.isEmpty() -> Text(
                                        text = stringResource(R.string.more_share_empty),
                                        style = MaterialTheme.typography.bodyMedium,
                                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                                        textAlign = TextAlign.Center,
                                        modifier = Modifier.padding(24.dp),
                                    )

                                    else -> LazyColumn(
                                        modifier = Modifier.fillMaxSize(),
                                        verticalArrangement = Arrangement.spacedBy(2.dp),
                                    ) {
                                        items(files) { file ->
                                            ShareOpenRow(
                                                file = file,
                                                checked = shareFileKey(file, dir) in chosen,
                                                onClick = {
                                                    if (file.isDir) {
                                                        loadDir(
                                                            normalizeRemoteDir(
                                                                file.path.ifBlank {
                                                                    joinRemoteDir(dir, file.name)
                                                                },
                                                            ),
                                                        )
                                                    } else {
                                                        toggleFile(file)
                                                    }
                                                },
                                            )
                                        }
                                    }
                                }
                            }
                            Row(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .padding(top = 8.dp),
                                verticalAlignment = Alignment.CenterVertically,
                            ) {
                                TextButton(
                                    onClick = {
                                        val selected = files
                                            .filterNot { it.isDir }
                                            .associateBy { shareFileKey(it, dir) }
                                        chosen = chosen + selected
                                    },
                                    enabled = files.any { !it.isDir } && !browsing,
                                ) {
                                    Text(stringResource(R.string.more_share_select_all))
                                }
                                TextButton(
                                    onClick = { chosen = emptyMap() },
                                    enabled = chosen.isNotEmpty() && !saving,
                                ) {
                                    Text(stringResource(R.string.more_share_select_none))
                                }
                                Spacer(Modifier.weight(1f))
                                Button(
                                    onClick = { pickingDest = true },
                                    enabled = chosen.isNotEmpty() && !browsing && !saving,
                                ) {
                                    if (saving) {
                                        LoadingIndicator(modifier = Modifier.size(18.dp))
                                    } else {
                                        val label = if (chosen.isNotEmpty()) {
                                            stringResource(R.string.more_share_save_count, chosen.size)
                                        } else {
                                            stringResource(R.string.more_share_save_action)
                                        }
                                        Text(text = label)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

/** One row of a share's listing: folders enter, files toggle their checkbox. */
@Composable
private fun ShareOpenRow(
    file: BngFile,
    checked: Boolean,
    onClick: () -> Unit,
) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clip(MaterialTheme.shapes.medium)
            .clickable(onClick = onClick)
            .padding(horizontal = 8.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        if (file.isDir) {
            Icon(
                painter = painterResource(MageIcons.FolderOpen),
                contentDescription = null,
                tint = MaterialTheme.colorScheme.primary,
                modifier = Modifier.size(22.dp),
            )
            Spacer(Modifier.width(12.dp))
            Column(modifier = Modifier.weight(1f)) {
                Text(
                    text = file.name.ifBlank { "—" },
                    style = MaterialTheme.typography.bodyMedium,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                Text(
                    text = stringResource(R.string.more_folder),
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
            Icon(
                painter = painterResource(MageIcons.ChevronRight),
                contentDescription = null,
                tint = MaterialTheme.colorScheme.onSurfaceVariant,
            )
        } else {
            Checkbox(
                checked = checked,
                onCheckedChange = null,
            )
            Spacer(Modifier.width(8.dp))
            Icon(
                painter = painterResource(fileIcon(file.name)),
                contentDescription = null,
                tint = MaterialTheme.colorScheme.onSurfaceVariant,
                modifier = Modifier.size(22.dp),
            )
            Spacer(Modifier.width(12.dp))
            Column(modifier = Modifier.weight(1f)) {
                Text(
                    text = file.name.ifBlank { "—" },
                    style = MaterialTheme.typography.bodyMedium,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                Text(
                    text = AppFormat.bytes(file.size),
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
        }
    }
}

/**
 * 网盘目录选择：调用 `GET /api/list` 只列出文件夹，可以进入子目录、返回上一级，
 * 然后把当前目录交给 [onPick]。分享转存与新建离线任务共用。
 */
@Composable
internal fun RemoteDirPickerDialog(
    api: BngApi,
    initialDir: String,
    title: String,
    confirmLabel: String,
    onPick: (String) -> Unit,
    onDismiss: () -> Unit,
) {
    val context = LocalContext.current
    var dir by rememberSaveable { mutableStateOf(normalizeRemoteDir(initialDir)) }
    var dirs by remember { mutableStateOf<List<BngFile>>(emptyList()) }
    // Start as loading so the first frame does not flash "no subfolders".
    var loading by remember { mutableStateOf(true) }
    var error by remember { mutableStateOf<String?>(null) }
    var retryTick by remember { mutableIntStateOf(0) }

    LaunchedEffect(dir, retryTick) {
        loading = true
        error = null
        try {
            dirs = api.list(dir).filter { it.isDir }
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            error = apiErrorText(context, e)
        } finally {
            loading = false
        }
    }

    fun navigate(target: String) {
        val next = normalizeRemoteDir(target)
        if (next == dir) return
        loading = true
        dir = next
    }

    ExpressiveDialog(
        onDismissRequest = onDismiss,
        title = { Text(title) },
        text = {
            val currentError = error
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    if (dir != "/") {
                        IconButton(
                            onClick = { navigate(parentRemoteDir(dir)) },
                            enabled = !loading,
                        ) {
                            Icon(
                                painter = painterResource(MageIcons.ChevronUp),
                                contentDescription = stringResource(R.string.more_up),
                            )
                        }
                    }
                    NetdiskBreadcrumb(
                        path = dir,
                        rootLabel = stringResource(R.string.files_root_label),
                        onNavigate = { navigate(it) },
                        enabled = !loading,
                        modifier = Modifier.weight(1f),
                    )
                }
                when {
                    loading -> Box(
                        modifier = Modifier
                            .fillMaxWidth()
                            .height(120.dp),
                        contentAlignment = Alignment.Center,
                    ) {
                        LoadingIndicator()
                    }

                    currentError != null -> Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                        Text(
                            text = currentError.orEmpty(),
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.error,
                        )
                        TextButton(
                            onClick = {
                                loading = true
                                retryTick += 1
                            },
                        ) {
                            Text(stringResource(R.string.more_retry))
                        }
                    }

                    dirs.isEmpty() -> Text(
                        text = stringResource(R.string.more_dir_empty),
                        style = MaterialTheme.typography.bodyMedium,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        modifier = Modifier.padding(vertical = 24.dp),
                    )

                    else -> LazyColumn(
                        modifier = Modifier
                            .fillMaxWidth()
                            .heightIn(max = 240.dp),
                        verticalArrangement = Arrangement.spacedBy(2.dp),
                    ) {
                        items(dirs) { folder ->
                            TonalCard(
                                modifier = Modifier.fillMaxWidth(),
                                onClick = {
                                    navigate(
                                        folder.path.ifBlank { joinRemoteDir(dir, folder.name) },
                                    )
                                },
                            ) {
                                Row(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .padding(horizontal = 12.dp, vertical = 12.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                ) {
                                    Icon(
                                        painter = painterResource(MageIcons.FolderOpen),
                                        contentDescription = null,
                                        tint = MaterialTheme.colorScheme.primary,
                                        modifier = Modifier.size(20.dp),
                                    )
                                    Spacer(Modifier.width(12.dp))
                                    Text(
                                        text = folder.name.ifBlank { "—" },
                                        style = MaterialTheme.typography.bodyMedium,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                        modifier = Modifier.weight(1f),
                                    )
                                    Icon(
                                        painter = painterResource(MageIcons.ChevronRight),
                                        contentDescription = null,
                                        tint = MaterialTheme.colorScheme.onSurfaceVariant,
                                    )
                                }
                            }
                        }
                    }
                }
            }
        },
        confirmButton = {
            TextButton(onClick = { onPick(dir) }) { Text(confirmLabel) }
        },
        dismissButton = {
            TextButton(onClick = onDismiss) { Text(stringResource(R.string.action_cancel)) }
        },
    )
}

// --- 链接 / 路径辅助（与 Go 的 baidu.ParseShareLink 规则保持一致） -------------

private val shareLinkRegex =
    Regex("""https?://pan\.baidu\.com/(?:s/([0-9A-Za-z_-]+)|share/init\?surl=([0-9A-Za-z_-]+))""")
private val sharePwdRegex =
    Regex("""(?:pwd=|提取码[:：]?\s*|密码[:：]?\s*)([0-9A-Za-z]{4})""")
private val surlQueryRegex = Regex("""[?&]surl=([0-9A-Za-z_-]+)""")
private val shareCodeRegex = Regex("""[0-9A-Za-z_-]{2,32}""")

/**
 * 从用户输入里解析分享链接与提取码。
 *
 * 接受完整 URL、整段分享文案，以及纯分享码（如 `1AbC-d_9` 或 `s/1AbC-d_9`）。
 * 返回的链接总是 `https://pan.baidu.com/s/<code>`，这是 Go 的 `OpenShare` 期待的格式。
 */
internal fun parseShareInput(input: String): Pair<String, String> {
    val text = input.trim()
    if (text.isEmpty()) return "" to ""
    val pwd = sharePwdRegex.find(text)?.groupValues?.getOrNull(1).orEmpty()
    shareLinkRegex.find(text)?.let { match ->
        val code = match.groupValues[1].ifEmpty { "1" + match.groupValues[2] }
        return "https://pan.baidu.com/s/$code" to pwd
    }
    surlQueryRegex.find(text)?.let { match ->
        return "https://pan.baidu.com/s/1${match.groupValues[1]}" to pwd
    }
    val code = text
        .substringBefore('?')
        .substringBefore('&')
        .substringAfterLast('/')
        .trim()
    if (shareCodeRegex.matches(code) && code.startsWith("1")) {
        return "https://pan.baidu.com/s/$code" to pwd
    }
    return "" to pwd
}

/** 规范化网盘目录：以 / 开头、合并多余斜杠、去掉尾部斜杠（根目录除外）。 */
internal fun normalizeRemoteDir(input: String): String {
    val trimmed = input.trim()
    if (trimmed.isEmpty() || trimmed == "/") return "/"
    val withSlash = if (trimmed.startsWith("/")) trimmed else "/$trimmed"
    val collapsed = withSlash.replace(Regex("/+"), "/")
    return if (collapsed.length > 1 && collapsed.endsWith("/")) collapsed.dropLast(1) else collapsed
}

/** 上一级目录；根目录的上一级还是根目录。 */
internal fun parentRemoteDir(dir: String): String {
    val normalized = normalizeRemoteDir(dir)
    if (normalized == "/") return "/"
    val cut = normalized.substringBeforeLast('/', "")
    return if (cut.isEmpty()) "/" else cut
}

/** 把 [name] 拼到 [dir] 下面。 */
internal fun joinRemoteDir(dir: String, name: String): String {
    val base = normalizeRemoteDir(dir)
    val cleanName = name.trim().trim('/')
    if (cleanName.isEmpty()) return base
    return if (base == "/") "/$cleanName" else "$base/$cleanName"
}

/** 分享目录里一条文件的稳定 key；Go 给了完整 path 时直接用，否则按当前目录补全。 */
private fun shareFileKey(file: BngFile, dir: String): String =
    file.path.ifBlank { joinRemoteDir(dir, file.name) }
