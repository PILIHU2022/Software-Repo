/// PDF 阅读：加载中轮询后端获取进度并显示顶部横幅，就绪后停止轮询；
/// AppBar 显示当前页（视口中心所在页），滚动时更新，页下细进度条同步。
import 'dart:async';

import 'package:baidunetgo/core/api.dart';
import 'package:baidunetgo/core/models.dart';
import 'package:baidunetgo/core/store.dart';
import 'package:baidunetgo/design/tokens.dart';
import 'package:baidunetgo/screens/pdf_viewer.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeApi extends ApiClient {
  _FakeApi(this.doc, {this.progress})
    : super(const CoreEndpoint(1, 'test-token'));

  final Future<PdfDoc> doc;
  final PreviewProgress? progress;
  int progressCalls = 0;

  @override
  Future<PdfDoc> pdfInfo(String path) => doc;

  @override
  Future<PreviewProgress> previewProgress(String path) async {
    progressCalls++;
    return progress ?? const PreviewProgress(path: '/论文.pdf');
  }

  @override
  String pdfPageUrl(String path, int index, {int width = 1200}) =>
      'http://127.0.0.1:1/api/pdf/page?index=$index&width=$width';
}

class _FakeStore extends AppStore {
  _FakeStore(this.fake);
  final _FakeApi fake;

  @override
  bool get hasApi => true;

  @override
  ApiClient get api => fake;
}

Widget wrap(Widget child) {
  bngTheme = BngTheme(
    BngColors.dark(const Color(0xFF5B8DEF)),
    AppThemeMode.dark,
  );
  return MaterialApp(theme: bngTheme.toThemeData(), home: child);
}

PdfDoc threePages() => PdfDoc.fromJson({
  'count': 3,
  'pages': [
    [595.0, 842.0],
    [595.0, 842.0],
    [595.0, 842.0],
  ],
});

void main() {
  testWidgets('加载中显示获取进度横幅，就绪后停止轮询并显示页码', (tester) async {
    final completer = Completer<PdfDoc>();
    final fake = _FakeApi(
      completer.future,
      progress: const PreviewProgress(
        path: '/论文.pdf',
        phase: 'fetching',
        done: 1000,
        total: 4000,
        speed: 1024,
        percent: 25,
      ),
    );
    final store = _FakeStore(fake);
    await tester.pumpWidget(
      wrap(
        PdfViewerPage(
          store: store,
          file: const BngFile(name: '论文.pdf', path: '/论文.pdf', isDir: false),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('正在获取 PDF'), findsOneWidget);
    expect(find.text('正在渲染 PDF…'), findsOneWidget);

    // 计时器到点后再拉一次进度。
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump();
    expect(find.text('25%'), findsOneWidget);
    expect(find.text('已缓存 1000 B / 3.9 KB'), findsOneWidget);
    expect(find.text('下载速度 1.0 KB/s'), findsOneWidget);
    expect(fake.progressCalls, greaterThanOrEqualTo(2));

    // 页信息回来：横幅消失，页码出现。
    completer.complete(threePages());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('正在获取 PDF'), findsNothing);
    expect(find.text('第 1 / 3 页'), findsOneWidget);
    expect(find.text('共 3 页'), findsOneWidget);
    expect(find.byKey(const ValueKey('pdf-page-progress')), findsOneWidget);

    // 就绪后再等两轮：轮询已经停了。
    final callsAtReady = fake.progressCalls;
    await tester.pump(const Duration(seconds: 1));
    expect(fake.progressCalls, callsAtReady);

    store.dispose();
  });

  testWidgets('滚动时当前页跟着视口中心更新', (tester) async {
    // 固定窗口尺寸，页高（宽度 × 842/595）与滚动距离才可预期。
    await tester.binding.setSurfaceSize(const Size(800, 600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final fake = _FakeApi(Future.value(threePages()));
    final store = _FakeStore(fake);
    await tester.pumpWidget(
      wrap(
        PdfViewerPage(
          store: store,
          file: const BngFile(name: '论文.pdf', path: '/论文.pdf', isDir: false),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('第 1 / 3 页'), findsOneWidget);

    // 每页按宽度 800、595×842 的比例约 1132 高。一次拖动 500 左右，
    // 三次后视口中心落在第二页（测试里单次拖动距离太大时滚动惯性会回弹，
    // 所以用多次小拖动模拟真实的连续滑动）。
    Future<void> scrollDown(int times) async {
      for (var i = 0; i < times; i++) {
        await tester.drag(find.byType(ListView), const Offset(0, -500));
        await tester.pumpAndSettle();
      }
    }

    await scrollDown(3);
    expect(find.text('第 2 / 3 页'), findsOneWidget);

    // 再滚到列表末尾，中心进入第三页。
    await scrollDown(3);
    expect(find.text('第 3 / 3 页'), findsOneWidget);

    final bar = tester.widget<LinearProgressIndicator>(
      find.byKey(const ValueKey('pdf-page-progress')),
    );
    expect(bar.value, closeTo(1.0, 1e-9));

    store.dispose();
  });

  testWidgets('渲染失败的一页保留页位并在顶部显示失败与重试', (tester) async {
    final fake = _FakeApi(Future.value(threePages()));
    final store = _FakeStore(fake);
    await tester.pumpWidget(
      wrap(
        PdfViewerPage(
          store: store,
          file: const BngFile(name: '论文.pdf', path: '/论文.pdf', isDir: false),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('第 1 页渲染失败'), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);
    // 失败页仍占着整页高度，页码与滚动位置不会跳。
    expect(find.text('第 1 / 3 页'), findsOneWidget);

    store.dispose();
  });

  testWidgets('解析阶段横幅显示「正在解析 PDF」', (tester) async {
    final completer = Completer<PdfDoc>();
    final fake = _FakeApi(
      completer.future,
      progress: const PreviewProgress(
        path: '/论文.pdf',
        phase: 'parsing',
        done: 4000,
        total: 4000,
        percent: 100,
      ),
    );
    final store = _FakeStore(fake);
    await tester.pumpWidget(
      wrap(
        PdfViewerPage(
          store: store,
          file: const BngFile(name: '论文.pdf', path: '/论文.pdf', isDir: false),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump();
    expect(find.text('正在解析 PDF'), findsOneWidget);
    expect(find.text('正在获取 PDF'), findsNothing);
    expect(find.text('100%'), findsOneWidget);

    completer.complete(threePages());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    store.dispose();
  });

  testWidgets('横版短页（页高约 250、视口约 740）打开时仍显示第 1 页', (tester) async {
    await tester.binding.setSurfaceSize(const Size(800, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final doc = PdfDoc.fromJson({
      'count': 3,
      'pages': [
        [842.0, 250.0],
        [842.0, 250.0],
        [842.0, 250.0],
      ],
    });
    final store = _FakeStore(_FakeApi(Future.value(doc)));
    await tester.pumpWidget(
      wrap(
        PdfViewerPage(
          store: store,
          file: const BngFile(name: '宽页.pdf', path: '/宽页.pdf', isDir: false),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    // 视口中心在 offset 0 已经落到第 2 页，但打开时应显示第 1 页。
    expect(find.text('第 1 / 3 页'), findsOneWidget);

    // 滚到列表末尾则收口到最后一页。
    await tester.drag(find.byType(ListView), const Offset(0, -120));
    await tester.pumpAndSettle();
    expect(find.text('第 3 / 3 页'), findsOneWidget);
    store.dispose();
  });

  testWidgets('pdfInfo 抛 TimeoutException 时显示错误态并停止轮询', (tester) async {
    final completer = Completer<PdfDoc>();
    final fake = _FakeApi(completer.future);
    final store = _FakeStore(fake);
    await tester.pumpWidget(
      wrap(
        PdfViewerPage(
          store: store,
          file: const BngFile(name: '论文.pdf', path: '/论文.pdf', isDir: false),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    final callsBefore = fake.progressCalls;
    expect(callsBefore, greaterThanOrEqualTo(1));

    completer.completeError(TimeoutException('后端超时'));
    await tester.pump();
    expect(find.text('无法预览 PDF'), findsOneWidget);
    expect(find.textContaining('超时'), findsOneWidget);
    expect(find.text('正在获取 PDF'), findsNothing);

    await tester.pump(const Duration(seconds: 1));
    expect(fake.progressCalls, callsBefore, reason: '失败后必须停止轮询');
    store.dispose();
  });

  testWidgets('空 PDF 不显示「第 1 / 0 页」', (tester) async {
    final store = _FakeStore(
      _FakeApi(Future.value(PdfDoc.fromJson({'count': 0, 'pages': []}))),
    );
    await tester.pumpWidget(
      wrap(
        PdfViewerPage(
          store: store,
          file: const BngFile(name: '空.pdf', path: '/空.pdf', isDir: false),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('PDF 没有页面'), findsOneWidget);
    expect(find.textContaining('/ 0 页'), findsNothing);
    expect(find.byKey(const ValueKey('pdf-current-page')), findsNothing);
    expect(find.byKey(const ValueKey('pdf-page-progress')), findsNothing);
    store.dispose();
  });

  testWidgets('320dp 大字号下 AppBar 不溢出（页码并入标题、总数隐藏）', (tester) async {
    // setSurfaceSize 只改渲染视口；MediaQuery 的宽度来自 View，要一起改。
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    tester.platformDispatcher.textScaleFactorTestValue = 2.0;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final store = _FakeStore(_FakeApi(Future.value(threePages())));
    await tester.pumpWidget(
      wrap(
        Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => PdfViewerPage(
                      store: store,
                      file: const BngFile(
                        name: '一个很长很长的论文文件名.pdf',
                        path: '/论文.pdf',
                        isDir: false,
                      ),
                    ),
                  ),
                ),
                child: const Text('打开'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byKey(const ValueKey('pdf-current-page')), findsOneWidget);
    expect(find.text('共 3 页'), findsNothing);
    store.dispose();
  });
}
