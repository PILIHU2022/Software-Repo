/// 手机/桌面上列表的滚动位置不能被 store 的通知打断：文件页在 SSE 事件、
/// 传输进度等通知里会整屏重建，如果重建时把内部 Stack 的 GlobalKey 换掉，
/// ListView 的 ScrollPosition 会重新挂到 0——表现就是"列表怎么滑都弹回顶部"。
import 'package:baidunetgo/core/models.dart';
import 'package:baidunetgo/core/store.dart';
import 'package:baidunetgo/design/tokens.dart';
import 'package:baidunetgo/screens/files.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

AppStore makeStore() {
  final store = AppStore();
  store.listing = ListingState(
    dir: '/',
    files: [
      for (var i = 0; i < 60; i++)
        BngFile(name: 'file$i.txt', path: '/file$i.txt', isDir: false, size: 10),
    ],
  );
  return store;
}

Widget wrap(AppStore store) {
  bngTheme = BngTheme(BngColors.dark(const Color(0xFF5B8DEF)), AppThemeMode.dark);
  return MaterialApp(
    theme: bngTheme.toThemeData(),
    home: Scaffold(
      // 和真正的外壳一样：store 一通知就重建整棵树。
      body: ListenableBuilder(
        listenable: store,
        builder: (context, _) => FilesScreen(store: store),
      ),
    ),
  );
}

void main() {
  testWidgets('滚动位置在 store 通知后仍保留', (tester) async {
    final store = makeStore();
    await tester.pumpWidget(wrap(store));
    await tester.pump();

    final list = find.byType(Scrollable).last;
    await tester.drag(list, const Offset(0, -600));
    await tester.pump();
    final afterDrag = tester.state<ScrollableState>(list).position.pixels;
    expect(afterDrag, greaterThan(0), reason: '拖不动列表');

    // 一次 SSE 事件 / 传输进度，界面整屏重建。
    store.dismissToasts();
    await tester.pump();
    await tester.pump();

    final afterNotify = tester.state<ScrollableState>(find.byType(Scrollable).last)
        .position
        .pixels;
    expect(afterNotify, closeTo(afterDrag, 1),
        reason: '重建把滚动位置丢回顶部了');
    store.dismissToasts();
    await tester.pump(const Duration(seconds: 5));
    store.dispose();
  });
}
