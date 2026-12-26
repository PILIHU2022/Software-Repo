/// 真机上的 PDF 阅读回归：假网盘里有一份 4 页的 /文档/年度报告.pdf，打开后
/// 阅读页应当显示“共 4 页”，而不是“无法预览 PDF”。
///
/// 为什么要有它：PDF 走 PDFium（wazero）在 Go 核心里渲染，桌面一直正常，但
/// Android 上应用进程不能给 WASI 挂宿主根目录，`pdf.Open` 会以 fd_prestat_get
/// permission denied 失败——这个问题只有真机跑得出来。widget 测试跑在 Dart
/// 上碰不到 Go 核心，所以放到 integration_test 里，在设备上驱动真实应用。
///
/// 跑法（需要已装的同签名包，否则会先卸载重装、数据会丢）：
///   flutter test integration_test/pdf_ondevice_test.dart -d <serial> \
///     --dart-define=BNG_FAKE=true
library;

import 'package:baidunetgo/main.dart' as app;
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('打开网盘里的 PDF 能出页', (tester) async {
    app.main();
    // 核心启动 + 假网盘登录 + 首屏目录，慢的机器给足时间。
    await tester.pumpAndSettle(const Duration(milliseconds: 200));
    for (var i = 0; i < 60; i++) {
      if (find.text('文档').evaluate().isNotEmpty) break;
      await tester.pump(const Duration(milliseconds: 500));
    }
    expect(find.text('文档'), findsWidgets, reason: '首屏没有出现假网盘的「文档」目录');
    await tester.tap(find.text('文档').first);
    await tester.pumpAndSettle(const Duration(milliseconds: 300));
    for (var i = 0; i < 40; i++) {
      if (find.text('年度报告.pdf').evaluate().isNotEmpty) break;
      await tester.pump(const Duration(milliseconds: 500));
    }
    expect(find.text('年度报告.pdf'), findsWidgets, reason: '没有进到「文档」目录');
    await tester.tap(find.text('年度报告.pdf').first);
    await tester.pumpAndSettle(const Duration(milliseconds: 300));

    // Go 侧要下载 + 用 wazero 起 PDFium 渲染第一页，放宽到 60 秒。
    var ok = false;
    for (var i = 0; i < 120; i++) {
      await tester.pump(const Duration(milliseconds: 500));
      if (find.textContaining('共 ').evaluate().isNotEmpty) {
        ok = true;
        break;
      }
      if (find.text('无法预览 PDF').evaluate().isNotEmpty) break;
    }
    expect(find.text('无法预览 PDF'), findsNothing,
        reason: 'PDF 打不开（Go 侧的 PDFium 在这台设备上起不来）');
    expect(ok, isTrue, reason: '等不到「共 N 页」');
    expect(find.textContaining('共 '), findsWidgets);

    // 页图要真的渲染出来：Go 侧返回的 PNG 由 Image.network 带 token 取回。
    // 失败时界面会写「第 N 页渲染失败」，等 15 秒再判一次。
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 500));
      if (find.textContaining('渲染失败').evaluate().isNotEmpty) break;
    }
    expect(find.textContaining('渲染失败'), findsNothing,
        reason: '页图没有渲染出来（token 或渲染管线的问题）');
  });
}
