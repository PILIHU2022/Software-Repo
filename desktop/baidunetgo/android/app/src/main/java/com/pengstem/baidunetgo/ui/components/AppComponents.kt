@file:OptIn(ExperimentalMaterial3ExpressiveApi::class)

package com.pengstem.baidunetgo.ui.components

import androidx.annotation.DrawableRes
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.animateIntAsState
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialogDefaults
import androidx.compose.material3.ButtonGroup
import androidx.compose.material3.ButtonGroupDefaults
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LinearWavyProgressIndicator
import androidx.compose.material3.ListItem
import androidx.compose.material3.ListItemDefaults
import androidx.compose.material3.LocalContentColor
import androidx.compose.material3.MaterialShapes
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.RadioButton
import androidx.compose.material3.Snackbar
import androidx.compose.material3.SnackbarData
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.Surface
import androidx.compose.material3.SwipeToDismissBox
import androidx.compose.material3.SwipeToDismissBoxValue
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchColors
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.ToggleButton
import androidx.compose.material3.contentColorFor
import androidx.compose.material3.rememberSwipeToDismissBoxState
import androidx.compose.material3.toShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.input.VisualTransformation
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import com.pengstem.baidunetgo.R
import com.pengstem.baidunetgo.data.LastResult
import com.pengstem.baidunetgo.data.RemoteFile
import com.pengstem.baidunetgo.data.RunKind
import com.pengstem.baidunetgo.data.RunSnapshot
import com.pengstem.baidunetgo.ui.AppFormat
import com.pengstem.baidunetgo.ui.icons.MageIcons
import com.pengstem.baidunetgo.ui.screens.NetdiskDirPickerDialog
import com.pengstem.baidunetgo.ui.theme.ExpressiveMotion
import com.pengstem.baidunetgo.ui.theme.softProgressIndicatorColor
import com.pengstem.baidunetgo.ui.theme.softProgressTrackColor
import kotlinx.coroutines.delay

/*
 * This file follows KernelSU's Material (Material 3 Expressive) component
 * language (manager/app/src/main/java/me/weishu/kernelsu/ui/component/material):
 * `surfaceBright` tonal cards with `shapes.large`, segmented rows with 2 dp gaps
 * and 16 dp outer / 4 dp inner corners, expressive switches with thumb icons,
 * pill-shaped segmented controls, extra-large dialog corners and springy motion.
 * The segmented list primitives are re-implemented here because Material 3
 * 1.4.0 (our pinned version) does not ship `SegmentedListItem`.
 */

private val SegmentedOuterRadius = 16.dp
private val SegmentedInnerRadius = 4.dp
private val SegmentedSingleRadius = 20.dp

/** Tonal card: `surfaceBright` + `shapes.large` (KernelSU's `TonalCard`). */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun TonalCard(
    modifier: Modifier = Modifier,
    containerColor: Color = MaterialTheme.colorScheme.surfaceBright,
    contentColor: Color = contentColorFor(containerColor),
    shape: Shape = MaterialTheme.shapes.large,
    onClick: (() -> Unit)? = null,
    content: @Composable ColumnScope.() -> Unit,
) {
    val colors = CardDefaults.cardColors(containerColor = containerColor, contentColor = contentColor)
    if (onClick != null) {
        Card(onClick = onClick, modifier = modifier, shape = shape, colors = colors) {
            Column(content = content)
        }
    } else {
        Card(modifier = modifier, shape = shape, colors = colors) {
            Column(content = content)
        }
    }
}

/** A tonal card with a section label above it, for free-form content. */
@Composable
fun SectionCard(
    modifier: Modifier = Modifier,
    title: String? = null,
    content: @Composable ColumnScope.() -> Unit,
) {
    Column(modifier = modifier.fillMaxWidth()) {
        if (title != null) {
            Text(
                text = title,
                style = MaterialTheme.typography.titleSmall,
                color = MaterialTheme.colorScheme.primary,
                modifier = Modifier.padding(start = 4.dp, bottom = 8.dp),
            )
        }
        TonalCard(modifier = Modifier.fillMaxWidth(), content = content)
    }
}

/** One segment of a segmented group. */
internal data class SegmentItem(
    val key: Any,
    val content: @Composable () -> Unit,
)

/** Collects the rows of a [SegmentedGroup] (KernelSU's `SegmentedColumn` DSL). */
class SegmentedGroupScope {
    internal val items = mutableListOf<SegmentItem>()

    fun item(key: Any? = null, content: @Composable () -> Unit) {
        items += SegmentItem(key ?: items.size, content)
    }
}

/**
 * A group of settings rows drawn as a segmented list: each row is its own
 * tonal card, 2 dp apart, with rounded outer corners and small inner ones —
 * the visual signature of KernelSU's Material settings pages.
 */
@Composable
fun SegmentedGroup(
    modifier: Modifier = Modifier,
    title: String? = null,
    content: SegmentedGroupScope.() -> Unit,
) {
    val items = SegmentedGroupScope().apply(content).items
    if (items.isEmpty()) return
    Column(modifier = modifier.fillMaxWidth()) {
        if (title != null) {
            Text(
                text = title,
                style = MaterialTheme.typography.titleSmall,
                color = MaterialTheme.colorScheme.primary,
                modifier = Modifier.padding(start = 4.dp, bottom = 8.dp),
            )
        }
        Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
            items.forEachIndexed { index, item ->
                TonalCard(shape = segmentShape(index, items.size)) {
                    item.content()
                }
            }
        }
    }
}

/** Outer corners for the first/last row, small corners in between. */
internal fun segmentShape(index: Int, count: Int): Shape {
    if (count <= 1) return RoundedCornerShape(SegmentedSingleRadius)
    val top = if (index == 0) SegmentedOuterRadius else SegmentedInnerRadius
    val bottom = if (index == count - 1) SegmentedOuterRadius else SegmentedInnerRadius
    return RoundedCornerShape(topStart = top, topEnd = top, bottomStart = bottom, bottomEnd = bottom)
}

/** KernelSU's `ExpressiveSwitch`: thumb shows ✓/✕ with expressive colors. */
@Composable
fun ExpressiveSwitch(
    checked: Boolean,
    onCheckedChange: ((Boolean) -> Unit)?,
    modifier: Modifier = Modifier,
    thumbContent: (@Composable () -> Unit)? = null,
    enabled: Boolean = true,
    colors: SwitchColors = expressiveSwitchColors(),
    interactionSource: MutableInteractionSource = remember { MutableInteractionSource() },
    showThumbIcon: Boolean = true,
) {
    Switch(
        checked = checked,
        onCheckedChange = onCheckedChange,
        modifier = modifier,
        thumbContent = thumbContent ?: if (showThumbIcon && (checked || enabled)) {
            {
                Icon(
                    painter = painterResource(if (checked) MageIcons.Check else MageIcons.Multiply),
                    contentDescription = null,
                    modifier = Modifier.size(SwitchDefaults.IconSize),
                )
            }
        } else {
            null
        },
        enabled = enabled,
        colors = colors,
        interactionSource = interactionSource,
    )
}

@Composable
fun expressiveSwitchColors(): SwitchColors = SwitchDefaults.colors(
    checkedIconColor = MaterialTheme.colorScheme.primary,
    uncheckedIconColor = MaterialTheme.colorScheme.surfaceContainerHighest,
    disabledCheckedThumbColor = MaterialTheme.colorScheme.surface.copy(alpha = 0.38f),
    disabledCheckedTrackColor = MaterialTheme.colorScheme.onSurface.copy(alpha = 0.12f),
    disabledCheckedIconColor = MaterialTheme.colorScheme.onSurface.copy(alpha = 0.12f),
    disabledUncheckedThumbColor = MaterialTheme.colorScheme.outline.copy(alpha = 0.38f),
    disabledUncheckedTrackColor = MaterialTheme.colorScheme.surfaceContainerHighest.copy(alpha = 0.12f),
    disabledUncheckedBorderColor = MaterialTheme.colorScheme.onSurface.copy(alpha = 0.12f),
    disabledUncheckedIconColor = MaterialTheme.colorScheme.surfaceContainerHighest,
)

@Composable
private fun rowColors() = ListItemDefaults.colors(containerColor = Color.Transparent)

/** Gap between a row's label or title and its value. */
private val LabelValueGap = 16.dp

/**
 * Room the inline layout must leave beside a value beyond its measured width,
 * so a value that only just fits is stacked rather than left with its last
 * characters clipped by a rounding difference between measurement and layout.
 */
private val LabelValueSlack = 4.dp

/**
 * How much of a row's content width a value may take and still stay on the
 * label's line. A value wider than this is "long": it moves to its own line as
 * a whole, so it never squeezes the title and description into a narrow column
 * (a long signer id, say, used to wrap its one-line description over three
 * very short lines). Short settings values — 已设置, 1 小时, 已选 2 / 3 个 —
 * stay inline as before.
 */
private const val LabelValueInlineMaxFraction = 0.5f

/** A little more room for a bare [LabeledValue], which has no description beside it. */
private const val LabeledValueInlineMaxFraction = 0.6f

/**
 * Whether [value] still fits on the same line as [label] inside [availableWidth].
 *
 * Both strings are measured at their intrinsic single-line width, so this only
 * asks whether the two texts naturally fit side by side: it never decides to
 * truncate. Callers stack the whole value on its own line when it returns
 * `false`, which keeps a long value readable instead of squeezing it. The value
 * must also take no more than [maxValueFraction] of the line, so a release-long
 * value is stacked even when it would technically fit beside a short title.
 */
@Composable
private fun rememberLabelValueFitsInline(
    label: String,
    labelStyle: TextStyle,
    value: String,
    valueStyle: TextStyle,
    availableWidth: Dp,
    maxValueFraction: Float = 1f,
): Boolean {
    val textMeasurer = rememberTextMeasurer()
    val density = LocalDensity.current
    return remember(
        textMeasurer,
        label,
        labelStyle,
        value,
        valueStyle,
        availableWidth,
        maxValueFraction,
        density,
    ) {
        // Measure as a single line so the natural width is compared, not the
        // width after wrapping.
        val labelWidth = with(density) {
            textMeasurer.measure(
                text = label,
                style = labelStyle,
                softWrap = false,
                maxLines = 1,
            ).size.width.toDp()
        }
        val valueWidth = with(density) {
            textMeasurer.measure(
                text = value,
                style = valueStyle,
                softWrap = false,
                maxLines = 1,
            ).size.width.toDp()
        }
        labelWidth + LabelValueGap + valueWidth + LabelValueSlack <= availableWidth &&
            valueWidth <= availableWidth * maxValueFraction
    }
}

/** Switch row for a [SegmentedGroup]; the whole row toggles, with haptics. */
@Composable
fun SegmentedSwitchRow(
    title: String,
    checked: Boolean,
    onCheckedChange: (Boolean) -> Unit,
    description: String? = null,
    @DrawableRes leading: Int? = null,
    enabled: Boolean = true,
) {
    val haptic = LocalHapticFeedback.current
    val interactionSource = remember { MutableInteractionSource() }
    ListItem(
        modifier = Modifier.clickable(enabled = enabled) {
            haptic.performHapticFeedback(HapticFeedbackType.VirtualKey)
            onCheckedChange(!checked)
        },
        colors = rowColors(),
        leadingContent = leading?.let { icon ->
            {
                Icon(
                    painter = painterResource(icon),
                    contentDescription = null,
                    tint = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
        },
        headlineContent = { Text(title) },
        supportingContent = description?.let { text -> { Text(text) } },
        trailingContent = {
            ExpressiveSwitch(
                checked = checked,
                onCheckedChange = null,
                enabled = enabled,
                interactionSource = interactionSource,
            )
        },
    )
}

/** Action row for a [SegmentedGroup]; [value] is the current setting. */
@Composable
fun SegmentedActionRow(
    title: String,
    description: String? = null,
    @DrawableRes leading: Int? = null,
    value: String? = null,
    enabled: Boolean = true,
    onClick: (() -> Unit)? = null,
    trailing: (@Composable () -> Unit)? = null,
) {
    if (trailing != null || value == null) {
        ListItem(
            modifier = if (onClick != null && enabled) {
                Modifier.clickable(onClick = onClick)
            } else {
                Modifier
            },
            colors = rowColors(),
            leadingContent = leading?.let { icon ->
                {
                    Icon(
                        painter = painterResource(icon),
                        contentDescription = null,
                        tint = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                }
            },
            headlineContent = { Text(title) },
            supportingContent = description?.let { text -> { Text(text) } },
            trailingContent = trailing,
        )
        return
    }

    // A value that does not fit beside the title would be squeezed or cut by a
    // ListItem, so this custom row measures both texts and moves the whole
    // value onto its own line instead. Its 56/72 dp heights and 16 x 8 dp
    // insets match the ListItem it replaces.
    val valueColor = if (enabled) {
        MaterialTheme.colorScheme.primary
    } else {
        MaterialTheme.colorScheme.onSurfaceVariant
    }
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .then(
                if (onClick != null && enabled) {
                    Modifier.clickable(onClick = onClick)
                } else {
                    Modifier
                },
            )
            .heightIn(min = if (description != null) 72.dp else 56.dp)
            .padding(horizontal = 16.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        leading?.let { icon ->
            Icon(
                painter = painterResource(icon),
                contentDescription = null,
                tint = MaterialTheme.colorScheme.onSurfaceVariant,
                modifier = Modifier.size(24.dp),
            )
            Spacer(Modifier.width(LabelValueGap))
        }
        BoxWithConstraints(Modifier.weight(1f)) {
            val titleStyle = MaterialTheme.typography.bodyLarge
            val valueStyle = MaterialTheme.typography.bodyMedium
            if (
                rememberLabelValueFitsInline(
                    title,
                    titleStyle,
                    value,
                    valueStyle,
                    maxWidth,
                    maxValueFraction = LabelValueInlineMaxFraction,
                )
            ) {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Column(Modifier.weight(1f)) {
                        Text(text = title, style = titleStyle)
                        description?.let { text ->
                            Text(
                                text = text,
                                style = valueStyle,
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                            )
                        }
                    }
                    Spacer(Modifier.width(LabelValueGap))
                    Text(
                        text = value,
                        style = valueStyle,
                        color = valueColor,
                        textAlign = TextAlign.End,
                    )
                }
            } else {
                Column(Modifier.fillMaxWidth()) {
                    Text(text = title, style = titleStyle)
                    description?.let { text ->
                        Text(
                            text = text,
                            style = valueStyle,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                    }
                    Spacer(Modifier.height(LabelValueSlack))
                    Text(
                        text = value,
                        style = valueStyle,
                        color = valueColor,
                        modifier = Modifier.fillMaxWidth(),
                    )
                }
            }
        }
    }
}

/**
 * Expressive segmented control built on material3's official [ToggleButton]
 * and the connected button-group shapes: a pill of equally wide segments whose
 * selected one is filled with the primary color, the others tonal.
 */
@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
fun ExpressiveSegmentedRow(
    options: List<String>,
    selectedIndex: Int,
    onSelect: (Int) -> Unit,
    modifier: Modifier = Modifier,
    enabled: Boolean = true,
    @Suppress("UNUSED_PARAMETER") containerColor: Color = MaterialTheme.colorScheme.surfaceContainerHigh,
) {
    Row(
        modifier = modifier
            .fillMaxWidth()
            .selectableGroup(),
        horizontalArrangement = Arrangement.spacedBy(ButtonGroupDefaults.ConnectedSpaceBetween),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        options.forEachIndexed { index, label ->
            ToggleButton(
                checked = index == selectedIndex,
                onCheckedChange = { checked -> if (checked) onSelect(index) },
                modifier = Modifier
                    .weight(1f)
                    .semantics { role = Role.RadioButton },
                enabled = enabled,
                shapes = when {
                    index == 0 -> ButtonGroupDefaults.connectedLeadingButtonShapes()
                    index == options.lastIndex -> ButtonGroupDefaults.connectedTrailingButtonShapes()
                    else -> ButtonGroupDefaults.connectedMiddleButtonShapes()
                },
            ) {
                Text(
                    text = label,
                    style = MaterialTheme.typography.titleSmall,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
    }
}

/**
 * A full-width segmented choice placed inside the official [ButtonGroup]
 * layout: pressing one item expands it slightly while its neighbours compress,
 * and items that cannot fit are offered in the group's overflow menu.
 */
@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
fun ExpressiveButtonGroup(
    options: List<String>,
    selectedIndex: Int,
    onSelect: (Int) -> Unit,
    modifier: Modifier = Modifier,
    enabled: Boolean = true,
) {
    val interactionSources = remember(options.size) { List(options.size) { MutableInteractionSource() } }
    ButtonGroup(
        overflowIndicator = { menuState ->
            ButtonGroupDefaults.OverflowIndicator(menuState = menuState)
        },
        modifier = modifier.fillMaxWidth(),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        options.forEachIndexed { index, label ->
            customItem(
                buttonGroupContent = {
                    ToggleButton(
                        checked = index == selectedIndex,
                        onCheckedChange = { checked -> if (checked) onSelect(index) },
                        enabled = enabled,
                        shapes = when {
                            index == 0 -> ButtonGroupDefaults.connectedLeadingButtonShapes()
                            index == options.lastIndex -> ButtonGroupDefaults.connectedTrailingButtonShapes()
                            else -> ButtonGroupDefaults.connectedMiddleButtonShapes()
                        },
                        interactionSource = interactionSources[index],
                        modifier = Modifier
                            .weight(1f)
                            .animateWidth(interactionSources[index])
                            .semantics { role = Role.RadioButton },
                    ) {
                        Text(
                            text = label,
                            style = MaterialTheme.typography.titleSmall,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                },
                menuContent = { menuState ->
                    DropdownMenuItem(
                        text = { Text(label) },
                        onClick = {
                            onSelect(index)
                            menuState.dismiss()
                        },
                    )
                },
            )
        }
    }
}

/** A labelled segmented control row used inside settings groups. */
@Composable
fun SegmentedChoiceRow(
    title: String,
    options: List<String>,
    selectedIndex: Int,
    onSelect: (Int) -> Unit,
    modifier: Modifier = Modifier,
    description: String? = null,
    @DrawableRes leading: Int? = null,
) {
    Column(
        modifier = modifier
            .fillMaxWidth()
            .padding(horizontal = 16.dp, vertical = 12.dp),
        verticalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            if (leading != null) {
                Icon(
                    painter = painterResource(leading),
                    contentDescription = null,
                    tint = MaterialTheme.colorScheme.onSurfaceVariant,
                )
                Spacer(Modifier.width(16.dp))
            }
            Column {
                Text(text = title, style = MaterialTheme.typography.bodyLarge)
                if (description != null) {
                    Text(
                        text = description,
                        style = MaterialTheme.typography.bodyMedium,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                }
            }
        }
        ExpressiveSegmentedRow(
            options = options,
            selectedIndex = selectedIndex,
            onSelect = onSelect,
            modifier = Modifier.fillMaxWidth(),
        )
    }
}

/** Radio-style segmented list, used inside the interval dialog. */
@Composable
fun SegmentedRadioGroup(
    options: List<String>,
    selectedIndex: Int,
    onSelect: (Int) -> Unit,
    modifier: Modifier = Modifier,
) {
    Column(modifier = modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(2.dp)) {
        options.forEachIndexed { index, label ->
            val selected = index == selectedIndex
            TonalCard(
                shape = segmentShape(index, options.size),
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
                    modifier = Modifier.clickable { onSelect(index) },
                    colors = rowColors(),
                    leadingContent = {
                        RadioButton(selected = selected, onClick = null)
                    },
                    headlineContent = { Text(label) },
                )
            }
        }
    }
}

/**
 * KernelSU's `ExpressiveDialog`: extra-large corners and the standard
 * AlertDialog slots (icon / title / text / confirm / dismiss).
 *
 * Unlike the Material `AlertDialog`, whose window appears and disappears
 * instantly, this one animates its surface with an expressive spring: it scales
 * up from 90 % while fading in and scales back down while fading out before
 * [onDismissRequest] runs. The layout is kept at its final size the whole time
 * (scale/alpha are a `graphicsLayer` transform), so the dialog never reflows.
 */
@OptIn(ExperimentalMaterial3Api::class, ExperimentalLayoutApi::class)
@Composable
fun ExpressiveDialog(
    onDismissRequest: () -> Unit,
    confirmButton: @Composable () -> Unit,
    modifier: Modifier = Modifier,
    dismissButton: (@Composable () -> Unit)? = null,
    icon: (@Composable () -> Unit)? = null,
    title: (@Composable () -> Unit)? = null,
    text: (@Composable () -> Unit)? = null,
    shape: Shape = MaterialTheme.shapes.extraLarge,
    containerColor: Color = AlertDialogDefaults.containerColor,
    iconContentColor: Color = AlertDialogDefaults.iconContentColor,
    titleContentColor: Color = AlertDialogDefaults.titleContentColor,
    textContentColor: Color = AlertDialogDefaults.textContentColor,
    properties: DialogProperties = DialogProperties(),
) {
    var visible by remember { mutableStateOf(false) }
    var shownOnce by remember { mutableStateOf(false) }
    // Play the entrance once the dialog is first composed.
    LaunchedEffect(Unit) {
        visible = true
        shownOnce = true
    }
    // Each outside/back dismissal flips `visible`; wait for the exit spring to
    // finish before telling the caller to drop the dialog.
    LaunchedEffect(visible) {
        if (!visible && shownOnce) {
            delay(DIALOG_EXIT_MILLIS)
            onDismissRequest()
        }
    }
    val scale by animateFloatAsState(
        targetValue = if (visible) 1f else 0.90f,
        animationSpec = ExpressiveMotion.defaultSpatial(),
        label = "dialogScale",
    )
    val alpha by animateFloatAsState(
        targetValue = if (visible) 1f else 0f,
        animationSpec = ExpressiveMotion.fastEffects(),
        label = "dialogAlpha",
    )

    Dialog(
        onDismissRequest = { visible = false },
        // Fill the window and center the card ourselves so it has the usual
        // dialog margins on a phone and a capped width on a tablet.
        properties = DialogProperties(
            dismissOnBackPress = properties.dismissOnBackPress,
            dismissOnClickOutside = properties.dismissOnClickOutside,
            securePolicy = properties.securePolicy,
            usePlatformDefaultWidth = false,
            decorFitsSystemWindows = properties.decorFitsSystemWindows,
        ),
    ) {
        Box(
            modifier = Modifier
                .fillMaxSize()
                .padding(horizontal = 24.dp, vertical = 24.dp),
            contentAlignment = Alignment.Center,
        ) {
            Surface(
                modifier = modifier
                    .widthIn(min = 280.dp, max = 560.dp)
                    .graphicsLayer {
                        scaleX = scale
                        scaleY = scale
                        this.alpha = alpha
                    },
                shape = shape,
                color = containerColor,
                contentColor = contentColorFor(containerColor),
                tonalElevation = 6.dp,
            ) {
                Column(modifier = Modifier.padding(24.dp)) {
                    if (icon != null) {
                        androidx.compose.runtime.CompositionLocalProvider(
                            LocalContentColor provides iconContentColor,
                        ) {
                            Box(modifier = Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) { icon() }
                        }
                        Spacer(Modifier.height(16.dp))
                    }
                    if (title != null) {
                        androidx.compose.runtime.CompositionLocalProvider(
                            LocalContentColor provides titleContentColor,
                        ) {
                            androidx.compose.material3.ProvideTextStyle(
                                MaterialTheme.typography.headlineSmall,
                            ) { title() }
                        }
                        Spacer(Modifier.height(16.dp))
                    }
                    if (text != null) {
                        androidx.compose.runtime.CompositionLocalProvider(
                            LocalContentColor provides textContentColor,
                        ) {
                            androidx.compose.material3.ProvideTextStyle(
                                MaterialTheme.typography.bodyMedium,
                            ) { text() }
                        }
                    }
                    Spacer(Modifier.height(24.dp))
                    // The action buttons wrap onto a second row when the dialog
                    // is too narrow for both (the 备份冲突 buttons are long
                    // Chinese labels), instead of squeezing or clipping them.
                    FlowRow(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.End),
                        verticalArrangement = Arrangement.spacedBy(4.dp),
                    ) {
                        dismissButton?.invoke()
                        confirmButton()
                    }
                }
            }
        }
    }
}

/** Time the dialog's exit spring is given before the caller removes it. */
private const val DIALOG_EXIT_MILLIS = 140L

/** KernelSU's snackbar host: swipe down to dismiss. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ExpressiveSnackBarHost(
    hostState: SnackbarHostState,
    modifier: Modifier = Modifier,
    snackBar: @Composable (SnackbarData) -> Unit = { Snackbar(it) },
) {
    val state = rememberSwipeToDismissBoxState()
    SwipeToDismissBox(
        state = state,
        backgroundContent = {},
        onDismiss = { hostState.currentSnackbarData?.dismiss() },
    ) {
        SnackbarHost(modifier = modifier, hostState = hostState, snackbar = snackBar)
    }
    LaunchedEffect(hostState.currentSnackbarData) {
        if (hostState.currentSnackbarData == null) return@LaunchedEffect
        state.snapTo(SwipeToDismissBoxValue.Settled)
    }
}

/** Empty state: icon in a tonal circle, title, hint and an optional action. */
@Composable
fun EmptyState(
    @DrawableRes icon: Int,
    title: String,
    hint: String,
    modifier: Modifier = Modifier,
    actionLabel: String? = null,
    onAction: (() -> Unit)? = null,
) {
    Column(
        modifier = modifier.fillMaxWidth().padding(horizontal = 24.dp, vertical = 32.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Surface(
            // A Material 3 Expressive shape token, converted once with the
            // official `toShape()` helper, so the empty-state glyph reads as a
            // cookie rather than another rounded rectangle.
            shape = MaterialShapes.Cookie9Sided.toShape(),
            color = MaterialTheme.colorScheme.surfaceContainerHigh,
        ) {
            Box(modifier = Modifier.size(72.dp), contentAlignment = Alignment.Center) {
                Icon(
                    painter = painterResource(icon),
                    contentDescription = null,
                    tint = MaterialTheme.colorScheme.primary,
                    modifier = Modifier.size(32.dp),
                )
            }
        }
        Text(text = title, style = MaterialTheme.typography.titleMedium)
        Text(
            text = hint,
            style = MaterialTheme.typography.bodyMedium,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
        )
        if (actionLabel != null && onAction != null) {
            FilledTonalButton(onClick = onAction) { Text(actionLabel) }
        }
    }
}

/** Confirm dialog for destructive actions (remove folder, sign out, ...). */
@Composable
fun ConfirmDialog(
    title: String,
    message: String,
    confirmLabel: String,
    onConfirm: () -> Unit,
    onDismiss: () -> Unit,
    destructive: Boolean = false,
    dismissLabel: String? = null,
) {
    ExpressiveDialog(
        onDismissRequest = onDismiss,
        icon = if (destructive) {
            { Icon(painter = painterResource(MageIcons.ExclamationTriangle), contentDescription = null) }
        } else {
            null
        },
        title = { Text(title) },
        text = { Text(message) },
        confirmButton = {
            TextButton(
                onClick = {
                    onConfirm()
                    onDismiss()
                },
            ) {
                Text(
                    text = confirmLabel,
                    color = if (destructive) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.primary,
                )
            }
        },
        dismissButton = {
            TextButton(onClick = onDismiss) {
                Text(dismissLabel ?: stringResource(R.string.action_cancel))
            }
        },
    )
}

/**
 * Netdisk destination picker with validation (must start with `/`).
 *
 * The path is read-only: it can only be changed through the netdisk folder
 * picker ([NetdiskDirPickerDialog]), never typed in by hand. Used both for the
 * global 备份到 and for a single backup folder's own parent directory, so the
 * wording is overridable: [title], [hint] (the supporting line under the path),
 * [confirmLabel] and [followLabel] all fall back to the global 备份到 strings.
 * [onFollow] adds a 跟随… button, for putting a per-item directory back to
 * following the global one; pass it only when the item actually has its own
 * directory to drop.
 */
@Composable
fun DestDialog(
    initial: String,
    listFolders: suspend (String) -> List<RemoteFile>,
    onSave: (String) -> Unit,
    onDismiss: () -> Unit,
    title: String? = null,
    hint: String? = null,
    confirmLabel: String? = null,
    followLabel: String? = null,
    onFollow: (() -> Unit)? = null,
    listEntries: (suspend (String) -> List<RemoteFile>)? = null,
) {
    var value by rememberSaveable { mutableStateOf(initial) }
    var showPicker by rememberSaveable { mutableStateOf(false) }
    val valid = AppFormat.isValidDest(value)
    // Resolved up front so every fallback is an ordinary string here rather than
    // a conditional resource lookup inside a dialog slot.
    val titleText = title ?: stringResource(R.string.backup_dest_title)
    val hintText = hint ?: stringResource(R.string.backup_dest_notice)
    // The folder picker can land on the netdisk root, which no backup can use:
    // say that plainly instead of the generic "must start with /" error.
    val invalidText = if (value == "/") {
        stringResource(R.string.backup_dest_root_invalid)
    } else {
        stringResource(R.string.backup_dest_invalid)
    }
    val confirmText = confirmLabel ?: stringResource(R.string.action_save)
    // The 跟随… row needs both halves (a label and what to save), so it appears
    // only when the caller passes both. Reading them through `let` gives the
    // button plain non-null values, which keeps this free of smart casts.
    val followAction = onFollow
    val followText = followLabel
    ExpressiveDialog(
        onDismissRequest = onDismiss,
        title = { Text(titleText) },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                // 当前选择的目标路径（只读），点击下面的按钮用目录选择器更改
                Surface(
                    shape = MaterialTheme.shapes.large,
                    color = MaterialTheme.colorScheme.surfaceContainerHigh,
                    modifier = Modifier.fillMaxWidth(),
                ) {
                    Row(
                        modifier = Modifier.padding(horizontal = 12.dp, vertical = 10.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Icon(
                            painter = painterResource(MageIcons.Folder),
                            contentDescription = null,
                            tint = if (valid) {
                                MaterialTheme.colorScheme.primary
                            } else {
                                MaterialTheme.colorScheme.error
                            },
                            modifier = Modifier.size(20.dp),
                        )
                        Spacer(Modifier.width(10.dp))
                        Column(modifier = Modifier.weight(1f)) {
                            Text(
                                text = stringResource(R.string.backup_dest),
                                style = MaterialTheme.typography.labelSmall,
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                            )
                            Text(
                                text = value,
                                style = MaterialTheme.typography.bodyLarge,
                                color = if (valid) {
                                    MaterialTheme.colorScheme.onSurface
                                } else {
                                    MaterialTheme.colorScheme.error
                                },
                                maxLines = 2,
                                overflow = TextOverflow.Ellipsis,
                            )
                        }
                    }
                }
                Text(
                    text = if (valid) hintText else invalidText,
                    style = MaterialTheme.typography.bodySmall,
                    color = if (valid) {
                        MaterialTheme.colorScheme.onSurfaceVariant
                    } else {
                        MaterialTheme.colorScheme.error
                    },
                )
                OutlinedButton(
                    onClick = { showPicker = true },
                    modifier = Modifier.fillMaxWidth(),
                ) {
                    Icon(
                        painter = painterResource(MageIcons.FolderOpen),
                        contentDescription = null,
                        modifier = Modifier.size(18.dp),
                    )
                    Spacer(Modifier.width(8.dp))
                    Text(stringResource(R.string.backup_dest_pick))
                }
                followAction?.let { action ->
                    followText?.let { label ->
                        TextButton(
                            onClick = {
                                action()
                                onDismiss()
                            },
                            contentPadding = PaddingValues(0.dp),
                        ) {
                            Text(label)
                        }
                    }
                }
            }
        },
        confirmButton = {
            TextButton(
                enabled = valid,
                onClick = {
                    onSave(AppFormat.normaliseDest(value))
                    onDismiss()
                },
            ) {
                Text(confirmText)
            }
        },
        dismissButton = {
            TextButton(onClick = onDismiss) { Text(stringResource(R.string.action_cancel)) }
        },
    )
    if (showPicker) {
        NetdiskDirPickerDialog(
            title = stringResource(R.string.backup_dest_pick_title),
            initialPath = value.ifBlank { initial },
            listFolders = listFolders,
            listEntries = listEntries,
            onConfirm = { picked ->
                value = picked
                showPicker = false
            },
            onDismiss = { showPicker = false },
        )
    }
}

/**
 * Passphrase dialog (≥ 8 characters, confirmation field, masked by default).
 * The [CharArray] passed to [onSave] is the only copy the caller sees.
 */
@Composable
fun PassphraseDialog(
    title: String,
    onSave: (CharArray) -> Unit,
    onDismiss: () -> Unit,
    warning: String? = null,
    onClear: (() -> Unit)? = null,
) {
    var password by rememberSaveable { mutableStateOf("") }
    var confirmation by rememberSaveable { mutableStateOf("") }
    var visible by rememberSaveable { mutableStateOf(false) }
    var confirmClear by rememberSaveable { mutableStateOf(false) }
    val tooShort = password.isNotEmpty() && password.length < MIN_PASSPHRASE
    val mismatch = confirmation.isNotEmpty() && password != confirmation
    val valid = password.length >= MIN_PASSPHRASE && password == confirmation
    val transformation = if (visible) {
        VisualTransformation.None
    } else {
        PasswordVisualTransformation()
    }

    ExpressiveDialog(
        onDismissRequest = onDismiss,
        title = { Text(title) },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                Text(
                    text = stringResource(R.string.passphrase_desc),
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
                OutlinedTextField(
                    value = password,
                    onValueChange = { password = it },
                    singleLine = true,
                    label = { Text(stringResource(R.string.passphrase_label)) },
                    visualTransformation = transformation,
                    isError = tooShort,
                    supportingText = if (tooShort) {
                        { Text(stringResource(R.string.passphrase_too_short)) }
                    } else {
                        null
                    },
                    trailingIcon = {
                        IconButton(onClick = { visible = !visible }) {
                            Icon(
                                painter = painterResource(if (visible) MageIcons.EyeOff else MageIcons.Eye),
                                contentDescription = stringResource(
                                    if (visible) R.string.passphrase_hide else R.string.passphrase_show,
                                ),
                            )
                        }
                    },
                )
                OutlinedTextField(
                    value = confirmation,
                    onValueChange = { confirmation = it },
                    singleLine = true,
                    label = { Text(stringResource(R.string.passphrase_confirm)) },
                    visualTransformation = transformation,
                    isError = mismatch,
                    supportingText = if (mismatch) {
                        { Text(stringResource(R.string.passphrase_mismatch)) }
                    } else {
                        null
                    },
                )
                if (warning != null) {
                    Text(
                        text = warning,
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.error,
                    )
                }
                if (onClear != null) {
                    TextButton(
                        onClick = { confirmClear = true },
                        contentPadding = PaddingValues(0.dp),
                    ) {
                        Text(
                            text = stringResource(R.string.passphrase_clear),
                            color = MaterialTheme.colorScheme.error,
                        )
                    }
                }
            }
        },
        confirmButton = {
            TextButton(
                enabled = valid,
                onClick = {
                    val chars = password.toCharArray()
                    password = ""
                    confirmation = ""
                    onSave(chars)
                    onDismiss()
                },
            ) {
                Text(stringResource(R.string.action_save))
            }
        },
        dismissButton = {
            TextButton(onClick = onDismiss) { Text(stringResource(R.string.action_cancel)) }
        },
    )

    // Composed after the passphrase dialog so the confirmation window stays
    // on top instead of being covered by the dialog that opened it.
    if (confirmClear) {
        ConfirmDialog(
            title = stringResource(R.string.passphrase_clear_confirm_title),
            message = stringResource(R.string.passphrase_clear_confirm_message),
            confirmLabel = stringResource(R.string.passphrase_clear_confirm_action),
            destructive = true,
            onConfirm = {
                confirmClear = false
                password = ""
                confirmation = ""
                onClear?.invoke()
                onDismiss()
            },
            onDismiss = { confirmClear = false },
        )
    }
}

/** Interval picker: manual only, then 15 min … 24 h, as a segmented radio list. */
@Composable
fun IntervalDialog(
    selected: Int,
    onSelect: (Int) -> Unit,
    onDismiss: () -> Unit,
) {
    val options = INTERVAL_OPTIONS.map { stringResource(it.second) }
    val selectedIndex = INTERVAL_OPTIONS.indexOfFirst { it.first == selected }.coerceAtLeast(0)
    ExpressiveDialog(
        onDismissRequest = onDismiss,
        title = { Text(stringResource(R.string.backup_interval)) },
        text = {
            SegmentedRadioGroup(
                options = options,
                selectedIndex = selectedIndex,
                onSelect = { index ->
                    onSelect(INTERVAL_OPTIONS[index].first)
                    onDismiss()
                },
            )
        },
        confirmButton = {
            TextButton(onClick = onDismiss) { Text(stringResource(R.string.action_close)) }
        },
    )
}

/** Live progress card for a running backup, with a cancel action. */
@Composable
fun RunProgressCard(
    snapshot: RunSnapshot,
    kindLabel: String,
    modifier: Modifier = Modifier,
    onCancel: () -> Unit,
) {
    // Smooth the bar, the percentage and the counters: the snapshot ticks a few
    // times a second, and stepping them raw reads as jitter. Effects motion
    // (stiff, critically damped) settles fast without overshooting a progress bar.
    val percent by animateFloatAsState(
        targetValue = snapshot.percent.coerceIn(0f, 1f),
        animationSpec = ExpressiveMotion.defaultEffects(),
        label = "runPercent",
    )
    val uploaded by animateIntAsState(
        targetValue = snapshot.uploaded,
        animationSpec = ExpressiveMotion.defaultEffects(),
        label = "runUploaded",
    )
    val skipped by animateIntAsState(
        targetValue = snapshot.skipped,
        animationSpec = ExpressiveMotion.defaultEffects(),
        label = "runSkipped",
    )
    val failed by animateIntAsState(
        targetValue = snapshot.failed,
        animationSpec = ExpressiveMotion.defaultEffects(),
        label = "runFailed",
    )
    TonalCard(
        modifier = modifier.fillMaxWidth(),
        containerColor = MaterialTheme.colorScheme.surfaceContainerHigh,
    ) {
        Column(
            modifier = Modifier.padding(16.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Column(modifier = Modifier.weight(1f)) {
                    Text(text = kindLabel, style = MaterialTheme.typography.titleMedium)
                    if (snapshot.stepCount > 1) {
                        Text(
                            text = stringResource(
                                if (snapshot.kind == RunKind.Folder) {
                                    R.string.folder_progress_step
                                } else {
                                    R.string.album_progress_step
                                },
                                snapshot.stepIndex,
                                snapshot.stepCount,
                            ),
                            style = MaterialTheme.typography.labelMedium,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                    }
                }
                FilledTonalButton(onClick = onCancel) {
                    Text(stringResource(R.string.action_cancel))
                }
            }
            Text(
                text = stringResource(
                    R.string.backup_current_file,
                    if (snapshot.file.isBlank()) stringResource(R.string.status_loading) else snapshot.file,
                ),
                style = MaterialTheme.typography.bodyMedium,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            LinearWavyProgressIndicator(
                progress = { percent },
                modifier = Modifier.fillMaxWidth(),
                color = softProgressIndicatorColor(),
                trackColor = softProgressTrackColor(),
            )
            Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                Text(
                    text = AppFormat.percent(percent),
                    style = MaterialTheme.typography.labelLarge,
                    color = MaterialTheme.colorScheme.primary,
                )
                Text(
                    text = stringResource(
                        R.string.backup_progress_counts,
                        uploaded,
                        skipped,
                        failed,
                    ),
                    style = MaterialTheme.typography.labelMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
                Spacer(Modifier.weight(1f))
                Text(
                    text = if (snapshot.bytesPerSecond > 0L) {
                        // Aggregate upload speed of every file the run is
                        // uploading (see BackupRunner.emitProgress), not one
                        // file's share, so parallel uploads add up.
                        stringResource(
                            R.string.backup_upload_speed,
                            AppFormat.speed(snapshot.bytesPerSecond),
                        )
                    } else {
                        "—"
                    },
                    style = MaterialTheme.typography.labelMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
        }
    }
}

/** Last result summary with an expandable error list. */
@Composable
fun LastResultCard(
    result: LastResult?,
    modifier: Modifier = Modifier,
) {
    if (result == null) return
    var expanded by rememberSaveable { mutableStateOf(false) }
    TonalCard(modifier = modifier.fillMaxWidth()) {
        Column(modifier = Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(
                    text = stringResource(R.string.backup_last_result),
                    style = MaterialTheme.typography.titleSmall,
                    modifier = Modifier.weight(1f),
                )
                Text(
                    text = AppFormat.time(result.finishedAt),
                    style = MaterialTheme.typography.labelSmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
            Text(
                text = stringResource(
                    R.string.backup_result_summary,
                    result.uploaded,
                    result.skipped,
                    result.failed,
                    AppFormat.bytes(result.bytes),
                ),
                style = MaterialTheme.typography.bodyMedium,
            )
            if (result.errors.isNotEmpty()) {
                TextButton(
                    onClick = { expanded = !expanded },
                    contentPadding = PaddingValues(0.dp),
                ) {
                    Icon(
                        painter = painterResource(MageIcons.ExclamationCircle),
                        contentDescription = null,
                        modifier = Modifier.size(18.dp),
                    )
                    Spacer(Modifier.width(6.dp))
                    Text(stringResource(R.string.backup_error_details) + " (${result.errors.size})")
                }
                AnimatedVisibility(visible = expanded) {
                    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                        result.errors.forEach { error ->
                            Text(
                                text = error,
                                style = MaterialTheme.typography.bodySmall,
                                color = MaterialTheme.colorScheme.error,
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .padding(horizontal = 4.dp),
                            )
                        }
                    }
                }
            }
        }
    }
}

/** Small label+value line used inside cards. */
@Composable
fun LabeledValue(
    label: String,
    value: String,
    modifier: Modifier = Modifier,
    valueColor: Color = MaterialTheme.colorScheme.onSurface,
) {
    val labelStyle = MaterialTheme.typography.bodyMedium
    val labelColor = MaterialTheme.colorScheme.onSurfaceVariant
    BoxWithConstraints(modifier.fillMaxWidth()) {
        // A value too long for the space beside its label moves to its own
        // line as a whole; it is never truncated.
        if (
            rememberLabelValueFitsInline(
                label,
                labelStyle,
                value,
                labelStyle,
                maxWidth,
                maxValueFraction = LabeledValueInlineMaxFraction,
            )
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text(
                    text = label,
                    style = labelStyle,
                    color = labelColor,
                    modifier = Modifier.weight(1f),
                )
                Spacer(Modifier.width(LabelValueGap))
                Text(text = value, style = labelStyle, color = valueColor)
            }
        } else {
            Column {
                Text(text = label, style = labelStyle, color = labelColor)
                Spacer(Modifier.height(2.dp))
                Text(
                    text = value,
                    style = labelStyle,
                    color = valueColor,
                    modifier = Modifier.fillMaxWidth(),
                )
            }
        }
    }
}

/** Help dialog content: how backups, scheduling and encryption behave. */
@Composable
fun HelpDialog(onDismiss: () -> Unit) {
    ExpressiveDialog(
        onDismissRequest = onDismiss,
        icon = { Icon(painter = painterResource(MageIcons.QuestionCircle), contentDescription = null) },
        title = { Text(stringResource(R.string.help_title)) },
        text = {
            Column(
                modifier = Modifier
                    .heightIn(max = 420.dp)
                    .verticalScroll(rememberScrollState()),
                verticalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                HelpSection(R.string.help_backup_title, R.string.help_backup_body)
                HelpSection(R.string.help_album_title, R.string.help_album_body)
                HelpSection(R.string.help_background_title, R.string.help_background_body)
                HelpSection(R.string.help_security_title, R.string.help_security_body)
            }
        },
        confirmButton = {
            TextButton(onClick = onDismiss) { Text(stringResource(R.string.action_close)) }
        },
    )
}

@Composable
private fun HelpSection(titleRes: Int, bodyRes: Int) {
    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Text(text = stringResource(titleRes), style = MaterialTheme.typography.titleSmall)
        Text(
            text = stringResource(bodyRes),
            style = MaterialTheme.typography.bodyMedium,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
        )
    }
}

/** The passphrase screen minimum, shared by dialog and settings. */
const val MIN_PASSPHRASE = 8

private val INTERVAL_OPTIONS = listOf(
    0 to R.string.interval_manual,
    15 to R.string.interval_15m,
    30 to R.string.interval_30m,
    60 to R.string.interval_1h,
    360 to R.string.interval_6h,
    1440 to R.string.interval_24h,
)

/** Chips row for run counters (uploaded / skipped / failed). */
@Composable
fun RunCounters(uploaded: Int, skipped: Int, failed: Int) {
    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        Counter(MageIcons.BoxUpload, uploaded, MaterialTheme.colorScheme.primary)
        Counter(MageIcons.Next, skipped, MaterialTheme.colorScheme.onSurfaceVariant)
        Counter(MageIcons.ExclamationCircle, failed, MaterialTheme.colorScheme.error)
    }
}

@Composable
private fun Counter(@DrawableRes icon: Int, value: Int, color: Color) {
    Row(verticalAlignment = Alignment.CenterVertically) {
        Icon(painter = painterResource(icon), contentDescription = null, tint = color, modifier = Modifier.size(16.dp))
        Spacer(Modifier.width(2.dp))
        Text(text = value.toString(), style = MaterialTheme.typography.labelMedium, color = color)
    }
}

/** Human-readable interval label. */
@Composable
fun intervalLabel(minutes: Int): String {
    val res = INTERVAL_OPTIONS.firstOrNull { it.first == minutes }?.second
    return if (res != null) stringResource(res) else stringResource(R.string.interval_manual)
}

/** Divider used inside free-form cards. */
@Composable
fun RowDivider() {
    HorizontalDivider(
        modifier = Modifier.padding(horizontal = 16.dp),
        color = MaterialTheme.colorScheme.outlineVariant,
    )
}
