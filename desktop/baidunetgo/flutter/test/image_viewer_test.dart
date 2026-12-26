/// 图片查看器（全屏浮层）：60% 黑遮罩、缩放、底部工具栏与详细信息。
import 'package:baidunetgo/core/models.dart';
import 'package:baidunetgo/core/store.dart';
import 'package:baidunetgo/design/tokens.dart';
import 'package:baidunetgo/screens/image_viewer_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _file = BngFile(
  name: '照片.jpg',
  path: '/照片/照片.jpg',
  isDir: false,
  size: 2048,
  mtime: 1700000000,
);

const _info = PreviewInfo(kind: 'image', url: 'http://127.0.0.1:9/x.jpg');

AppStore makeStore() {
  final store = AppStore()
    ..status = const CoreStatus(phase: CorePhase.ready, version: 'test');
  store.listing = const ListingState(dir: '/照片', files: [_file]);
  return store;
}

Widget wrap(Widget child) {
  bngTheme = BngTheme(BngColors.dark(const Color(0xFF5B8DEF)), AppThemeMode.dark);
  return MaterialApp(theme: bngTheme.toThemeData(), home: child);
}

void main() {
  testWidgets('全屏查看器：InteractiveViewer、60% 遮罩、三个工具栏动作', (tester) async {
    final store = makeStore();
    await tester.pumpWidget(
      wrap(ImageViewerPage(store: store, file: _file, info: _info)),
    );
    await tester.pump();

    expect(find.byType(InteractiveViewer), findsOneWidget);
    for (final label in ['移动', '删除', '查看详细信息']) {
      expect(find.text(label), findsOneWidget, reason: '缺少工具栏动作 $label');
    }

    expect(ImageViewerPage.backgroundOpacity, 0.6);
    final backdrop = tester.widget<Container>(
      find.byKey(const ValueKey('image-viewer-backdrop')),
    );
    expect(backdrop.color, isNotNull);
    // 黑色、alpha 0.6：背景 60% 不透明的深色遮罩。
    expect(backdrop.color!.r, 0);
    expect(backdrop.color!.g, 0);
    expect(backdrop.color!.b, 0);
    expect(backdrop.color!.a, closeTo(0.6, 1e-6));

    // 测试环境的 HttpClient 对网络图片返回 400：页面应落到错误态而不是抛异常。
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('图片载入失败'), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);
    expect(tester.takeException(), isNull);

    store.dispose();
  });

  testWidgets('关闭按钮关闭全屏查看器', (tester) async {
    final store = makeStore();
    await tester.pumpWidget(
      wrap(
        Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () => Navigator.of(context).push(
                  ImageViewerPage.route(
                      store: store, file: _file, info: _info),
                ),
                child: const Text('打开图片'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开图片'));
    await tester.pumpAndSettle();
    expect(find.byType(ImageViewerPage), findsOneWidget);

    await tester.tap(find.byTooltip('关闭'));
    await tester.pumpAndSettle();
    expect(find.byType(ImageViewerPage), findsNothing);
    store.dispose();
  });

  testWidgets('HEIC 载入失败时提示该格式可能无法在应用内解码', (tester) async {
    final store = makeStore();
    const file = BngFile(
      name: '照片.heic',
      path: '/照片/照片.heic',
      isDir: false,
      size: 4096,
      mtime: 1700000000,
    );
    const info =
        PreviewInfo(kind: 'image', url: 'http://127.0.0.1:9/x.heic');
    await tester.pumpWidget(
      wrap(ImageViewerPage(store: store, file: file, info: info)),
    );
    await tester.pump();

    // 测试环境的 HttpClient 对网络图片返回 400，正好落到 errorBuilder。
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('图片载入失败'), findsOneWidget);
    expect(
      find.textContaining('该格式可能无法在应用内解码（HEIC）'),
      findsOneWidget,
    );
    expect(find.text('重试'), findsOneWidget);
    expect(tester.takeException(), isNull);

    store.dispose();
  });

  testWidgets('双击在 1× 与 2.5× 之间切换', (tester) async {
    final store = makeStore();
    await tester.pumpWidget(
      wrap(ImageViewerPage(store: store, file: _file, info: _info)),
    );
    await tester.pump();

    double scale() => tester
        .widget<InteractiveViewer>(find.byType(InteractiveViewer))
        .transformationController!
        .value
        .getMaxScaleOnAxis();

    expect(scale(), 1.0);

    Future<void> doubleTap() async {
      const spot = Offset(40, 300);
      await tester.tapAt(spot);
      // 两次点击要间隔 > kDoubleTapMinTime(40ms)，否则不认作双击。
      await tester.pump(const Duration(milliseconds: 80));
      await tester.tapAt(spot);
      // 第一帧只是让缩放的 ticker 起跑（此时 elapsed 仍是 0），再推进 250ms。
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
    }

    await doubleTap();
    expect(scale(), greaterThan(2.0));
    await doubleTap();
    expect(scale(), closeTo(1.0, 0.01));

    store.dispose();
  });

  testWidgets('查看详细信息：名称、位置等行，长值可选文本', (tester) async {
    final store = makeStore();
    await tester.pumpWidget(
      wrap(ImageViewerPage(store: store, file: _file, info: _info)),
    );
    await tester.pump();

    await tester.tap(find.text('查看详细信息'));
    await tester.pumpAndSettle();

    expect(find.text('位置'), findsOneWidget);
    expect(find.text('/照片/照片.jpg'), findsOneWidget);
    expect(find.text('大小'), findsOneWidget);
    expect(find.text('修改时间'), findsOneWidget);
    expect(find.text('类型'), findsOneWidget);
    expect(find.text('图片'), findsOneWidget);
    // ctime = 0、md5 为空：这两行不出现。
    expect(find.text('创建时间'), findsNothing);
    expect(find.text('MD5'), findsNothing);
    expect(find.text('照片.jpg'), findsWidgets);
    expect(find.byType(SelectableText), findsWidgets);

    store.dispose();
  });
}
