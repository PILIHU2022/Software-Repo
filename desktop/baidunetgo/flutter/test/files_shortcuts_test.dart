import 'package:baidunetgo/core/models.dart';
import 'package:baidunetgo/core/store.dart';
import 'package:baidunetgo/design/tokens.dart';
import 'package:baidunetgo/screens/files.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

AppStore makeStore() {
  final store = AppStore();
  store.listing = const ListingState(dir: '/', files: [
    BngFile(name: 'a.txt', path: '/a.txt', isDir: false, size: 10),
    BngFile(name: 'b.txt', path: '/b.txt', isDir: false, size: 20),
  ]);
  return store;
}

Widget wrap(AppStore store) {
  bngTheme = BngTheme(BngColors.dark(const Color(0xFF5B8DEF)), AppThemeMode.dark);
  return MaterialApp(
    theme: bngTheme.toThemeData(),
    home: Scaffold(body: FilesScreen(store: store)),
  );
}

void main() {
  testWidgets('Ctrl+A 全选当前文件夹', (tester) async {
    final store = makeStore();
    await tester.pumpWidget(wrap(store));
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    expect(store.selection.length, 2);
    store.dispose();
  });

  testWidgets('长按显示详细信息与操作', (tester) async {
    final store = makeStore();
    await tester.pumpWidget(wrap(store));
    await tester.pump();
    // 按住 0.5 秒进入框选待命，满 1 秒还没滑就直接弹详情菜单（不用松手）；
    // tester.longPress（500 ms）已经不够了。
    final gesture =
        await tester.startGesture(tester.getCenter(find.text('a.txt')));
    await tester.pump(const Duration(milliseconds: 600));
    // 0.5 秒只是"框选待命"，还没到菜单时间。
    expect(find.text('位置'), findsNothing);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('位置'), findsOneWidget);
    expect(find.text('/a.txt'), findsOneWidget);
    expect(find.text('大小'), findsOneWidget);
    expect(find.text('修改时间'), findsOneWidget);
    expect(find.text('预览'), findsOneWidget);
    expect(find.text('重命名'), findsOneWidget);
    expect(find.text('复制路径'), findsOneWidget);
    expect(find.text('删除'), findsOneWidget);
    // 松手不该重复弹一次。
    await gesture.up();
    await tester.pump();
    expect(find.text('位置'), findsOneWidget);
    store.dispose();
  });

  testWidgets('Ctrl+Z 触发撤销（无历史时给提示）', (tester) async {
    final store = makeStore();
    await tester.pumpWidget(wrap(store));
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    expect(store.toasts.any((t) => t.text.contains('撤销')), isTrue);
    store.dispose();
  });

  testWidgets('Esc 取消选择', (tester) async {
    final store = makeStore();
    store.setSelection({'/a.txt'});
    await tester.pumpWidget(wrap(store));
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(store.selection, isEmpty);
    store.dispose();
  });

  testWidgets('列表空白处拖拽框选两行', (tester) async {
    final store = makeStore();
    await tester.pumpWidget(wrap(store));
    await tester.pump();
    // 从列表下方空白处往上拖，框住两行。
    final g = await tester.startGesture(const Offset(400, 520));
    await tester.pump(const Duration(milliseconds: 50));
    await g.moveTo(const Offset(400, 20));
    await tester.pump(const Duration(milliseconds: 50));
    await g.up();
    await tester.pump();
    expect(store.selection.length, greaterThanOrEqualTo(2));
    store.dispose();
  });
}
