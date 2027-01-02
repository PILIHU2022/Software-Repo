/// 设计 token：颜色、圆角、间距、字号、动画，桌面与 Android 共用。
library;

import 'package:flutter/material.dart';

import 'motion.dart';

/// 一套颜色。
class BngColors {
  final Brightness brightness;
  final Color background;
  final Color surface;
  final Color surfaceHigh;
  final Color surfaceHigher;
  final Color outline;
  final Color text;
  final Color muted;
  final Color accent;
  final Color onAccent;
  final Color danger;
  final Color warning;
  final Color success;
  final Color folder;
  final Color image;
  final Color video;
  final Color document;

  const BngColors({
    required this.brightness,
    required this.background,
    required this.surface,
    required this.surfaceHigh,
    required this.surfaceHigher,
    required this.outline,
    required this.text,
    required this.muted,
    required this.accent,
    required this.onAccent,
    required this.danger,
    required this.warning,
    required this.success,
    required this.folder,
    required this.image,
    required this.video,
    required this.document,
  });

  bool get isDark => brightness == Brightness.dark;

  /// 进度条轨道：10% 前景色，浅色/深色下都自然融入卡片。
  Color get progressTrack => text.withValues(alpha: 0.10);

  /// 进度填充：与所在表面轻混 16%，降低荧光感又保持可辨。
  Color progressFill([Color? base]) =>
      Color.lerp(base ?? accent, surface, 0.16) ?? (base ?? accent);

  /// 深色主题：比纯黑柔和，卡片按层抬升，接近 123pan 的深色与 Fluent。
  static BngColors dark(Color accent) => BngColors(
    brightness: Brightness.dark,
    background: const Color(0xFF121418),
    surface: const Color(0xFF1A1D23),
    surfaceHigh: const Color(0xFF22262E),
    surfaceHigher: const Color(0xFF2B303A),
    outline: const Color(0xFF343A45),
    text: const Color(0xFFE9ECF2),
    muted: const Color(0xFF98A2B3),
    accent: accent,
    onAccent: Colors.white,
    danger: const Color(0xFFF87171),
    warning: const Color(0xFFFBBF24),
    success: const Color(0xFF4ADE80),
    folder: const Color(0xFFF5C451),
    image: const Color(0xFF7DD3FC),
    video: const Color(0xFFC4B5FD),
    document: const Color(0xFF93C5FD),
  );

  /// 浅色主题：白色卡片、淡蓝背景。
  static BngColors light(Color accent) => BngColors(
    brightness: Brightness.light,
    background: const Color(0xFFF3F6FB),
    surface: const Color(0xFFFFFFFF),
    surfaceHigh: const Color(0xFFF7F9FC),
    surfaceHigher: const Color(0xFFEDF2F9),
    outline: const Color(0xFFDCE3EE),
    text: const Color(0xFF1B2330),
    muted: const Color(0xFF667085),
    accent: accent,
    onAccent: Colors.white,
    danger: const Color(0xFFDC2626),
    warning: const Color(0xFFD97706),
    success: const Color(0xFF16A34A),
    folder: const Color(0xFFEAB308),
    image: const Color(0xFF0EA5E9),
    video: const Color(0xFF8B5CF6),
    document: const Color(0xFF2563EB),
  );
}

/// 间距与圆角。
class BngSpace {
  static const double xs = 4;
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
  static const double xl = 24;
  static const double xxl = 32;

  static const double radiusSm = 10;
  static const double radiusMd = 14;
  static const double radiusLg = 20;
  static const double radiusXl = 26;
  static const double radiusPill = 999;

  static const double sidebar = 248;
  static const double rail = 84;
  static const double contentMax = 1180;
}

/// 字号层级。
class BngType {
  static const TextStyle display = TextStyle(
    fontSize: 28,
    fontWeight: FontWeight.w700,
    letterSpacing: -0.5,
    height: 1.2,
  );
  static const TextStyle title = TextStyle(
    fontSize: 20,
    fontWeight: FontWeight.w700,
    letterSpacing: -0.2,
    height: 1.25,
  );
  static const TextStyle heading = TextStyle(
    fontSize: 16,
    fontWeight: FontWeight.w600,
    height: 1.3,
  );
  static const TextStyle body = TextStyle(fontSize: 14, height: 1.4);
  static const TextStyle bodyStrong = TextStyle(
    fontSize: 14,
    fontWeight: FontWeight.w600,
    height: 1.4,
  );
  static const TextStyle small = TextStyle(fontSize: 12, height: 1.35);
  static const TextStyle tiny = TextStyle(fontSize: 11, height: 1.3);
  static const TextStyle mono = TextStyle(
    fontSize: 12,
    height: 1.4,
    fontFamily: 'monospace',
  );
}

/// 动画时长与曲线。
class BngMotion {
  static const Duration hover = Duration(milliseconds: 120);
  static const Duration press = Duration(milliseconds: 100);
  static const Duration fade = Duration(milliseconds: 160);
  static const Duration panel = Duration(milliseconds: 200);
  static const Duration switcher = Duration(milliseconds: 220);
  static const Duration enter = Duration(milliseconds: 300);
  static const Curve curve = Curves.easeOutCubic;

  /// M3 emphasized decelerate（入场）：前段快、尾段柔和落位。
  static const Cubic curveDecelerate = Cubic(0.05, 0.7, 0.1, 1);

  /// M3 emphasized accelerate（退场）：干脆离开。
  static const Cubic curveAccelerate = Cubic(0.3, 0, 0.8, 0.15);
}

/// 让界面拿到这套 token。
class BngTheme {
  final BngColors colors;
  final AppThemeMode mode;
  const BngTheme(this.colors, this.mode);

  ThemeData toThemeData() {
    final scheme =
        ColorScheme.fromSeed(
          seedColor: colors.accent,
          brightness: colors.brightness,
        ).copyWith(
          surface: colors.surface,
          surfaceContainerHighest: colors.surfaceHigh,
          outline: colors.outline,
          primary: colors.accent,
          onPrimary: colors.onAccent,
          error: colors.danger,
        );
    return ThemeData(
      colorScheme: scheme,
      scaffoldBackgroundColor: colors.background,
      useMaterial3: true,
      fontFamilyFallback: const [
        'PingFang SC',
        'Source Han Sans SC',
        'Noto Sans CJK SC',
        'Noto Sans SC',
        'Microsoft YaHei',
        'sans-serif',
      ],
      textTheme: TextTheme(
        displaySmall: BngType.display.copyWith(color: colors.text),
        titleLarge: BngType.title.copyWith(color: colors.text),
        titleMedium: BngType.heading.copyWith(color: colors.text),
        bodyMedium: BngType.body.copyWith(color: colors.text),
        bodySmall: BngType.small.copyWith(color: colors.muted),
        labelSmall: BngType.tiny.copyWith(color: colors.muted),
      ),
      dividerColor: colors.outline,
      splashFactory: InkSparkle.splashFactory,
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: {
          TargetPlatform.linux: BngPageTransitionsBuilder(),
          TargetPlatform.windows: BngPageTransitionsBuilder(),
          TargetPlatform.macOS: BngPageTransitionsBuilder(),
          TargetPlatform.android: BngPageTransitionsBuilder(),
          TargetPlatform.iOS: BngPageTransitionsBuilder(),
          TargetPlatform.fuchsia: BngPageTransitionsBuilder(),
        },
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: colors.progressFill(),
        linearTrackColor: colors.progressTrack,
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? colors.onAccent
              : colors.muted,
        ),
        trackColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? colors.accent
              : colors.surfaceHigher,
        ),
        trackOutlineColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? Colors.transparent
              : colors.outline,
        ),
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: colors.surfaceHigher,
          borderRadius: BorderRadius.circular(BngSpace.radiusSm),
        ),
        textStyle: BngType.small.copyWith(color: colors.text),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: colors.surfaceHigh,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(BngSpace.radiusMd),
        ),
        textStyle: BngType.body.copyWith(color: colors.text),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: colors.surfaceHigh,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(BngSpace.radiusXl),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: colors.surfaceHigher,
        contentTextStyle: BngType.body.copyWith(color: colors.text),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(BngSpace.radiusMd),
        ),
      ),
    );
  }
}

/// 界面主题模式。
enum AppThemeMode { system, dark, light }

/// 全局 token（由 BngApp 设置）。
BngTheme bngTheme = BngTheme(
  BngColors.dark(const Color(0xFF5B8DEF)),
  AppThemeMode.dark,
);
