package com.pengstem.baidunetgo.ui.components

import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.tween
import androidx.compose.foundation.layout.size
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.IconButtonDefaults
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.unit.dp
import com.pengstem.baidunetgo.R
import com.pengstem.baidunetgo.ui.FilesRefreshState
import com.pengstem.baidunetgo.ui.icons.MageIcons

/** Test tag of the refresh button; never shown to users or accessibility services. */
internal const val RefreshButtonTestTag = "filesRefreshButton"

/**
 * The refresh button of 文件's top bar, driven only by the real
 * [FilesRefreshState]:
 *
 *  - idle: a plain glyph button; tapping starts a refresh;
 *  - refreshing: the glyph turns one short 360° turn (a finite 500 ms tween
 *    while the real flag is true, not an endless spinner; it snaps back when
 *    the refresh ends), the button gets a tonal container and is disabled so a
 *    second tap cannot start another request;
 *  - loading: disabled while a folder is being read, so the initial read and a
 *    tap can never overlap.
 *
 * The rotation is read inside the graphics layer, so it never recomposes the
 * bar per frame, and Compose's MotionDurationScale follows the system animator
 * duration scale (with animations off it jumps to the end state). Nothing here
 * loops once the refresh finishes.
 */
@Composable
internal fun FilesRefreshButton(
    state: FilesRefreshState,
    onRefresh: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val refreshing = state == FilesRefreshState.Refreshing
    // One short turn when a refresh starts; the glyph snaps back when the real
    // refresh ends, so there is no reverse spin and no loop while idle. The
    // tween obeys Compose's MotionDurationScale (the system animator scale).
    val rotation = remember { Animatable(0f) }
    LaunchedEffect(refreshing) {
        if (refreshing) {
            rotation.snapTo(0f)
            rotation.animateTo(
                targetValue = 360f,
                animationSpec = tween(durationMillis = 500, easing = FastOutSlowInEasing),
            )
        } else {
            rotation.snapTo(0f)
        }
    }
    val refreshLabel = stringResource(R.string.files_refresh)
    val refreshingLabel = stringResource(R.string.files_refreshing)
    val container = if (refreshing) {
        MaterialTheme.colorScheme.secondaryContainer
    } else {
        Color.Transparent
    }
    val content = when (state) {
        FilesRefreshState.Refreshing -> MaterialTheme.colorScheme.onSecondaryContainer
        FilesRefreshState.Loading -> MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.38f)
        FilesRefreshState.Idle -> MaterialTheme.colorScheme.onSurfaceVariant
    }
    IconButton(
        onClick = { if (state == FilesRefreshState.Idle) onRefresh() },
        enabled = state == FilesRefreshState.Idle,
        modifier = modifier
            .testTag(RefreshButtonTestTag)
            .semantics {
                contentDescription = refreshLabel
                if (refreshing) stateDescription = refreshingLabel
            },
        colors = IconButtonDefaults.iconButtonColors(
            containerColor = container,
            contentColor = content,
            disabledContainerColor = container,
            disabledContentColor = content,
        ),
    ) {
        Icon(
            painter = painterResource(MageIcons.Refresh),
            contentDescription = null,
            modifier = Modifier
                .size(22.dp)
                .graphicsLayer { rotationZ = rotation.value },
        )
    }
}
