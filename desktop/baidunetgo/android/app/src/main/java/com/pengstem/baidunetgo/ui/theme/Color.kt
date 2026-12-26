package com.pengstem.baidunetgo.ui.theme

import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.graphics.toArgb

/**
 * Hand-picked fallback palette for devices that do not support dynamic color
 * (below Android 12). The accent blue matches the desktop app's #2F6BFF.
 */
val AccentBlue = Color(0xFF2F6BFF)

/**
 * The 强调色 presets, the same five the Flutter client offers. The settings row
 * writes the selected one as `#RRGGBB` to `accent_color`; a blank value keeps
 * the wallpaper-derived (Android 12+) or [AccentBlue] scheme instead.
 */
val AccentPresets: List<Color> = listOf(
    Color(0xFF5B8DEF),
    Color(0xFF7C5CFC),
    Color(0xFF2AA198),
    Color(0xFFE8794A),
    Color(0xFFD946A6),
)

/** The `#RRGGBB` string the settings file stores for a preset colour. */
fun accentHex(color: Color): String = "#%06X".format(0xFFFFFF and color.toArgb())

/**
 * Black or white, whichever reads better on [background]: the swatch check mark
 * in the accent dialog uses it. The threshold keeps white on the four darker
 * presets and dark on the orange one, whose relative luminance is ~0.31.
 */
fun accentOnColor(background: Color): Color =
    if (background.luminance() >= 0.30f) Color(0xFF1A1B1F) else Color.White

// Light scheme
val PrimaryLight = AccentBlue
val OnPrimaryLight = Color(0xFFFFFFFF)
val PrimaryContainerLight = Color(0xFFDCE5FF)
val OnPrimaryContainerLight = Color(0xFF001945)
val SecondaryLight = Color(0xFF575E71)
val OnSecondaryLight = Color(0xFFFFFFFF)
val SecondaryContainerLight = Color(0xFFDBE2F9)
val OnSecondaryContainerLight = Color(0xFF141B2C)
val TertiaryLight = Color(0xFF715573)
val OnTertiaryLight = Color(0xFFFFFFFF)
val TertiaryContainerLight = Color(0xFFFBD7FC)
val OnTertiaryContainerLight = Color(0xFF29132D)
val ErrorLight = Color(0xFFBA1A1A)
val OnErrorLight = Color(0xFFFFFFFF)
val ErrorContainerLight = Color(0xFFFFDAD6)
val OnErrorContainerLight = Color(0xFF410002)
val BackgroundLight = Color(0xFFFDFBFF)
val OnBackgroundLight = Color(0xFF1A1B1F)
val SurfaceLight = Color(0xFFFDFBFF)
val OnSurfaceLight = Color(0xFF1A1B1F)
val SurfaceVariantLight = Color(0xFFE2E2E9)
val OnSurfaceVariantLight = Color(0xFF45464F)
val OutlineLight = Color(0xFF75777F)
val OutlineVariantLight = Color(0xFFC5C6D0)

// Dark scheme
val PrimaryDark = Color(0xFFB4C5FF)
val OnPrimaryDark = Color(0xFF002D6D)
val PrimaryContainerDark = Color(0xFF0040A8)
val OnPrimaryContainerDark = Color(0xFFDCE5FF)
val SecondaryDark = Color(0xFFBFC5DC)
val OnSecondaryDark = Color(0xFF293041)
val SecondaryContainerDark = Color(0xFF3F4759)
val OnSecondaryContainerDark = Color(0xFFDBE2F9)
val TertiaryDark = Color(0xFFDFBCE0)
val OnTertiaryDark = Color(0xFF402843)
val TertiaryContainerDark = Color(0xFF593E5B)
val OnTertiaryContainerDark = Color(0xFFFBD7FC)
val ErrorDark = Color(0xFFFFB4AB)
val OnErrorDark = Color(0xFF690005)
val ErrorContainerDark = Color(0xFF93000A)
val OnErrorContainerDark = Color(0xFFFFDAD6)
val BackgroundDark = Color(0xFF1A1B1F)
val OnBackgroundDark = Color(0xFFE3E2E6)
val SurfaceDark = Color(0xFF1A1B1F)
val OnSurfaceDark = Color(0xFFE3E2E6)
val SurfaceVariantDark = Color(0xFF45464F)
val OnSurfaceVariantDark = Color(0xFFC5C6D0)
val OutlineDark = Color(0xFF8F9099)
val OutlineVariantDark = Color(0xFF45464F)
// Tonal surfaces for grouped settings panels (M3 surface-container roles).
val SurfaceContainerLowLight = Color(0xFFF7F5FA)
val SurfaceContainerLight = Color(0xFFF1EFF4)
val SurfaceContainerHighLight = Color(0xFFECEAF0)
val SurfaceContainerHighestLight = Color(0xFFE6E4EA)
val SurfaceDimLight = Color(0xFFDBD9E0)
val SurfaceBrightLight = Color(0xFFFDFBFF)

val SurfaceContainerLowDark = Color(0xFF232429)
val SurfaceContainerDark = Color(0xFF27282D)
val SurfaceContainerHighDark = Color(0xFF323338)
val SurfaceContainerHighestDark = Color(0xFF3C3D42)
val SurfaceDimDark = Color(0xFF1A1B1F)
val SurfaceBrightDark = Color(0xFF3C3D42)
