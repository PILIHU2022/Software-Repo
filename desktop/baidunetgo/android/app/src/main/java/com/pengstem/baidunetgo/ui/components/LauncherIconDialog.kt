package com.pengstem.baidunetgo.ui.components

import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.material3.ListItem
import androidx.compose.material3.ListItemDefaults
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.RadioButton
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.colorResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import com.pengstem.baidunetgo.R
import com.pengstem.baidunetgo.data.LauncherIcon
import com.pengstem.baidunetgo.data.LauncherIconArt

/**
 * 启动图标 picker: one row per [LauncherIcon] with its art as a rounded
 * thumbnail, the current one checked. Picking applies at once
 * ([com.pengstem.baidunetgo.ui.AppViewModel.setLauncherIcon]) and closes.
 *
 * The thumbnails render each choice's adaptive icon the way the launcher's
 * mask shows it ([LauncherIconArt]), so a row looks exactly like the icon it
 * switches to. The old full-bleed `_fg` bitmaps are not used here: they
 * still carry the white square that the adaptive icon's background now owns.
 */
@Composable
fun LauncherIconDialog(
    current: LauncherIcon,
    onSelect: (LauncherIcon) -> Unit,
    onDismiss: () -> Unit,
) {
    ExpressiveDialog(
        onDismissRequest = onDismiss,
        title = { Text(stringResource(R.string.launcher_icon_title)) },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                LauncherIcon.entries.forEach { icon ->
                    val selected = icon == current
                    TonalCard(
                        shape = segmentShape(LauncherIcon.entries.indexOf(icon), LauncherIcon.entries.size),
                        containerColor = if (selected) {
                            MaterialTheme.colorScheme.secondaryContainer
                        } else {
                            MaterialTheme.colorScheme.surfaceBright
                        },
                        contentColor = if (selected) {
                            MaterialTheme.colorScheme.onSecondaryContainer
                        } else {
                            MaterialTheme.colorScheme.onSurface
                        },
                    ) {
                        ListItem(
                            modifier = Modifier.clickable {
                                onSelect(icon)
                                onDismiss()
                            },
                            colors = ListItemDefaults.colors(containerColor = Color.Transparent),
                            leadingContent = { IconThumbnail(icon) },
                            headlineContent = { Text(stringResource(icon.labelRes)) },
                            trailingContent = { RadioButton(selected = selected, onClick = null) },
                        )
                    }
                }
            }
        },
        confirmButton = {
            TextButton(onClick = onDismiss) { Text(stringResource(R.string.action_close)) }
        },
    )
}

/** 44 dp rounded thumbnail of a launcher choice. */
@Composable
private fun IconThumbnail(icon: LauncherIcon) {
    val context = LocalContext.current
    val art = remember(icon) {
        LauncherIconArt.bitmap(context, icon, THUMBNAIL_PX)?.asImageBitmap()
    }
    if (art != null) {
        Image(
            bitmap = art,
            contentDescription = null,
            modifier = Modifier.size(44.dp),
        )
    } else {
        // The art should always draw; keep the row's rhythm if it ever cannot.
        Box(
            modifier = Modifier
                .size(44.dp)
                .clip(RoundedCornerShape(11.dp))
                .background(colorResource(icon.notificationColorRes)),
            contentAlignment = Alignment.Center,
        ) {}
    }
}

/** 44 dp fits 176 px at 4x; 256 px keeps the thumbnail crisp on every density. */
private const val THUMBNAIL_PX = 256
