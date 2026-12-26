/// 启动阶段与文件页工具条的回归测试：
/// 核心还在恢复会话时不能先把登录页推上来（会闪），手机上「新建 / 上传」
/// 必须一直留在工具条右端（不能跟着横向滚动滑到屏幕外）。
import 'package:baidunetgo/core/models.dart';
import 'package:baidunetgo/core/store.dart';
import 'package:baidunetgo/design/shell.dart';
import 'package:baidunetgo/main.dart';
import 'package:baidunetgo/design/tokens.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

AppStore makeStore({
  CorePhase phase = CorePhase.ready,
  String dir = '/',
  List<BngFile> files = const [],
}) {
  final store = AppStore()
    ..booting = false
    ..status = CoreStatus(phase: phase, version: 'test');
  store.listing = ListingState(dir: dir, files: files);
  return store;
}

Widget wrap(Widget child, {Size size = const Size(430, 900)}) {
  bngTheme = BngTheme(BngColors.dark(const Color(0xFF5B8DEF)), AppThemeMode.dark);
  return MaterialApp(
    theme: bngTheme.toThemeData(),
    home: MediaQuery(
      data: MediaQueryData(size: size),
      child: Scaffold(body: child),
    ),
  );
}

void main() {
  testWidgets('核心恢复会话时给启动页而不是登录页', (tester) async {
    final store = makeStore(phase: CorePhase.booting);
    final home = bngHome(store);
    expect(home.runtimeType.toString(), contains('Splash'));
    store.dispose();
  });

  testWidgets('未登录时给登录页', (tester) async {
    final store = makeStore(phase: CorePhase.login);
    expect(bngHome(store).runtimeType.toString(), contains('Login'));
    store.dispose();
  });

  testWidgets('手机宽度下新建 / 上传留在工具条右端', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    final store = makeStore(files: [
      BngFile(name: '照片', path: '/照片', isDir: true),
    ]);
    await tester.pumpWidget(wrap(AppShell(store: store)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    final add = find.text('新建 / 上传');
    expect(add, findsOneWidget);
    final box = tester.getRect(add);
    final screen = tester.view.physicalSize.width / tester.view.devicePixelRatio;
    // 按钮整体落在首屏内（以前它跟着工具条滚出屏幕，只在右边缘露一条）。
    expect(box.right, lessThanOrEqualTo(screen));
    expect(box.left, greaterThan(screen * 0.6));
    store.dispose();
  });
}
