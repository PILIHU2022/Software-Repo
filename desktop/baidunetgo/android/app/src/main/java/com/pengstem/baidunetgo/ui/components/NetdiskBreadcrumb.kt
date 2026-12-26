package com.pengstem.baidunetgo.ui.components

import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp

/** One stop on the netdisk path breadcrumb; [path] is the folder it opens. */
internal data class BreadcrumbCrumb(val label: String, val path: String)

/**
 * Netdisk path normal form: a leading slash, collapsed repeated slashes and no
 * trailing slash except for the root `/`. Blank input is the root.
 */
internal fun normaliseNetdiskPath(path: String): String {
    val trimmed = path.trim().ifEmpty { "/" }
    val withSlash = if (trimmed.startsWith("/")) trimmed else "/$trimmed"
    val collapsed = withSlash.replace(Regex("/+"), "/")
    return if (collapsed.length > 1 && collapsed.endsWith("/")) collapsed.dropLast(1) else collapsed
}

/**
 * Splits [path] into the root stop ([rootLabel] → `/`) and one stop per folder.
 * The last stop is the folder currently shown.
 */
internal fun netdiskBreadcrumbs(path: String, rootLabel: String): List<BreadcrumbCrumb> {
    val clean = normaliseNetdiskPath(path)
    val crumbs = mutableListOf(BreadcrumbCrumb(rootLabel, "/"))
    if (clean == "/") return crumbs
    var current = ""
    for (segment in clean.split('/')) {
        if (segment.isEmpty()) continue
        current += "/$segment"
        crumbs += BreadcrumbCrumb(segment, current)
    }
    return crumbs
}

/**
 * The back stack for jumping straight to [path]: every ancestor of [path],
 * root first, excluding [path] itself. The root `/` has an empty stack.
 */
internal fun netdiskAncestorStack(path: String): List<String> {
    val clean = normaliseNetdiskPath(path)
    if (clean == "/") return emptyList()
    val ancestors = mutableListOf<String>()
    var parent = clean.substringBeforeLast('/').ifEmpty { "/" }
    while (parent != "/") {
        ancestors += parent
        parent = parent.substringBeforeLast('/').ifEmpty { "/" }
    }
    return listOf("/") + ancestors.asReversed()
}

/**
 * The clickable netdisk path, styled after the official client's
 * `我的网盘 / Archives / Fonts` breadcrumb: every ancestor navigates to its
 * folder and the current folder is not a button. Long paths scroll horizontally
 * and follow the current folder when [path] changes.
 */
@Composable
internal fun NetdiskBreadcrumb(
    path: String,
    rootLabel: String,
    onNavigate: (String) -> Unit,
    modifier: Modifier = Modifier,
    enabled: Boolean = true,
) {
    val crumbs = netdiskBreadcrumbs(path, rootLabel)
    val scroll = rememberScrollState()
    LaunchedEffect(path, scroll.maxValue) {
        if (scroll.maxValue > 0) scroll.animateScrollTo(scroll.maxValue)
    }
    Row(
        modifier = modifier.horizontalScroll(scroll),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        crumbs.forEachIndexed { index, crumb ->
            if (index > 0) {
                Text(
                    text = "/",
                    style = MaterialTheme.typography.titleSmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    modifier = Modifier.padding(horizontal = 1.dp),
                )
            }
            val current = index == crumbs.lastIndex
            val color = if (current) {
                MaterialTheme.colorScheme.onSurface
            } else {
                MaterialTheme.colorScheme.onSurfaceVariant
            }
            val style = MaterialTheme.typography.titleSmall
            if (current || !enabled) {
                Text(
                    text = crumb.label,
                    style = style,
                    fontWeight = if (current) FontWeight.SemiBold else FontWeight.Normal,
                    color = color,
                    maxLines = 1,
                    modifier = Modifier.padding(horizontal = 8.dp, vertical = 12.dp),
                )
            } else {
                Text(
                    text = crumb.label,
                    style = style,
                    color = color,
                    maxLines = 1,
                    modifier = Modifier
                        .clip(RoundedCornerShape(10.dp))
                        .clickable(role = Role.Button) { onNavigate(crumb.path) }
                        .padding(horizontal = 8.dp, vertical = 12.dp),
                )
            }
        }
    }
}
