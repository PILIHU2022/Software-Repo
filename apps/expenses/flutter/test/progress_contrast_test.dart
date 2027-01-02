import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:recurring_expense_tracker_flutter/src/theme/app_theme.dart';
import 'package:recurring_expense_tracker_flutter/src/widgets/subscription_card.dart';

const _white = Color(0xFFFFFFFF);
const _ink = Color(0xFF101412);
const _deepTile = Color(0xFF1E2422);
const _netflixRed = Color(0xFFE50914);
const _spotifyGreen = Color(0xFF1DB954);
const _brandBlue = Color(0xFF0070D1);
const _brandPurple = Color(0xFF7C5CFF);

void main() {
  group('contrast helpers', () {
    test('black and white reach the WCAG maximum', () {
      expect(colorContrastRatio(Colors.black, Colors.white), closeTo(21, 0.01));
      expect(colorContrastRatio(Colors.white, Colors.black), closeTo(21, 0.01));
    });

    test('identical colors have no contrast', () {
      expect(colorContrastRatio(_ink, _ink), closeTo(1, 0.001));
      expect(colorContrastRatio(_netflixRed, _netflixRed), closeTo(1, 0.001));
    });

    test(
      'compositeOn resolves translucent colors against their background',
      () {
        expect(compositeOn(_white, Colors.black), Colors.white);
        final blended = compositeOn(
          _white.withValues(alpha: 0.5),
          Colors.black,
        );
        expect((blended.toARGB32() >> 24) & 0xFF, 0xFF);
        expect((blended.toARGB32() >> 16) & 0xFF, inInclusiveRange(127, 128));
      },
    );
  });

  group('colored tile progress contrast', () {
    const backgrounds = <Color>[
      _white,
      _deepTile,
      _netflixRed,
      _spotifyGreen,
      _brandBlue,
      _brandPurple,
    ];

    for (final background in backgrounds) {
      test('soft fill on ${background.toARGB32().toRadixString(16)}', () {
        final foreground = readableOn(background);
        final fill = softOnSurfaceProgressFill(foreground, background);
        final track = foreground.withValues(alpha: 0.10);

        final pureContrast = colorContrastRatio(foreground, background);
        final fillContrast = colorContrastRatio(
          compositeOn(fill, background),
          background,
        );
        final trackContrast = colorContrastRatio(
          compositeOn(track, background),
          background,
        );

        expect(fillContrast, lessThan(pureContrast));
        expect(fillContrast, lessThanOrEqualTo(pureContrast * 0.75));
        expect(fillContrast, greaterThan(1.25));
        expect(trackContrast, lessThan(fillContrast));
        expect(
          colorContrastRatio(
            compositeOn(fill, background),
            compositeOn(track, background),
          ),
          greaterThanOrEqualTo(1.2),
        );
      });
    }
  });

  group('gradient hero progress contrast', () {
    for (final brightness in Brightness.values) {
      test(
        '${brightness.name} primaryContainer keeps a readable soft fill',
        () {
          final scheme = ColorScheme.fromSeed(
            seedColor: const Color(0xFF00C9B7),
            brightness: brightness,
          );
          final background = scheme.primaryContainer;
          final foreground = scheme.onPrimaryContainer;
          final fill = softOnSurfaceProgressFill(foreground, background);
          final track = foreground.withValues(alpha: 0.10);

          final pureContrast = colorContrastRatio(foreground, background);
          final fillContrast = colorContrastRatio(
            compositeOn(fill, background),
            background,
          );
          final trackContrast = colorContrastRatio(
            compositeOn(track, background),
            background,
          );

          expect(fillContrast, lessThan(pureContrast));
          expect(fillContrast, greaterThan(1.25));
          expect(trackContrast, lessThan(fillContrast));
          expect(
            colorContrastRatio(
              compositeOn(fill, background),
              compositeOn(track, background),
            ),
            greaterThanOrEqualTo(1.2),
          );
        },
      );
    }
  });

  group('theme surface progress contrast', () {
    for (final brightness in Brightness.values) {
      test('${brightness.name} scheme fill and track stay muted', () {
        final scheme = ColorScheme.fromSeed(
          seedColor: const Color(0xFF00C9B7),
          brightness: brightness,
        );
        final primaryContrast = colorContrastRatio(
          scheme.primary,
          scheme.surface,
        );
        final fill = softProgressIndicatorColor(scheme);
        final track = softProgressTrackColor(scheme);
        final fillContrast = colorContrastRatio(fill, scheme.surface);
        final trackContrast = colorContrastRatio(
          compositeOn(track, scheme.surface),
          scheme.surface,
        );

        expect(fillContrast, lessThan(primaryContrast));
        expect(trackContrast, lessThan(fillContrast));
        expect(trackContrast, greaterThan(1));
      });

      test('${brightness.name} category hue is softened toward surface', () {
        final scheme = ColorScheme.fromSeed(
          seedColor: const Color(0xFF00C9B7),
          brightness: brightness,
        );
        final fill = softProgressIndicatorColor(scheme, _netflixRed);
        expect(
          colorContrastRatio(fill, scheme.surface),
          lessThan(colorContrastRatio(_netflixRed, scheme.surface)),
        );
      });
    }
  });

  testWidgets('RenewalWaveBar builds with painter parameters intact', (
    tester,
  ) async {
    const color = Color(0xFF2F80ED);
    const trackColor = Color(0x332F80ED);

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 240,
            child: RenewalWaveBar(
              progress: 0.5,
              color: color,
              trackColor: trackColor,
              phase: 0.25,
            ),
          ),
        ),
      ),
    );

    expect(tester.takeException(), isNull);
    final customPaint = tester.widget<CustomPaint>(
      find.descendant(
        of: find.byType(RenewalWaveBar),
        matching: find.byType(CustomPaint),
      ),
    );
    expect(customPaint.painter, isNotNull);

    final dynamic painter = customPaint.painter;
    expect(painter.progress, 0.5);
    expect(painter.color, color);
    expect(painter.trackColor, trackColor);
    expect(painter.phase, 0.25);
  });
}
