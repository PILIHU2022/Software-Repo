/// 桌面端 MD3 动效与文件列表分割线的回归测试：
/// - 文件列表每行之间有分割线，且行槽位高度仍为 68（不破坏拖拽框选几何）；
/// - store 通知重建后列表滚动位置保留；
/// - 切换标签/列表网格时不会同时挂载两份相同文本，切换后立刻可点击；
/// - BngPressable 按压反馈、BngProgress 平滑进度、Toast 立即移除。
library;

import 'package:baidunetgo/core/models.dart';
import 'package:baidunetgo/core/store.dart';
import 'package:baidunetgo/design/motion.dart';
import 'package:baidunetgo/design/shell.dart';
import 'package:baidunetgo/design/tokens.dart';
import 'package:baidunetgo/design/widgets.dart';
import 'package:baidunetgo/screens/files.dart';
import 'package:baidunetgo/screens/toolbox.dart';
import 'package:baidunetgo/screens/share_open.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget wrap(Widget child) {
  bngTheme = BngTheme(
    BngColors.dark(const Color(0xFF5B8DEF)),
    AppThemeMode.dark,
  );
  return MaterialApp(
    theme: bngTheme.toThemeData(),
    home: Scaffold(body: child),
  );
}

AppStore makeFilesStore({int count = 8}) {
  final store = AppStore()
    ..booting = false
    ..status = const CoreStatus(phase: CorePhase.ready, version: 'test');
  store.listing = ListingState(
    dir: '/',
    files: [
      for (var i = 0; i < count; i++)
        BngFile(
          name: 'file$i.txt',
          path: '/file$i.txt',
          isDir: false,
          size: 10,
        ),
    ],
  );
  return store;
}

void main() {
  testWidgets('文件列表行之间有分割线，且每行槽位高度保持 68', (tester) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final store = makeFilesStore(count: 8);
    store.setGridView(false);
    await tester.pumpWidget(
      wrap(
        ListenableBuilder(
          listenable: store,
          builder: (context, _) => FilesScreen(store: store),
        ),
      ),
    );
    await tester.pump();

    // 8 行中间 7 条分割线（最后一行不加底线）。
    expect(find.byType(BngListDivider), findsNWidgets(7));

    final first = tester.getRect(find.byType(FileRow).first);
    final second = tester.getRect(find.byType(FileRow).at(1));
    expect(first.height, closeTo(68, 0.01));
    expect(second.top - first.top, closeTo(68, 0.01));
    expect(tester.takeException(), isNull);
    store.dispose();
  });

  testWidgets('store 通知后列表滚动位置与分割线保持', (tester) async {
    final store = makeFilesStore(count: 60);
    store.setGridView(false);
    await tester.pumpWidget(
      wrap(
        ListenableBuilder(
          listenable: store,
          builder: (context, _) => FilesScreen(store: store),
        ),
      ),
    );
    await tester.pump();

    final list = find.byType(Scrollable).last;
    await tester.drag(list, const Offset(0, -400));
    await tester.pump();
    final offset = tester.state<ScrollableState>(list).position.pixels;
    expect(offset, greaterThan(0));

    store.notifyListeners();
    await tester.pump();
    final after = tester
        .state<ScrollableState>(find.byType(Scrollable).last)
        .position
        .pixels;
    expect(after, closeTo(offset, 1));
    expect(find.byType(BngListDivider), findsWidgets);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 50));
    store.dispose();
  });

  testWidgets('工具箱列表视图有分割线，点击行立即生效', (tester) async {
    tester.view.physicalSize = const Size(1280, 860);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final store = AppStore()
      ..booting = false
      ..status = const CoreStatus(phase: CorePhase.ready, version: 'test');
    store.setToolboxLayout(grid: false);
    await tester.pumpWidget(wrap(ToolboxScreen(store: store)));
    await tester.pump();

    expect(find.byType(BngListDivider), findsWidgets);
    expect(find.byKey(const ValueKey('toolbox-tool-3')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('toolbox-tool-3')));
    await tester.pump();
    expect(store.toolboxSubpage, 3);
    expect(tester.takeException(), isNull);
    store.dispose();
  });

  testWidgets('外壳侧栏切换过渡期间文案不叠两份且按钮立即可点', (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final store = makeFilesStore(count: 3);
    await tester.pumpWidget(
      wrap(
        ListenableBuilder(
          listenable: store,
          builder: (context, _) => AppShell(store: store),
        ),
      ),
    );
    await tester.pump();

    await tester.tap(find.byKey(const ValueKey('sidebar-tab-5')));
    await tester.pump();
    expect(store.selectedTab, 5);
    expect(find.text('全部工具'), findsOneWidget);

    // 入场动画只做了轻微位移（没有 Opacity 0 遮罩），pump 一次后能直接点卡片。
    await tester.tap(find.byKey(const ValueKey('toolbox-tool-1')));
    await tester.pump();
    expect(store.toolboxSubpage, 1);
    expect(tester.takeException(), isNull);
    store.dispose();
  });

  testWidgets('分享打开页文件列表显示分割线且点击可选中', (tester) async {
    final store = AppStore()
      ..booting = false
      ..status = const CoreStatus(phase: CorePhase.ready, version: 'test')
      ..openedShare = const OpenedShare(
        token: 't',
        link: 'l',
        owner: '甲',
        files: [],
      )
      ..openedShareFiles = const [
        BngFile(name: 'a.txt', path: '/a.txt', isDir: false, size: 1),
        BngFile(name: 'b.txt', path: '/b.txt', isDir: false, size: 2),
        BngFile(name: 'c.txt', path: '/c.txt', isDir: false, size: 3),
      ];
    await tester.pumpWidget(wrap(ShareOpenPage(store: store)));
    await tester.pump();

    expect(find.byType(BngListDivider), findsNWidgets(2));
    await tester.tap(find.text('b.txt'));
    await tester.pump();
    expect(find.text('已选 1'), findsOneWidget);
    store.dispose();
  });

  testWidgets('BngProgress 平滑过渡，Toast 消失当帧不留残影', (tester) async {
    await tester.pumpWidget(
      wrap(const SizedBox(width: 300, child: BngProgress(value: 0.2))),
    );
    await tester.pump();
    final finder = find.descendant(
      of: find.byType(BngProgress),
      matching: find.byType(LinearProgressIndicator),
    );
    expect(
      tester.widget<LinearProgressIndicator>(finder).value,
      closeTo(0.2, 1e-6),
    );

    await tester.pumpWidget(
      wrap(const SizedBox(width: 300, child: BngProgress(value: 0.8))),
    );
    await tester.pump(const Duration(milliseconds: 60));
    final mid = tester.widget<LinearProgressIndicator>(finder).value!;
    expect(mid, greaterThan(0.2));
    expect(mid, lessThan(0.8));
    await tester.pump(BngMotion.panel);
    expect(
      tester.widget<LinearProgressIndicator>(finder).value,
      closeTo(0.8, 1e-6),
    );

    final store = AppStore();
    store.toast('已保存');
    await tester.pumpWidget(wrap(Stack(children: [ToastHost(store: store)])));
    expect(find.text('已保存'), findsOneWidget);
    store.dismissToasts();
    await tester.pump();
    expect(find.text('已保存'), findsNothing);
    store.dispose();
  });
}
