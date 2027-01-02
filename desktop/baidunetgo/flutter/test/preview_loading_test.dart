/// 预览进度横幅：单位格式、确定/不确定进度条、无障碍标签，以及把图片
/// 分块事件换算成累计字节/速度的 [BngTrackedNetworkImage]。
import 'package:baidunetgo/design/tokens.dart';
import 'package:baidunetgo/design/widgets.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget wrap(Widget child) {
  bngTheme = BngTheme(
    BngColors.dark(const Color(0xFF5B8DEF)),
    AppThemeMode.dark,
  );
  return MaterialApp(
    theme: bngTheme.toThemeData(),
    home: Scaffold(body: Center(child: child)),
  );
}

/// 只发分块事件、不产生真实图片的 provider，用来验证进度换算。
class _ChunkCompleter extends ImageStreamCompleter {
  void chunk(int loaded, int? total) => reportImageChunkEvent(
    ImageChunkEvent(cumulativeBytesLoaded: loaded, expectedTotalBytes: total),
  );
}

class _ChunkImageProvider extends ImageProvider<_ChunkImageProvider> {
  final completer = _ChunkCompleter();

  @override
  Future<_ChunkImageProvider> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture<_ChunkImageProvider>(this);

  @override
  ImageStreamCompleter loadImage(
    _ChunkImageProvider key,
    ImageDecoderCallback decode,
  ) => completer;
}

void main() {
  test('速度格式：B/s、KB/s、MB/s', () {
    expect(formatSpeedText(0), '0 B/s');
    expect(formatSpeedText(-4), '0 B/s');
    expect(formatSpeedText(820), '820 B/s');
    expect(formatSpeedText(1024), '1.0 KB/s');
    expect(formatSpeedText(1887436.8), '1.8 MB/s');
  });

  test('字节格式：B、KB、MB', () {
    expect(formatBytesText(0), '0 B');
    expect(formatBytesText(999), '999 B');
    expect(formatBytesText(1024), '1.0 KB');
    expect(formatBytesText(1258291), '1.2 MB');
    expect(formatBytesText(3145728), '3.0 MB');
  });

  testWidgets('横幅显示标签、百分比、字节与速度', (tester) async {
    await tester.pumpWidget(
      wrap(
        const PreviewLoadingBanner(
          label: '正在获取 PDF',
          percent: 0.42,
          done: 1258291,
          total: 3145728,
          speed: 1887436.8,
        ),
      ),
    );
    expect(find.text('正在获取 PDF'), findsOneWidget);
    expect(find.text('42%'), findsOneWidget);
    expect(find.text('已缓存 1.2 MB / 3.0 MB'), findsOneWidget);
    expect(find.text('下载速度 1.8 MB/s'), findsOneWidget);
    final bar = tester.widget<LinearProgressIndicator>(
      find.byType(LinearProgressIndicator),
    );
    expect(bar.value, closeTo(0.42, 1e-9));
  });

  testWidgets('总大小未知时用不确定进度条', (tester) async {
    await tester.pumpWidget(
      wrap(const PreviewLoadingBanner(label: '正在获取图片', done: 4096)),
    );
    expect(find.text('已缓存 4.0 KB'), findsOneWidget);
    final bar = tester.widget<LinearProgressIndicator>(
      find.byType(LinearProgressIndicator),
    );
    expect(bar.value, isNull);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
  });

  testWidgets('横幅带无障碍语义标签', (tester) async {
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(
      wrap(
        const PreviewLoadingBanner(
          label: '正在获取 PDF',
          percent: 0.5,
          done: 1024,
          total: 2048,
          speed: 1024,
        ),
      ),
    );
    expect(find.bySemanticsLabel(RegExp('正在获取 PDF')), findsOneWidget);
    handle.dispose();
  });

  testWidgets('分块事件换算成累计字节、总大小与平滑速度', (tester) async {
    final provider = _ChunkImageProvider();
    PreviewFetch? seen;
    await tester.pumpWidget(
      wrap(
        BngTrackedNetworkImage(
          image: provider,
          errorBuilder: (_, __, ___) => const Text('图片载入失败'),
          onProgress: (fetch) => seen = fetch,
        ),
      ),
    );
    provider.completer.chunk(1000, 4000);
    await tester.pump();
    expect(seen, isNotNull);
    expect(seen!.loaded, 1000);
    expect(seen!.total, 4000);
    expect(seen!.fraction, closeTo(0.25, 1e-9));

    // 真实等一小会儿，让两次分块之间有可测的时间差。
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    provider.completer.chunk(3000, 4000);
    await tester.pump();
    expect(seen!.loaded, 3000);
    expect(seen!.fraction, closeTo(0.75, 1e-9));
    expect(seen!.speed, greaterThan(0));
  });
}
