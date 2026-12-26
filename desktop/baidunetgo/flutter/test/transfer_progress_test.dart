/// 传输进度与网速的可见性：
///
/// - 文件页顶部为当前目录的上传任务显示进度、速度与已传 / 总量；
/// - 外壳上的全局网速胶囊在有传输时显示下载 / 上传各自的速度，点一下
///   打开传输页；
/// - 传输页把两个方向的速度分开显示，并写出生效中的连接数 / 同时数。
import 'package:baidunetgo/core/models.dart';
import 'package:baidunetgo/core/store.dart';
import 'package:baidunetgo/design/shell.dart';
import 'package:baidunetgo/design/tokens.dart';
import 'package:baidunetgo/screens/files.dart';
import 'package:baidunetgo/screens/transfers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

AppStore makeStore({String dir = '/', List<BngFile> files = const []}) {
  final store = AppStore()
    ..booting = false
    ..status = CoreStatus(phase: CorePhase.ready, version: 'test');
  store.listing = ListingState(dir: dir, files: files);
  return store;
}

Widget wrap(Widget child, {Size size = const Size(1200, 800)}) {
  bngTheme = BngTheme(BngColors.dark(const Color(0xFF5B8DEF)), AppThemeMode.dark);
  return MaterialApp(
    theme: bngTheme.toThemeData(),
    home: MediaQuery(
      data: MediaQueryData(size: size),
      child: Scaffold(body: child),
    ),
  );
}

Widget wrapFiles(AppStore store) => wrap(
      ListenableBuilder(
        listenable: store,
        builder: (context, _) => FilesScreen(store: store),
      ),
      size: const Size(430, 900),
    );

TransferTask upload({
  String name = '报告.docx',
  int done = 2 << 20,
  int size = 10 << 20,
}) =>
    TransferTask(
      id: 1,
      kind: 'upload',
      state: 'running',
      name: name,
      remote: '/文档/$name',
      size: size,
      done: done,
      speed: (1 << 20).toDouble(),
    );

void main() {
  testWidgets('文件页显示当前目录的上传进度与速度', (tester) async {
    final store = makeStore(dir: '/文档');
    store.transfers = TransferState(
      tasks: [upload()],
      up: 1,
      upSpeed: (1 << 20).toDouble(),
      threads: 4,
      uploadConns: 4,
      parallelDown: 2,
      parallelUp: 2,
    );
    await tester.pumpWidget(wrapFiles(store));
    await tester.pump();

    expect(find.text('正在上传 1 个文件'), findsOneWidget);
    expect(find.text('1.0 MB/s'), findsOneWidget);
    expect(find.textContaining('2.0 MB / 10.0 MB'), findsOneWidget);

    // 换个目录就不该再显示别的目录的上传。
    store.listing = const ListingState(dir: '/照片');
    store.notifyListeners();
    await tester.pump();
    expect(find.text('正在上传 1 个文件'), findsNothing);
    store.dispose();
  });

  testWidgets('全局网速胶囊分开显示下载与上传速度，点一下打开传输页', (tester) async {
    final store = makeStore();
    store.transfers = const TransferState(
      down: 1,
      up: 1,
      downSpeed: 1.5 * 1024 * 1024,
      upSpeed: 300 * 1024,
    );
    await tester.pumpWidget(wrap(AppShell(store: store)));
    await tester.pump();

    expect(find.text('1.5 MB/s'), findsOneWidget);
    expect(find.text('300 KB/s'), findsOneWidget);
    expect(find.text('2 项'), findsOneWidget);

    await tester.tap(find.byType(TransferSpeedPill));
    await tester.pump();
    expect(store.selectedTab, 1);
    store.dispose();
  });

  testWidgets('没有传输时不显示网速胶囊', (tester) async {
    final store = makeStore();
    await tester.pumpWidget(wrap(AppShell(store: store)));
    await tester.pump();
    // 胶囊始终挂在树上，但没有传输时它什么都不画（没有文字、没有项数）。
    expect(
      find.descendant(
        of: find.byType(TransferSpeedPill),
        matching: find.byType(Text),
      ),
      findsNothing,
    );
    store.dispose();
  });

  testWidgets('传输页分开显示两个方向的速度与连接数', (tester) async {
    final store = makeStore();
    store.transfers = const TransferState(
      down: 1,
      up: 1,
      downSpeed: 8 * 1024 * 1024,
      upSpeed: 512 * 1024,
      threads: 8,
      uploadConns: 4,
      parallelDown: 3,
      parallelUp: 1,
    );
    await tester.pumpWidget(wrap(TransfersScreen(store: store)));
    await tester.pump();

    expect(find.text('8.0 MB/s'), findsOneWidget);
    expect(find.text('512 KB/s'), findsOneWidget);
    expect(find.text('下载 8 连接 × 3 个'), findsOneWidget);
    expect(find.text('上传 4 连接 × 1 个'), findsOneWidget);
    store.dispose();
  });

  testWidgets('手机宽度：上传条与网速胶囊都不溢出', (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final store = makeStore(dir: '/文档');
    store.transfers = TransferState(
      tasks: [
        upload(name: '一个特别长的文件名-最终版本-2026-12-11.docx'),
        upload(),
        upload(),
        upload(),
      ],
      up: 4,
      upSpeed: 3.2 * 1024 * 1024,
      threads: 4,
      uploadConns: 4,
      parallelDown: 2,
      parallelUp: 2,
    );
    await tester.pumpWidget(wrapFiles(store));
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.text('正在上传 4 个文件'), findsOneWidget);
    expect(find.textContaining('还有 1 个文件'), findsOneWidget);

    // 外壳上的胶囊同样按手机的 360 宽检查一次。
    await tester.pumpWidget(wrap(
      AppShell(store: store),
      size: const Size(360, 800),
    ));
    await tester.pump();
    expect(tester.takeException(), isNull);
    store.dispose();
  });
}
