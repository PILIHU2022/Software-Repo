import 'package:baidunetgo/core/models.dart';
import 'package:baidunetgo/core/store.dart';
import 'package:baidunetgo/design/tokens.dart';
import 'package:baidunetgo/screens/share_open.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget wrap(Widget child) {
  bngTheme = BngTheme(BngColors.dark(const Color(0xFF5B8DEF)), AppThemeMode.dark);
  return MaterialApp(theme: bngTheme.toThemeData(), home: child);
}

void main() {
  testWidgets('未打开时显示链接与提取码输入框', (tester) async {
    final store = AppStore()
      ..status = const CoreStatus(phase: CorePhase.ready, version: 'test');
    await tester.pumpWidget(wrap(ShareOpenPage(store: store)));
    await tester.pump();
    expect(find.text('打开别人的分享'), findsOneWidget);
    expect(find.widgetWithText(TextField, 'https://pan.baidu.com/s/…'),
        findsOneWidget);
    expect(find.text('打开'), findsOneWidget);
    expect(find.text('粘贴并识别'), findsOneWidget);
    store.dispose();
  });

  testWidgets('带初始链接时预填', (tester) async {
    final store = AppStore()
      ..status = const CoreStatus(phase: CorePhase.ready, version: 'test');
    await tester.pumpWidget(wrap(ShareOpenPage(
        store: store, initialLink: 'https://pan.baidu.com/s/1abcDEF')));
    await tester.pump();
    expect(find.text('https://pan.baidu.com/s/1abcDEF'), findsOneWidget);
    store.dispose();
  });

  testWidgets('已打开分享时显示文件列表与转存按钮', (tester) async {
    final store = AppStore()
      ..status = const CoreStatus(phase: CorePhase.ready, version: 'test')
      ..openedShare = const OpenedShare(
        token: 't', link: 'l', owner: '小明', files: [],
      )
      ..openedShareFiles = const [
        BngFile(name: '影片.mp4', path: '/影片.mp4', isDir: false, size: 100),
        BngFile(name: '照片', path: '/照片', isDir: true),
      ];
    await tester.pumpWidget(wrap(ShareOpenPage(store: store)));
    await tester.pump();
    expect(find.text('影片.mp4'), findsOneWidget);
    expect(find.text('照片'), findsOneWidget);
    expect(find.text('转存到网盘'), findsOneWidget);
    expect(find.textContaining('小明'), findsOneWidget);
    store.dispose();
  });

  testWidgets('选文件后显示已选数量', (tester) async {
    final store = AppStore()
      ..status = const CoreStatus(phase: CorePhase.ready, version: 'test')
      ..openedShare = const OpenedShare(token: 't', link: 'l', files: [])
      ..openedShareFiles = const [
        BngFile(name: 'a.txt', path: '/a.txt', isDir: false, size: 1),
      ];
    await tester.pumpWidget(wrap(ShareOpenPage(store: store)));
    await tester.pump();
    await tester.tap(find.text('a.txt'));
    await tester.pump();
    expect(find.text('已选 1'), findsOneWidget);
    store.dispose();
  });
}
