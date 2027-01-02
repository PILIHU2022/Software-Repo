package com.pengstem.baidunetgo.ui.screens

import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.LinearOutSlowInEasing
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.OutlinedTextFieldDefaults
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.contentColorFor
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.pengstem.baidunetgo.R
import com.pengstem.baidunetgo.data.RunKind
import com.pengstem.baidunetgo.ui.AppFormat
import com.pengstem.baidunetgo.ui.AppUiState
import com.pengstem.baidunetgo.ui.components.EmptyState
import com.pengstem.baidunetgo.ui.components.TonalCard
import com.pengstem.baidunetgo.ui.icons.MageIcons
import com.pengstem.baidunetgo.ui.navigation.BaiduNetGoDestination
import com.pengstem.baidunetgo.ui.theme.ExpressiveMotion

/** One entry of 工具箱: a secondary destination with its resolved labels. */
private data class ToolboxEntry(
    val destination: BaiduNetGoDestination,
    val title: String,
    val description: String,
)

/** Short grid-card fade-in; cards are settled well before a second tap. */
private const val ToolboxEntranceDurationMillis = 140

/** The slight rise that turns the grid's fade into an entrance. */
private val ToolboxEntranceRise = 8.dp

/** Press feedback on a tool card or row: a small, quick scale-down. */
private const val ToolboxPressedScale = 0.97f

/**
 * 工具箱: the secondary features (备份, 查重, 分享, 回收站, 离线下载, 打开分享链接)
 * grouped behind one bottom-bar item. Cards are the default layout; the top
 * bar's toggle switches to a list, and a capsule search field filters either
 * layout by name and summary. Tapping a card (or a row) opens the feature.
 *
 * At the top, a compact card shows the real automatic-backup state (configured
 * folders and selected albums, whether the switches schedule anything, and the
 * live run or last result) and opens 备份 directly.
 *
 * The layout toggle and the query live in the shell, because the toggle sits
 * in the top app bar and both must survive the page being swapped for the
 * feature opened from it; the only local state is the one-shot grid entrance
 * bookkeeping below.
 */
@Composable
fun ToolboxScreen(
    state: AppUiState,
    listLayout: Boolean,
    query: String,
    onQueryChange: (String) -> Unit,
    onOpen: (BaiduNetGoDestination) -> Unit,
    modifier: Modifier = Modifier,
) {
    // The secondary features (the destinations the bar hides in favour of
    // 工具箱), in the enum's order.
    val entries = BaiduNetGoDestination.entries
        .filter { !it.inBottomBar }
        .map { destination ->
            ToolboxEntry(
                destination = destination,
                title = stringResource(destination.labelRes),
                description = stringResource(destination.descriptionRes ?: destination.labelRes),
            )
        }
    val trimmed = query.trim()
    val visible = if (trimmed.isEmpty()) {
        entries
    } else {
        entries.filter { entry ->
            entry.title.contains(trimmed, ignoreCase = true) ||
                entry.description.contains(trimmed, ignoreCase = true)
        }
    }
    // Grid cards animate in only the first time they appear in this page
    // instance, so typing a query or flipping to the list never replays the
    // entrance for every card at once. The set lives here (not in the shell)
    // because it only guards this grid's one-shot entrance.
    val shownGridTools = remember { mutableStateListOf<String>() }

    Column(modifier = modifier.fillMaxSize()) {
        AutoBackupStatusCard(
            state = state,
            onOpenBackup = { onOpen(BaiduNetGoDestination.Backup) },
            modifier = Modifier
                .fillMaxWidth()
                .padding(start = 16.dp, end = 16.dp, top = 8.dp),
        )
        ToolboxSearchField(query = query, onQueryChange = onQueryChange)
        if (visible.isEmpty()) {
            EmptyState(
                icon = MageIcons.Search,
                title = stringResource(R.string.toolbox_search_empty),
                hint = stringResource(R.string.toolbox_search_empty_hint),
            )
        } else if (listLayout) {
            LazyColumn(
                modifier = Modifier
                    .fillMaxWidth()
                    .weight(1f),
                contentPadding = PaddingValues(horizontal = 16.dp, vertical = 8.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                items(items = visible, key = { it.destination.name }) { entry ->
                    ToolboxRow(entry = entry, onClick = { onOpen(entry.destination) })
                }
            }
        } else {
            LazyVerticalGrid(
                columns = GridCells.Fixed(2),
                modifier = Modifier
                    .fillMaxWidth()
                    .weight(1f),
                contentPadding = PaddingValues(horizontal = 16.dp, vertical = 8.dp),
                horizontalArrangement = Arrangement.spacedBy(12.dp),
                verticalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                items(
                    items = visible,
                    key = { it.destination.name },
                ) { entry ->
                    ToolboxCard(
                        entry = entry,
                        animateEntrance = entry.destination.name !in shownGridTools,
                        onEntranceStarted = { shownGridTools.add(entry.destination.name) },
                        onClick = { onOpen(entry.destination) },
                    )
                }
            }
        }
    }
}

/**
 * The real state of automatic backup, not a promotional teaser: how many
 * folders and selected albums are configured, whether the automatic switches
 * actually have a schedule (interval > 0), and either the live run or the most
 * recent result. The 进入备份 button opens the 备份 destination.
 */
@Composable
private fun AutoBackupStatusCard(
    state: AppUiState,
    onOpenBackup: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val settings = state.settings
    val folderCount = settings.folders.size
    val albumCount = settings.selectedAlbums.size
    val autoSwitchOn = settings.autoFolder || settings.autoAlbum
    // 仅手动 (interval == 0) creates no periodic work even with a switch on,
    // so the pill must not claim the automatic backup is running on a schedule.
    val autoActive = autoSwitchOn && settings.intervalMinutes > 0
    val autoState = when {
        !autoSwitchOn -> "已关闭"
        settings.intervalMinutes <= 0 -> "仅手动"
        settings.autoFolder && settings.autoAlbum -> "已开启"
        settings.autoFolder -> "仅${stringResource(R.string.files_folder)}"
        else -> "仅${stringResource(R.string.transfer_source_album)}"
    }
    val autoContainer = when {
        autoActive -> MaterialTheme.colorScheme.primaryContainer
        autoSwitchOn -> MaterialTheme.colorScheme.secondaryContainer
        else -> MaterialTheme.colorScheme.surfaceContainerHigh
    }
    val autoContent = when {
        autoActive -> MaterialTheme.colorScheme.onPrimaryContainer
        autoSwitchOn -> MaterialTheme.colorScheme.onSecondaryContainer
        else -> MaterialTheme.colorScheme.onSurfaceVariant
    }
    val running = state.folderRun ?: state.albumRun
    val latestResult = listOfNotNull(state.lastFolderResult, state.lastAlbumResult)
        .maxByOrNull { it.finishedAt }
    val statusLine = when {
        running != null -> {
            val runningLabel = if (running.kind == RunKind.Folder) {
                stringResource(R.string.backup_running)
            } else {
                stringResource(R.string.album_running)
            }
            "$runningLabel · ${running.label}"
        }
        latestResult != null ->
            "${stringResource(R.string.backup_last_result)} · ${AppFormat.time(latestResult.finishedAt)}"
        else -> "尚未运行备份"
    }
    val statusDetail = when {
        running != null -> buildList {
            add(AppFormat.percent(running.percent))
            // Aggregate upload speed of the run's uploading files, when Go (or
            // the per-file fallback) reports one.
            if (running.bytesPerSecond > 0L) {
                add(
                    stringResource(
                        R.string.backup_upload_speed,
                        AppFormat.speed(running.bytesPerSecond),
                    ),
                )
            }
            add(
                stringResource(
                    R.string.backup_progress_counts,
                    running.uploaded,
                    running.skipped,
                    running.failed,
                ),
            )
        }.joinToString(" · ")
        latestResult != null -> stringResource(
            R.string.backup_progress_counts,
            latestResult.uploaded,
            latestResult.skipped,
            latestResult.failed,
        )
        else -> null
    }

    TonalCard(modifier = modifier.fillMaxWidth()) {
        Column(
            modifier = Modifier.padding(16.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                Surface(
                    shape = CircleShape,
                    color = MaterialTheme.colorScheme.primaryContainer,
                    contentColor = MaterialTheme.colorScheme.onPrimaryContainer,
                ) {
                    Box(modifier = Modifier.size(40.dp), contentAlignment = Alignment.Center) {
                        Icon(
                            painter = painterResource(MageIcons.Refresh),
                            contentDescription = null,
                            modifier = Modifier.size(22.dp),
                        )
                    }
                }
                Column(
                    modifier = Modifier.weight(1f),
                    verticalArrangement = Arrangement.spacedBy(2.dp),
                ) {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        Text(
                            text = stringResource(R.string.backup_auto),
                            style = MaterialTheme.typography.titleMedium,
                        )
                        ToolboxStatusPill(
                            text = autoState,
                            containerColor = autoContainer,
                            contentColor = autoContent,
                        )
                    }
                    Text(
                        text = "${stringResource(R.string.files_folder)} $folderCount · " +
                            "${stringResource(R.string.transfer_source_album)} $albumCount",
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                }
                FilledTonalButton(
                    onClick = onOpenBackup,
                    contentPadding = PaddingValues(horizontal = 12.dp, vertical = 8.dp),
                ) {
                    Text("进入备份")
                }
            }
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                Icon(
                    painter = painterResource(if (running != null) MageIcons.Refresh else MageIcons.Clock),
                    contentDescription = null,
                    tint = MaterialTheme.colorScheme.onSurfaceVariant,
                    modifier = Modifier.size(18.dp),
                )
                Column(
                    modifier = Modifier.weight(1f),
                    verticalArrangement = Arrangement.spacedBy(1.dp),
                ) {
                    Text(
                        text = statusLine,
                        style = MaterialTheme.typography.bodyMedium,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                    if (statusDetail != null) {
                        Text(
                            text = statusDetail,
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                }
            }
        }
    }
}

@Composable
private fun ToolboxStatusPill(
    text: String,
    containerColor: Color,
    contentColor: Color,
) {
    Surface(
        shape = CircleShape,
        color = containerColor,
        contentColor = contentColor,
    ) {
        Text(
            text = text,
            style = MaterialTheme.typography.labelSmall,
            modifier = Modifier.padding(horizontal = 8.dp, vertical = 3.dp),
        )
    }
}

/** The capsule search field above the tools, matching the 文件 capsule. */
@Composable
private fun ToolboxSearchField(
    query: String,
    onQueryChange: (String) -> Unit,
) {
    OutlinedTextField(
        value = query,
        onValueChange = onQueryChange,
        singleLine = true,
        shape = CircleShape,
        placeholder = {
            Text(
                text = stringResource(R.string.toolbox_search_hint),
                style = MaterialTheme.typography.bodyLarge,
            )
        },
        leadingIcon = {
            Icon(
                painter = painterResource(MageIcons.Search),
                contentDescription = null,
                tint = MaterialTheme.colorScheme.onSurfaceVariant,
            )
        },
        trailingIcon = {
            if (query.isNotEmpty()) {
                IconButton(onClick = { onQueryChange("") }) {
                    Icon(
                        painter = painterResource(MageIcons.Multiply),
                        contentDescription = stringResource(R.string.action_close),
                    )
                }
            }
        },
        keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search),
        colors = OutlinedTextFieldDefaults.colors(
            focusedContainerColor = MaterialTheme.colorScheme.surfaceBright,
            unfocusedContainerColor = MaterialTheme.colorScheme.surfaceBright,
            disabledContainerColor = MaterialTheme.colorScheme.surfaceBright,
            focusedBorderColor = MaterialTheme.colorScheme.primary,
            unfocusedBorderColor = Color.Transparent,
        ),
        modifier = Modifier
            .fillMaxWidth()
            .padding(start = 16.dp, end = 16.dp, top = 8.dp, bottom = 8.dp),
    )
}

/** The default card layout: a tonal card per tool, two to a row. */
@Composable
private fun ToolboxCard(
    entry: ToolboxEntry,
    animateEntrance: Boolean,
    onEntranceStarted: () -> Unit,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
) {
    ToolboxPressableCard(
        onClick = onClick,
        modifier = modifier.fillMaxWidth(),
        animateEntrance = animateEntrance,
        onEntranceStarted = onEntranceStarted,
    ) {
        Column(
            modifier = Modifier.padding(16.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            ToolboxIcon(destination = entry.destination, size = 44.dp)
            Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Text(entry.title, style = MaterialTheme.typography.titleMedium)
                Text(
                    text = entry.description,
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    maxLines = 3,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
    }
}

/** The list layout: one tonal row per tool, icon, title and summary, chevron. */
@Composable
private fun ToolboxRow(
    entry: ToolboxEntry,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
) {
    ToolboxPressableCard(
        onClick = onClick,
        modifier = modifier.fillMaxWidth(),
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 16.dp, vertical = 14.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            ToolboxIcon(destination = entry.destination, size = 40.dp)
            Column(
                modifier = Modifier.weight(1f),
                verticalArrangement = Arrangement.spacedBy(2.dp),
            ) {
                Text(entry.title, style = MaterialTheme.typography.titleMedium)
                Text(
                    text = entry.description,
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                )
            }
            Icon(
                painter = painterResource(MageIcons.ChevronRight),
                contentDescription = null,
                tint = MaterialTheme.colorScheme.onSurfaceVariant,
            )
        }
    }
}

/**
 * The clickable tonal card shared by the grid card and the list row: the same
 * `surfaceBright` + `shapes.large` as [TonalCard], but with the interaction
 * source exposed so a press can give a small spatial scale-down.
 *
 * [TonalCard] hides its `MutableInteractionSource` (the clickable `Card`
 * overload owns the default one), so a press cannot be observed through it.
 * Passing our own source to that same overload keeps the default Material
 * ripple, button role and click behavior unchanged; a single `graphicsLayer`
 * owns both the press scale and the optional first-appearance entrance, and
 * the animated values are read in the layer block, so neither animation
 * recomposes the card while it runs.
 *
 * [animateEntrance] is only true the first time a grid card appears; rows pass
 * the default false and start fully visible. The caller marks the card as
 * shown through [onEntranceStarted] before the animation starts, so a query
 * change or a grid -> list -> grid flip never replays the whole entrance.
 */
@Composable
private fun ToolboxPressableCard(
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    animateEntrance: Boolean = false,
    onEntranceStarted: () -> Unit = {},
    content: @Composable ColumnScope.() -> Unit,
) {
    val cardShape = MaterialTheme.shapes.large
    val interactionSource = remember { MutableInteractionSource() }
    val pressed = interactionSource.collectIsPressedAsState()
    val pressScale = animateFloatAsState(
        targetValue = if (pressed.value) ToolboxPressedScale else 1f,
        animationSpec = ExpressiveMotion.fastSpatial(),
        label = "toolboxPressScale",
    )
    // 0 until the one-shot grid entrance runs; 1 for rows and cards already
    // shown. A finite tween, so Compose's MotionDurationScale (the system
    // animator duration scale) can shorten or skip it.
    val entrance = remember { Animatable(if (animateEntrance) 0f else 1f) }
    LaunchedEffect(Unit) {
        if (animateEntrance) {
            onEntranceStarted()
            entrance.animateTo(
                targetValue = 1f,
                animationSpec = tween(
                    durationMillis = ToolboxEntranceDurationMillis,
                    easing = LinearOutSlowInEasing,
                ),
            )
        }
    }
    val containerColor = MaterialTheme.colorScheme.surfaceBright
    Card(
        onClick = onClick,
        modifier = modifier.graphicsLayer {
            val enter = entrance.value
            alpha = enter
            translationY = (1f - enter) * ToolboxEntranceRise.toPx()
            scaleX = pressScale.value
            scaleY = pressScale.value
        },
        shape = cardShape,
        colors = CardDefaults.cardColors(
            containerColor = containerColor,
            contentColor = contentColorFor(containerColor),
        ),
        interactionSource = interactionSource,
    ) {
        Column(content = content)
    }
}

/** The tool's glyph in a tonal circle, as the expressive list rows draw icons. */
@Composable
private fun ToolboxIcon(
    destination: BaiduNetGoDestination,
    size: Dp,
) {
    Surface(
        shape = CircleShape,
        color = MaterialTheme.colorScheme.primaryContainer,
        contentColor = MaterialTheme.colorScheme.onPrimaryContainer,
    ) {
        Box(modifier = Modifier.size(size), contentAlignment = Alignment.Center) {
            Icon(
                painter = painterResource(destination.icon),
                contentDescription = null,
                modifier = Modifier.size(size / 2),
            )
        }
    }
}
