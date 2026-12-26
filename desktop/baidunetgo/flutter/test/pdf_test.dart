import 'package:baidunetgo/core/models.dart';
import 'package:baidunetgo/core/store.dart';
import 'package:baidunetgo/design/tokens.dart';
import 'package:baidunetgo/screens/pdf_viewer.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget wrap(Widget child) {
  bngTheme = BngTheme(BngColors.dark(const Color(0xFF5B8DEF)), AppThemeMode.dark);
  return MaterialApp(theme: bngTheme.toThemeData(), home: child);
}

void main() {
  test('PdfDoc 解析页信息', () {
    final d = PdfDoc.fromJson({
      'count': 2,
      'pages': [
        [595.0, 842.0],
        [595, 842],
      ],
    });
    expect(d.count, 2);
    expect(d.pages.length, 2);
    expect(d.pages.first[0], 595.0);
  });

  testWidgets('PDF 阅读页在加载中显示提示与文件名', (tester) async {
    final store = AppStore()
      ..status = const CoreStatus(phase: CorePhase.ready, version: 'test');
    await tester.pumpWidget(wrap(PdfViewerPage(
      store: store,
      file: const BngFile(name: '论文.pdf', path: '/论文.pdf', isDir: false),
    )));
    await tester.pump();
    expect(find.text('论文.pdf'), findsOneWidget);
    expect(find.textContaining('渲染'), findsWidgets);
    store.dispose();
  });
}
