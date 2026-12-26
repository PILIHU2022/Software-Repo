package com.pengstem.baidunetgo.ui

import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FilledTonalIconButton
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButtonDefaults
import androidx.compose.material3.IconButton
import androidx.compose.material3.MediumTopAppBar
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.TopAppBarDefaults
import androidx.compose.material3.rememberTopAppBarState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.saveable.rememberSaveableStateHolder
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.input.nestedscroll.nestedScroll
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import com.pengstem.baidunetgo.BuildConfig
import com.pengstem.baidunetgo.R
import com.pengstem.baidunetgo.data.RunKind
import com.pengstem.baidunetgo.data.RunSnapshot
import com.pengstem.baidunetgo.ui.components.ConflictDialog
import com.pengstem.baidunetgo.ui.components.ExpressiveScaffold
import com.pengstem.baidunetgo.ui.components.ExpressiveSnackBarHost
import com.pengstem.baidunetgo.ui.components.FilesRefreshButton
import com.pengstem.baidunetgo.ui.components.FilesSearchCapsule
import com.pengstem.baidunetgo.ui.components.FloatingNavigationBar
import com.pengstem.baidunetgo.ui.components.HelpDialog
import com.pengstem.baidunetgo.ui.components.UpdateDialog
import com.pengstem.baidunetgo.ui.components.expressiveTopAppBarColors
import com.pengstem.baidunetgo.ui.icons.MageIcons
import com.pengstem.baidunetgo.ui.navigation.BaiduNetGoDestination
import com.pengstem.baidunetgo.ui.screens.BackupHubScreen
import com.pengstem.baidunetgo.ui.screens.DedupScreen
import com.pengstem.baidunetgo.ui.screens.FileConflictPolicyDialog
import com.pengstem.baidunetgo.ui.screens.FilesScreen
import com.pengstem.baidunetgo.ui.screens.MoreScreen
import com.pengstem.baidunetgo.ui.screens.SettingsScreen
import com.pengstem.baidunetgo.ui.screens.ShareLinkDialog
import com.pengstem.baidunetgo.ui.screens.ToolboxScreen
import com.pengstem.baidunetgo.ui.screens.TransferScreen
import com.pengstem.baidunetgo.ui.theme.ExpressiveMotion

/**
 * App shell: an expressive scaffold with a large top app bar (per-screen
 * actions), a floating rounded navigation pill and a swipe-to-dismiss snackbar
 * host — the KernelSU Material-mode shell, with navigation kept as plain Compose
 * state so no navigation library is needed.
 *
 * 文件 is the exception: its bar is a single row whose search button sits at the
 * far left (on the refresh button's line) and expands rightward into a text
 * field only when tapped, so the browser keeps its full height for files.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun BaiduNetGoApp(
    state: AppUiState,
    vm: AppViewModel,
    snackbarHostState: SnackbarHostState,
    modifier: Modifier = Modifier,
) {
    var selectedDestination by rememberSaveable { mutableStateOf(BaiduNetGoDestination.Files) }
    var helpVisible by rememberSaveable { mutableStateOf(false) }
    // 工具箱's layout (cards by default) and its search text. Both live in the
    // shell because the toggle sits in the top app bar and the query must
    // survive the page being replaced by the feature opened from it.
    var toolboxList by rememberSaveable { mutableStateOf(false) }
    var toolboxQuery by rememberSaveable { mutableStateOf("") }
    // Whether 文件's top-bar search field is open, so the page knows to show the
    // search scope / results even with an empty query.
    var filesSearchExpanded by remember { mutableStateOf(false) }
    // The 文件 multi-selection. It lives here, not in FilesScreen, because its
    // count / 全选 row is drawn in the top app bar: swapping that row's contents
    // keeps the bar's height, so starting or ending a selection never shifts the
    // listing under the finger (that shift used to break a drag-selection).
    var filesSelection by remember { mutableStateOf<Set<Long>>(emptySet()) }
    var filesSelectionSheet by remember { mutableStateOf(false) }
    var filesListingIds by remember { mutableStateOf<Set<Long>>(emptySet()) }
    val scrollBehavior = TopAppBarDefaults.exitUntilCollapsedScrollBehavior(rememberTopAppBarState())
    // Leaving 文件 folds the search field away, so returning shows the listing
    // rather than an empty search.
    LaunchedEffect(selectedDestination) {
        if (selectedDestination != BaiduNetGoDestination.Files) {
            filesSearchExpanded = false
            filesSelection = emptySet()
            filesSelectionSheet = false
        }
        // A toolbox search filters the tool list, so it ends when the user
        // leaves that section; opening a tool keeps it, to return to the same list.
        if (selectedDestination.bottomBarItem != BaiduNetGoDestination.Toolbox) {
            toolboxQuery = ""
        }
    }
    // A non-blank query (restored from rememberSaveable, or set from elsewhere)
    // keeps the field open, so the search text is always visible on the bar.
    LaunchedEffect(state.files.query) {
        if (state.files.query.isNotBlank()) filesSearchExpanded = true
    }
    // Keeps each destination's `rememberSaveable` state (fold state, scroll
    // positions, toggles) alive while another tab is composed, so switching
    // back never resets a page.
    val tabStateHolder = rememberSaveableStateHolder()

    // Only the pages with a collapsing MediumTopAppBar take the app bar's
    // nested-scroll connection. 文件 draws a fixed single-row bar, whose bar never
    // collapses — attaching the connection there made it swallow every drag
    // (nothing ever applied the delta), which is why the file list would not
    // scroll, with or without a selection.
    val scaffoldModifier = if (selectedDestination == BaiduNetGoDestination.Files) {
        modifier.fillMaxSize()
    } else {
        modifier
            .fillMaxSize()
            .nestedScroll(scrollBehavior.nestedScrollConnection)
    }

    // The secondary pages are opened from 工具箱: the system back gesture
    // returns to the tool list instead of leaving the app.
    BackHandler(enabled = selectedDestination.opensFromToolbox) {
        selectedDestination = BaiduNetGoDestination.Toolbox
    }

    ExpressiveScaffold(
        modifier = scaffoldModifier,
        topBar = {
            if (selectedDestination == BaiduNetGoDestination.Files) {
                // One compact search capsule fills the bar's title slot; the
                // refresh button on its right shows the real refresh state.
                FilesTopAppBar(
                    expanded = filesSearchExpanded,
                    onExpandedChange = { filesSearchExpanded = it },
                    query = state.files.query,
                    onQueryChange = vm::setFilesQuery,
                    onRefresh = vm::refreshFiles,
                    refresh = FilesRefresh.state(state.files),
                    onHelp = { helpVisible = true },
                    undoDepth = state.files.undoDepth,
                    undoLabel = state.files.undoLabel,
                    onUndo = vm::undoLast,
                    selectionCount = filesSelection.size,
                    allSelected = filesListingIds.isNotEmpty() &&
                        filesSelection.containsAll(filesListingIds),
                    onToggleSelectAll = {
                        filesSelection = if (
                            filesListingIds.isNotEmpty() &&
                            filesSelection.containsAll(filesListingIds)
                        ) {
                            emptySet()
                        } else {
                            filesListingIds
                        }
                        if (filesSelection.isEmpty()) filesSelectionSheet = false
                    },
                    onClearSelection = {
                        filesSelection = emptySet()
                        filesSelectionSheet = false
                    },
                )
            } else {
                MediumTopAppBar(
                    title = {
                        // Cross-fade the title so the label change matches the
                        // content transition below.
                        AnimatedContent(
                            targetState = selectedDestination,
                            transitionSpec = {
                                fadeIn(ExpressiveMotion.fastEffects()) togetherWith
                                    fadeOut(ExpressiveMotion.fastEffects())
                            },
                            label = "titleTransition",
                        ) { destination ->
                            Text(stringResource(destination.labelRes))
                        }
                    },
                    navigationIcon = {
                        // Secondary features are opened from 工具箱; the arrow
                        // goes back to the tool list, as the bar's 工具箱 does.
                        if (selectedDestination.opensFromToolbox) {
                            IconButton(
                                onClick = { selectedDestination = BaiduNetGoDestination.Toolbox },
                            ) {
                                Icon(
                                    painter = painterResource(MageIcons.ArrowLeft),
                                    contentDescription = stringResource(R.string.action_back),
                                )
                            }
                        }
                    },
                    colors = expressiveTopAppBarColors(),
                    scrollBehavior = scrollBehavior,
                    expandedHeight = 100.dp,
                    actions = {
                        when (selectedDestination) {
                            BaiduNetGoDestination.Dedup,
                            BaiduNetGoDestination.Shares,
                            BaiduNetGoDestination.Recycle,
                            BaiduNetGoDestination.Offline,
                            BaiduNetGoDestination.ShareOpen,
                            -> Unit

                            BaiduNetGoDestination.Backup -> {
                                // The backup hub has two halves: the top-bar run
                                // action follows the segment showing.
                                if (state.backupTab == 1) {
                                    RunAction(
                                        run = state.albumRun,
                                        onStart = vm::startAlbumBackup,
                                        onCancel = { vm.cancelRun(RunKind.Album) },
                                    )
                                } else {
                                    RunAction(
                                        run = state.folderRun,
                                        onStart = vm::startFolderBackup,
                                        onCancel = { vm.cancelRun(RunKind.Folder) },
                                    )
                                }
                            }

                            BaiduNetGoDestination.Transfer -> {
                                if (state.history.isNotEmpty()) {
                                    IconButton(onClick = vm::clearHistory) {
                                        Icon(
                                            painter = painterResource(MageIcons.Trash2),
                                            contentDescription = stringResource(R.string.transfer_clear_done),
                                        )
                                    }
                                }
                            }

                            BaiduNetGoDestination.Toolbox -> {
                                // The card/list switch at the top right; the icon
                                // shows what tapping it switches to.
                                IconButton(onClick = { toolboxList = !toolboxList }) {
                                    Icon(
                                        painter = painterResource(if (toolboxList) {
                                            MageIcons.LayoutGrid
                                        } else {
                                            MageIcons.Checklist
                                        }),
                                        contentDescription = stringResource(
                                            if (toolboxList) {
                                                R.string.toolbox_view_grid
                                            } else {
                                                R.string.toolbox_view_list
                                            },
                                        ),
                                    )
                                }
                            }

                            // 文件 draws its own bar above; Settings has no action.
                            BaiduNetGoDestination.Files, BaiduNetGoDestination.Settings -> Unit
                        }
                        IconButton(onClick = { helpVisible = true }) {
                            Icon(
                                painter = painterResource(MageIcons.QuestionCircle),
                                contentDescription = stringResource(R.string.action_help),
                            )
                        }
                    },
                )
            }
        },
        bottomBar = {
            FloatingNavigationBar(
                selected = selectedDestination,
                onSelected = { selectedDestination = it },
            )
        },
        snackbarHost = { ExpressiveSnackBarHost(hostState = snackbarHostState) },
    ) { innerPadding ->
        Box(
            modifier = Modifier
                .fillMaxSize()
                .padding(innerPadding),
        ) {
            AnimatedContent(
                targetState = selectedDestination,
                modifier = Modifier.fillMaxSize(),
                transitionSpec = {
                    // Soft cross-fade with a small directional slide — the rear
                    // page drifts the way the tabs are laid out and the incoming
                    // one settles with the expressive spatial spring. No scale:
                    // scaling the whole page made the file icons grow/shrink and
                    // look blurry mid-transition, so only slide + fade remain.
                    val forward = targetState.ordinal > initialState.ordinal
                    val enter = slideInHorizontally(
                        animationSpec = ExpressiveMotion.defaultSpatial(),
                    ) { width -> if (forward) width / 10 else -width / 10 } +
                        fadeIn(ExpressiveMotion.fastEffects())
                    val exit = slideOutHorizontally(
                        animationSpec = ExpressiveMotion.defaultSpatial(),
                    ) { width -> if (forward) -width / 16 else width / 16 } +
                        fadeOut(ExpressiveMotion.fastEffects())
                    enter togetherWith exit
                },
                label = "tabTransition",
            ) { destination ->
                tabStateHolder.SaveableStateProvider(destination) {
                    when (destination) {
                        BaiduNetGoDestination.Files -> FilesScreen(
                            state = state,
                            vm = vm,
                            searchFocused = filesSearchExpanded,
                            onSearchFocusChange = { filesSearchExpanded = it },
                            selection = filesSelection,
                            // These read `filesSelection` when called, so every
                            // row a drag reports lands on the live selection even
                            // if several arrive before the next recomposition.
                            onAddToSelection = { ids ->
                                val next = filesSelection + ids
                                if (next.size != filesSelection.size) filesSelection = next
                            },
                            onToggleSelection = { id ->
                                filesSelection = if (id in filesSelection) {
                                    filesSelection - id
                                } else {
                                    filesSelection + id
                                }
                            },
                            onClearSelection = { filesSelection = emptySet() },
                            selectionSheetOpen = filesSelectionSheet,
                            onSelectionSheetChange = { filesSelectionSheet = it },
                            onListingIdsChange = { filesListingIds = it },
                        )
                        BaiduNetGoDestination.Dedup -> DedupScreen(state = state, vm = vm)
                        BaiduNetGoDestination.Backup -> BackupHubScreen(state = state, vm = vm)
                        BaiduNetGoDestination.Toolbox -> ToolboxScreen(
                            state = state,
                            listLayout = toolboxList,
                            query = toolboxQuery,
                            onQueryChange = { toolboxQuery = it },
                            onOpen = { selectedDestination = it },
                        )
                        BaiduNetGoDestination.Shares -> MoreScreen(
                            onBack = { selectedDestination = BaiduNetGoDestination.Toolbox },
                            initialTab = 0,
                            singlePane = true,
                            showChrome = false,
                            snackbarHostState = snackbarHostState,
                        )
                        BaiduNetGoDestination.Recycle -> MoreScreen(
                            onBack = { selectedDestination = BaiduNetGoDestination.Toolbox },
                            initialTab = 1,
                            singlePane = true,
                            showChrome = false,
                            snackbarHostState = snackbarHostState,
                        )
                        BaiduNetGoDestination.Offline -> MoreScreen(
                            onBack = { selectedDestination = BaiduNetGoDestination.Toolbox },
                            initialTab = 2,
                            singlePane = true,
                            showChrome = false,
                            snackbarHostState = snackbarHostState,
                        )
                        BaiduNetGoDestination.ShareOpen -> MoreScreen(
                            onBack = { selectedDestination = BaiduNetGoDestination.Toolbox },
                            initialTab = 0,
                            singlePane = true,
                            openShareDialog = true,
                            showChrome = false,
                            snackbarHostState = snackbarHostState,
                        )
                        BaiduNetGoDestination.Transfer -> TransferScreen(state = state, vm = vm)
                        BaiduNetGoDestination.Settings -> SettingsScreen(state = state, vm = vm)
                    }
                }
            }
        }
    }

    if (helpVisible) {
        HelpDialog(onDismiss = { helpVisible = false })
    }

    // One-shot share link from 分享文件 in 文件: shown whole and copyable so
    // the link is never squeezed into a snackbar; 更多 lists it on next refresh.
    state.shareLink?.let { link ->
        ShareLinkDialog(link = link, onDismiss = vm::dismissShareLink)
    }

    // 移动/复制 found same-name entries in the destination folder: pick the Go
    // conflict policy (覆盖 / 保留两者 / 跳过) before the operation runs. Drawn
    // above every destination, like 备份冲突, so switching tabs cannot hide it.
    state.pendingFileConflict?.let { pending ->
        FileConflictPolicyDialog(
            pending = pending,
            onChoose = vm::answerFileConflict,
            onDismiss = vm::cancelFileConflict,
        )
    }

    // 备份冲突: a foreground run found files whose cloud copy differs and is
    // suspended until the user picks 覆盖/跳过 for each of them (or cancels).
    // It is drawn here, above every destination, so switching tabs cannot hide
    // a question that is holding the run.
    state.pendingConflicts?.let { pending ->
        ConflictDialog(
            pending = pending,
            onAnswer = vm::answerConflicts,
            onCancel = vm::cancelConflicts,
        )
    }

    // Update check outcomes. A newer release pops the dialog (wherever the
    // user happens to be); 已是最新 and a failed manual check are one-shot
    // snackbars that move the state back to Idle.
    when (val update = state.update) {
        is UpdateUiState.Available -> UpdateDialog(
            info = update.info,
            currentVersionName = BuildConfig.VERSION_NAME,
            onIgnore = vm::ignoreUpdate,
            onDismiss = vm::dismissUpdateResult,
        )

        is UpdateUiState.UpToDate -> {
            val message = stringResource(
                R.string.update_up_to_date,
                update.latestVersionName ?: BuildConfig.VERSION_NAME,
            )
            LaunchedEffect(update) {
                snackbarHostState.showSnackbar(message)
                vm.dismissUpdateResult()
            }
        }

        UpdateUiState.Error -> {
            val message = stringResource(R.string.update_check_failed)
            LaunchedEffect(update) {
                snackbarHostState.showSnackbar(message)
                vm.dismissUpdateResult()
            }
        }

        else -> Unit
    }
}

/**
 * 文件's top app bar: one row on which the search button sits at the far left,
 * beside the refresh button, and expands rightward into a text field only when
 * tapped — the AppKit NSSearchField-in-toolbar pattern. Collapsed it shows no
 * title (the page's 文件 headline lives in the content); expanded it shows the
 * field (IME Search) with a clear button.
 *
 * The collapsed row keeps the pre-migration layout: the search capsule in the
 * title slot, then refresh and help. 撤销 appears only while the Go undo stack
 * has a step, so an empty stack leaves the bar exactly as before. While the
 * search capsule is open the browsing actions give way to the field.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun FilesTopAppBar(
    expanded: Boolean,
    onExpandedChange: (Boolean) -> Unit,
    query: String,
    onQueryChange: (String) -> Unit,
    onRefresh: () -> Unit,
    refresh: FilesRefreshState,
    onHelp: () -> Unit,
    /** Steps on the Go undo stack; 0 keeps the 撤销 button disabled. */
    undoDepth: Int = 0,
    /** Label of the next step, used in the 撤销 button's description. */
    undoLabel: String = "",
    onUndo: () -> Unit = {},
    /** Rows selected on the page; above zero the bar shows the selection row. */
    selectionCount: Int = 0,
    /** Whether every row of the current listing is chosen (the action is 取消全选). */
    allSelected: Boolean = false,
    onToggleSelectAll: () -> Unit = {},
    onClearSelection: () -> Unit = {},
) {
    // While rows are selected the bar becomes the selection row: count, 全选 and
    // ✕ take the same height the search/refresh row had, so the listing
    // never jumps when a selection starts or ends.
    if (selectionCount > 0) {
        TopAppBar(
            colors = expressiveTopAppBarColors(),
            navigationIcon = {
                IconButton(onClick = onClearSelection) {
                    Icon(
                        painter = painterResource(MageIcons.Multiply),
                        contentDescription = stringResource(R.string.files_selection_cancel),
                        tint = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                }
            },
            title = {
                Text(
                    text = stringResource(R.string.files_selection_count, selectionCount),
                    style = MaterialTheme.typography.titleMedium,
                )
            },
            actions = {
                // The ✕ on the left leaves the selection; this action flips
                // between 全选 and 取消全选, so a fully chosen listing can be
                // cleared in one tap.
                TextButton(onClick = onToggleSelectAll) {
                    Text(
                        stringResource(
                            if (allSelected) {
                                R.string.files_selection_clear_all
                            } else {
                                R.string.files_selection_all
                            },
                        ),
                    )
                }
            },
        )
        return
    }
    TopAppBar(
        colors = expressiveTopAppBarColors(),
        // One compact capsule fills the bar's title slot; the leading search
        // glyph lives inside it, so the bar has no separate navigation icon.
        title = {
            FilesSearchCapsule(
                active = expanded,
                query = query,
                onActiveChange = onExpandedChange,
                onQueryChange = onQueryChange,
                modifier = Modifier.fillMaxWidth(),
            )
        },
        actions = {
            // Refresh is the browsing action: it shows the real refresh state
            // and gives way to search while the capsule is open, as before.
            if (!expanded) {
                if (undoDepth > 0) {
                    val undoDescription = if (undoLabel.isNotBlank()) {
                        stringResource(R.string.files_undo_action, undoLabel)
                    } else {
                        stringResource(R.string.files_undo)
                    }
                    IconButton(onClick = onUndo) {
                        Icon(
                            painter = painterResource(MageIcons.ArrowLeft),
                            contentDescription = undoDescription,
                        )
                    }
                }
                FilesRefreshButton(
                    state = refresh,
                    onRefresh = onRefresh,
                )
            }
            IconButton(onClick = onHelp) {
                Icon(
                    painter = painterResource(MageIcons.QuestionCircle),
                    contentDescription = stringResource(R.string.action_help),
                )
            }
        },
    )
}

/** 立即备份 while idle, 取消 while a run of this kind is active. */
@Composable
private fun RunAction(
    run: RunSnapshot?,
    onStart: () -> Unit,
    onCancel: () -> Unit,
) {
    // A tonal button, as Material 3 Expressive draws actions: the tone says
    // whether the click starts a run or stops the one going.
    FilledTonalIconButton(
        onClick = if (run != null) onCancel else onStart,
        colors = IconButtonDefaults.filledTonalIconButtonColors(
            containerColor = if (run != null) {
                MaterialTheme.colorScheme.errorContainer
            } else {
                MaterialTheme.colorScheme.primaryContainer
            },
            contentColor = if (run != null) {
                MaterialTheme.colorScheme.onErrorContainer
            } else {
                MaterialTheme.colorScheme.onPrimaryContainer
            },
        ),
    ) {
        Icon(
            painter = painterResource(if (run != null) MageIcons.StopCircle else MageIcons.BoxUpload),
            contentDescription = stringResource(
                if (run != null) R.string.backup_cancel else R.string.backup_run_now,
            ),
        )
    }
}

/** Collects one-shot messages into the shared snackbar. */
@Composable
fun SnackbarMessages(vm: AppViewModel, hostState: SnackbarHostState) {
    LaunchedEffect(vm, hostState) {
        vm.messages.collect { message -> hostState.showSnackbar(message) }
    }
}
