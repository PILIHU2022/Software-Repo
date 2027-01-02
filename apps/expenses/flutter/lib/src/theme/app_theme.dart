import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../state/app_scope.dart';

class AppPresets {
  static const presets = <String, (String, Color)>{
    'tilla': ('Tilla Teal', Color(0xFF00C9B7)),
    'ocean': ('Ocean', Color(0xFF2F80ED)),
    'violet': ('Violet', Color(0xFF7C5CFF)),
    'forest': ('Forest', Color(0xFF2E9E5B)),
    'sunset': ('Sunset', Color(0xFFF2994A)),
    'rose': ('Rose', Color(0xFFE85D75)),
    'graphite': ('Graphite', Color(0xFF7C8B99)),
    'catppuccin': ('Catppuccin', Color(0xFF89B4FA)),
  };

  static Color seedFor(String presetId) =>
      (presets[presetId] ?? presets['tilla']!).$2;
}

/// MD3 Expressive shape scale (wider radii + clear jump between steps).
const ShapeBorder expressiveExtraSmall = RoundedRectangleBorder(
  borderRadius: BorderRadius.all(Radius.circular(12)),
);
const ShapeBorder expressiveSmall = RoundedRectangleBorder(
  borderRadius: BorderRadius.all(Radius.circular(16)),
);
const ShapeBorder expressiveMedium = RoundedRectangleBorder(
  borderRadius: BorderRadius.all(Radius.circular(24)),
);
const ShapeBorder expressiveLarge = RoundedRectangleBorder(
  borderRadius: BorderRadius.all(Radius.circular(32)),
);

/// WCAG 2.x contrast ratio between two opaque colors.
double colorContrastRatio(Color a, Color b) {
  final aLuminance = a.computeLuminance();
  final bLuminance = b.computeLuminance();
  final lighter = aLuminance > bLuminance ? aLuminance : bLuminance;
  final darker = aLuminance > bLuminance ? bLuminance : aLuminance;
  return (lighter + 0.05) / (darker + 0.05);
}

/// Resolves a translucent color to its effective color on [background].
Color compositeOn(Color foreground, Color background) {
  return Color.alphaBlend(foreground, background);
}

/// A muted fill for progress indicators on regular theme surfaces.
Color softProgressFill(ColorScheme scheme, {Color? base}) {
  final softBase =
      Color.lerp(scheme.primary, scheme.surface, 0.28) ?? scheme.primary;
  if (base == null) return softBase;
  return Color.lerp(base, softBase, 0.22) ?? base;
}

/// Surface-friendly progress fill that keeps a category's hue readable.
Color softProgressIndicatorColor(ColorScheme scheme, [Color? base]) {
  final source = base ?? scheme.primary;
  return Color.lerp(source, scheme.surface, 0.26) ?? source;
}

/// A low-contrast progress track for regular theme surfaces.
Color softProgressTrackColor(ColorScheme scheme) {
  return scheme.primary.withValues(alpha: 0.09);
}

/// Progress fill blended into a colored tile or gradient surface.
Color softOnSurfaceProgressFill(Color foreground, Color background) {
  return Color.lerp(foreground, background, 0.34) ?? foreground;
}

ThemeData buildAppTheme(
  AppThemeConfig config,
  Brightness brightness, {
  ColorScheme? dynamicScheme,
}) {
  final dark = brightness == Brightness.dark;
  ColorScheme scheme =
      dynamicScheme ??
      ColorScheme.fromSeed(
        seedColor: config.seedColor,
        brightness: brightness,
        contrastLevel: 0.0,
      );

  if (!dynamicSchemeAvailable(dynamicScheme)) {
    // Tilla-inspired tinted surfaces for light/dark presets.
    if (!dark) {
      final bg = Color.alphaBlend(
        config.seedColor.withValues(alpha: 0.05),
        const Color(0xFFF6FBF8),
      );
      scheme = scheme.copyWith(
        surface: bg,
        surfaceContainerLowest: const Color(0xFFFFFFFF),
        surfaceContainerLow: Color.alphaBlend(
          config.seedColor.withValues(alpha: 0.07),
          Colors.white,
        ),
        surfaceContainer: Color.alphaBlend(
          config.seedColor.withValues(alpha: 0.10),
          Colors.white,
        ),
        surfaceContainerHigh: Color.alphaBlend(
          config.seedColor.withValues(alpha: 0.14),
          Colors.white,
        ),
        surfaceContainerHighest: Color.alphaBlend(
          config.seedColor.withValues(alpha: 0.18),
          Colors.white,
        ),
      );
    } else {
      final bg = config.amoled
          ? Colors.black
          : Color.alphaBlend(
              config.seedColor.withValues(alpha: 0.07),
              const Color(0xFF0E1513),
            );
      scheme = scheme.copyWith(
        surface: bg,
        surfaceContainerLowest: Color.alphaBlend(
          config.seedColor.withValues(alpha: 0.10),
          const Color(0xFF0E1513),
        ),
        surfaceContainerLow: Color.alphaBlend(
          config.seedColor.withValues(alpha: 0.12),
          const Color(0xFF141D1A),
        ),
        surfaceContainer: Color.alphaBlend(
          config.seedColor.withValues(alpha: 0.15),
          const Color(0xFF1A2420),
        ),
        surfaceContainerHigh: Color.alphaBlend(
          config.seedColor.withValues(alpha: 0.18),
          const Color(0xFF222D29),
        ),
        surfaceContainerHighest: Color.alphaBlend(
          config.seedColor.withValues(alpha: 0.22),
          const Color(0xFF2B3732),
        ),
      );
    }
  } else if (dark && config.amoled) {
    scheme = scheme.copyWith(surface: Colors.black);
  }

  final radius = const RoundedRectangleBorder(
    borderRadius: BorderRadius.all(Radius.circular(24)),
  );

  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    colorScheme: scheme,
    scaffoldBackgroundColor: scheme.surface,
    visualDensity: VisualDensity.standard,
    fontFamily: 'Roboto',
    splashFactory: InkSparkle.splashFactory,
    cardTheme: CardThemeData(
      elevation: 0,
      color: scheme.surfaceContainerLow,
      shape: radius,
      clipBehavior: Clip.antiAlias,
    ),
    navigationBarTheme: NavigationBarThemeData(
      height: 80,
      elevation: 0,
      backgroundColor: scheme.surfaceContainer,
      indicatorColor: scheme.secondaryContainer,
      labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
      indicatorShape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(20)),
      ),
    ),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      elevation: 0,
      highlightElevation: 2,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(22)),
      ),
      backgroundColor: scheme.primaryContainer,
      foregroundColor: scheme.onPrimaryContainer,
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(48, 52),
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(20)),
        ),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(48, 52),
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(20)),
        ),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: scheme.surfaceContainerHighest.withValues(alpha: 0.65),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(20),
        borderSide: BorderSide.none,
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(20),
        borderSide: BorderSide.none,
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(20),
        borderSide: BorderSide(color: scheme.primary, width: 2),
      ),
      contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
    ),
    chipTheme: ChipThemeData(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      side: BorderSide.none,
      backgroundColor: scheme.surfaceContainerHigh,
      selectedColor: scheme.secondaryContainer,
      labelStyle: TextStyle(
        color: scheme.onSurface,
        fontWeight: FontWeight.w600,
      ),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
    ),
    dialogTheme: DialogThemeData(
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(32)),
      ),
      backgroundColor: scheme.surfaceContainerHigh,
    ),
    bottomSheetTheme: BottomSheetThemeData(
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(32)),
      ),
      backgroundColor: scheme.surfaceContainerLow,
      showDragHandle: true,
      dragHandleColor: scheme.onSurfaceVariant.withValues(alpha: 0.4),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: scheme.surface,
      surfaceTintColor: Colors.transparent,
      scrolledUnderElevation: 0,
      centerTitle: false,
      systemOverlayStyle: dark
          ? SystemUiOverlayStyle.light
          : SystemUiOverlayStyle.dark,
      titleTextStyle: TextStyle(
        color: scheme.onSurface,
        fontSize: 26,
        fontWeight: FontWeight.w800,
        letterSpacing: -0.5,
      ),
    ),
    dividerTheme: DividerThemeData(
      color: scheme.outlineVariant.withValues(alpha: 0.45),
      thickness: 1,
      space: 1,
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: softProgressIndicatorColor(scheme),
      linearTrackColor: softProgressTrackColor(scheme),
    ),
  );
}

bool dynamicSchemeAvailable(ColorScheme? scheme) => scheme != null;

/// MD3 Expressive motion curves and durations.
class AppMotion {
  static const pressDuration = Duration(milliseconds: 120);
  static const switchDuration = Duration(milliseconds: 240);
  static const emphasisDuration = Duration(milliseconds: 420);
  static const curve = Cubic(0.2, 0, 0, 1);
  static const emphasizedDecelerate = Cubic(0.05, 0.7, 0.1, 1);
}

bool animationsDisabled(BuildContext context) {
  return MediaQuery.maybeOf(context)?.disableAnimations ?? false;
}
