/// 备份跑起来时的进度跳转：
///
/// - 备份页顶部的进度卡片点一下打开传输页；
/// - 传输页自己也放同一张卡片（备份的上传不进任务队列），并带停止按钮。
import 'package:baidunetgo/core/models.dart';
import 'package:baidunetgo/core/store.dart';
import 'package:baidunetgo/design/shell.dart';
import 'package:baidunetgo/design/tokens.dart';
import 'package:baidunetgo/screens/transfers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

AppStore makeStore({bool running = true, bool booting = false}) {
  final store = AppStore()
    ..booting = booting
    ..status = CoreStatus(phase: CorePhase.ready, version: 'test');
  if (running) {
    store.backup = const BackupStatus(
      running: true,
      plan: 100,
      remaining: 58,
      progress: BackupProgress(
        folder: '照片',
        file: '照片/IMG_001.jpg',
        remote: '/备份/照片/IMG_001.jpg',
        done: 3 << 20,
        total: 5 << 20,
        files: 100,
        uploaded: 40,
        skipped: 2,
        failed: 0,
      ),
    );
  }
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
  testWidgets('备份页的进度卡片点一下打开传输页', (tester) async {
    final store = makeStore();
    await tester.pumpWidget(wrap(
      ListenableBuilder(
        listenable: store,
        builder: (context, _) => AppShell(store: store),
      ),
    ));
    await tester.pump();

    store.selectTab(2); // 备份
    await tester.pump();

    expect(find.text('备份进行中'), findsOneWidget);
    // 标签得真的画出来：以前把颜色传成透明，文字跟着一起看不见了。
    final chip = tester.widget<Text>(find.text('备份进行中'));
    expect(chip.style?.color?.a, greaterThan(0.0));
    expect(find.text('查看传输'), findsOneWidget);
    // 卡片主体是整个备份的总进度：大号百分比 + 已处理文件数。
    expect(find.text('42%'), findsOneWidget);
    expect(find.textContaining('已处理 42 / 100 个文件'), findsOneWidget);
    // 计数那一行留在卡片顶部。
    expect(find.textContaining('已上传 40 个 · 跳过 2 个 · 失败 0 个'), findsOneWidget);
    // 备份页顶部的按钮：运行中是暂停 + 停止。
    expect(find.text('暂停'), findsOneWidget);
    expect(find.text('停止'), findsOneWidget);

    await tester.tap(find.text('查看传输'));
    await tester.pump();

    expect(store.selectedTab, 1);
    // 传输页里仍是同一张卡片，这次带暂停 / 停止按钮。
    expect(find.text('备份进行中'), findsOneWidget);
    expect(find.text('暂停'), findsOneWidget);
    expect(find.text('停止'), findsOneWidget);
    store.dispose();
  });

  testWidgets('传输页列出备份进度，即使还没有传输任务', (tester) async {
    final store = makeStore();
    await tester.pumpWidget(wrap(
      ListenableBuilder(
        listenable: store,
        builder: (context, _) => TransfersScreen(store: store),
      ),
    ));
    await tester.pump();

    expect(find.text('备份进行中'), findsOneWidget);
    expect(find.textContaining('IMG_001.jpg'), findsOneWidget);
    expect(find.text('暂停'), findsOneWidget);
    expect(find.text('停止'), findsOneWidget);
    // 没有传输任务时也不该只剩一张卡片以外的东西。
    expect(find.text('还没有传输任务'), findsOneWidget);
    store.dispose();
  });

  testWidgets('备份没在跑时传输页没有这张卡片', (tester) async {
    final store = makeStore(running: false);
    await tester.pumpWidget(wrap(
      ListenableBuilder(
        listenable: store,
        builder: (context, _) => TransfersScreen(store: store),
      ),
    ));
    await tester.pump();

    expect(find.text('备份进行中'), findsNothing);
    expect(find.text('暂停'), findsNothing);
    expect(find.text('停止'), findsNothing);
    store.dispose();
  });
}
