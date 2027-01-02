import 'package:baidunetgo/core/models.dart';
import 'package:baidunetgo/core/store.dart';
import 'package:baidunetgo/design/shell.dart';
import 'package:baidunetgo/design/tokens.dart';
import 'package:baidunetgo/screens/toolbox.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

AppStore makeStore() {
  return AppStore()
    ..booting = false
    ..status = const CoreStatus(phase: CorePhase.ready, version: 'test');
}

Widget wrap(Widget child) {
  bngTheme = BngTheme(BngColors.dark(const Color(0xFF5B8DEF)), AppThemeMode.dark);
  return MaterialApp(theme: bngTheme.toThemeData(), home: Scaffold(body: child));
}

Widget wrapShell(AppStore store) {
  return wrap(
    ListenableBuilder(
      listenable: store,
      builder: (context, _) => AppShell(store: store),
    ),
  );
}

Future<void> tapBottomTab(WidgetTester tester, String label) async {
  await tester.tap(
    find.descendant(
      of: find.byType(NavigationBar),
      matching: find.text(label),
    ),
  );
}

void main() {
  testWidgets('桌面宽屏工具箱：多列网格与自动备份概览', (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final store = makeStore();
    await tester.pumpWidget(wrap(ToolboxScreen(store: store)));
    await tester.pump();

    expect(find.text('工具箱'), findsOneWidget);
    for (final title in [
      '备份',
      '查重',
      '分享管理',
      '回收站',
      '离线下载',
      '打开分享链接',
    ]) {
      expect(find.text(title), findsOneWidget, reason: '缺少工具 $title');
    }
    expect(find.text('自动备份'), findsOneWidget);
    expect(find.text('自动备份未开启'), findsOneWidget);
    expect(find.text('还没有配置备份文件夹'), findsOneWidget);
    expect(find.text('进入备份'), findsOneWidget);

    final first = tester.getTopLeft(
      find.byKey(const ValueKey('toolbox-tool-1')),
    );
    final second = tester.getTopLeft(
      find.byKey(const ValueKey('toolbox-tool-2')),
    );
    expect(second.dy, first.dy, reason: '桌面宽屏应采用多列网格');
    expect(second.dx, greaterThan(first.dx));
    expect(tester.takeException(), isNull);
    store.dispose();
  });

  testWidgets('工具搜索、空结果与列表视图切换', (tester) async {
    tester.view.physicalSize = const Size(1280, 860);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final store = makeStore();
    await tester.pumpWidget(wrap(ToolboxScreen(store: store)));
    await tester.pump();

    await tester.enterText(
      find.byKey(const ValueKey('toolbox-search-field')),
      '回收',
    );
    await tester.pump();
    expect(store.toolboxQuery, '回收');
    expect(find.text('回收站'), findsOneWidget);
    expect(find.text('离线下载'), findsNothing);
    expect(find.text('查重'), findsNothing);

    await tester.enterText(
      find.byKey(const ValueKey('toolbox-search-field')),
      'zzz',
    );
    await tester.pump();
    expect(find.text('没有匹配的工具'), findsOneWidget);
    await tester.tap(find.text('清空搜索'));
    await tester.pump();
    expect(store.toolboxQuery, isEmpty);
    expect(find.text('备份'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('toolbox-layout-toggle')));
    await tester.pump();
    expect(store.toolboxGrid, isFalse);
    final first = tester.getTopLeft(
      find.byKey(const ValueKey('toolbox-tool-1')),
    );
    final second = tester.getTopLeft(
      find.byKey(const ValueKey('toolbox-tool-2')),
    );
    expect(second.dy, greaterThan(first.dy), reason: '列表视图每个工具占一行');
    expect(tester.takeException(), isNull);
    store.dispose();
  });

  testWidgets('自动备份概览显示运行进度', (tester) async {
    tester.view.physicalSize = const Size(1280, 860);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final store = makeStore()
      ..backup = const BackupStatus(
        running: true,
        uploaded: 40,
        skipped: 2,
        failed: 0,
        progress: BackupProgress(done: 3 << 20, total: 5 << 20),
      );
    await tester.pumpWidget(wrap(ToolboxScreen(store: store)));
    await tester.pump();

    expect(find.text('备份中'), findsWidgets);
    expect(find.textContaining('已上传 40 个 · 跳过 2 个 · 失败 0 个'), findsOneWidget);
    expect(find.textContaining('3.00 MB / 5.00 MB'), findsOneWidget);
    expect(tester.takeException(), isNull);
    store.dispose();
  });

  testWidgets('窄屏外壳：工具箱入口与常用快捷条', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    final store = makeStore()..selectedTab = 5;
    await tester.pumpWidget(wrapShell(store));
    await tester.pump();

    expect(find.text('全部工具'), findsOneWidget);
    for (final label in ['文件', '传输', '备份', '查重', '设置']) {
      expect(find.text(label), findsWidgets, reason: '缺少标签 $label');
    }
    expect(find.byKey(const ValueKey('quick-tool-1')), findsOneWidget);
    expect(find.byKey(const ValueKey('quick-tool-2')), findsOneWidget);

    await tapBottomTab(tester, '文件');
    await tester.pump();
    expect(store.selectedTab, 0);
    await tapBottomTab(tester, '工具箱');
    await tester.pump();
    expect(store.selectedTab, 5);
    expect(store.toolboxSubpage, 0);

    await tester.tap(find.byKey(const ValueKey('quick-tool-1')));
    await tester.pump();
    expect(store.selectedTab, 5);
    expect(store.toolboxSubpage, 1);
    expect(find.byKey(const ValueKey('toolbox-back-button')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('toolbox-back-button')));
    await tester.pump();
    expect(store.toolboxSubpage, 0);
    expect(find.text('全部工具'), findsOneWidget);
    expect(tester.takeException(), isNull);
    store.dispose();
  });

  testWidgets('桌面侧栏：主导航与主从双栏', (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final store = makeStore()
      ..shareItems = const [
        ShareItem(id: 1, link: '1abc', path: '/影片', views: 3),
        ShareItem(id: 2, link: '2def', path: '/文档', expired: true),
      ]
      ..recycleItems = const [
        RecycledItem(
          id: 11,
          leftDays: 12,
          file: BngFile(
            name: '旧照片.jpg',
            path: '/照片/旧照片.jpg',
            isDir: false,
            size: 2048,
          ),
        ),
      ]
      ..offlineTasks = const [
        OfflineTask(
          id: 21,
          name: '系统镜像.iso',
          source: 'magnet:?xt=abc',
          savePath: '/离线',
          size: 4096,
          status: 1,
          statusText: '下载中',
        ),
      ];
    await tester.pumpWidget(wrapShell(store));
    await tester.pump();

    expect(find.byKey(const ValueKey('sidebar-tab-5')), findsOneWidget);
    expect(find.text('工具箱'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('sidebar-tab-5')));
    await tester.pump();
    expect(store.selectedTab, 5);
    expect(store.toolboxSubpage, 0);
    expect(find.text('全部工具'), findsOneWidget);
    // 首页卡片标题唯一：侧栏只保留主导航，不抢「回收站」等文案。
    expect(find.text('回收站'), findsOneWidget);
    expect(find.text('备份'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('toolbox-tool-3')));
    await tester.pump();
    expect(store.toolboxSubpage, 3);
    expect(find.text('分享管理'), findsOneWidget);
    expect(find.textContaining('1abc'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('share-row-2')));
    await tester.pump();
    expect(find.textContaining('2def'), findsOneWidget);
    expect(find.textContaining('1abc'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('toolbox-back-button')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('toolbox-tool-4')));
    await tester.pump();
    expect(store.toolboxSubpage, 4);
    expect(find.text('旧照片.jpg'), findsWidgets);
    expect(find.text('还原'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('toolbox-back-button')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('toolbox-tool-5')));
    await tester.pump();
    expect(store.toolboxSubpage, 5);
    expect(find.text('系统镜像.iso'), findsWidgets);
    expect(find.text('magnet:?xt=abc'), findsOneWidget);
    expect(find.text('还没有离线任务'), findsNothing);
    expect(tester.takeException(), isNull);
    store.dispose();
  });

  testWidgets('窄屏主从页面退回单栏列表', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    final store = makeStore()
      ..selectedTab = 5
      ..toolboxSubpage = 3
      ..shareItems = const [
        ShareItem(id: 1, link: '1abc', path: '/影片', views: 3),
      ]
      ..recycleItems = const [
        RecycledItem(
          id: 11,
          leftDays: 12,
          file: BngFile(
            name: '旧照片.jpg',
            path: '/照片/旧照片.jpg',
            isDir: false,
            size: 2048,
          ),
        ),
      ];
    await tester.pumpWidget(wrap(ToolboxScreen(store: store)));
    await tester.pump();

    expect(find.text('/影片'), findsOneWidget);
    expect(find.byTooltip('复制链接'), findsOneWidget);
    expect(find.byTooltip('取消分享'), findsOneWidget);

    store.openToolboxTool(4);
    await tester.pump();
    expect(find.text('旧照片.jpg'), findsOneWidget);
    expect(find.text('还原'), findsOneWidget);
    expect(find.byTooltip('彻底删除'), findsOneWidget);
    expect(tester.takeException(), isNull);
    store.dispose();
  });

  testWidgets('返回键：工具箱子页先回首页，旧标签映射保持兼容', (tester) async {
    final store = makeStore();
    await tester.pumpWidget(wrapShell(store));
    await tester.pump();

    store.openToolboxTool(4);
    await tester.pump();
    expect(find.text('回收站是空的'), findsOneWidget);

    final dynamic widgetsAppState = tester.state(find.byType(WidgetsApp));
    await widgetsAppState.didPopRoute();
    await tester.pump();
    expect(store.selectedTab, 5);
    expect(store.toolboxSubpage, 0);
    expect(find.text('全部工具'), findsOneWidget);

    await widgetsAppState.didPopRoute();
    await tester.pump();
    expect(store.selectedTab, 0);

    // 旧的直接下标（2 备份 / 3 查重）仍然能打开对应页面。
    store.selectTab(2);
    await tester.pump();
    expect(find.text('备份'), findsWidgets);
    store.dispose();
  });

  testWidgets('打开分享链接工具子页', (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final store = makeStore();
    await tester.pumpWidget(wrap(ToolboxScreen(store: store)));
    await tester.pump();

    await tester.tap(find.byKey(const ValueKey('toolbox-tool-6')));
    await tester.pump();
    expect(store.toolboxSubpage, 6);
    expect(find.byKey(const ValueKey('toolbox-back-button')), findsOneWidget);
    expect(find.text('打开分享链接'), findsWidgets);
    expect(find.text('打开'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.byKey(const ValueKey('toolbox-back-button')));
    await tester.pump();
    expect(store.toolboxSubpage, 0);
    expect(find.text('全部工具'), findsOneWidget);
    store.dispose();
  });
}
