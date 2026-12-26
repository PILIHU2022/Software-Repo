package com.pengstem.baidunetgo.ui.components

import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.FabPosition
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.ScaffoldDefaults
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBarColors
import androidx.compose.material3.TopAppBarDefaults
import androidx.compose.material3.contentColorFor
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import com.pengstem.baidunetgo.ui.navigation.BaiduNetGoDestination
import com.pengstem.baidunetgo.ui.theme.ExpressiveMotion

/**
 * Test tag of the sliding selected pill. It only carries the pill's bounds for
 * layout tests; users or accessibility services never see it.
 */
internal const val NavigationIndicatorTestTag = "floatingNavigationIndicator"

/** The top-level destinations the floating bar shows, in their bar order. */
internal val bottomBarDestinations: List<BaiduNetGoDestination> =
    BaiduNetGoDestination.entries.filter { it.inBottomBar }

/**
 * The slot the bar highlights for [selected]: the secondary features belong to
 * 工具箱, so they light that item. 0 keeps the pill on the first item if a
 * caller ever passes a list without the selected destination.
 */
internal fun bottomBarSlot(
    selected: BaiduNetGoDestination,
    items: List<BaiduNetGoDestination>,
): Int = items.indexOf(selected.bottomBarItem).coerceAtLeast(0)

/**
 * Where the shared selected pill sits inside the bar (after its 6 dp inset):
 * the slot times one item plus one gap. Pure so the geometry can be checked
 * without rendering a screen. The offset is start-relative, not absolute:
 * `Modifier.offset` is RTL-aware and mirrors it automatically (the first item
 * anchors at the right there), so callers must not flip the sign themselves.
 */
internal fun navIndicatorOffset(
    slot: Float,
    itemWidth: Dp,
    gap: Dp,
): Dp = (itemWidth + gap) * slot

/**
 * Scaffold with the expressive surface: the page background is
 * `surfaceContainer` while cards are `surfaceBright`, and the top app bar uses
 * the same container color (KernelSU's `ExpressiveScaffold`).
 */
@Composable
fun ExpressiveScaffold(
    modifier: Modifier = Modifier,
    topBar: @Composable () -> Unit = {},
    bottomBar: @Composable () -> Unit = {},
    snackbarHost: @Composable () -> Unit = {},
    floatingActionButton: @Composable () -> Unit = {},
    floatingActionButtonPosition: FabPosition = FabPosition.End,
    containerColor: Color = MaterialTheme.colorScheme.surfaceContainer,
    contentColor: Color = contentColorFor(containerColor),
    contentWindowInsets: WindowInsets = ScaffoldDefaults.contentWindowInsets,
    content: @Composable (PaddingValues) -> Unit,
) {
    Scaffold(
        modifier = modifier,
        topBar = topBar,
        bottomBar = bottomBar,
        snackbarHost = snackbarHost,
        floatingActionButton = floatingActionButton,
        floatingActionButtonPosition = floatingActionButtonPosition,
        containerColor = containerColor,
        contentColor = contentColor,
        contentWindowInsets = contentWindowInsets,
        content = content,
    )
}

@Composable
fun expressiveTopAppBarColors(
    containerColor: Color = MaterialTheme.colorScheme.surfaceContainer,
    scrolledContainerColor: Color = containerColor,
): TopAppBarColors = TopAppBarDefaults.topAppBarColors(
    containerColor = containerColor,
    scrolledContainerColor = scrolledContainerColor,
)

/**
 * Floating expressive navigation bar: a rounded tonal pill that hovers above
 * the system navigation inset, with one shared tonal pill that slides behind
 * the selected item (icon + label) while the others stay quiet icon + label
 * items.
 *
 * This is the Material-mode look of KernelSU's bottom bar (a floating pill in
 * the same rounded/tonal language as `FloatingBottomBar`) without its Miuix
 * liquid-glass effects, which need dependencies this project does not have.
 *
 * Only the pill moves on a tab switch: its slot is an `animateFloatAsState`
 * read inside a layout-phase offset, so the icons and labels never relayout or
 * recompose per frame, and the fast spatial spring keeps the switch short and
 * follows the system animator duration scale through Compose's
 * `MotionDurationScale`.
 */
@Composable
fun FloatingNavigationBar(
    selected: BaiduNetGoDestination,
    onSelected: (BaiduNetGoDestination) -> Unit,
    modifier: Modifier = Modifier,
) {
    Box(
        modifier = modifier
            .fillMaxWidth()
            .windowInsetsPadding(WindowInsets.navigationBars)
            .padding(horizontal = 16.dp, vertical = 10.dp),
        contentAlignment = Alignment.Center,
    ) {
        Surface(
            shape = CircleShape,
            color = MaterialTheme.colorScheme.surfaceContainerHigh,
            contentColor = MaterialTheme.colorScheme.onSurface,
            shadowElevation = 8.dp,
        ) {
            BoxWithConstraints(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(6.dp),
            ) {
                val gap = 4.dp
                val items = bottomBarDestinations
                val itemWidth = if (items.isEmpty()) {
                    0.dp
                } else {
                    (maxWidth - gap * (items.size - 1)) / items.size
                }
                val selectedSlot = bottomBarSlot(selected, items)
                // The pill's slot; read inside the offset lambda below so the
                // slide does not recompose the bar on every animation frame.
                val slot = animateFloatAsState(
                    targetValue = selectedSlot.toFloat(),
                    animationSpec = ExpressiveMotion.fastSpatial(),
                    label = "navIndicatorSlot",
                )
                Box(modifier = Modifier.fillMaxWidth()) {
                    // One shared pill behind the items, matching an item's
                    // bounds and sliding between slots; the items themselves
                    // keep their places and only animate their content color.
                    Box(modifier = Modifier.matchParentSize()) {
                        Box(
                            modifier = Modifier
                                .offset {
                                    IntOffset(
                                        navIndicatorOffset(slot.value, itemWidth, gap).roundToPx(),
                                        0,
                                    )
                                }
                                .width(itemWidth)
                                .fillMaxHeight()
                                .clip(CircleShape)
                                .background(MaterialTheme.colorScheme.secondaryContainer)
                                .testTag(NavigationIndicatorTestTag),
                        )
                    }
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.spacedBy(gap),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        items.forEach { destination ->
                            val active = destination == selected.bottomBarItem
                            val contentColor by animateColorAsState(
                                targetValue = if (active) {
                                    MaterialTheme.colorScheme.onSecondaryContainer
                                } else {
                                    MaterialTheme.colorScheme.onSurfaceVariant
                                },
                                animationSpec = ExpressiveMotion.fastSpatial(),
                                label = "navContent",
                            )
                            Column(
                                modifier = Modifier
                                    .weight(1f)
                                    .clip(CircleShape)
                                    .clickable { onSelected(destination) }
                                    .semantics {
                                        role = Role.Tab
                                        this.selected = active
                                    }
                                    .padding(vertical = 9.dp, horizontal = 4.dp),
                                horizontalAlignment = Alignment.CenterHorizontally,
                                verticalArrangement = Arrangement.spacedBy(2.dp),
                            ) {
                                Icon(
                                    painter = painterResource(destination.icon),
                                    contentDescription = null,
                                    tint = contentColor,
                                    modifier = Modifier.size(22.dp),
                                )
                                Text(
                                    text = stringResource(destination.labelRes),
                                    style = MaterialTheme.typography.labelSmall,
                                    color = contentColor,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                            }
                        }
                    }
                }
            }
        }
    }
}
