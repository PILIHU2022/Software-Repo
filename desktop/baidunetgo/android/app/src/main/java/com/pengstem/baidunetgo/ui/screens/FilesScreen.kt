@file:OptIn(ExperimentalMaterial3ExpressiveApi::class)

package com.pengstem.baidunetgo.ui.screens

import android.app.Activity
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.widget.Toast
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.annotation.DrawableRes
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.awaitLongPressOrCancellation
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyItemScope
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FloatingActionButton
import androidx.compose.material3.FloatingActionButtonMenu
import androidx.compose.material3.FloatingActionButtonMenuItem
import androidx.compose.material3.FilterChip
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LoadingIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.PlainTooltip
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.ToggleFloatingActionButton
import androidx.compose.material3.ToggleFloatingActionButtonDefaults.animateIcon
import androidx.compose.material3.TooltipAnchorPosition
import androidx.compose.material3.TooltipBox
import androidx.compose.material3.TooltipDefaults
import androidx.compose.material3.rememberTooltipState
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.snapshotFlow
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.DpOffset
import androidx.compose.ui.unit.dp
import com.pengstem.baidunetgo.R
import com.pengstem.baidunetgo.data.AppSettings
import com.pengstem.baidunetgo.data.RemoteFile
import com.pengstem.baidunetgo.ui.AppFormat
import com.pengstem.baidunetgo.ui.AppUiState
import com.pengstem.baidunetgo.ui.AppViewModel
import com.pengstem.baidunetgo.ui.FileTransferKind
import com.pengstem.baidunetgo.ui.icons.MageIcons
import com.pengstem.baidunetgo.ui.isVideoName
import com.pengstem.baidunetgo.ui.components.ConfirmDialog
import com.pengstem.baidunetgo.ui.components.EmptyState
import com.pengstem.baidunetgo.ui.components.ExpressiveButtonGroup
import com.pengstem.baidunetgo.ui.components.ExpressiveDialog
import com.pengstem.baidunetgo.ui.components.ExpressiveSegmentedRow
import com.pengstem.baidunetgo.ui.components.NetdiskBreadcrumb
import com.pengstem.baidunetgo.ui.components.normaliseNetdiskPath
import com.pengstem.baidunetgo.ui.components.RowDivider
import com.pengstem.baidunetgo.ui.extensionOf
import com.pengstem.baidunetgo.ui.isImageName
import com.pengstem.baidunetgo.ui.isPreviewableName
import com.pengstem.baidunetgo.ui.theme.ExpressiveMotion
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.flow.filterNotNull
import kotlinx.coroutines.flow.first

/**
 * 文件: the netdisk browser, in the app's Material 3 Expressive language. A
 * search capsule and the path capsule sit above a list of rounded tonal rows; a
 * FAB expands into 排序方式 / 新建文件夹 / 新建文件 / 上传.
 *
 * A single tap opens a folder, plays a video in the in-app Media3 dialog, and
 * previews every other file in-app: [FilePreviewHost] asks the Go core's
 * `/api/preview` and picks a picture / audio / PDF / text preview, a too-large
 * message with 下载, or the details dialog for an unknown kind. A long press
 * starts a selection; the top-bar 多选 button starts one with nothing chosen
 * yet. Long-press menus in search results, the details dialog and the selection
 * sheet all offer 预览 (the same preview logic; a folder opens) and the write
 * actions (下载 / 分享文件 / 重命名 / 移动到… / 复制到… / 删除), each backed
 * by the Go core through [AppViewModel].
 */
@OptIn(ExperimentalMaterial3Api::class, ExperimentalFoundationApi::class)
@Composable
fun FilesScreen(
    state: AppUiState,
    vm: AppViewModel,
    modifier: Modifier = Modifier,
    /** Whether the top-bar search capsule holds focus (owned by the shell). */
    searchFocused: Boolean = false,
    /** Clears the top-bar search capsule's focus, e.g. when a folder is opened. */
    onSearchFocusChange: (Boolean) -> Unit = {},
    /**
     * fsIds selected in the current listing; empty means ordinary browsing. The
     * shell owns it because the count/全选/取消 row lives in the top app bar,
     * where appearing costs the list no vertical space (an in-flow bar would
     * shift the rows under the finger and break a drag-selection).
     */
    selection: Set<Long> = emptySet(),
    /**
     * True while the shell's 多选 button is active even with no row chosen yet;
     * together with a non-empty [selection] it means the listing is in
     * selection mode (a tap toggles a row instead of opening it).
     */
    selectionMode: Boolean = false,
    /** The shell's setter for [selectionMode]; leaving a selection clears it. */
    onSelectionModeChange: (Boolean) -> Unit = {},
    /** Adds rows to the selection; the shell accumulates against live state. */
    onAddToSelection: (List<Long>) -> Unit = {},
    /** Adds the row when absent, removes it when present. */
    onToggleSelection: (Long) -> Unit = {},
    /** Drops the whole selection. */
    onClearSelection: () -> Unit = {},
    /** Whether the action sheet is open (opened by the bottom-right 操作 button). */
    selectionSheetOpen: Boolean = false,
    onSelectionSheetChange: (Boolean) -> Unit = {},
    /**
     * The fsIds of the listing currently shown, reported so the shell's 全选 can
     * select them all without knowing how the page is laid out.
     */
    onListingIdsChange: (Set<Long>) -> Unit = {},
) {
    val files = state.files
    val context = LocalContext.current
    var detail by remember { mutableStateOf<RemoteFile?>(null) }
    // The video being played, plus its full netdisk path for the stream calls.
    var video by remember { mutableStateOf<RemoteFile?>(null) }
    var videoPath by remember { mutableStateOf("") }
    // The file whose in-app preview is open. FilePreviewHost requests
    // /api/preview and picks the concrete dialog from the kind the core reports.
    var previewTarget by remember { mutableStateOf<PreviewTarget?>(null) }
    var menuEntry by remember { mutableStateOf<RemoteFile?>(null) }
    var menuOffset by remember { mutableStateOf(DpOffset.Zero) }
    var fabExpanded by remember { mutableStateOf(false) }
    var showSort by rememberSaveable { mutableStateOf(false) }
    // The search result type chips; reset to 全部 whenever search ends.
    var searchTypeIndex by rememberSaveable { mutableIntStateOf(0) }
    var showNewFolder by rememberSaveable { mutableStateOf(false) }
    var showNewFile by rememberSaveable { mutableStateOf(false) }
    // Dialogs for the write actions: a row menu / details / selection sheet
    // fills one of these, and the dialog at the bottom of the page runs it.
    var renameRequest by remember { mutableStateOf<RenameRequest?>(null) }
    var deleteRequest by remember { mutableStateOf<DeleteRequest?>(null) }
    var transferRequest by remember { mutableStateOf<TransferRequest?>(null) }

    // ---- multi-select (long-press drag, or the top-bar 多选 button) --------
    // The selection itself lives in the shell (see the parameter docs); here we
    // only read it and report changes. A new folder (or going up) clears it.
    var selectionPath by remember { mutableStateOf(files.path) }
    LaunchedEffect(files.path) {
        if (files.path != selectionPath) {
            selectionPath = files.path
            onClearSelection()
            onSelectionModeChange(false)
            onSelectionSheetChange(false)
        }
    }
    LaunchedEffect(files.entries) {
        onListingIdsChange(files.entries.map { it.fsId }.toSet())
    }
    val selectedEntries = files.entries.filter { it.fsId in selection }
    val selectionActive = selectionMode || selection.isNotEmpty()
    // A selection started while the FAB menu was open hides that menu; close it
    // too so leaving the selection does not bring the old menu back expanded.
    LaunchedEffect(selectionActive) {
        if (selectionActive) fabExpanded = false
    }

    val uploadPicker = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        if (uri != null) vm.uploadPickedFile(uri)
    }
    // 上传文件夹 also has to keep its read grant: take our own result instead
    // of the OpenDocumentTree contract so FLAG_GRANT_PERSISTABLE_URI_PERMISSION
    // is part of the request (the Flutter picker adds the same flags).
    val uploadFolderPicker = rememberLauncherForActivityResult(
        ActivityResultContracts.StartActivityForResult(),
    ) { result ->
        val tree = result.data?.data
        if (result.resultCode == Activity.RESULT_OK && tree != null) {
            vm.uploadPickedFolder(tree)
        }
    }

    fun pathOf(entry: RemoteFile): String = entryFullPath(files.path, entry)

    val openFolder: (RemoteFile) -> Unit = { entry ->
        vm.setFilesQuery("")
        onSearchFocusChange(false)
        fabExpanded = false
        vm.openFilesDir(pathOf(entry))
    }

    /**
     * The one tap action: folders open, videos play in the in-app Media3 dialog,
     * and every other file goes through the in-app preview (see [FilePreviewHost]).
     */
    fun openEntry(entry: RemoteFile) {
        val full = pathOf(entry)
        when {
            entry.isDir -> openFolder(entry)
            isVideoName(entry.name) -> {
                video = entry
                videoPath = full
            }
            isPreviewableName(entry.name) -> previewTarget = PreviewTarget(entry, full)
            // Formats the Go core cannot preview (archives, installers, …)
            // open their details instead of hitting /api/preview, which would
            // only report an unsupported kind.
            else -> detail = entry.copy(path = full)
        }
    }

    /**
     * Leaves multi-select: drops the chosen ids, the shell's manual-mode flag
     * and any open sheet. Used once a write is confirmed (and by back/close).
     */
    fun exitSelection() {
        onClearSelection()
        onSelectionModeChange(false)
        onSelectionSheetChange(false)
    }

    /** Opens 重命名 for [path]; [name] prefills the field. The selection stays until save. */
    fun beginRename(path: String, name: String) {
        detail = null
        onSelectionSheetChange(false)
        renameRequest = RenameRequest(path, name)
    }

    /** Opens the 移到回收站 confirmation; nothing is deleted until it is confirmed. */
    fun beginDelete(names: List<String>, paths: List<String>) {
        if (paths.isEmpty()) return
        detail = null
        onSelectionSheetChange(false)
        deleteRequest = DeleteRequest(names, paths)
    }

    /** Opens the target-folder picker for a move or copy; the selection stays until a target is confirmed. */
    fun beginTransfer(kind: FileTransferKind, paths: List<String>) {
        if (paths.isEmpty()) return
        detail = null
        onSelectionSheetChange(false)
        transferRequest = TransferRequest(kind, paths)
    }

    /** One write/read action from the search-result menu or the details dialog. */
    fun handleEntryAction(action: FileEntryAction, entry: RemoteFile, full: String) {
        menuEntry = null
        when (action) {
            FileEntryAction.Open -> {
                detail = null
                if (entry.isDir) openFolder(entry) else openEntry(entry)
            }
            FileEntryAction.Details -> detail = entry.copy(path = full)
            FileEntryAction.Download -> {
                detail = null
                vm.downloadEntries(listOf(full))
                exitSelection()
            }
            FileEntryAction.ShareLink -> {
                detail = null
                vm.createShare(listOf(full))
                exitSelection()
            }
            FileEntryAction.Rename -> beginRename(full, entry.name)
            FileEntryAction.CopyPath -> copyTextToClipboard(context, "path", full)
            FileEntryAction.Move -> beginTransfer(FileTransferKind.Move, listOf(full))
            FileEntryAction.CopyTo -> beginTransfer(FileTransferKind.Copy, listOf(full))
            FileEntryAction.Delete -> beginDelete(listOf(entry.name), listOf(full))
        }
    }

    // Load "/" the first time the tab is shown; after that the ViewModel keeps
    // the listing (and its in-memory cache) until the user refreshes.
    LaunchedEffect(Unit) {
        if (!state.files.loaded) vm.filesEnter()
    }
    // Back clears a selection first, and only then leaves the folder.
    BackHandler(enabled = selectionActive || files.stack.isNotEmpty()) {
        if (selectionActive) {
            exitSelection()
        } else {
            vm.filesBack()
        }
    }

    val searchMode = files.query.isNotBlank() || searchFocused
    LaunchedEffect(searchMode) {
        if (!searchMode) searchTypeIndex = 0
    }

    // ---- 目录滚动位置记忆 ------------------------------------------------
    // listState 提到这里持有，不随 FilesListing 里的内容/搜索切换重建：进入
    // 子目录或返回上级时，才能把离开目录的位置记下来、回来时再恢复，而不是
    // 回到顶部。scrollMemory 按目录路径记录位置，Tab 切走再切回也还在。
    val listState = rememberLazyListState()
    val scrollMemory = rememberSaveable(saver = FilesScrollMemory.saver) { FilesScrollMemory() }
    // 每次 files.path 变化算一次新的「目录访问」，拿到一个新令牌；只有把这次
    // 访问的位置恢复完成（boundVisit 指向它）后，才允许把 listState 的位置写回
    // scrollMemory。只比较路径不够：从仍在加载/空/加载失败的子目录返回时，
    // 加载占位行把 listState 夹到了顶部，而父目录那次访问从未在子目录里重新
    // 绑定，返回父目录时 path 又等于旧的 boundPath，那一下 (0,0) 就会被误记
    // 成父目录的位置，于是「返回上一级」跳回顶部。令牌让旧访问永远对不上新
    // 访问，父目录的记录只能由这次返回真正恢复后再写。
    val pathVisit = remember(files.path) { FilesPathVisit(files.path) }
    val latestPathVisit = rememberUpdatedState(pathVisit)
    var boundVisit by remember { mutableStateOf<FilesPathVisit?>(null) }
    // 效果协程里要读最新的 files / searchMode，不能用启动时捕获的旧值。
    val latestFiles = rememberUpdatedState(files)
    val latestSearchMode = rememberUpdatedState(searchMode)

    // 进入某目录时恢复它上次的位置；没有记录的新目录从顶部开始。要等该目录
    // 的普通列表真正展示出条目（非搜索态、加载完成、无错误、非空）再滚动：
    // 加载中的占位行会把列表夹回顶部，提前滚动既恢复不了、也会记错位置。
    LaunchedEffect(pathVisit) {
        val visit = pathVisit
        val path = visit.path
        val saved = scrollMemory.anchorOf(path) ?: ScrollAnchor(0, 0)
        val entries = snapshotFlow {
            val f = latestFiles.value
            if (f.path == path && !latestSearchMode.value &&
                !f.loading && f.loaded && f.error == null && f.entries.isNotEmpty()
            ) {
                f.entries
            } else {
                null
            }
        }.filterNotNull().first()
        // 条目可能比记录时少（刷新、删除后），下标夹回当前列表的有效范围。
        val dirs = entries.count { it.isDir }
        val target = clampScrollAnchor(saved, filesListingItemCount(dirs, entries.size - dirs))
        // 非挂起地请求目标位置（不抢 scroll mutex，合并进下一次测量），等布局
        // 帧应用后再绑定，避免与 item 动画争抢导致动画中断、残影冻结。
        listState.requestScrollToItem(target.index, target.offset)
        withFrameNanos { }
        boundVisit = visit
    }

    // 滚动时持续记下当前位置：只写已绑定的目录，且只在它确实展示着真实条目
    // 时写。路径刚切走或已经回来但本次访问还没恢复完时，boundVisit 与
    // latestPathVisit 不是同一个令牌，不会把旧/占位列表的位置记到新目录头上；
    // 加载中/失败的占位行把列表夹回顶部的值也不写。
    LaunchedEffect(listState) {
        snapshotFlow {
            val f = latestFiles.value
            val visit = boundVisit
            val dirs = f.entries.count { it.isDir }
            val expectedCount = filesListingItemCount(dirs, f.entries.size - dirs)
            if (visit != null && visit === latestPathVisit.value && f.path == visit.path &&
                !latestSearchMode.value && !f.loading && f.loaded && f.error == null &&
                f.entries.isNotEmpty() && listState.layoutInfo.totalItemsCount == expectedCount
            ) {
                Triple(
                    visit.path,
                    listState.firstVisibleItemIndex,
                    listState.firstVisibleItemScrollOffset,
                )
            } else {
                null
            }
        }.filterNotNull().collect { (path, index, offset) ->
            scrollMemory.record(path, index, offset)
        }
    }

    Box(modifier = modifier.fillMaxSize()) {
        Column(modifier = Modifier.fillMaxSize()) {
            // The page title, moved out of the top bar to give the files the
            // full width of the bar. Hidden while searching so the field and
            // the scope control keep the whole height.
            if (!searchMode) {
                Text(
                    text = stringResource(R.string.files_title),
                    style = MaterialTheme.typography.headlineMedium,
                    fontWeight = FontWeight.Bold,
                    color = MaterialTheme.colorScheme.onSurface,
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(start = 16.dp, end = 16.dp, top = 8.dp, bottom = 4.dp),
                )
            }
            // A 全盘 search covers the whole netdisk, so the folder's own path
            // bar would only mislead and eat height; a current-folder search
            // keeps it because the scope follows the folder shown.
            if (!(searchMode && files.scopeAll)) {
                FilesPathBar(
                    path = files.path,
                    canGoUp = files.stack.isNotEmpty(),
                    sortBy = files.sortBy,
                    sortAsc = files.sortAsc,
                    showSortChip = !searchMode,
                    onSort = { showSort = true },
                    onUp = vm::filesUp,
                    onNavigate = { target ->
                        vm.setFilesQuery("")
                        onSearchFocusChange(false)
                        fabExpanded = false
                        vm.filesJumpTo(target)
                    },
                )
            }
            if (files.uploading) {
                UploadBanner(name = files.uploadName)
            }

            if (searchMode) {
                SearchScope(
                    scopeAll = files.scopeAll,
                    path = files.path,
                    sortBy = files.sortBy,
                    sortAsc = files.sortAsc,
                    onSort = { showSort = true },
                    onSelect = vm::setFilesScope,
                )
                if (files.query.isNotBlank()) {
                    SearchTypeFilter(
                        selected = SearchFileType.entries.getOrElse(searchTypeIndex) {
                            SearchFileType.All
                        },
                        onSelect = { searchTypeIndex = it.ordinal },
                    )
                }
                SearchResults(
                    files = files,
                    settings = state.settings,
                    searchType = SearchFileType.entries.getOrElse(searchTypeIndex) {
                        SearchFileType.All
                    },
                    menuEntry = menuEntry,
                    menuOffset = menuOffset,
                    onMenu = { entry, offset ->
                        menuEntry = entry
                        menuOffset = offset
                    },
                    onDismissMenu = { menuEntry = null },
                    onOpenFolder = openFolder,
                    onOpen = { openEntry(it) },
                    onAction = { action, entry, full -> handleEntryAction(action, entry, full) },
                    onRetrySearch = vm::retryFilesSearch,
                )
            } else {
                PullToRefreshBox(
                    isRefreshing = files.refreshing,
                    onRefresh = vm::refreshFiles,
                    modifier = Modifier
                        .weight(1f)
                        .fillMaxWidth(),
                ) {
                    FilesListing(
                        files = files,
                        settings = state.settings,
                        listState = listState,
                        selected = selection,
                        onRowTap = { entry ->
                            // In selection mode a tap toggles the row; otherwise
                            // it takes the entry's open action.
                            if (selectionActive) {
                                onToggleSelection(entry.fsId)
                            } else {
                                openEntry(entry)
                            }
                        },
                        onAddSelection = { entries ->
                            // Only the ids go up: the shell adds them to the live
                            // selection, so a drag that arrives faster than
                            // recomposition still accumulates every row.
                            if (entries.isNotEmpty()) onAddToSelection(entries.map { it.fsId })
                        },
                        onRetry = vm::refreshFiles,
                    )
                }
            }
        }

        // The FAB is hidden while a search query is active or a selection is on.
        if (files.query.isBlank() && !selectionActive) {
            FilesFab(
                expanded = fabExpanded,
                onExpandedChange = { fabExpanded = it },
                actions = listOf(
                    FabAction(stringResource(R.string.files_fab_sort), MageIcons.Arrowlist) {
                        fabExpanded = false
                        showSort = true
                    },
                    FabAction(stringResource(R.string.files_fab_new_folder), MageIcons.FolderPlus) {
                        fabExpanded = false
                        showNewFolder = true
                    },
                    FabAction(stringResource(R.string.files_fab_new_file), MageIcons.FilePlus) {
                        fabExpanded = false
                        showNewFile = true
                    },
                    FabAction(stringResource(R.string.files_fab_upload), MageIcons.Upload) {
                        fabExpanded = false
                        uploadPicker.launch(arrayOf("*/*"))
                    },
                    FabAction(stringResource(R.string.files_fab_upload_folder), MageIcons.FolderOpen) {
                        fabExpanded = false
                        runCatching {
                            uploadFolderPicker.launch(
                                Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
                                    addFlags(
                                        Intent.FLAG_GRANT_READ_URI_PERMISSION or
                                            Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION,
                                    )
                                },
                            )
                        }
                    },
                ),
            )
        }

        // While rows are selected, a bottom-right button opens the action sheet
        // on demand (the sheet is not popped automatically on release).
        if (selectionActive && selectedEntries.isNotEmpty()) {
            FloatingActionButton(
                onClick = { onSelectionSheetChange(true) },
                modifier = Modifier
                    .align(Alignment.BottomEnd)
                    .padding(20.dp),
                containerColor = MaterialTheme.colorScheme.primaryContainer,
                contentColor = MaterialTheme.colorScheme.onPrimaryContainer,
            ) {
                Icon(
                    painter = painterResource(MageIcons.Dots),
                    contentDescription = stringResource(R.string.files_selection_actions),
                )
            }
        }
    }

    video?.let { entry ->
        VideoPlayerDialog(
            entry = entry,
            path = videoPath,
            vm = vm,
            onDismiss = { video = null },
        )
    }

    previewTarget?.let { target ->
        FilePreviewHost(
            target = target,
            onDismiss = { previewTarget = null },
            // A video the extension check above missed (.wmv and friends) hands
            // off to the same Media3 player the other videos use.
            onPlayVideo = { entry, path ->
                previewTarget = null
                video = entry
                videoPath = path
            },
            // Unknown kinds keep the existing details dialog (which also has 下载).
            onShowDetails = { entry ->
                previewTarget = null
                detail = entry.copy(path = target.path)
            },
            // A download from any preview starts the existing transfer queue and
            // closes the preview, like the menu's 下载 does for a selection.
            onDownload = {
                vm.downloadEntries(listOf(target.path))
                exitSelection()
                previewTarget = null
            },
            // Pictures can still leave the app through the old cache-copy path.
            onOpenExternally = {
                vm.openImageExternally(target.entry, target.path)
            },
            onSaveText = { content ->
                vm.saveTextFile(target.path, target.entry.name, content)
            },
        )
    }

    detail?.let { entry ->
        val detailPath = entry.path.ifBlank { entryFullPath(files.path, entry) }
        FileDetailsDialog(
            path = detailPath,
            entry = entry,
            onDismiss = { detail = null },
            onAction = { action ->
                handleEntryAction(action, entry, detailPath)
            },
        )
    }

    // The action sheet shown for a selection (long-press drag or 多选).
    if (selectionSheetOpen && selectedEntries.isNotEmpty()) {
        val single = selectedEntries.singleOrNull()
        val paths = selectedEntries.map { entryFullPath(files.path, it) }
        FilesSelectionSheet(
            selected = selectedEntries,
            onCopyPath = {
                copyTextToClipboard(context, "path", paths.joinToString("\n"))
                onSelectionSheetChange(false)
            },
            onDetails = {
                single?.let { detail = it.copy(path = entryFullPath(files.path, it)) }
                onSelectionSheetChange(false)
            },
            onOpen = {
                single?.let { openEntry(it) }
                onSelectionSheetChange(false)
            },
            onOpenFolder = {
                single?.let { openFolder(it) }
                onSelectionSheetChange(false)
            },
            onDismiss = { onSelectionSheetChange(false) },
            onDownload = {
                vm.downloadEntries(paths)
                exitSelection()
            },
            onMove = { beginTransfer(FileTransferKind.Move, paths) },
            onCopyTo = { beginTransfer(FileTransferKind.Copy, paths) },
            onShareLink = {
                vm.createShare(paths)
                exitSelection()
            },
            onRename = single?.let { entry ->
                { beginRename(entryFullPath(files.path, entry), entry.name) }
            },
            onDelete = { beginDelete(selectedEntries.map { it.name }, paths) },
            onUndo = if (files.undoDepth > 0) {
                {
                    vm.undoLast()
                    exitSelection()
                }
            } else {
                null
            },
            undoLabel = files.undoLabel,
        )
    }

    if (showSort) {
        SortDialog(
            sortBy = files.sortBy,
            sortAsc = files.sortAsc,
            onApply = { by, asc -> vm.setFileSort(by, asc) },
            onDismiss = { showSort = false },
        )
    }
    if (showNewFolder) {
        NameDialog(
            title = stringResource(R.string.files_new_folder_title),
            onConfirm = vm::createFolder,
            onDismiss = { showNewFolder = false },
        )
    }
    if (showNewFile) {
        NameDialog(
            title = stringResource(R.string.files_new_file_title),
            onConfirm = vm::createEmptyFile,
            onDismiss = { showNewFile = false },
        )
    }
    renameRequest?.let { request ->
        RenameDialog(
            title = stringResource(R.string.files_rename_title),
            initialName = request.name,
            onConfirm = { newName ->
                vm.renameEntry(request.path, newName)
                renameRequest = null
                exitSelection()
            },
            onDismiss = { renameRequest = null },
        )
    }
    deleteRequest?.let { request ->
        ConfirmDialog(
            title = stringResource(R.string.files_delete_title),
            message = if (request.names.size == 1) {
                stringResource(R.string.files_delete_message_one, request.names.first())
            } else {
                stringResource(R.string.files_delete_message_many, request.names.size)
            },
            confirmLabel = stringResource(R.string.files_delete_confirm),
            destructive = true,
            onConfirm = {
                vm.deleteEntries(request.paths)
                exitSelection()
            },
            onDismiss = { deleteRequest = null },
        )
    }
    transferRequest?.let { request ->
        NetdiskDirPickerDialog(
            title = stringResource(
                if (request.kind == FileTransferKind.Move) {
                    R.string.files_move_title
                } else {
                    R.string.files_copy_title
                },
            ),
            initialPath = files.path,
            listFolders = vm::listFolders,
            listEntries = vm::listFolderEntries,
            onConfirm = { target ->
                transferRequest = null
                when (request.kind) {
                    FileTransferKind.Move -> vm.moveEntries(request.paths, target)
                    FileTransferKind.Copy -> vm.copyEntries(request.paths, target)
                    FileTransferKind.Upload -> Unit
                }
                exitSelection()
            },
            onDismiss = { transferRequest = null },
        )
    }
}

// ------------------------------------------------------------------ search

@Composable
private fun SearchScope(
    scopeAll: Boolean,
    path: String,
    sortBy: Int,
    sortAsc: Boolean,
    onSort: () -> Unit,
    onSelect: (Boolean) -> Unit,
) {
    val rootLabel = stringResource(R.string.files_root_label)
    val normalized = normaliseNetdiskPath(path)
    val hint = when {
        scopeAll -> stringResource(R.string.files_search_scope_all_hint)
        normalized == "/" -> stringResource(R.string.files_search_scope_root_hint, rootLabel)
        else -> stringResource(R.string.files_search_scope_current_hint, normalized)
    }
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 16.dp, vertical = 4.dp),
        verticalArrangement = Arrangement.spacedBy(4.dp),
    ) {
        ExpressiveButtonGroup(
            options = listOf(
                stringResource(R.string.files_search_scope_current),
                stringResource(R.string.files_search_scope_all),
            ),
            selectedIndex = if (scopeAll) 1 else 0,
            onSelect = { onSelect(it == 1) },
            modifier = Modifier.fillMaxWidth(),
        )
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 4.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Text(
                text = hint,
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.weight(1f),
            )
            // All search scopes share this sort control, including 全盘 without a path.
            FilesSortChip(
                sortBy = sortBy,
                sortAsc = sortAsc,
                onClick = onSort,
            )
        }
    }
}

/**
 * The type chips narrow the results the ViewModel returned for the selected
 * scope; they never touch the scope itself, so the visible set is always a
 * subset of the VM's truthful answer.
 */
@Composable
private fun SearchTypeFilter(
    selected: SearchFileType,
    onSelect: (SearchFileType) -> Unit,
) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 16.dp, vertical = 2.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(
            text = stringResource(R.string.files_search_type_label),
            style = MaterialTheme.typography.labelMedium,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
        )
        Spacer(Modifier.width(8.dp))
        Row(
            modifier = Modifier
                .weight(1f)
                .horizontalScroll(rememberScrollState()),
            horizontalArrangement = Arrangement.spacedBy(6.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            SearchFileType.entries.forEach { type ->
                FilterChip(
                    selected = type == selected,
                    onClick = { onSelect(type) },
                    label = {
                        Text(
                            text = stringResource(type.labelRes),
                            style = MaterialTheme.typography.labelMedium,
                            maxLines = 1,
                        )
                    },
                    leadingIcon = if (type == selected) {
                        {
                            Icon(
                                painter = painterResource(MageIcons.Check),
                                contentDescription = null,
                                modifier = Modifier.size(16.dp),
                            )
                        }
                    } else {
                        null
                    },
                )
            }
        }
    }
}

/** The file kinds the search result chips filter by. */
internal enum class SearchFileType(val labelRes: Int) {
    All(R.string.files_search_type_all),
    Folder(R.string.files_search_type_folder),
    Document(R.string.files_search_type_document),
    Image(R.string.files_search_type_image),
    Video(R.string.files_search_type_video),
    Audio(R.string.files_search_type_audio),
    Archive(R.string.files_search_type_archive),
    ;

    /** Whether [entry] belongs to this kind; 全部 takes everything. */
    fun matches(entry: RemoteFile): Boolean = when (this) {
        All -> true
        Folder -> entry.isDir
        Document -> !entry.isDir && extensionOf(entry.name) in searchDocumentExtensions
        Image -> !entry.isDir && isImageName(entry.name)
        Video -> !entry.isDir && extensionOf(entry.name) in searchVideoExtensions
        Audio -> !entry.isDir && extensionOf(entry.name) in searchAudioExtensions
        Archive -> !entry.isDir && extensionOf(entry.name) in searchArchiveExtensions
    }
}

private val searchDocumentExtensions = setOf(
    "pdf", "doc", "docx", "xls", "xlsx", "ppt", "pptx", "txt", "md", "csv",
    "rtf", "epub", "odt", "ods", "odp", "wps",
)
private val searchVideoExtensions = setOf(
    "mp4", "mkv", "mov", "webm", "avi", "flv", "ts", "m4v", "3gp", "wmv", "mpg", "mpeg",
)
private val searchAudioExtensions = setOf(
    "mp3", "flac", "wav", "aac", "ogg", "m4a", "wma", "opus", "ape",
)
private val searchArchiveExtensions = setOf(
    "zip", "rar", "7z", "tar", "gz", "bz2", "xz", "tgz",
)

@Composable
private fun SearchResults(
    files: com.pengstem.baidunetgo.ui.FilesUi,
    settings: AppSettings,
    searchType: SearchFileType,
    menuEntry: RemoteFile?,
    menuOffset: DpOffset,
    onMenu: (RemoteFile, DpOffset) -> Unit,
    onDismissMenu: () -> Unit,
    onOpenFolder: (RemoteFile) -> Unit,
    onOpen: (RemoteFile) -> Unit,
    /** A menu action for one result; [full] is that result's full netdisk path. */
    onAction: (FileEntryAction, RemoteFile, String) -> Unit,
    onRetrySearch: () -> Unit,
) {
    // Both scopes ask Go's /api/search: the current folder searches its
    // subtree (dir = files.path), 全盘 searches "/". Go returns files only,
    // matching Flutter's store.search().
    val allResults = files.results
    val results = remember(allResults, searchType) {
        if (searchType == SearchFileType.All) {
            allResults
        } else {
            allResults.filter { searchType.matches(it) }
        }
    }
    val filtered = searchType != SearchFileType.All && allResults.isNotEmpty()
    Box(modifier = Modifier.fillMaxSize()) {
        when {
            files.query.isBlank() -> {
                EmptyState(
                    icon = MageIcons.Search,
                    title = stringResource(R.string.files_search_prompt_title),
                    hint = stringResource(R.string.files_search_prompt_hint),
                )
            }

            files.searching -> {
                Box(Modifier.fillMaxWidth().padding(vertical = 48.dp), contentAlignment = Alignment.Center) {
                    LoadingIndicator()
                }
            }

            files.searchError != null -> {
                EmptyState(
                    icon = MageIcons.ExclamationCircle,
                    title = stringResource(R.string.files_search_failed),
                    hint = files.searchError,
                    actionLabel = stringResource(R.string.files_search_retry),
                    onAction = onRetrySearch,
                )
            }

            results.isEmpty() -> {
                EmptyState(
                    icon = MageIcons.Search,
                    title = stringResource(
                        if (filtered) {
                            R.string.files_search_empty_filtered
                        } else {
                            R.string.files_search_empty
                        },
                    ),
                    hint = stringResource(
                        if (filtered) {
                            R.string.files_search_empty_filtered_hint
                        } else {
                            R.string.files_search_empty_hint
                        },
                    ),
                )
            }

            else -> {
                LazyColumn(
                    modifier = Modifier.fillMaxSize(),
                    contentPadding = PaddingValues(horizontal = 16.dp, vertical = 8.dp),
                    verticalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    item(key = "search-count") {
                        val scopeLabel = stringResource(
                            if (files.scopeAll) {
                                R.string.files_search_scope_all
                            } else {
                                R.string.files_search_scope_current
                            },
                        )
                        Text(
                            text = stringResource(
                                if (filtered) {
                                    R.string.files_search_results_scoped_filtered
                                } else {
                                    R.string.files_search_results_scoped
                                },
                                scopeLabel,
                                results.size,
                                allResults.size,
                            ),
                            style = MaterialTheme.typography.labelMedium,
                            color = MaterialTheme.colorScheme.primary,
                            modifier = Modifier
                                .animateItem(
                                    fadeInSpec = ExpressiveMotion.defaultEffects(),
                                    placementSpec = ExpressiveMotion.defaultSpatial(),
                                    fadeOutSpec = null,
                                )
                                .padding(start = 4.dp, bottom = 2.dp),
                        )
                    }
                    items(items = results, key = { "r:${it.fsId}:${it.name}" }) { entry ->
                        val searchBase = if (files.scopeAll) "/" else files.path
                        val entryPath = entryFullPath(searchBase, entry)
                        val resolved = if (entry.path.isBlank()) entry.copy(path = entryPath) else entry
                        SearchResultRow(
                            entry = resolved,
                            modifier = listItemModifier(),
                            path = entryPath,
                            menuVisible = menuEntry == resolved,
                            menuOffset = menuOffset,
                            onTap = { if (resolved.isDir) onOpenFolder(resolved) else onOpen(resolved) },
                            onLongPress = { onMenu(resolved, it) },
                            onDismissMenu = onDismissMenu,
                            onMenuAction = { action -> onAction(action, resolved, entryPath) },
                        )
                    }
                }
            }
        }
    }
}

/** A search result row: the usual tonal row plus the entry's full path on its own line. */
@Composable
private fun SearchResultRow(
    entry: RemoteFile,
    modifier: Modifier = Modifier,
    path: String,
    menuVisible: Boolean,
    menuOffset: DpOffset,
    onTap: () -> Unit,
    onLongPress: (DpOffset) -> Unit,
    onDismissMenu: () -> Unit,
    onMenuAction: (FileEntryAction) -> Unit,
) {
    EntryRow(
        entry = entry,
        modifier = modifier,
        menuVisible = menuVisible,
        menuOffset = menuOffset,
        fullPath = path,
        onTap = onTap,
        onLongPress = onLongPress,
        onDismissMenu = onDismissMenu,
        onMenuAction = onMenuAction,
    )
}

// ----------------------------------------------------------------- listing

/**
 * Expressive spring enter/placement animation for a listing row.
 *
 * `fadeOutSpec` stays null: a removed row drops out at once instead of being
 * kept as a disappearing layer under the list, so switching folders or jumping
 * the scroll position on restore cannot leave a frozen half-faded row behind.
 */
private fun LazyItemScope.listItemModifier(): Modifier = Modifier.animateItem(
    fadeInSpec = ExpressiveMotion.defaultEffects(),
    placementSpec = ExpressiveMotion.defaultSpatial(),
    fadeOutSpec = null,
)

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun FilesListing(
    files: com.pengstem.baidunetgo.ui.FilesUi,
    settings: AppSettings,
    /** 列表滚动状态；由 FilesScreen 持有，以便按目录记住/恢复位置。 */
    listState: LazyListState,
    /** fsIds of the selected rows; empty means normal (tap to open) mode. */
    selected: Set<Long>,
    onRowTap: (RemoteFile) -> Unit,
    onAddSelection: (List<RemoteFile>) -> Unit,
    onRetry: () -> Unit,
) {
    val folders = remember(files.entries) { files.entries.filter { it.isDir } }
    val plainFiles = remember(files.entries) { files.entries.filterNot { it.isDir } }
    // Each selectable row's item key -> its entry, so a pointer y picked from
    // LazyListState.layoutInfo.visibleItemsInfo resolves to the row under it.
    val keyToEntry = remember(folders, plainFiles) {
        buildMap {
            folders.forEach { put("dir:${it.fsId}:${it.name}", it) }
            plainFiles.forEach { put("file:${it.fsId}:${it.name}", it) }
        }
    }
    val selectionMode = selected.isNotEmpty()

    // The LazyColumn's items in order (a null is a section label), so a row can
    // be found by its index: a drag selects the contiguous run between where it
    // started and wherever the finger currently is, which keeps auto-scroll from
    // skipping rows when it moves faster than the gesture reports.
    val itemEntries: List<RemoteFile?> = remember(folders, plainFiles) {
        buildList {
            if (folders.isNotEmpty()) {
                add(null)
                addAll(folders)
            }
            if (plainFiles.isNotEmpty()) {
                add(null)
                addAll(plainFiles)
            }
        }
    }

    // Auto-scroll for a drag-selection that reaches the list's top or bottom
    // edge. The gesture publishes the finger's y here; this ticker moves the
    // list and takes whatever the finger now covers, so a finger held still at
    // the edge keeps scrolling instead of waiting for more motion.
    val dragY = remember { mutableStateOf<Float?>(null) }
    // Where the drag began, as an index into itemEntries.
    val dragAnchor = remember { mutableStateOf<Int?>(null) }
    val density = LocalDensity.current
    val edgeBand = with(density) { autoScrollBand.toPx() }
    val maxStep = with(density) { autoScrollMaxStep.toPx() }
    // Ticks only while a drag-selection is running, so an idle page costs nothing.
    LaunchedEffect(listState, keyToEntry) {
        snapshotFlow { dragY.value }.collectLatest { active ->
            val y = active ?: return@collectLatest
            while (true) {
                val info = listState.layoutInfo
                val top = info.viewportStartOffset.toFloat()
                val bottom = info.viewportEndOffset.toFloat()
                // The deeper past the edge, the faster: a small overshoot creeps,
                // a long pull races away.
                val step = when {
                    y < top + edgeBand ->
                        -maxStep * ((top + edgeBand - y) / edgeBand).coerceIn(0f, 1f)
                    y > bottom - edgeBand ->
                        maxStep * ((y - (bottom - edgeBand)) / edgeBand).coerceIn(0f, 1f)
                    else -> 0f
                }
                // dispatchRawDelta applies the delta at once without taking the
                // scroll mutex, which scrollBy would wait on while the pointer is
                // held — the reason a suspend scroll here stalled after one step.
                if (step != 0f && listState.dispatchRawDelta(step) != 0f) {
                    // The content moved under the finger: take everything between
                    // where the drag started and the row now under it, so a tick
                    // that scrolls faster than the gesture reports still misses
                    // no row in between.
                    val under = listState.layoutInfo.visibleItemsInfo
                        .firstOrNull { y >= it.offset && y < it.offset + it.size }
                        ?.index
                    val anchor = dragAnchor.value
                    if (under != null && anchor != null) {
                        val range = if (under >= anchor) anchor..under else under..anchor
                        val rows = range.mapNotNull { itemEntries.getOrNull(it) }
                        onAddSelection(rows)
                    }
                }
                delay(AutoScrollTick)
            }
        }
    }

    key(files.path) {
        LazyColumn(
            state = listState,
            modifier = Modifier
                .fillMaxSize()
                // A single gesture detector owns the whole list: a plain tap opens
                // the row; a long press starts a selection and, with the finger still
                // down, dragging up/down adds every row it passes (no item-level
                // clickable competes for the long press, which is what previously
                // stopped the drag from extending the choice). A move before the
                // long-press threshold cancels the detector and reaches the list's
                // own scroll, so plain scrolling still works.
                // One gesture detector owns the whole list, so nothing competes for
                // the press: a plain tap opens the row, a plain drag scrolls, and a
                // long press starts a selection that the same held finger then drags
                // across further rows. Rows themselves take no pointer input
                // (`interactive = false`), and the selection row lives in the top app
                // bar, so the listing never shifts while the drag runs.
                .pointerInput(listState, keyToEntry) {
                    fun entryUnder(y: Float): RemoteFile? =
                        listState.layoutInfo.visibleItemsInfo.firstOrNull { info ->
                            y >= info.offset && y < info.offset + info.size
                        }?.key?.let { key -> (key as? String)?.let { keyToEntry[it] } }

                    // Every row between two pointer positions: intersecting the
                    // segment with the visible rows, so a fast drag that skips rows
                    // still takes each one it passed over.
                    fun rowsBetween(fromY: Float, toY: Float): List<RemoteFile> {
                        val lo = minOf(fromY, toY)
                        val hi = maxOf(fromY, toY)
                        return listState.layoutInfo.visibleItemsInfo.mapNotNull { info ->
                            if (info.offset < hi && info.offset + info.size > lo) {
                                (info.key as? String)?.let { keyToEntry[it] }
                            } else {
                                null
                            }
                        }
                    }

                    awaitEachGesture {
                        val down = awaitFirstDown(requireUnconsumed = false)
                        val startEntry = entryUnder(down.position.y)
                        val longPress = awaitLongPressOrCancellation(down.id)
                        if (longPress == null) {
                            // No long press: a tap that lifted in place opens the row.
                            // Anything else (a drag) is left to the list's own scroll,
                            // which still works with rows selected.
                            val up = currentEvent.changes.firstOrNull { it.id == down.id }
                            if (up != null && !up.pressed && startEntry != null) {
                                onRowTap(startEntry)
                                up.consume()
                            }
                            return@awaitEachGesture
                        }
                        if (startEntry == null) return@awaitEachGesture
                        // The press became a selection: take this row, then stay with
                        // the finger for as long as it is down.
                        onAddSelection(listOf(startEntry))
                        dragAnchor.value = itemEntries.indexOfFirst { it?.fsId == startEntry.fsId }
                        var lastY = longPress.position.y
                        // Publish the finger at once: held still past the edge it
                        // must start scrolling on the next tick.
                        dragY.value = lastY
                        var pressed = true
                        while (pressed) {
                            // Wake every tick so a finger held still past the edge
                            // keeps the list scrolling instead of waiting for motion.
                            val event = withTimeoutOrNull(AutoScrollTick) { awaitPointerEvent() }
                            if (event != null) {
                                val change = event.changes.firstOrNull() ?: break
                                // The lift can carry the last stretch of the drag.
                                onAddSelection(rowsBetween(lastY, change.position.y))
                                lastY = change.position.y
                                pressed = change.pressed
                                change.consume()
                            }
                            if (!pressed) break
                            // The ticker below owns the scrolling (a pointer-input
                            // scope is a restricted coroutine and may not scroll);
                            // it only needs to know where the finger is.
                            dragY.value = lastY
                        }
                        dragY.value = null
                        dragAnchor.value = null
                    }
                },
            // Bottom room for the floating "+" button, so it never covers the last row.
            contentPadding = PaddingValues(start = 16.dp, top = 8.dp, end = 16.dp, bottom = 96.dp),
            verticalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            when {
                files.loading || (!files.loaded && files.error == null) -> item(key = "files-loading") {
                    Box(
                        modifier = Modifier.fillMaxWidth().padding(vertical = 48.dp),
                        contentAlignment = Alignment.Center,
                    ) { LoadingIndicator() }
                }

                files.error != null -> item(key = "files-error") {
                    EmptyState(
                        icon = MageIcons.ExclamationCircle,
                        title = stringResource(R.string.files_load_failed),
                        hint = files.error,
                        actionLabel = stringResource(R.string.files_retry),
                        onAction = onRetry,
                    )
                }

                files.entries.isEmpty() -> item(key = "files-empty") {
                    EmptyState(
                        icon = MageIcons.FolderOpen,
                        title = stringResource(R.string.files_empty_title),
                        hint = stringResource(R.string.files_empty_hint),
                    )
                }

                else -> {
                    if (folders.isNotEmpty()) {
                        // Carry the directory in the section label key so a folder switch
                        // never reuses the previous folder's label position.
                        item(key = "files-section-folders:${files.path}") {
                            SectionLabel(
                                stringResource(R.string.files_section_folders),
                                modifier = if (selectionMode) {
                                    Modifier
                                } else {
                                    Modifier.animateItem(
                                        fadeInSpec = ExpressiveMotion.defaultEffects(),
                                        placementSpec = ExpressiveMotion.defaultSpatial(),
                                        fadeOutSpec = null,
                                    )
                                },
                            )
                        }
                        items(items = folders, key = { entry -> "dir:${entry.fsId}:${entry.name}" }) { entry ->
                            EntryRow(
                                entry = entry,
                                modifier = if (selectionMode) Modifier else listItemModifier(),
                                selected = entry.fsId in selected,
                                interactive = false,
                            )
                        }
                    }
                    if (plainFiles.isNotEmpty()) {
                        item(key = "files-section-files:${files.path}") {
                            SectionLabel(
                                stringResource(R.string.files_section_files),
                                modifier = if (selectionMode) {
                                    Modifier
                                } else {
                                    Modifier.animateItem(
                                        fadeInSpec = ExpressiveMotion.defaultEffects(),
                                        placementSpec = ExpressiveMotion.defaultSpatial(),
                                        fadeOutSpec = null,
                                    )
                                },
                            )
                        }
                        items(items = plainFiles, key = { entry -> "file:${entry.fsId}:${entry.name}" }) { entry ->
                            EntryRow(
                                entry = entry,
                                modifier = if (selectionMode) Modifier else listItemModifier(),
                                selected = entry.fsId in selected,
                                interactive = false,
                            )
                        }
                    }
                }
            }
        }
    }
}

/** Small uploading banner shown under the path bar while an upload runs. */
@Composable
private fun UploadBanner(name: String) {
    Surface(
        color = MaterialTheme.colorScheme.secondaryContainer,
        contentColor = MaterialTheme.colorScheme.onSecondaryContainer,
        shape = MaterialTheme.shapes.large,
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 16.dp, vertical = 4.dp),
    ) {
        Row(
            modifier = Modifier.padding(horizontal = 12.dp, vertical = 8.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            LoadingIndicator(
                modifier = Modifier.size(16.dp),
                color = MaterialTheme.colorScheme.onSecondaryContainer,
            )
            Spacer(Modifier.width(8.dp))
            Text(
                text = stringResource(R.string.files_uploading, name),
                style = MaterialTheme.typography.bodySmall,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
    }
}

// -------------------------------------------------------------------- FAB

private class FabAction(
    val label: String,
    @DrawableRes val icon: Int,
    val onClick: () -> Unit,
)

@Composable
private fun FilesFab(
    expanded: Boolean,
    onExpandedChange: (Boolean) -> Unit,
    actions: List<FabAction>,
) {
    val moreLabel = stringResource(R.string.files_fab_more)
    Box(modifier = Modifier.fillMaxSize()) {
        if (expanded) {
            Box(
                modifier = Modifier
                    .matchParentSize()
                    .background(Color.Black.copy(alpha = 0.32f))
                    .clickable { onExpandedChange(false) },
            )
        }
        FloatingActionButtonMenu(
            modifier = Modifier
                .align(Alignment.BottomEnd)
                .padding(20.dp),
            expanded = expanded,
            horizontalAlignment = Alignment.End,
            button = {
                ToggleFloatingActionButton(
                    checked = expanded,
                    onCheckedChange = onExpandedChange,
                    modifier = Modifier.semantics { contentDescription = moreLabel },
                ) {
                    Icon(
                        painter = painterResource(if (expanded) MageIcons.Multiply else MageIcons.Plus),
                        contentDescription = null,
                        modifier = Modifier.animateIcon({ checkedProgress }),
                    )
                }
            },
        ) {
            actions.forEach { action ->
                FloatingActionButtonMenuItem(
                    onClick = {
                        onExpandedChange(false)
                        action.onClick()
                    },
                    text = { Text(text = action.label) },
                    icon = {
                        Icon(
                            painter = painterResource(action.icon),
                            contentDescription = null,
                        )
                    },
                )
            }
        }
    }
}

// ------------------------------------------------------------------ path bar

/**
 * The capsule path bar: up button, a leading folder glyph and the clickable
 * netdisk breadcrumb (我的网盘 / Archives / Fonts), like the official client's.
 */
@Composable
private fun FilesPathBar(
    path: String,
    canGoUp: Boolean,
    sortBy: Int,
    sortAsc: Boolean,
    showSortChip: Boolean,
    onSort: () -> Unit,
    onUp: () -> Unit,
    onNavigate: (String) -> Unit,
) {
    Surface(
        shape = CircleShape,
        color = MaterialTheme.colorScheme.surfaceContainerHigh,
        shadowElevation = 2.dp,
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 16.dp, vertical = 8.dp),
    ) {
        Row(
            modifier = Modifier.padding(horizontal = 6.dp, vertical = 4.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            if (canGoUp) {
                IconButton(onClick = onUp) {
                    Icon(
                        painter = painterResource(MageIcons.ArrowLeft),
                        contentDescription = stringResource(R.string.files_up),
                    )
                }
            } else {
                Spacer(Modifier.width(8.dp))
            }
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
            if (showSortChip) {
                FilesSortChip(
                    sortBy = sortBy,
                    sortAsc = sortAsc,
                    onClick = onSort,
                )
            }
        }
    }
}

/** Keep the full field and direction available to accessibility services. */
@Composable
private fun FilesSortChip(
    sortBy: Int,
    sortAsc: Boolean,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val field = stringResource(sortFieldLabelRes(sortBy))
    val direction = stringResource(if (sortAsc) R.string.files_sort_asc else R.string.files_sort_desc)
    val description = stringResource(R.string.files_sort_chip, field, direction)
    Surface(
        onClick = onClick,
        shape = CircleShape,
        color = MaterialTheme.colorScheme.secondaryContainer,
        contentColor = MaterialTheme.colorScheme.onSecondaryContainer,
        modifier = modifier
            .heightIn(min = 48.dp)
            .semantics { contentDescription = description },
    ) {
        BoxWithConstraints(contentAlignment = Alignment.Center) {
            val compact = maxWidth < 40.dp + 12.dp * (field.length + 1.5f) * LocalDensity.current.fontScale
            Row(
                modifier = Modifier.padding(horizontal = 10.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                Icon(
                    painter = painterResource(MageIcons.Arrowlist),
                    contentDescription = null,
                    modifier = Modifier.size(if (compact) 24.dp else 16.dp),
                )
                if (!compact) {
                    Text(
                        text = if (sortAsc) "$field ↑" else "$field ↓",
                        style = MaterialTheme.typography.labelMedium,
                        maxLines = 1,
                        softWrap = false,
                    )
                }
            }
        }
    }
}

@Composable
private fun SectionLabel(text: String, modifier: Modifier = Modifier) {
    Text(
        text = text,
        style = MaterialTheme.typography.titleSmall,
        color = MaterialTheme.colorScheme.primary,
        modifier = modifier.padding(start = 4.dp, top = 8.dp, bottom = 2.dp),
    )
}

/**
 * Drag-select auto-scroll: the band at the top/bottom of the list where a held
 * finger starts scrolling it, the most one tick may move, and how often a
 * motionless finger is given a tick.
 */
private val autoScrollBand = 72.dp
private val autoScrollMaxStep = 22.dp
private const val AutoScrollTick = 16L

// --------------------------------------------------------------- entry row

/**
 * One listing row: a rounded tonal row with an icon container. Tap takes the
 * entry's open action. In the listing a long press is left to the
 * LazyColumn's drag-select detector (an empty onLongClick keeps combinedClickable
 * from also firing the click on release); search rows pass [onLongPress] to show
 * their little menu, whose items all come back through [onMenuAction].
 *
 * [selected] paints the row with the secondaryContainer tone and swaps the
 * trailing chevron for a check, so a multi-selection is obvious at a glance.
 */
@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun EntryRow(
    entry: RemoteFile,
    modifier: Modifier = Modifier,
    selected: Boolean = false,
    /** When false the row takes no pointer input; the listing's own gesture handles it. */
    interactive: Boolean = true,
    menuVisible: Boolean = false,
    menuOffset: DpOffset = DpOffset.Zero,
    fullPath: String? = null,
    onTap: (() -> Unit)? = null,
    onLongPress: ((DpOffset) -> Unit)? = null,
    onDismissMenu: () -> Unit = {},
    onMenuAction: ((FileEntryAction) -> Unit)? = null,
) {
    Box(modifier = modifier) {
        Surface(
            shape = MaterialTheme.shapes.large,
            color = if (selected) {
                MaterialTheme.colorScheme.secondaryContainer
            } else {
                MaterialTheme.colorScheme.surfaceBright
            },
            contentColor = if (selected) {
                MaterialTheme.colorScheme.onSecondaryContainer
            } else {
                MaterialTheme.colorScheme.onSurface
            },
            modifier = Modifier.fillMaxWidth(),
        ) {
            Row(
                modifier = Modifier
                    .then(
                        // Listing rows are non-interactive here: the LazyColumn's
                        // single gesture detector owns taps and long-press drags,
                        // so no item-level detector can steal the long press.
                        if (interactive) {
                            Modifier.combinedClickable(
                                onClick = { onTap?.invoke() },
                                onLongClick = { onLongPress?.invoke(DpOffset.Zero) },
                            )
                        } else {
                            Modifier
                        },
                    )
                    .padding(horizontal = 12.dp, vertical = 10.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Box(
                    modifier = Modifier
                        .size(42.dp)
                        .clip(RoundedCornerShape(12.dp))
                        .background(
                            if (entry.isDir) {
                                MaterialTheme.colorScheme.primaryContainer
                            } else {
                                MaterialTheme.colorScheme.surfaceContainerHigh
                            },
                        ),
                    contentAlignment = Alignment.Center,
                ) {
                    Icon(
                        painter = painterResource(if (entry.isDir) MageIcons.FolderOpen else fileIcon(entry.name)),
                        contentDescription = null,
                        tint = if (entry.isDir) {
                            MaterialTheme.colorScheme.onPrimaryContainer
                        } else {
                            MaterialTheme.colorScheme.onSurfaceVariant
                        },
                        modifier = Modifier.size(22.dp),
                    )
                }
                Spacer(Modifier.width(12.dp))
                Column(modifier = Modifier.weight(1f)) {
                    Text(
                        text = entry.name,
                        style = MaterialTheme.typography.bodyLarge,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                    if (fullPath != null) {
                        Text(
                            text = fullPath,
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.primary,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                    if (!entry.isDir) {
                        Text(
                            text = stringResource(
                                R.string.files_row_subtitle,
                                AppFormat.bytes(entry.size),
                                AppFormat.time(entry.modified * 1000L),
                            ),
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                }
                if (selected) {
                    Icon(
                        painter = painterResource(MageIcons.CheckCircle),
                        contentDescription = stringResource(R.string.files_selection_checked),
                        tint = MaterialTheme.colorScheme.primary,
                        modifier = Modifier.size(24.dp),
                    )
                } else if (entry.isDir) {
                    Icon(
                        painter = painterResource(MageIcons.ChevronRight),
                        contentDescription = stringResource(R.string.files_folder),
                        tint = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                }
            }
        }

        DropdownMenu(
            expanded = menuVisible,
            onDismissRequest = onDismissMenu,
            offset = menuOffset,
        ) {
            if (onMenuAction != null) {
                if (entry.isDir || isPreviewableName(entry.name)) {
                    DropdownMenuItem(
                        text = {
                            Text(
                                stringResource(
                                    if (entry.isDir) R.string.files_menu_open else R.string.files_action_preview,
                                ),
                            )
                        },
                        onClick = { onMenuAction(FileEntryAction.Open) },
                    )
                }
                if (!entry.isDir) {
                    DropdownMenuItem(
                        text = { Text(stringResource(R.string.files_download_action)) },
                        onClick = { onMenuAction(FileEntryAction.Download) },
                    )
                }
                DropdownMenuItem(
                    text = { Text(stringResource(R.string.files_share_link_action)) },
                    onClick = { onMenuAction(FileEntryAction.ShareLink) },
                )
                if (!entry.isDir) {
                    DropdownMenuItem(
                        text = { Text(stringResource(R.string.files_menu_details)) },
                        onClick = { onMenuAction(FileEntryAction.Details) },
                    )
                }
                DropdownMenuItem(
                    text = { Text(stringResource(R.string.files_rename_title)) },
                    onClick = { onMenuAction(FileEntryAction.Rename) },
                )
                DropdownMenuItem(
                    text = { Text(stringResource(R.string.files_copy_path)) },
                    onClick = { onMenuAction(FileEntryAction.CopyPath) },
                )
                DropdownMenuItem(
                    text = { Text(stringResource(R.string.files_move_action)) },
                    onClick = { onMenuAction(FileEntryAction.Move) },
                )
                DropdownMenuItem(
                    text = { Text(stringResource(R.string.files_copy_to_action)) },
                    onClick = { onMenuAction(FileEntryAction.CopyTo) },
                )
                DropdownMenuItem(
                    text = {
                        Text(
                            text = stringResource(R.string.files_delete_action),
                            color = MaterialTheme.colorScheme.error,
                        )
                    },
                    onClick = { onMenuAction(FileEntryAction.Delete) },
                )
            }
        }
    }
}

// ------------------------------------------------------------------ dialogs

/** Sort picker: field 名称 / 大小 / 修改时间 and direction 升序 / 降序. */
@Composable
private fun SortDialog(
    sortBy: Int,
    sortAsc: Boolean,
    onApply: (Int, Boolean) -> Unit,
    onDismiss: () -> Unit,
) {
    var by by remember { mutableStateOf(sortBy) }
    var asc by remember { mutableStateOf(sortAsc) }
    ExpressiveDialog(
        onDismissRequest = onDismiss,
        title = { Text(stringResource(R.string.files_sort_title)) },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                ExpressiveSegmentedRow(
                    options = listOf(
                        stringResource(R.string.files_sort_name),
                        stringResource(R.string.files_sort_size),
                        stringResource(R.string.files_sort_modified),
                    ),
                    selectedIndex = by,
                    onSelect = { by = it },
                    modifier = Modifier.fillMaxWidth(),
                )
                Text(
                    text = stringResource(R.string.files_sort_direction),
                    style = MaterialTheme.typography.labelSmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
                ExpressiveSegmentedRow(
                    options = listOf(
                        stringResource(R.string.files_sort_asc),
                        stringResource(R.string.files_sort_desc),
                    ),
                    selectedIndex = if (asc) 0 else 1,
                    onSelect = { asc = it == 0 },
                    modifier = Modifier.fillMaxWidth(),
                )
            }
        },
        confirmButton = {
            TextButton(onClick = { onApply(by, asc); onDismiss() }) {
                Text(stringResource(R.string.action_save))
            }
        },
        dismissButton = {
            TextButton(onClick = onDismiss) { Text(stringResource(R.string.action_cancel)) }
        },
    )
}

/** Shared 新建文件夹 / 新建文件 name dialog. */
@Composable
private fun NameDialog(
    title: String,
    onConfirm: (String) -> Unit,
    onDismiss: () -> Unit,
) {
    var value by rememberSaveable { mutableStateOf("") }
    val trimmed = value.trim()
    val valid = trimmed.isNotEmpty() && !trimmed.contains("/")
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
                isError = value.isNotEmpty() && !valid,
                supportingText = if (value.isNotEmpty() && !valid) {
                    { Text(stringResource(R.string.files_name_invalid)) }
                } else {
                    null
                },
                modifier = Modifier.fillMaxWidth(),
            )
        },
        confirmButton = {
            TextButton(enabled = valid, onClick = { onConfirm(trimmed); onDismiss() }) {
                Text(stringResource(R.string.files_create))
            }
        },
        dismissButton = {
            TextButton(onClick = onDismiss) { Text(stringResource(R.string.action_cancel)) }
        },
    )
}

/**
 * The action sheet for a selection (long-press drag or the top-bar 多选 button).
 * Its items adapt to the choice: 下载 / 移动 / 复制 / 分享文件 / 删除 work
 * for any number of rows, while 重命名 / 预览 / 查看详情 only make sense for
 * one row — 预览 keeps the row-tap behavior for a file (the in-app preview:
 * video player, or picture / audio / PDF / text via FilePreviewHost) and 打开
 * enters a folder. The callbacks that run a write clear the selection
 * themselves; 复制路径 and the single-row reads keep it.
 */
@Composable
internal fun FilesSelectionSheet(
    selected: List<RemoteFile>,
    onCopyPath: () -> Unit,
    onDetails: () -> Unit,
    onOpen: () -> Unit,
    onOpenFolder: () -> Unit,
    onDismiss: () -> Unit,
    onDownload: () -> Unit = {},
    onMove: () -> Unit = {},
    onCopyTo: () -> Unit = {},
    onShareLink: () -> Unit = {},
    onRename: (() -> Unit)? = null,
    onDelete: () -> Unit = {},
    onUndo: (() -> Unit)? = null,
    undoLabel: String = "",
) {
    val single = selected.singleOrNull()
    val onlyDir = single != null && single.isDir
    ExpressiveDialog(
        onDismissRequest = onDismiss,
        title = { Text(stringResource(R.string.files_selection_sheet_title, selected.size)) },
        text = {
            Column(
                modifier = Modifier
                    .heightIn(max = 460.dp)
                    .verticalScroll(rememberScrollState()),
                verticalArrangement = Arrangement.spacedBy(2.dp),
            ) {
                SelectionAction(
                    label = stringResource(R.string.files_download_action),
                    icon = MageIcons.Save,
                    onClick = onDownload,
                )
                SelectionAction(
                    label = stringResource(R.string.files_move_action),
                    icon = MageIcons.Folder,
                    onClick = onMove,
                )
                SelectionAction(
                    label = stringResource(R.string.files_copy_to_action),
                    icon = MageIcons.Copy,
                    onClick = onCopyTo,
                )
                SelectionAction(
                    label = stringResource(R.string.files_share_link_action),
                    icon = MageIcons.Share,
                    onClick = onShareLink,
                )
                onRename?.let { rename ->
                    if (single != null) {
                        SelectionAction(
                            label = stringResource(R.string.files_rename_title),
                            icon = MageIcons.Edit,
                            onClick = rename,
                        )
                    }
                }
                SelectionAction(
                    label = stringResource(R.string.files_copy_path),
                    icon = MageIcons.Copy,
                    onClick = onCopyPath,
                )
                if (single != null && !single.isDir) {
                    if (isPreviewableName(single.name)) {
                        SelectionAction(
                            label = stringResource(R.string.files_action_preview),
                            icon = MageIcons.Eye,
                            onClick = onOpen,
                        )
                    }
                    SelectionAction(
                        label = stringResource(R.string.files_menu_details),
                        icon = MageIcons.InformationCircle,
                        onClick = onDetails,
                    )
                }
                if (onlyDir) {
                    SelectionAction(
                        label = stringResource(R.string.files_menu_open),
                        icon = MageIcons.FolderOpen,
                        onClick = onOpenFolder,
                    )
                }
                SelectionAction(
                    label = stringResource(R.string.files_delete_action),
                    icon = MageIcons.Trash,
                    onClick = onDelete,
                    danger = true,
                )
                onUndo?.let { undo ->
                    SelectionAction(
                        label = if (undoLabel.isNotBlank()) {
                            stringResource(R.string.files_undo_action, undoLabel)
                        } else {
                            stringResource(R.string.files_undo)
                        },
                        icon = null,
                        onClick = undo,
                    )
                }
                Spacer(Modifier.height(6.dp))
                Text(
                    text = stringResource(R.string.files_selection_sheet_hint_actions),
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
        },
        confirmButton = {
            TextButton(onClick = onDismiss) { Text(stringResource(R.string.action_close)) }
        },
    )
}

/** One tappable row of [FilesSelectionSheet] / [FileDetailsDialog]. */
@Composable
private fun SelectionAction(
    label: String,
    @DrawableRes icon: Int?,
    onClick: () -> Unit,
    danger: Boolean = false,
) {
    val accent = if (danger) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.primary
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(12.dp))
            .clickable(onClick = onClick)
            .padding(horizontal = 8.dp, vertical = 12.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        // Rows without an icon (the bundled icon set has no undo glyph) keep
        // the label aligned with the others; download, move and copy-to
        // borrow Save, Folder and Copy.
        if (icon != null) {
            Icon(
                painter = painterResource(icon),
                contentDescription = null,
                tint = accent,
                modifier = Modifier.size(22.dp),
            )
        } else {
            Spacer(Modifier.width(22.dp))
        }
        Spacer(Modifier.width(14.dp))
        Text(
            text = label,
            style = MaterialTheme.typography.bodyLarge,
            color = if (danger) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.onSurface,
        )
    }
}

/**
 * The details dialog: the name is a full-width title on its own line, then the
 * attribute blocks (路径, 大小, 修改时间, 创建时间, MD5 — a muted label and the
 * value on its own line, so a long MD5 or path wraps instead of squeezing into
 * a row cell), then a divider and a bottom-left row of icon-only action
 * buttons (预览/打开, downloading, sharing, renaming, copying the path, moving,
 * copying to, deleting); long-pressing an icon shows its name in a tooltip.
 * [onAction] is wired by FilesScreen to the same handler the search-result
 * menu uses.
 */
@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun FileDetailsDialog(
    path: String,
    entry: RemoteFile,
    onDismiss: () -> Unit,
    onAction: (FileEntryAction) -> Unit = {},
) {
    val context = LocalContext.current
    ExpressiveDialog(
        onDismissRequest = onDismiss,
        title = { Text(stringResource(R.string.files_detail_title)) },
        text = {
            Column(
                modifier = Modifier
                    .heightIn(max = 460.dp)
                    .verticalScroll(rememberScrollState()),
                verticalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                Text(
                    text = entry.name,
                    style = MaterialTheme.typography.titleMedium,
                    softWrap = true,
                    modifier = Modifier.fillMaxWidth(),
                )
                DetailsBlock(label = stringResource(R.string.files_path), value = path, monospace = true)
                DetailsBlock(
                    label = stringResource(R.string.files_size),
                    value = AppFormat.bytes(entry.size),
                )
                DetailsBlock(
                    label = stringResource(R.string.files_modified),
                    value = AppFormat.time(entry.modified * 1000L),
                )
                if (entry.created > 0) {
                    DetailsBlock(
                        label = stringResource(R.string.files_created_time),
                        value = AppFormat.time(entry.created * 1000L),
                    )
                }
                DetailsBlock(
                    label = stringResource(R.string.files_md5),
                    value = entry.md5.ifBlank { "—" },
                    monospace = true,
                    copyLabel = if (entry.md5.isNotBlank()) stringResource(R.string.files_copy_md5) else null,
                    onCopy = if (entry.md5.isNotBlank()) {
                        {
                            copyTextToClipboard(
                                context,
                                "MD5",
                                entry.md5,
                            )
                        }
                    } else {
                        null
                    },
                )
                if (!entry.isDir && !isPreviewableName(entry.name)) {
                    Text(
                        text = stringResource(R.string.files_open_after_download),
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                }
                RowDivider()
            }
        },
        confirmButton = {
            Column(modifier = Modifier.fillMaxWidth()) {
                DetailsActionRow(entry, onAction)
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.End,
                ) {
                    TextButton(onClick = onDismiss) { Text(stringResource(R.string.action_close)) }
                }
            }
        },
    )
}

/** The details dialog's bottom-left actions: icon-only buttons, tooltip on long press. */
@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun DetailsActionRow(
    entry: RemoteFile,
    onAction: (FileEntryAction) -> Unit,
) {
    FlowRow(
        modifier = Modifier.fillMaxWidth(),
        horizontalArrangement = Arrangement.spacedBy(4.dp),
        verticalArrangement = Arrangement.spacedBy(4.dp),
    ) {
        if (entry.isDir) {
            DetailsActionIcon(
                label = stringResource(R.string.files_menu_open),
                icon = MageIcons.FolderOpen,
                onClick = { onAction(FileEntryAction.Open) },
            )
        } else {
            if (isPreviewableName(entry.name)) {
                DetailsActionIcon(
                    label = stringResource(R.string.files_action_preview),
                    icon = MageIcons.Eye,
                    onClick = { onAction(FileEntryAction.Open) },
                )
            }
            DetailsActionIcon(
                label = stringResource(R.string.files_download_action),
                icon = MageIcons.Save,
                onClick = { onAction(FileEntryAction.Download) },
            )
        }
        DetailsActionIcon(
            label = stringResource(R.string.files_share_link_action),
            icon = MageIcons.Share,
            onClick = { onAction(FileEntryAction.ShareLink) },
        )
        DetailsActionIcon(
            label = stringResource(R.string.files_rename_title),
            icon = MageIcons.Edit,
            onClick = { onAction(FileEntryAction.Rename) },
        )
        DetailsActionIcon(
            label = stringResource(R.string.files_copy_path),
            icon = MageIcons.Copy,
            onClick = { onAction(FileEntryAction.CopyPath) },
        )
        DetailsActionIcon(
            label = stringResource(R.string.files_move_action),
            icon = MageIcons.Folder,
            onClick = { onAction(FileEntryAction.Move) },
        )
        DetailsActionIcon(
            label = stringResource(R.string.files_copy_to_action),
            icon = MageIcons.Copy,
            onClick = { onAction(FileEntryAction.CopyTo) },
        )
        DetailsActionIcon(
            label = stringResource(R.string.files_delete_action),
            icon = MageIcons.Trash,
            onClick = { onAction(FileEntryAction.Delete) },
            danger = true,
        )
    }
}

/**
 * One action of the details dialog, drawn as an icon-only button in the
 * bottom-left action row. Tapping runs it; long-pressing shows the action
 * name in a plain tooltip.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun DetailsActionIcon(
    label: String,
    @DrawableRes icon: Int,
    onClick: () -> Unit,
    danger: Boolean = false,
) {
    TooltipBox(
        positionProvider = TooltipDefaults.rememberTooltipPositionProvider(TooltipAnchorPosition.Above),
        tooltip = { PlainTooltip { Text(label) } },
        state = rememberTooltipState(),
    ) {
        IconButton(onClick = onClick) {
            Icon(
                painter = painterResource(icon),
                contentDescription = label,
                tint = if (danger) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.primary,
            )
        }
    }
}

/** A two-line attribute block: a small muted label, then the value on its own line below. */
@Composable
private fun DetailsBlock(
    label: String,
    value: String,
    monospace: Boolean = false,
    copyLabel: String? = null,
    onCopy: (() -> Unit)? = null,
) {
    Column(
        modifier = Modifier.fillMaxWidth(),
        verticalArrangement = Arrangement.spacedBy(2.dp),
    ) {
        Text(
            text = label,
            style = MaterialTheme.typography.labelSmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
        )
        if (monospace) {
            SelectionContainer {
                Text(
                    text = value.ifBlank { "—" },
                    style = MaterialTheme.typography.bodyMedium.copy(fontFamily = FontFamily.Monospace),
                    softWrap = true,
                    modifier = Modifier.fillMaxWidth(),
                )
            }
        } else {
            Text(
                text = value.ifBlank { "—" },
                style = MaterialTheme.typography.bodyMedium,
                softWrap = true,
                modifier = Modifier.fillMaxWidth(),
            )
        }
        if (copyLabel != null && onCopy != null) {
            TextButton(onClick = onCopy, contentPadding = PaddingValues(0.dp)) {
                Text(copyLabel)
            }
        }
    }
}

/**
 * 一次目录访问的令牌：同一个 path 每次重新进入（`files.path` 变化）都会
 * 得到新对象，用来区分「旧访问留下的绑定」与「本次访问已恢复完成」。
 */
private class FilesPathVisit(val path: String)

// ------------------------------------------------------------------ helpers

/** A full netdisk path for [entry], preferring the one the API already gave. */
internal fun entryFullPath(dir: String, entry: RemoteFile): String =
    entry.path.ifBlank { fullPath(dir, entry.name) }

/** The netdisk path of an entry of [dir]. */
internal fun fullPath(dir: String, name: String): String {
    val clean = dir.trim().trimEnd('/')
    return if (clean.isBlank()) "/$name" else "$clean/$name"
}

/** The label of the sort field: 0 = 名称, 1 = 大小, 2 = 修改时间. */
internal fun sortFieldLabelRes(sortBy: Int): Int = when (sortBy) {
    1 -> R.string.files_sort_size
    2 -> R.string.files_sort_modified
    else -> R.string.files_sort_name
}

/** Puts [text] on the system clipboard and shows a short confirmation toast. */
internal fun copyTextToClipboard(context: Context, label: String, text: String) {
    val manager = context.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
    manager.setPrimaryClip(ClipData.newPlainText(label, text))
    Toast.makeText(context, R.string.files_copied, Toast.LENGTH_SHORT).show()
}

/** A file-type icon chosen from the extension (picture/movie/music/pdf/archive/generic). */
@DrawableRes
internal fun fileIcon(name: String): Int {
    val extension = name.substringAfterLast('.', "").lowercase()
    return when (extension) {
        "jpg", "jpeg", "png", "gif", "webp", "bmp", "heic", "heif", "svg", "tif", "tiff" ->
            MageIcons.Image

        "mp4", "mkv", "avi", "mov", "wmv", "flv", "webm", "m4v", "ts", "mpg", "mpeg", "3gp" ->
            MageIcons.Video

        "mp3", "flac", "wav", "aac", "ogg", "m4a", "wma", "opus", "ape" ->
            MageIcons.Music

        "pdf" -> MageIcons.FileText

        "zip", "rar", "7z", "tar", "gz", "bz2", "xz", "tgz" -> MageIcons.Archive

        else -> MageIcons.File
    }
}

/** A 重命名 in flight: the full netdisk path and the name the field starts with. */
private data class RenameRequest(val path: String, val name: String)

/** A 删除 confirmation: the names to show and the full paths to send to the Go core. */
private data class DeleteRequest(val names: List<String>, val paths: List<String>)

/** A 移动 / 复制 waiting for its destination folder in the target-folder picker. */
private data class TransferRequest(val kind: FileTransferKind, val paths: List<String>)
