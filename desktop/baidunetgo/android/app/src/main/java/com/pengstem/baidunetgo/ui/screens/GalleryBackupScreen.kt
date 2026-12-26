package com.pengstem.baidunetgo.ui.screens

import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBars
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.GridItemSpan
import androidx.compose.foundation.lazy.grid.LazyGridItemScope
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.BottomSheetDefaults
import androidx.compose.material3.Button
import androidx.compose.material3.Checkbox
import androidx.compose.material3.CheckboxDefaults
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import coil3.compose.AsyncImage
import com.pengstem.baidunetgo.ui.icons.MageIcons
import kotlinx.coroutines.launch
import com.pengstem.baidunetgo.R
import com.pengstem.baidunetgo.data.MediaPermissions
import com.pengstem.baidunetgo.data.RunKind
import com.pengstem.baidunetgo.data.albumDestination
import com.pengstem.baidunetgo.data.anyAlbumEncrypted
import com.pengstem.baidunetgo.data.encryptsAlbum
import com.pengstem.baidunetgo.ui.AppFormat
import com.pengstem.baidunetgo.ui.AlbumUi
import com.pengstem.baidunetgo.ui.AppUiState
import com.pengstem.baidunetgo.ui.AppViewModel
import com.pengstem.baidunetgo.ui.BackupEncryptRow
import com.pengstem.baidunetgo.ui.galleryEncryptRows
import com.pengstem.baidunetgo.ui.components.DestDialog
import com.pengstem.baidunetgo.ui.components.EmptyState
import com.pengstem.baidunetgo.ui.components.EncryptScopeDialog
import com.pengstem.baidunetgo.ui.components.EncryptScopeItem
import com.pengstem.baidunetgo.ui.components.ExpressiveSegmentedRow
import com.pengstem.baidunetgo.ui.components.IntervalDialog
import com.pengstem.baidunetgo.ui.components.LastResultCard
import com.pengstem.baidunetgo.ui.components.PassphraseDialog
import com.pengstem.baidunetgo.ui.components.RunProgressCard
import com.pengstem.baidunetgo.ui.components.SegmentedActionRow
import com.pengstem.baidunetgo.ui.components.SegmentedGroup
import com.pengstem.baidunetgo.ui.components.SegmentedSwitchRow
import com.pengstem.baidunetgo.ui.components.TonalCard
import com.pengstem.baidunetgo.ui.components.intervalLabel
import com.pengstem.baidunetgo.ui.theme.ExpressiveMotion

/** Expressive spring enter/placement/exit animation for an album tile. */
private fun LazyGridItemScope.albumItemModifier(): Modifier = Modifier.animateItem(
    fadeInSpec = ExpressiveMotion.defaultEffects(),
    placementSpec = ExpressiveMotion.defaultSpatial(),
    fadeOutSpec = ExpressiveMotion.fastEffects(),
)

/**
 * 相册备份: album grid from MediaStore (Coil thumbnails), per-album checkboxes,
 * WiFi/encryption switches and run controls.
 *
 * The media permission is requested lazily from the explanatory card, never on
 * entering the screen.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun GalleryBackupScreen(
    state: AppUiState,
    vm: AppViewModel,
    modifier: Modifier = Modifier,
) {
    val settings = state.settings
    val albumRun = state.albumRun
    val lastAlbumResult = state.lastAlbumResult
    var showPassphraseDialog by rememberSaveable { mutableStateOf(false) }
    var showIntervalDialog by rememberSaveable { mutableStateOf(false) }
    var showAlbumPicker by rememberSaveable { mutableStateOf(false) }
    var showScopeDialog by rememberSaveable { mutableStateOf(false) }
    var showDestDialog by rememberSaveable { mutableStateOf(false) }
    val permissionLauncher = rememberLauncherForActivityResult(
        ActivityResultContracts.RequestMultiplePermissions(),
    ) { grants -> vm.onMediaPermissionResult(grants.values.any { it }) }

    // 加密范围 covers the albums that will actually be backed up: null = all of
    // them, otherwise the stored bucket ids intersected with the selection.
    val backupAlbums = state.albums.filter { it.selected }
    val albumScope = settings.encryptedAlbums
    val scopeAlbumIds = if (albumScope == null) {
        backupAlbums.map { it.album.bucketId }.toSet()
    } else {
        backupAlbums.map { it.album.bucketId }.filter { it in albumScope }.toSet()
    }
    val albumScopeValue = when {
        albumScope == null -> stringResource(R.string.encrypt_scope_all, backupAlbums.size)
        scopeAlbumIds.isEmpty() -> stringResource(R.string.encrypt_scope_none)
        else -> stringResource(R.string.encrypt_scope_partial, scopeAlbumIds.size, backupAlbums.size)
    }
    // 加密相册 off hides both rows; with it on, the 加密密码 row only shows for
    // a mode that uses a password (the album screen shares the folder mode).
    val encryptRows = galleryEncryptRows(
        albumEncrypt = settings.albumEncrypt,
        mode = settings.encryptMode,
    )

    PullToRefreshBox(
        isRefreshing = state.albumsLoading,
        onRefresh = {
            if (state.albumPermission) vm.refreshAlbums() else permissionLauncher.launch(MediaPermissions.required())
        },
        modifier = modifier.fillMaxSize(),
    ) {
        LazyVerticalGrid(
            columns = GridCells.Adaptive(minSize = 168.dp),
            modifier = Modifier.fillMaxSize(),
            contentPadding = PaddingValues(16.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
            horizontalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            item(key = "switches", span = { GridItemSpan(maxLineSpan) }) {
                SegmentedGroup(title = stringResource(R.string.album_section_settings)) {
                    item(key = "auto") {
                        SegmentedSwitchRow(
                            title = stringResource(R.string.album_auto),
                            description = stringResource(R.string.album_auto_desc),
                            checked = settings.autoAlbum,
                            onCheckedChange = vm::setAlbumAuto,
                        )
                    }
                    item(key = "dest") {
                        SegmentedActionRow(
                            title = stringResource(R.string.backup_album_dest),
                            description = stringResource(R.string.backup_album_dest_desc),
                            leading = MageIcons.Folder,
                            value = settings.albumDestination(),
                            onClick = { showDestDialog = true },
                        )
                    }
                    item(key = "wifi") {
                        SegmentedSwitchRow(
                            title = stringResource(R.string.album_wifi),
                            description = stringResource(R.string.album_wifi_desc),
                            leading = MageIcons.Wifi,
                            checked = settings.wifiOnly,
                            onCheckedChange = vm::setWifiOnly,
                        )
                    }
                    item(key = "encrypt") {
                        SegmentedSwitchRow(
                            title = stringResource(R.string.album_encrypt),
                            description = stringResource(R.string.album_encrypt_desc),
                            checked = settings.albumEncrypt,
                            onCheckedChange = vm::setAlbumEncrypt,
                        )
                    }
                    if (BackupEncryptRow.Scope in encryptRows) {
                        item(key = "scope") {
                            SegmentedActionRow(
                                title = stringResource(R.string.encrypt_scope),
                                description = stringResource(R.string.encrypt_scope_desc),
                                leading = MageIcons.Lock,
                                value = albumScopeValue,
                                onClick = { showScopeDialog = true },
                            )
                        }
                    }
                    item(key = "interval") {
                        SegmentedActionRow(
                            title = stringResource(R.string.backup_interval),
                            description = stringResource(R.string.backup_interval_desc),
                            leading = MageIcons.Clock,
                            value = intervalLabel(settings.intervalMinutes),
                            onClick = { showIntervalDialog = true },
                        )
                    }
                    if (BackupEncryptRow.Passphrase in encryptRows) {
                        item(key = "passphrase") {
                            SegmentedActionRow(
                                title = stringResource(R.string.backup_passphrase),
                                description = stringResource(R.string.backup_passphrase_desc),
                                leading = MageIcons.Lock,
                                value = stringResource(
                                    if (state.passphraseSet) R.string.backup_passphrase_set
                                    else R.string.backup_passphrase_unset,
                                ),
                                onClick = { showPassphraseDialog = true },
                            )
                        }
                    }
                }
            }

            if (state.backupAutoBlocked.isNotEmpty()) {
                item(key = "auto-blocked", span = { GridItemSpan(maxLineSpan) }) {
                    Text(
                        text = stringResource(autoBlockedTextRes(state.backupAutoBlocked)),
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.error,
                        modifier = Modifier.padding(horizontal = 4.dp),
                    )
                }
            }

            if (settings.autoAlbum && settings.intervalMinutes == 0) {
                item(key = "interval-hint", span = { GridItemSpan(maxLineSpan) }) {
                    Text(
                        text = stringResource(R.string.backup_interval_manual_hint),
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.error,
                        modifier = Modifier.padding(horizontal = 4.dp),
                    )
                }
            }

            // 加密相册 is on and albums will be backed up, but none is in scope.
            if (settings.albumEncrypt && backupAlbums.isNotEmpty() && !settings.anyAlbumEncrypted()) {
                item(key = "encrypt-scope-hint", span = { GridItemSpan(maxLineSpan) }) {
                    Text(
                        text = stringResource(R.string.encrypt_scope_none_hint_album),
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.error,
                        modifier = Modifier.padding(horizontal = 4.dp),
                    )
                }
            }

            if (!state.albumPermission) {
                item(key = "permission", span = { GridItemSpan(maxLineSpan) }) {
                    PermissionCard(onGrant = { permissionLauncher.launch(MediaPermissions.required()) })
                }
            }

            if (state.albumPermission) {
                item(key = "summary", span = { GridItemSpan(maxLineSpan) }) {
                    TonalCard {
                        Column(
                            modifier = Modifier.padding(16.dp),
                            verticalArrangement = Arrangement.spacedBy(12.dp),
                        ) {
                            Text(
                                text = stringResource(
                                    R.string.album_selected_count,
                                    state.selectedAlbumCount,
                                    state.albums.size,
                                ),
                                style = MaterialTheme.typography.titleMedium,
                            )
                            if (state.selectedAlbumCount == 0) {
                                Text(
                                    text = stringResource(R.string.album_none_selected),
                                    style = MaterialTheme.typography.bodySmall,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                                )
                            }
                            Button(onClick = { showAlbumPicker = true }) {
                                Icon(
                                    painter = painterResource(MageIcons.Image),
                                    contentDescription = null,
                                    modifier = Modifier.size(18.dp),
                                )
                                Spacer(Modifier.width(8.dp))
                                Text(stringResource(R.string.album_choose))
                            }
                        }
                    }
                }

                if (state.albumsLoading) {
                    item(key = "scanning", span = { GridItemSpan(maxLineSpan) }) {
                        Text(
                            text = stringResource(R.string.album_scanning),
                            style = MaterialTheme.typography.bodyMedium,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                            modifier = Modifier.padding(8.dp),
                        )
                    }
                } else if (state.albums.isEmpty()) {
                    item(key = "empty", span = { GridItemSpan(maxLineSpan) }) {
                        EmptyState(
                            icon = MageIcons.Image,
                            title = stringResource(R.string.album_empty),
                            hint = stringResource(R.string.album_empty_hint),
                        )
                    }
                }

                item(key = "run", span = { GridItemSpan(maxLineSpan) }) {
                    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                        AnimatedVisibility(visible = albumRun != null) {
                            albumRun?.let { run ->
                                RunProgressCard(
                                    snapshot = run,
                                    kindLabel = stringResource(R.string.album_running_album, run.label),
                                    onCancel = { vm.cancelRun(RunKind.Album) },
                                )
                            }
                        }
                        if (lastAlbumResult != null) {
                            LastResultCard(result = lastAlbumResult)
                        }
                        TonalCard {
                            Column(
                                modifier = Modifier.padding(16.dp),
                                verticalArrangement = Arrangement.spacedBy(12.dp),
                            ) {
                                Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                                    Button(
                                        onClick = vm::startAlbumBackup,
                                        enabled = !state.running,
                                    ) {
                                        Icon(
                                            painter = painterResource(MageIcons.BoxUpload),
                                            contentDescription = null,
                                            modifier = Modifier.size(18.dp),
                                        )
                                        Spacer(Modifier.width(8.dp))
                                        Text(stringResource(R.string.album_run_now))
                                    }
                                    if (albumRun != null) {
                                        OutlinedButton(onClick = { vm.cancelRun(RunKind.Album) }) {
                                            Text(stringResource(R.string.backup_cancel))
                                        }
                                    }
                                }
                                Text(
                                    text = stringResource(R.string.album_select_hint),
                                    style = MaterialTheme.typography.bodySmall,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                                )
                            }
                        }
                    }
                }
            }
        }
    }

    if (showAlbumPicker) {
        val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
        val scope = rememberCoroutineScope()
        val density = LocalDensity.current
        val statusBarTopPx = WindowInsets.statusBars.getTop(density)
        val screenH = LocalConfiguration.current.screenHeightDp.dp
        val maxSheetHeight = minOf(
            screenH * 0.78f,
            screenH - with(density) { statusBarTopPx.toDp() } - 12.dp,
        )
        ModalBottomSheet(
            onDismissRequest = { showAlbumPicker = false },
            sheetState = sheetState,
            dragHandle = { BottomSheetDefaults.DragHandle() },
        ) {
            var albumView by rememberSaveable { mutableStateOf(0) }
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .heightIn(max = maxSheetHeight)
                    .padding(horizontal = 16.dp),
                verticalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                    Text(
                        text = stringResource(R.string.album_choose_title),
                        style = MaterialTheme.typography.titleLarge,
                    )
                    Text(
                        text = stringResource(R.string.album_choose_desc),
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                }

                val allSelected = state.albums.isNotEmpty() && state.albums.all { it.selected }
                val noneSelected = state.albums.isNotEmpty() && state.albums.none { it.selected }
                val selectionIndex = when {
                    allSelected -> 0
                    noneSelected -> 1
                    else -> -1
                }
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    Text(
                        text = stringResource(
                            R.string.album_selected_count,
                            state.selectedAlbumCount,
                            state.albums.size,
                        ),
                        style = MaterialTheme.typography.labelLarge,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        modifier = Modifier.weight(1f),
                    )
                    ExpressiveSegmentedRow(
                        options = listOf(
                            stringResource(R.string.album_select_all),
                            stringResource(R.string.album_select_none),
                        ),
                        selectedIndex = selectionIndex,
                        onSelect = { index ->
                            if (index == 0) vm.selectAllAlbums() else vm.selectNoAlbums()
                        },
                        modifier = Modifier.width(180.dp),
                    )
                }

                ExpressiveSegmentedRow(
                    options = listOf(
                        stringResource(R.string.album_view_list),
                        stringResource(R.string.album_view_preview),
                    ),
                    selectedIndex = albumView,
                    onSelect = { albumView = it },
                    modifier = Modifier.fillMaxWidth(),
                )

                Box(modifier = Modifier.weight(1f, fill = false)) {
                    if (albumView == 0) {
                        LazyColumn(
                            modifier = Modifier.fillMaxWidth(),
                            verticalArrangement = Arrangement.spacedBy(4.dp),
                        ) {
                            state.albums.forEach { album ->
                                item(key = album.album.bucketId) {
                                    AlbumPickerRow(
                                        album = album,
                                        encrypted = album.selected &&
                                            settings.encryptsAlbum(album.album.bucketId),
                                        onToggle = { vm.toggleAlbum(album.album.bucketId) },
                                    )
                                }
                            }
                        }
                    } else {
                        LazyVerticalGrid(
                            columns = GridCells.Adaptive(150.dp),
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.spacedBy(12.dp),
                            verticalArrangement = Arrangement.spacedBy(12.dp),
                        ) {
                            items(items = state.albums, key = { it.album.bucketId }) { album ->
                                AlbumTile(
                                    modifier = albumItemModifier(),
                                    album = album,
                                    encrypted = album.selected &&
                                        settings.encryptsAlbum(album.album.bucketId),
                                    onToggle = { vm.toggleAlbum(album.album.bucketId) },
                                )
                            }
                        }
                    }
                }

                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.End,
                ) {
                    Button(
                        onClick = {
                            scope.launch { sheetState.hide() }.invokeOnCompletion {
                                if (!sheetState.isVisible) showAlbumPicker = false
                            }
                        },
                    ) {
                        Text(stringResource(R.string.album_sheet_done))
                    }
                }
            }
        }
    }

    if (showScopeDialog) {
        EncryptScopeDialog(
            title = stringResource(R.string.encrypt_scope_title_album),
            description = stringResource(R.string.encrypt_scope_desc),
            items = backupAlbums.map { entry ->
                EncryptScopeItem(
                    id = entry.album.bucketId.toString(),
                    label = entry.album.displayName,
                    subtitle = stringResource(
                        R.string.album_items,
                        entry.album.itemCount,
                        AppFormat.bytes(entry.album.sizeBytes),
                    ),
                )
            },
            selectedIds = scopeAlbumIds.map { it.toString() }.toSet(),
            emptyText = stringResource(R.string.encrypt_scope_empty_album),
            allLabel = stringResource(R.string.encrypt_scope_select_all),
            noneLabel = stringResource(R.string.encrypt_scope_select_none),
            doneLabel = stringResource(R.string.encrypt_scope_done),
            onToggle = { id -> id.toLongOrNull()?.let(vm::toggleAlbumEncryption) },
            onSelectAll = vm::selectAllAlbumEncryption,
            onSelectNone = vm::selectNoAlbumEncryption,
            onDismiss = { showScopeDialog = false },
        )
    }
    if (showIntervalDialog) {
        IntervalDialog(
            selected = settings.intervalMinutes,
            onSelect = vm::setInterval,
            onDismiss = { showIntervalDialog = false },
        )
    }
    if (showPassphraseDialog) {
        PassphraseDialog(
            title = stringResource(
                if (state.passphraseSet) R.string.passphrase_change_title
                else R.string.passphrase_set_title,
            ),
            warning = if (state.passphraseSet) stringResource(R.string.passphrase_change_warning) else null,
            onSave = vm::setPassphrase,
            onDismiss = { showPassphraseDialog = false },
        )
    }
    if (showDestDialog) {
        DestDialog(
            initial = settings.albumDestination(),
            title = stringResource(R.string.backup_album_dest),
            hint = stringResource(R.string.backup_album_dest_hint),
            onSave = { dir -> vm.setAlbumDest(dir) },
            // The default `albumDest` is `<dest>/相册`; only a directory the user
            // chose themselves can be put back to following 文件夹备份, so the
            // 跟随 button is offered only then.
            followLabel = if (settings.albumDest != null) {
                stringResource(R.string.backup_album_dest_follow)
            } else {
                null
            },
            onFollow = { vm.setAlbumDest(null) },
            onDismiss = { showDestDialog = false },
        )
    }
}

@Composable
private fun PermissionCard(onGrant: () -> Unit) {
    TonalCard(
        containerColor = MaterialTheme.colorScheme.primaryContainer,
        contentColor = MaterialTheme.colorScheme.onPrimaryContainer,
    ) {
        Column(
            modifier = Modifier.padding(20.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Icon(
                    painter = painterResource(MageIcons.Image),
                    contentDescription = null,
                    tint = MaterialTheme.colorScheme.onPrimaryContainer,
                )
                Spacer(Modifier.width(10.dp))
                Text(
                    text = stringResource(R.string.album_permission_title),
                    style = MaterialTheme.typography.titleMedium,
                    color = MaterialTheme.colorScheme.onPrimaryContainer,
                )
            }
            Text(
                text = stringResource(R.string.album_permission_desc),
                style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.onPrimaryContainer,
            )
            Button(onClick = onGrant) {
                Text(stringResource(R.string.album_permission_grant))
            }
        }
    }
}

/** "128 张照片 · 3 个视频" for the tile's second line. */
@Composable
private fun albumKindsText(media: com.pengstem.baidunetgo.data.MediaAlbum): String = buildList {
    if (media.imageCount > 0) add(stringResource(R.string.album_item_images, media.imageCount))
    if (media.videoCount > 0) add(stringResource(R.string.album_item_videos, media.videoCount))
}.joinToString(" · ")

/** One album row in the picker's list view: cover, name, counts and a checkbox. */
@Composable
private fun AlbumPickerRow(
    album: AlbumUi,
    encrypted: Boolean,
    onToggle: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val media = album.album
    Row(
        modifier = modifier
            .fillMaxWidth()
            .clip(MaterialTheme.shapes.medium)
            .clickable(onClick = onToggle)
            .padding(vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Box(
            modifier = Modifier
                .size(44.dp)
                .clip(RoundedCornerShape(12.dp))
                .background(MaterialTheme.colorScheme.surfaceVariant),
            contentAlignment = Alignment.Center,
        ) {
            if (media.coverUri != null) {
                AsyncImage(
                    model = media.coverUri,
                    contentDescription = media.displayName,
                    contentScale = ContentScale.Crop,
                    modifier = Modifier.fillMaxSize(),
                )
            } else {
                Icon(
                    painter = painterResource(MageIcons.Image),
                    contentDescription = null,
                    tint = MaterialTheme.colorScheme.onSurfaceVariant,
                    modifier = Modifier.size(22.dp),
                )
            }
        }
        Column(modifier = Modifier.weight(1f)) {
            Text(
                text = media.displayName,
                style = MaterialTheme.typography.titleSmall,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            Text(
                text = stringResource(
                    R.string.album_items,
                    media.itemCount,
                    AppFormat.bytes(media.sizeBytes),
                ),
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
            Text(
                text = albumKindsText(media),
                style = MaterialTheme.typography.labelSmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
        }
        if (encrypted) {
            Icon(
                painter = painterResource(MageIcons.Lock),
                contentDescription = null,
                tint = MaterialTheme.colorScheme.primary,
                modifier = Modifier.size(16.dp),
            )
        }
        Checkbox(
            checked = album.selected,
            onCheckedChange = { onToggle() },
        )
    }
}

/** One album tile in the grid: cover, checkbox, name, counts and last sync. */
@Composable
private fun AlbumTile(
    album: AlbumUi,
    encrypted: Boolean,
    onToggle: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val media = album.album
    val selected = album.selected
    val context = LocalContext.current
    val lastSync = album.status?.let { status ->
        if (status.lastBackupAt > 0L) {
            stringResource(R.string.album_last_sync, AppFormat.relativeTime(context, status.lastBackupAt))
        } else {
            stringResource(R.string.album_never_synced)
        }
    } ?: stringResource(R.string.album_never_synced)
    TonalCard(
        modifier = modifier.fillMaxWidth(),
        onClick = onToggle,
    ) {
        Column {
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .aspectRatio(1.1f)
                    .background(MaterialTheme.colorScheme.surfaceVariant),
            ) {
                if (media.coverUri != null) {
                    AsyncImage(
                        model = media.coverUri,
                        contentDescription = media.displayName,
                        contentScale = ContentScale.Crop,
                        modifier = Modifier.fillMaxSize(),
                    )
                } else {
                    Icon(
                        painter = painterResource(MageIcons.Image),
                        contentDescription = null,
                        tint = MaterialTheme.colorScheme.onSurfaceVariant,
                        modifier = Modifier
                            .align(Alignment.Center)
                            .size(40.dp),
                    )
                }
                Checkbox(
                    checked = selected,
                    onCheckedChange = { onToggle() },
                    modifier = Modifier
                        .align(Alignment.TopEnd)
                        .padding(6.dp)
                        .clip(CircleShape)
                        .background(MaterialTheme.colorScheme.surface.copy(alpha = 0.82f)),
                    colors = CheckboxDefaults.colors(
                        checkedColor = MaterialTheme.colorScheme.primary,
                    ),
                )
                Column(
                    modifier = Modifier
                        .align(Alignment.BottomStart)
                        .fillMaxWidth()
                        .background(Color.Black.copy(alpha = 0.42f))
                        .padding(horizontal = 10.dp, vertical = 6.dp),
                ) {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Text(
                            text = media.displayName,
                            style = MaterialTheme.typography.titleSmall,
                            color = Color.White,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                            modifier = Modifier.weight(1f),
                        )
                        if (encrypted) {
                            Spacer(Modifier.width(6.dp))
                            Icon(
                                painter = painterResource(MageIcons.Lock),
                                contentDescription = null,
                                tint = Color.White,
                                modifier = Modifier.size(14.dp),
                            )
                        }
                    }
                }
            }
            Column(modifier = Modifier.padding(horizontal = 10.dp, vertical = 8.dp)) {
                Text(
                    text = stringResource(
                        R.string.album_items,
                        media.itemCount,
                        AppFormat.bytes(media.sizeBytes),
                    ),
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
                Text(
                    text = albumKindsText(media),
                    style = MaterialTheme.typography.labelSmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
                Text(
                    text = lastSync,
                    style = MaterialTheme.typography.labelSmall,
                    color = if (album.status?.lastBackupAt?.let { it > 0 } == true) {
                        MaterialTheme.colorScheme.primary
                    } else {
                        MaterialTheme.colorScheme.onSurfaceVariant
                    },
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
    }
}
