package com.pengstem.baidunetgo.ui.theme

import android.os.Build
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.MaterialExpressiveTheme
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.MotionScheme
import androidx.compose.material3.Shapes
import androidx.compose.material3.ColorScheme
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.dynamicDarkColorScheme
import androidx.compose.material3.dynamicLightColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.lerp
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.core.graphics.ColorUtils
import com.pengstem.baidunetgo.data.normalizeAccentColor

private val LightColorScheme = lightColorScheme(
    primary = PrimaryLight,
    onPrimary = OnPrimaryLight,
    primaryContainer = PrimaryContainerLight,
    onPrimaryContainer = OnPrimaryContainerLight,
    secondary = SecondaryLight,
    onSecondary = OnSecondaryLight,
    secondaryContainer = SecondaryContainerLight,
    onSecondaryContainer = OnSecondaryContainerLight,
    tertiary = TertiaryLight,
    onTertiary = OnTertiaryLight,
    tertiaryContainer = TertiaryContainerLight,
    onTertiaryContainer = OnTertiaryContainerLight,
    error = ErrorLight,
    onError = OnErrorLight,
    errorContainer = ErrorContainerLight,
    onErrorContainer = OnErrorContainerLight,
    background = BackgroundLight,
    onBackground = OnBackgroundLight,
    surface = SurfaceLight,
    onSurface = OnSurfaceLight,
    surfaceVariant = SurfaceVariantLight,
    onSurfaceVariant = OnSurfaceVariantLight,
    outline = OutlineLight,
    outlineVariant = OutlineVariantLight,
    surfaceContainerLow = SurfaceContainerLowLight,
    surfaceContainer = SurfaceContainerLight,
    surfaceContainerHigh = SurfaceContainerHighLight,
    surfaceContainerHighest = SurfaceContainerHighestLight,
    surfaceDim = SurfaceDimLight,
    surfaceBright = SurfaceBrightLight,
)

private val DarkColorScheme = darkColorScheme(
    primary = PrimaryDark,
    onPrimary = OnPrimaryDark,
    primaryContainer = PrimaryContainerDark,
    onPrimaryContainer = OnPrimaryContainerDark,
    secondary = SecondaryDark,
    onSecondary = OnSecondaryDark,
    secondaryContainer = SecondaryContainerDark,
    onSecondaryContainer = OnSecondaryContainerDark,
    tertiary = TertiaryDark,
    onTertiary = OnTertiaryDark,
    tertiaryContainer = TertiaryContainerDark,
    onTertiaryContainer = OnTertiaryContainerDark,
    error = ErrorDark,
    onError = OnErrorDark,
    errorContainer = ErrorContainerDark,
    onErrorContainer = OnErrorContainerDark,
    background = BackgroundDark,
    onBackground = OnBackgroundDark,
    surface = SurfaceDark,
    onSurface = OnSurfaceDark,
    surfaceVariant = SurfaceVariantDark,
    onSurfaceVariant = OnSurfaceVariantDark,
    outline = OutlineDark,
    outlineVariant = OutlineVariantDark,
    surfaceContainerLow = SurfaceContainerLowDark,
    surfaceContainer = SurfaceContainerDark,
    surfaceContainerHigh = SurfaceContainerHighDark,
    surfaceContainerHighest = SurfaceContainerHighestDark,
    surfaceDim = SurfaceDimDark,
    surfaceBright = SurfaceBrightDark,
)

/**
 * Material 3 Expressive shape scale: the official rounded corner tokens
 * (4 / 8 / 12 / 16 / 28 dp). Cards use `large` (16 dp), dialogs `extraLarge`
 * (28 dp); the segmented rows keep their 16 dp outer / 4 dp inner shapes.
 */
private val ExpressiveShapes = Shapes(
    extraSmall = RoundedCornerShape(4.dp),
    small = RoundedCornerShape(8.dp),
    medium = RoundedCornerShape(12.dp),
    large = RoundedCornerShape(16.dp),
    extraLarge = RoundedCornerShape(28.dp),
)

/**
 * Material 3 Expressive theme for the Android client.
 *
 * @param darkTheme whether to use the dark scheme; the caller (MainActivity)
 *   owns this state so the settings screen can switch it.
 * @param dynamicColor use the wallpaper-derived scheme on Android 12+; below
 *   that the hand-picked blue fallback is used.
 * @param accentColor the 强调色 setting as `#RRGGBB`; a valid colour overrides
 *   primary/secondary/tertiary (and wins over [dynamicColor]), blank or an
 *   invalid value keeps the wallpaper / blue scheme.
 */
@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
fun BaiduNetGoTheme(
    darkTheme: Boolean = isSystemInDarkTheme(),
    dynamicColor: Boolean = true,
    accentColor: String = "",
    content: @Composable () -> Unit,
) {
    val accent = remember(accentColor) {
        normalizeAccentColor(accentColor)
            ?.takeIf { it.isNotEmpty() }
            ?.let(::parseAccentColor)
    }
    val colorScheme = when {
        // A user-picked accent is explicit, so it beats the wallpaper-derived
        // dynamic scheme; with no accent the previous dynamic/blue behaviour
        // is unchanged.
        accent != null -> accentColorScheme(accent, darkTheme)

        dynamicColor && Build.VERSION.SDK_INT >= Build.VERSION_CODES.S -> {
            val context = LocalContext.current
            if (darkTheme) dynamicDarkColorScheme(context) else dynamicLightColorScheme(context)
        }

        darkTheme -> DarkColorScheme
        else -> LightColorScheme
    }

    MaterialExpressiveTheme(
        colorScheme = colorScheme,
        // The official Expressive motion scheme: every Material component and
        // our own `ExpressiveMotion` bridge read their specs from it.
        motionScheme = MotionScheme.expressive(),
        shapes = ExpressiveShapes,
        typography = BaiduNetGoTypography,
        content = content,
    )
}

/**
 * Neutral progress track: low-contrast on ordinary surfaces and still quiet
 * inside primaryContainer cards, without the heavy grey bar the default track
 * can produce in a dark theme.
 */
@Composable
fun softProgressTrackColor(): Color =
    MaterialTheme.colorScheme.onSurface.copy(alpha = 0.10f)

/**
 * Gently mixes a semantic progress colour with the surface so even primary or
 * error does not glare against its card. The 10 % track keeps the remaining
 * contrast clearly visible.
 */
@Composable
fun softProgressIndicatorColor(
    base: Color = MaterialTheme.colorScheme.primary,
): Color = lerp(base, MaterialTheme.colorScheme.surface, 0.16f)

/** Parses the already-normalised `#RRGGBB` accent; null if Android rejects it. */
private fun parseAccentColor(hex: String): Color? = runCatching {
    Color(android.graphics.Color.parseColor(hex))
}.getOrNull()

/**
 * Builds a color scheme from a user-picked accent.
 *
 * Compose Material 3 has no `ColorScheme.fromSeed`, so the seed's hue and
 * saturation drive a small tonal palette: primary is M3's tone 40 in light and
 * tone 80 in dark, containers are the matching tone 90 / tone 30, and the
 * on-colours are the readable dark / light tones. Secondary reuses the hue at
 * 35 % saturation and tertiary rotates it 60°, so every accent-bearing role
 * stays related to the chosen colour while keeping text contrast. Roles that
 * do not carry the accent (error, background, surfaces, outline…) stay as the
 * hand-picked scheme for the current mode.
 */
private fun accentColorScheme(seed: Color, dark: Boolean): ColorScheme {
    val hsl = FloatArray(3)
    ColorUtils.colorToHSL(seed.toArgb(), hsl)
    val hue = hsl[0]
    val saturation = hsl[1]

    fun tone(lightness: Float, saturationScale: Float = 1f, hueShift: Float = 0f): Color {
        val next = floatArrayOf(
            ((hue + hueShift) % 360f + 360f) % 360f,
            (saturation * saturationScale).coerceIn(0f, 1f),
            lightness.coerceIn(0f, 1f),
        )
        return Color(ColorUtils.HSLToColor(next))
    }

    if (dark) {
        val primary = tone(0.80f)
        return DarkColorScheme.copy(
            primary = primary,
            onPrimary = tone(0.18f),
            primaryContainer = tone(0.30f),
            onPrimaryContainer = tone(0.90f, 0.85f),
            secondary = tone(0.78f, 0.35f),
            onSecondary = tone(0.20f, 0.35f),
            secondaryContainer = tone(0.30f, 0.35f),
            onSecondaryContainer = tone(0.90f, 0.35f),
            tertiary = tone(0.80f, 0.65f, 60f),
            onTertiary = tone(0.20f, 0.65f, 60f),
            tertiaryContainer = tone(0.30f, 0.65f, 60f),
            onTertiaryContainer = tone(0.90f, 0.65f, 60f),
            surfaceTint = primary,
            inversePrimary = tone(0.42f),
        )
    }

    val primary = tone(0.40f)
    return LightColorScheme.copy(
        primary = primary,
        onPrimary = Color.White,
        primaryContainer = tone(0.90f, 0.85f),
        onPrimaryContainer = tone(0.12f),
        secondary = tone(0.42f, 0.35f),
        onSecondary = Color.White,
        secondaryContainer = tone(0.92f, 0.35f),
        onSecondaryContainer = tone(0.14f, 0.35f),
        tertiary = tone(0.42f, 0.65f, 60f),
        onTertiary = Color.White,
        tertiaryContainer = tone(0.92f, 0.65f, 60f),
        onTertiaryContainer = tone(0.14f, 0.65f, 60f),
        surfaceTint = primary,
        inversePrimary = tone(0.80f),
    )
}
