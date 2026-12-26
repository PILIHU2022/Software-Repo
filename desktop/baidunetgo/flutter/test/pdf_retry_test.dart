import 'package:baidunetgo/core/api.dart';
import 'package:baidunetgo/core/models.dart';
import 'package:baidunetgo/core/store.dart';
import 'package:baidunetgo/design/tokens.dart';
import 'package:baidunetgo/screens/pdf_viewer.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 不连任何端口：页信息直接给出，页面地址指向一个没人监听的端口，让
/// flutter_test 自己的 HTTP 替身返回失败，走的就是真实的 errorBuilder。
class _FakeApi extends ApiClient {
  _FakeApi() : super(const CoreEndpoint(1, 'test-token'));

  @override
  Future<PdfDoc> pdfInfo(String path) async =>
      PdfDoc.fromJson({'count': 1, 'pages': [[595.0, 842.0]]});

  @override
  String pdfPageUrl(String path, int index, {int width = 1200}) =>
      'http://127.0.0.1:1/api/pdf/page?index=$index&width=$width';
}

class _FakeStore extends AppStore {
  final _FakeApi fake = _FakeApi();

  @override
  bool get hasApi => true;

  @override
  ApiClient get api => fake;
}

Widget wrap(Widget child) {
  bngTheme = BngTheme(BngColors.dark(const Color(0xFF5B8DEF)), AppThemeMode.dark);
  return MaterialApp(theme: bngTheme.toThemeData(), home: child);
}

void main() {
  testWidgets('渲染失败的一页显示第 N 页渲染失败与重试', (tester) async {
    final store = _FakeStore();
    await tester.pumpWidget(wrap(PdfViewerPage(
      store: store,
      file: const BngFile(name: '论文.pdf', path: '/论文.pdf', isDir: false),
    )));
    // 页信息回来，接着图片请求失败。
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('共 1 页'), findsOneWidget);
    expect(find.text('第 1 页渲染失败'), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);

    final image = tester.widget<Image>(find.byType(Image));
    final provider = image.image as NetworkImage;
    // 图片请求带令牌头；宽度按 MediaQuery（测试窗口逻辑宽 800、dpr 3 →
    // 800×3×1.5=3600，被上限压到 2000）算，与缩放无关。
    expect(provider.headers?['X-BNG-Token'], 'test-token');
    expect(provider.url, contains('width=2000'));

    // 重试换一个新的图片（新 key）再请求一次，不会自动循环。
    await tester.tap(find.text('重试'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    final retried = tester.widget<Image>(find.byType(Image));
    expect(retried.key, isNot(image.key));
    expect(find.text('第 1 页渲染失败'), findsOneWidget);

    // 缩放只改变换，不改图片地址（不会让核心重渲染）。
    await tester.tap(find.byTooltip('放大'));
    await tester.pump();
    final viewer = tester.widget<InteractiveViewer>(find.byType(InteractiveViewer));
    expect(viewer.transformationController!.value.getMaxScaleOnAxis(),
        closeTo(1.25, 0.001));
    expect((tester.widget<Image>(find.byType(Image)).image as NetworkImage).url,
        contains('width=2000'));

    store.dispose();
  });
}
