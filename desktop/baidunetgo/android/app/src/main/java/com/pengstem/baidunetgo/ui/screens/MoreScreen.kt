@file:OptIn(ExperimentalMaterial3ExpressiveApi::class)

package com.pengstem.baidunetgo.ui.screens

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LoadingIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.SnackbarHostState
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
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalResources
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.pengstem.baidunetgo.BaiduNetGoApplication
import com.pengstem.baidunetgo.R
import com.pengstem.baidunetgo.goapi.BngApi
import com.pengstem.baidunetgo.goapi.OfflineTask
import com.pengstem.baidunetgo.goapi.RecycledItem
import com.pengstem.baidunetgo.goapi.ShareItem
import com.pengstem.baidunetgo.ui.AppFormat
import com.pengstem.baidunetgo.ui.components.ConfirmDialog
import com.pengstem.baidunetgo.ui.components.EmptyState
import com.pengstem.baidunetgo.ui.components.ExpressiveDialog
import com.pengstem.baidunetgo.ui.components.ExpressiveSegmentedRow
import com.pengstem.baidunetgo.ui.components.ExpressiveSnackBarHost
import com.pengstem.baidunetgo.ui.components.TonalCard
import com.pengstem.baidunetgo.ui.icons.MageIcons
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.launch

/**
 * 更多: the account's share links, the recycle bin and offline download tasks,
 * plus opening somebody else's share link and saving its files into this
 * netdisk. It mirrors Flutter's `screens/more.dart` + `screens/share_open.dart`
 * and talks to the Go core directly through the container's [BngApi]; it
 * deliberately does not depend on the shared app view model.
 *
 * The page is a whole screen of its own: it draws its own title, back button
 * and the three-way segmented switch, handles system back with [BackHandler],
 * and shows action results on its own snackbar host.
 */
@Composable
fun MoreScreen(
    onBack: () -> Unit,
    initialTab: Int = 0,
    /** Show only [initialTab] without the three-way switch (工具箱 single-tool pages). */
    singlePane: Boolean = false,
    /** Open the 打开分享链接 dialog as soon as the shares pane appears. */
    openShareDialog: Boolean = false,
    /** False when the shell already draws the top bar and handles Back. */
    showChrome: Boolean = true,
    snackbarHostState: SnackbarHostState = remember { SnackbarHostState() },
) {
    val context = LocalContext.current
    val api = remember(context) {
        runCatching {
            (context.applicationContext as? BaiduNetGoApplication)?.container?.bngApi
        }.getOrNull()
    }
    if (showChrome) BackHandler(onBack = onBack)

    val content: @Composable () -> Unit = {
        if (api == null) {
            Box(
                modifier = Modifier.fillMaxSize(),
                contentAlignment = Alignment.Center,
            ) {
                EmptyState(
                    icon = MageIcons.ExclamationCircle,
                    title = stringResource(R.string.more_core_unavailable_title),
                    hint = stringResource(R.string.more_core_unavailable_hint),
                    actionLabel = stringResource(R.string.more_core_unavailable_action),
                    onAction = onBack,
                )
            }
        } else {
            MoreContent(
                api = api,
                snackbarHostState = snackbarHostState,
                initialTab = initialTab,
                singlePane = singlePane,
                openShareDialog = openShareDialog,
            )
        }
    }
    if (showChrome) {
        MoreScaffold(onBack = onBack, snackbarHostState = snackbarHostState) { content() }
    } else {
        content()
    }
}

/** Full-screen frame: title + back button in the top bar, content below. */
@Composable
private fun MoreScaffold(
    onBack: () -> Unit,
    snackbarHostState: SnackbarHostState,
    content: @Composable () -> Unit,
) {
    Scaffold(
        modifier = Modifier.fillMaxSize(),
        containerColor = MaterialTheme.colorScheme.surface,
        snackbarHost = { ExpressiveSnackBarHost(hostState = snackbarHostState) },
        topBar = {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .statusBarsPadding()
                    .padding(start = 4.dp, end = 8.dp, top = 4.dp, bottom = 4.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                IconButton(onClick = onBack) {
                    Icon(
                        painter = painterResource(MageIcons.ArrowLeft),
                        contentDescription = stringResource(R.string.more_back),
                    )
                }
                Text(
                    text = stringResource(R.string.more_title),
                    style = MaterialTheme.typography.headlineSmall,
                    modifier = Modifier.padding(start = 4.dp),
                )
            }
        },
    ) { innerPadding ->
        Box(
            modifier = Modifier
                .fillMaxSize()
                .padding(innerPadding),
        ) {
            content()
        }
    }
}

/** Three tabs, their list state, and the shared snackbar for action results. */
@Composable
private fun MoreContent(
    api: BngApi,
    snackbarHostState: SnackbarHostState,
    initialTab: Int = 0,
    singlePane: Boolean = false,
    openShareDialog: Boolean = false,
) {
    val scope = rememberCoroutineScope()
    var tab by rememberSaveable { mutableIntStateOf(initialTab.coerceIn(0, 2)) }
    val sharesState = remember(api, scope) { MoreListState<ShareItem>(scope) { api.shares() } }
    val recycleState = remember(api, scope) { MoreListState<RecycledItem>(scope) { api.recycle() } }
    val offlineState = remember(api, scope) { MoreListState<OfflineTask>(scope) { api.offlines() } }

    fun notify(message: String) {
        scope.launch {
            snackbarHostState.currentSnackbarData?.dismiss()
            snackbarHostState.showSnackbar(message)
        }
    }

    // Load the first tab on entry, and reload whenever the tab changes.
    LaunchedEffect(api, tab) {
        when (tab) {
            0 -> sharesState.refresh()
            1 -> recycleState.refresh()
            else -> offlineState.refresh()
        }
    }

    Column(modifier = Modifier.fillMaxSize()) {
        if (!singlePane) {
            ExpressiveSegmentedRow(
                options = listOf(
                    stringResource(R.string.more_tab_shares),
                    stringResource(R.string.more_tab_recycle),
                    stringResource(R.string.more_tab_offline),
                ),
                selectedIndex = tab,
                onSelect = { tab = it },
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 16.dp, vertical = 8.dp),
            )
        }
        Box(
            modifier = Modifier
                .weight(1f)
                .fillMaxWidth(),
        ) {
            when (tab) {
                0 -> SharesPane(
                    api = api,
                    state = sharesState,
                    onMessage = { notify(it) },
                    openShareOnStart = openShareDialog,
                )

                1 -> RecyclePane(
                    api = api,
                    state = recycleState,
                    onMessage = { notify(it) },
                )

                else -> OfflinePane(
                    api = api,
                    state = offlineState,
                    onMessage = { notify(it) },
                )
            }
        }
    }
}

/**
 * One observable list with loading/error state and a refresh entry point.
 * Fetches run on the caller's composition scope, so leaving the screen cancels
 * them along with the page.
 */
private class MoreListState<T>(
    private val scope: CoroutineScope,
    private val fetch: suspend () -> List<T>,
) {
    var items by mutableStateOf<List<T>>(emptyList())
        private set
    var loading by mutableStateOf(false)
        private set
    var loaded by mutableStateOf(false)
        private set
    var error by mutableStateOf<String?>(null)
        private set

    fun refresh() {
        if (loading) return
        loading = true
        error = null
        scope.launch {
            try {
                items = fetch()
                loaded = true
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                error = e.message?.takeIf { it.isNotBlank() }
            } finally {
                loading = false
            }
        }
    }
}

// --- 分享 -------------------------------------------------------------------

@Composable
private fun SharesPane(
    api: BngApi,
    state: MoreListState<ShareItem>,
    onMessage: (String) -> Unit,
    openShareOnStart: Boolean = false,
) {
    val context = LocalContext.current
    val resources = LocalResources.current
    val scope = rememberCoroutineScope()
    var busy by remember { mutableStateOf(false) }
    var pendingCancel by remember { mutableStateOf<ShareItem?>(null) }
    var showOpen by rememberSaveable { mutableStateOf(openShareOnStart) }

    fun cancelShare(item: ShareItem) {
        if (busy) return
        busy = true
        scope.launch {
            try {
                api.cancelShares(listOf(item.id))
                state.refresh()
                onMessage(resources.getString(R.string.more_share_cancelled))
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                onMessage(resources.getString(R.string.more_action_failed, apiErrorText(context, e)))
            } finally {
                busy = false
            }
        }
    }

    fun copyShare(item: ShareItem) {
        val text = shareLinkText(item.link)
        if (text.isEmpty()) {
            onMessage(resources.getString(R.string.more_share_no_copy))
            return
        }
        val copied = copyLinkToClipboard(
            context = context,
            label = resources.getString(R.string.more_share_copy_label),
            text = text,
        )
        onMessage(
            resources.getString(
                if (copied) R.string.more_share_link_copied else R.string.more_copy_failed,
            ),
        )
    }

    Column(modifier = Modifier.fillMaxSize()) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(start = 16.dp, end = 8.dp, top = 4.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            FilledTonalButton(
                onClick = { showOpen = true },
                enabled = !busy,
            ) {
                Icon(
                    painter = painterResource(MageIcons.Link),
                    contentDescription = null,
                    modifier = Modifier.size(18.dp),
                )
                Spacer(Modifier.width(8.dp))
                Text(text = stringResource(R.string.more_share_open))
            }
            Spacer(Modifier.weight(1f))
            IconButton(
                onClick = { state.refresh() },
                enabled = !state.loading && !busy,
            ) {
                if (state.loading) {
                    LoadingIndicator(modifier = Modifier.size(20.dp))
                } else {
                    Icon(
                        painter = painterResource(MageIcons.Refresh),
                        contentDescription = stringResource(R.string.more_refresh),
                    )
                }
            }
        }
        when {
            state.items.isEmpty() && state.error == null && (state.loading || !state.loaded) -> LoadingBox()
            state.items.isEmpty() -> {
                val error = state.error
                if (error != null) {
                    EmptyState(
                        icon = MageIcons.ExclamationCircle,
                        title = stringResource(R.string.more_load_failed),
                        hint = error,
                        actionLabel = stringResource(R.string.more_retry),
                        onAction = { state.refresh() },
                    )
                } else {
                    EmptyState(
                        icon = MageIcons.Share,
                        title = stringResource(R.string.more_share_empty_title),
                        hint = stringResource(R.string.more_share_empty_hint),
                    )
                }
            }

            else -> {
                LazyColumn(
                    modifier = Modifier.fillMaxSize(),
                    contentPadding = PaddingValues(
                        start = 16.dp,
                        end = 16.dp,
                        top = 8.dp,
                        bottom = 24.dp,
                    ),
                    verticalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    val error = state.error
                    if (error != null) {
                        item {
                            LoadErrorBanner(
                                message = error,
                                onRetry = { state.refresh() },
                            )
                        }
                    }
                    items(state.items) { item ->
                        ShareCard(
                            item = item,
                            enabled = !busy,
                            onCopy = { copyShare(item) },
                            onCancel = { pendingCancel = item },
                        )
                    }
                }
            }
        }
    }

    pendingCancel?.let { item ->
        ConfirmDialog(
            title = stringResource(R.string.more_share_cancel_title),
            message = stringResource(R.string.more_share_cancel_message),
            confirmLabel = stringResource(R.string.more_share_cancel),
            onConfirm = { cancelShare(item) },
            onDismiss = { pendingCancel = null },
            destructive = true,
        )
    }

    if (showOpen) {
        ShareOpenDialog(
            api = api,
            onDismiss = {
                showOpen = false
                state.refresh()
            },
            onSaved = { saved, dir ->
                showOpen = false
                state.refresh()
                onMessage(resources.getString(R.string.more_share_saved, saved, dir))
            },
        )
    }
}

@Composable
private fun ShareCard(
    item: ShareItem,
    enabled: Boolean,
    onCopy: () -> Unit,
    onCancel: () -> Unit,
) {
    val fullLink = shareLinkText(item.link)
    val displayLink = if (fullLink.isEmpty()) {
        stringResource(R.string.more_share_no_link)
    } else {
        fullLink
    }
    val expiry = when {
        item.expired -> stringResource(R.string.more_share_expired)
        item.expires > 0 -> stringResource(
            R.string.more_share_expires,
            AppFormat.time(item.expires * 1000L),
        )
        else -> stringResource(R.string.more_share_permanent)
    }
    val meta = stringResource(
        R.string.more_share_meta,
        item.path.ifBlank { "—" },
        expiry,
        item.views,
    )
    TonalCard(modifier = Modifier.fillMaxWidth()) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(16.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Surface(
                    shape = MaterialTheme.shapes.medium,
                    color = MaterialTheme.colorScheme.primaryContainer,
                    contentColor = MaterialTheme.colorScheme.onPrimaryContainer,
                ) {
                    Box(
                        modifier = Modifier.size(40.dp),
                        contentAlignment = Alignment.Center,
                    ) {
                        Icon(
                            painter = painterResource(MageIcons.Link),
                            contentDescription = null,
                            modifier = Modifier.size(20.dp),
                        )
                    }
                }
                Spacer(Modifier.width(12.dp))
                Column(modifier = Modifier.weight(1f)) {
                    SelectionContainer {
                        Text(
                            text = displayLink,
                            style = MaterialTheme.typography.bodyMedium,
                            color = if (item.expired) {
                                MaterialTheme.colorScheme.onSurfaceVariant
                            } else {
                                MaterialTheme.colorScheme.onSurface
                            },
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                    Spacer(Modifier.height(2.dp))
                    Text(
                        text = meta,
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
                Spacer(Modifier.width(8.dp))
                StatusPill(
                    text = stringResource(
                        if (item.expired) R.string.more_share_expired else R.string.more_share_active,
                    ),
                    expired = item.expired,
                )
            }
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.End,
                verticalAlignment = Alignment.CenterVertically,
            ) {
                TextButton(onClick = onCopy, enabled = enabled) {
                    Icon(
                        painter = painterResource(MageIcons.Copy),
                        contentDescription = null,
                        modifier = Modifier.size(18.dp),
                    )
                    Spacer(Modifier.width(6.dp))
                    Text(text = stringResource(R.string.more_share_copy))
                }
                Spacer(Modifier.width(4.dp))
                TextButton(
                    onClick = onCancel,
                    enabled = enabled,
                    colors = ButtonDefaults.textButtonColors(
                        contentColor = MaterialTheme.colorScheme.error,
                    ),
                ) {
                    Text(text = stringResource(R.string.more_share_cancel))
                }
            }
        }
    }
}

// --- 回收站 -----------------------------------------------------------------

@Composable
private fun RecyclePane(
    api: BngApi,
    state: MoreListState<RecycledItem>,
    onMessage: (String) -> Unit,
) {
    val context = LocalContext.current
    val resources = LocalResources.current
    val scope = rememberCoroutineScope()
    var busy by remember { mutableStateOf(false) }
    var pendingPurge by remember { mutableStateOf<RecycledItem?>(null) }
    var confirmEmpty by remember { mutableStateOf(false) }

    fun runAction(successMessage: String, action: suspend () -> Unit) {
        if (busy) return
        busy = true
        scope.launch {
            try {
                action()
                state.refresh()
                onMessage(successMessage)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                onMessage(resources.getString(R.string.more_action_failed, apiErrorText(context, e)))
            } finally {
                busy = false
            }
        }
    }

    Column(modifier = Modifier.fillMaxSize()) {
        if (state.items.isNotEmpty()) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(start = 16.dp, end = 8.dp, top = 4.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text(
                    text = stringResource(R.string.more_recycle_count, state.items.size),
                    style = MaterialTheme.typography.bodyMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
                Spacer(Modifier.weight(1f))
                TextButton(
                    onClick = { confirmEmpty = true },
                    enabled = !busy,
                    colors = ButtonDefaults.textButtonColors(
                        contentColor = MaterialTheme.colorScheme.error,
                    ),
                ) {
                    Text(text = stringResource(R.string.more_recycle_empty_action))
                }
                IconButton(
                    onClick = { state.refresh() },
                    enabled = !state.loading && !busy,
                ) {
                    if (state.loading) {
                        LoadingIndicator(modifier = Modifier.size(20.dp))
                    } else {
                        Icon(
                            painter = painterResource(MageIcons.Refresh),
                            contentDescription = stringResource(R.string.more_refresh),
                        )
                    }
                }
            }
        }
        when {
            state.items.isEmpty() && state.error == null && (state.loading || !state.loaded) -> LoadingBox()
            state.items.isEmpty() -> {
                val error = state.error
                if (error != null) {
                    EmptyState(
                        icon = MageIcons.ExclamationCircle,
                        title = stringResource(R.string.more_load_failed),
                        hint = error,
                        actionLabel = stringResource(R.string.more_retry),
                        onAction = { state.refresh() },
                    )
                } else {
                    EmptyState(
                        icon = MageIcons.Trash,
                        title = stringResource(R.string.more_recycle_empty_title),
                        hint = stringResource(R.string.more_recycle_empty_hint),
                        actionLabel = stringResource(R.string.more_refresh),
                        onAction = { state.refresh() },
                    )
                }
            }

            else -> {
                LazyColumn(
                    modifier = Modifier.fillMaxSize(),
                    contentPadding = PaddingValues(
                        start = 16.dp,
                        end = 16.dp,
                        top = 8.dp,
                        bottom = 24.dp,
                    ),
                    verticalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    val error = state.error
                    if (error != null) {
                        item {
                            LoadErrorBanner(
                                message = error,
                                onRetry = { state.refresh() },
                            )
                        }
                    }
                    items(state.items) { item ->
                        RecycleCard(
                            item = item,
                            enabled = !busy,
                            onRestore = {
                                runAction(resources.getString(R.string.more_recycle_restored)) {
                                    api.restoreRecycle(listOf(item.id))
                                }
                            },
                            onPurge = { pendingPurge = item },
                        )
                    }
                }
            }
        }
    }

    pendingPurge?.let { item ->
        ConfirmDialog(
            title = stringResource(R.string.more_recycle_purge_title),
            message = stringResource(R.string.more_recycle_purge_message),
            confirmLabel = stringResource(R.string.more_recycle_purge),
            onConfirm = {
                runAction(resources.getString(R.string.more_recycle_purged)) {
                    api.purgeRecycle(listOf(item.id))
                }
            },
            onDismiss = { pendingPurge = null },
            destructive = true,
        )
    }

    if (confirmEmpty) {
        ConfirmDialog(
            title = stringResource(R.string.more_recycle_empty_confirm_title),
            message = stringResource(R.string.more_recycle_empty_confirm_message),
            confirmLabel = stringResource(R.string.more_recycle_empty_action),
            onConfirm = {
                runAction(resources.getString(R.string.more_recycle_emptied)) {
                    api.emptyRecycle()
                }
            },
            onDismiss = { confirmEmpty = false },
            destructive = true,
        )
    }
}

@Composable
private fun RecycleCard(
    item: RecycledItem,
    enabled: Boolean,
    onRestore: () -> Unit,
    onPurge: () -> Unit,
) {
    TonalCard(modifier = Modifier.fillMaxWidth()) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(start = 12.dp, end = 8.dp, top = 10.dp, bottom = 10.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Surface(
                shape = MaterialTheme.shapes.medium,
                color = MaterialTheme.colorScheme.surfaceContainerHigh,
                contentColor = MaterialTheme.colorScheme.primary,
            ) {
                Box(
                    modifier = Modifier.size(40.dp),
                    contentAlignment = Alignment.Center,
                ) {
                    Icon(
                        painter = painterResource(if (item.file.isDir) {
                            MageIcons.FolderOpen
                        } else {
                            fileIcon(item.file.name)
                        }),
                        contentDescription = null,
                        modifier = Modifier.size(20.dp),
                    )
                }
            }
            Spacer(Modifier.width(12.dp))
            Column(modifier = Modifier.weight(1f)) {
                Text(
                    text = item.file.name.ifBlank { "—" },
                    style = MaterialTheme.typography.bodyMedium,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                Text(
                    text = stringResource(
                        R.string.more_recycle_meta,
                        AppFormat.bytes(item.file.size),
                        item.leftDays,
                    ),
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
            TextButton(onClick = onRestore, enabled = enabled) {
                Text(text = stringResource(R.string.more_recycle_restore))
            }
            IconButton(onClick = onPurge, enabled = enabled) {
                Icon(
                    painter = painterResource(MageIcons.Trash),
                    contentDescription = stringResource(R.string.more_recycle_purge),
                    tint = MaterialTheme.colorScheme.error,
                )
            }
        }
    }
}

// --- 离线下载 ---------------------------------------------------------------

@Composable
private fun OfflinePane(
    api: BngApi,
    state: MoreListState<OfflineTask>,
    onMessage: (String) -> Unit,
) {
    val context = LocalContext.current
    val resources = LocalResources.current
    val scope = rememberCoroutineScope()
    var busy by remember { mutableStateOf(false) }
    var pendingDelete by remember { mutableStateOf<OfflineTask?>(null) }
    var showNew by remember { mutableStateOf(false) }

    fun runAction(successMessage: String, action: suspend () -> Unit) {
        if (busy) return
        busy = true
        scope.launch {
            try {
                action()
                state.refresh()
                onMessage(successMessage)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                onMessage(resources.getString(R.string.more_action_failed, apiErrorText(context, e)))
            } finally {
                busy = false
            }
        }
    }

    Column(modifier = Modifier.fillMaxSize()) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 16.dp, vertical = 4.dp),
            verticalArrangement = Arrangement.spacedBy(4.dp),
        ) {
            Text(
                text = stringResource(R.string.more_offline_hint),
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
            Row(verticalAlignment = Alignment.CenterVertically) {
                TextButton(
                    onClick = { state.refresh() },
                    enabled = !state.loading && !busy,
                ) {
                    if (state.loading) {
                        LoadingIndicator(modifier = Modifier.size(18.dp))
                    } else {
                        Icon(
                            painter = painterResource(MageIcons.Refresh),
                            contentDescription = null,
                            modifier = Modifier.size(18.dp),
                        )
                    }
                    Spacer(Modifier.width(6.dp))
                    Text(text = stringResource(R.string.more_refresh))
                }
                Spacer(Modifier.weight(1f))
                FilledTonalButton(
                    onClick = { showNew = true },
                    enabled = !busy,
                ) {
                    Icon(
                        painter = painterResource(MageIcons.PlusCircle),
                        contentDescription = null,
                        modifier = Modifier.size(18.dp),
                    )
                    Spacer(Modifier.width(6.dp))
                    Text(text = stringResource(R.string.more_offline_new))
                }
            }
        }
        when {
            state.items.isEmpty() && state.error == null && (state.loading || !state.loaded) -> LoadingBox()
            state.items.isEmpty() -> {
                val error = state.error
                if (error != null) {
                    EmptyState(
                        icon = MageIcons.ExclamationCircle,
                        title = stringResource(R.string.more_load_failed),
                        hint = error,
                        actionLabel = stringResource(R.string.more_retry),
                        onAction = { state.refresh() },
                    )
                } else {
                    EmptyState(
                        icon = MageIcons.BoxCross,
                        title = stringResource(R.string.more_offline_empty_title),
                        hint = stringResource(R.string.more_offline_empty_hint),
                        actionLabel = stringResource(R.string.more_refresh),
                        onAction = { state.refresh() },
                    )
                }
            }

            else -> {
                LazyColumn(
                    modifier = Modifier.fillMaxSize(),
                    contentPadding = PaddingValues(
                        start = 16.dp,
                        end = 16.dp,
                        top = 8.dp,
                        bottom = 24.dp,
                    ),
                    verticalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    val error = state.error
                    if (error != null) {
                        item {
                            LoadErrorBanner(
                                message = error,
                                onRetry = { state.refresh() },
                            )
                        }
                    }
                    items(state.items) { task ->
                        OfflineCard(
                            task = task,
                            enabled = !busy,
                            onCancel = {
                                runAction(resources.getString(R.string.more_offline_cancelled)) {
                                    api.cancelOffline(task.id)
                                }
                            },
                            onDelete = { pendingDelete = task },
                        )
                    }
                }
            }
        }
    }

    pendingDelete?.let { task ->
        ConfirmDialog(
            title = stringResource(R.string.more_offline_delete_title),
            message = stringResource(R.string.more_offline_delete_message),
            confirmLabel = stringResource(R.string.more_offline_delete),
            onConfirm = {
                runAction(resources.getString(R.string.more_offline_deleted)) {
                    api.deleteOffline(task.id)
                }
            },
            onDismiss = { pendingDelete = null },
            destructive = true,
        )
    }

    if (showNew) {
        NewOfflineDialog(
            api = api,
            onDismiss = { showNew = false },
            onAdded = {
                showNew = false
                state.refresh()
                onMessage(resources.getString(R.string.more_offline_added))
            },
        )
    }
}

@Composable
private fun OfflineCard(
    task: OfflineTask,
    enabled: Boolean,
    onCancel: () -> Unit,
    onDelete: () -> Unit,
) {
    val done = task.status == 0
    val failed = task.status in 2..7
    val fallbackStatus = if (done) {
        stringResource(R.string.more_offline_status_done)
    } else {
        stringResource(R.string.more_offline_status_unknown)
    }
    val statusText = task.statusText.ifBlank { fallbackStatus }
    val baseMeta = stringResource(
        R.string.more_offline_meta,
        statusText,
        AppFormat.bytes(task.size),
    )
    val meta = if (task.savePath.isBlank()) baseMeta else "$baseMeta → ${task.savePath}"
    val badgeIcon = when {
        failed -> MageIcons.BoxCross
        done -> MageIcons.CheckCircle
        else -> MageIcons.Box
    }
    val badgeContainer = when {
        failed -> MaterialTheme.colorScheme.errorContainer
        done -> MaterialTheme.colorScheme.primaryContainer
        else -> MaterialTheme.colorScheme.surfaceContainerHigh
    }
    val badgeContent = when {
        failed -> MaterialTheme.colorScheme.onErrorContainer
        done -> MaterialTheme.colorScheme.onPrimaryContainer
        else -> MaterialTheme.colorScheme.primary
    }
    TonalCard(modifier = Modifier.fillMaxWidth()) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(start = 12.dp, end = 8.dp, top = 10.dp, bottom = 10.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Surface(
                shape = MaterialTheme.shapes.medium,
                color = badgeContainer,
                contentColor = badgeContent,
            ) {
                Box(
                    modifier = Modifier.size(40.dp),
                    contentAlignment = Alignment.Center,
                ) {
                    Icon(
                        painter = painterResource(badgeIcon),
                        contentDescription = null,
                        modifier = Modifier.size(20.dp),
                    )
                }
            }
            Spacer(Modifier.width(12.dp))
            Column(modifier = Modifier.weight(1f)) {
                Text(
                    text = task.name.ifBlank { "—" },
                    style = MaterialTheme.typography.bodyMedium,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                Text(
                    text = meta,
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                )
            }
            IconButton(onClick = onCancel, enabled = enabled) {
                Icon(
                    painter = painterResource(MageIcons.Multiply),
                    contentDescription = stringResource(R.string.more_offline_cancel),
                )
            }
            IconButton(onClick = onDelete, enabled = enabled) {
                Icon(
                    painter = painterResource(MageIcons.Trash),
                    contentDescription = stringResource(R.string.more_offline_delete),
                    tint = MaterialTheme.colorScheme.error,
                )
            }
        }
    }
}

/**
 * 新建离线任务：填 source 与保存目录（默认 /，可直接输入或浏览网盘目录选择）。
 * 目录浏览时不叠第二个对话框：本 composable 保持状态，只切换当前绘制的对话框，
 * 这样返回后链接与目录都还在。
 */
@Composable
private fun NewOfflineDialog(
    api: BngApi,
    onDismiss: () -> Unit,
    onAdded: () -> Unit,
) {
    val context = LocalContext.current
    val resources = LocalResources.current
    val scope = rememberCoroutineScope()
    var source by rememberSaveable { mutableStateOf("") }
    var dir by rememberSaveable { mutableStateOf("/") }
    var adding by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    var picking by remember { mutableStateOf(false) }

    fun submit() {
        if (adding) return
        val trimmed = source.trim()
        if (trimmed.isEmpty()) {
            error = resources.getString(R.string.more_offline_source_required)
            return
        }
        val target = normalizeRemoteDir(dir)
        error = null
        adding = true
        scope.launch {
            try {
                api.addOffline(trimmed, target)
                adding = false
                onAdded()
            } catch (e: CancellationException) {
                adding = false
                throw e
            } catch (e: Exception) {
                adding = false
                error = apiErrorText(context, e)
            }
        }
    }

    if (picking) {
        RemoteDirPickerDialog(
            api = api,
            initialDir = normalizeRemoteDir(dir),
            title = stringResource(R.string.more_offline_dir_pick_title),
            confirmLabel = stringResource(R.string.more_offline_dir_pick_confirm),
            onPick = { picked ->
                dir = picked
                picking = false
            },
            onDismiss = { picking = false },
        )
    } else {
        ExpressiveDialog(
            onDismissRequest = { if (!adding) onDismiss() },
            title = { Text(stringResource(R.string.more_offline_new_title)) },
            text = {
                val errorMessage = error.orEmpty()
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    OutlinedTextField(
                        value = source,
                        onValueChange = {
                            source = it
                            error = null
                        },
                        modifier = Modifier.fillMaxWidth(),
                        enabled = !adding,
                        singleLine = true,
                        label = { Text(stringResource(R.string.more_offline_source_label)) },
                        placeholder = { Text(stringResource(R.string.more_offline_source_hint)) },
                        isError = errorMessage.isNotEmpty(),
                        supportingText = if (errorMessage.isNotEmpty()) {
                            { Text(errorMessage) }
                        } else {
                            null
                        },
                    )
                    OutlinedTextField(
                        value = dir,
                        onValueChange = { dir = it },
                        modifier = Modifier.fillMaxWidth(),
                        enabled = !adding,
                        singleLine = true,
                        label = { Text(stringResource(R.string.more_offline_dir_label)) },
                        placeholder = { Text(stringResource(R.string.more_offline_dir_hint)) },
                    )
                    TextButton(
                        onClick = { picking = true },
                        enabled = !adding,
                    ) {
                        Icon(
                            painter = painterResource(MageIcons.FolderOpen),
                            contentDescription = null,
                            modifier = Modifier.size(18.dp),
                        )
                        Spacer(Modifier.width(6.dp))
                        Text(text = stringResource(R.string.more_offline_browse))
                    }
                }
            },
            confirmButton = {
                TextButton(
                    onClick = { submit() },
                    enabled = !adding,
                ) {
                    if (adding) {
                        LoadingIndicator(modifier = Modifier.size(18.dp))
                    } else {
                        Text(text = stringResource(R.string.more_offline_add))
                    }
                }
            },
            dismissButton = {
                TextButton(
                    onClick = onDismiss,
                    enabled = !adding,
                ) {
                    Text(text = stringResource(R.string.action_cancel))
                }
            },
        )
    }
}

// --- 共用的小组件与辅助 -----------------------------------------------------

@Composable
private fun LoadingBox() {
    Box(
        modifier = Modifier.fillMaxSize(),
        contentAlignment = Alignment.Center,
    ) {
        LoadingIndicator()
    }
}

/** A refresher-failed message inside a list that already has rows. */
@Composable
private fun LoadErrorBanner(message: String, onRetry: () -> Unit) {
    TonalCard(
        modifier = Modifier.fillMaxWidth(),
        containerColor = MaterialTheme.colorScheme.errorContainer,
        contentColor = MaterialTheme.colorScheme.onErrorContainer,
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(start = 16.dp, end = 8.dp, top = 8.dp, bottom = 8.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Icon(
                painter = painterResource(MageIcons.ExclamationCircle),
                contentDescription = null,
                modifier = Modifier.size(20.dp),
            )
            Spacer(Modifier.width(8.dp))
            Text(
                text = message,
                style = MaterialTheme.typography.bodySmall,
                modifier = Modifier.weight(1f),
            )
            TextButton(
                onClick = onRetry,
                colors = ButtonDefaults.textButtonColors(
                    contentColor = MaterialTheme.colorScheme.onErrorContainer,
                ),
            ) {
                Text(text = stringResource(R.string.more_retry))
            }
        }
    }
}

/** Small status pill (有效 / 已失效) on a share card. */
@Composable
private fun StatusPill(text: String, expired: Boolean) {
    val container = if (expired) {
        MaterialTheme.colorScheme.errorContainer
    } else {
        MaterialTheme.colorScheme.secondaryContainer
    }
    val content = if (expired) {
        MaterialTheme.colorScheme.onErrorContainer
    } else {
        MaterialTheme.colorScheme.onSecondaryContainer
    }
    Surface(
        shape = CircleShape,
        color = container,
        contentColor = content,
    ) {
        Text(
            text = text,
            style = MaterialTheme.typography.labelMedium,
            maxLines = 1,
            modifier = Modifier.padding(horizontal = 10.dp, vertical = 4.dp),
        )
    }
}

/** The full share URL for a [ShareItem.link], which Go returns as a bare code. */
internal fun shareLinkText(link: String): String {
    val trimmed = link.trim()
    return when {
        trimmed.isEmpty() -> ""
        trimmed.startsWith("http://", ignoreCase = true) ||
            trimmed.startsWith("https://", ignoreCase = true) -> trimmed

        else -> "https://pan.baidu.com/s/$trimmed"
    }
}

/** Puts [text] on the clipboard; false when the clipboard service is missing. */
private fun copyLinkToClipboard(context: Context, label: String, text: String): Boolean {
    val manager = context.getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager
        ?: return false
    return runCatching {
        manager.setPrimaryClip(ClipData.newPlainText(label, text))
    }.isSuccess
}

/** An API failure's message for the user, with a fallback when it has none. */
internal fun apiErrorText(context: Context, error: Exception): String =
    error.message?.takeIf { it.isNotBlank() }
        ?: context.getString(R.string.more_error_unknown)
