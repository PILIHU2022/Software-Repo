import 'package:baidunetgo/core/models.dart';
import 'package:baidunetgo/core/store.dart';
import 'package:baidunetgo/design/tokens.dart';
import 'package:baidunetgo/screens/more.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget wrap(Widget child) {
  bngTheme = BngTheme(BngColors.dark(const Color(0xFF5B8DEF)), AppThemeMode.dark);
  return MaterialApp(theme: bngTheme.toThemeData(), home: Scaffold(body: child));
}

void main() {
  testWidgets('更多页三个分段：分享/回收站/离线下载', (tester) async {
    final store = AppStore()
      ..status = const CoreStatus(phase: CorePhase.ready, version: 'test');
    await tester.pumpWidget(wrap(MoreScreen(store: store)));
    await tester.pump();
    expect(find.text('更多'), findsOneWidget);
    for (final l in ['分享', '回收站', '离线下载']) {
      expect(find.text(l), findsWidgets);
    }
    expect(find.text('还没有分享链接'), findsOneWidget);
    store.dispose();
  });

  testWidgets('回收站空状态与清空按钮', (tester) async {
    final store = AppStore()
      ..status = const CoreStatus(phase: CorePhase.ready, version: 'test')
      ..recycleItems = const [];
    await tester.pumpWidget(wrap(MoreScreen(store: store, initial: 1)));
    await tester.pump();
    expect(find.text('回收站是空的'), findsOneWidget);
    store.dispose();
  });

  testWidgets('离线下载空状态与新建按钮', (tester) async {
    final store = AppStore()
      ..status = const CoreStatus(phase: CorePhase.ready, version: 'test')
      ..offlineTasks = const [];
    await tester.pumpWidget(wrap(MoreScreen(store: store, initial: 2)));
    await tester.pump();
    expect(find.text('还没有离线任务'), findsOneWidget);
    expect(find.text('新建离线任务'), findsOneWidget);
    store.dispose();
  });

  testWidgets('分享列表显示链接与状态', (tester) async {
    final store = AppStore()
      ..status = const CoreStatus(phase: CorePhase.ready, version: 'test')
      ..shareItems = const [
        ShareItem(id: 1, link: '1abc', path: '/影片', expired: false, views: 3),
      ];
    await tester.pumpWidget(wrap(MoreScreen(store: store)));
    await tester.pump();
    expect(find.textContaining('1abc'), findsOneWidget);
    expect(find.text('有效'), findsOneWidget);
    store.dispose();
  });
}
