/// 传输页列出备份里**正在上传的每个文件**：
///
/// 备份的上传不进任务队列，而且是并发的（同时 2–4 个），顶部那张
/// `BackupProgressCard` 只说「当前正在传的那一个」。传输页在这张卡片下面再列
/// 一小节，把 `BackupStatus.files` 里的文件都摊开：名字、已传/总量、速度、
/// 细进度条；超过 8 条时只留一行「还有 N 个文件」。
import 'package:baidunetgo/core/models.dart';
import 'package:baidunetgo/core/store.dart';
import 'package:baidunetgo/design/tokens.dart';
import 'package:baidunetgo/design/widgets.dart';
import 'package:baidunetgo/screens/transfers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

BackupFileProgress fileAt(
  String path, {
  int done = 0,
  int total = 0,
  double speed = 0,
  bool encrypted = false,
}) => BackupFileProgress(
  folder: '照片',
  file: path,
  remote: '/备份/$path',
  done: done,
  total: total,
  speed: speed,
  encrypted: encrypted,
);

/// 备份在跑、但传输队列是空的（跟真机上备份时一样）。
AppStore makeStore({required List<BackupFileProgress> files, bool running = true}) {
  final store = AppStore()
    ..booting = false
    ..status = CoreStatus(phase: CorePhase.ready, version: 'test');
  if (running) {
    store.backup = BackupStatus(
      running: true,
      files: files,
      progress: const BackupProgress(
        folder: '照片',
        file: '照片/IMG_0001.jpg',
        remote: '/备份/照片/IMG_0001.jpg',
        done: 3 << 20,
        total: 5 << 20,
        files: 100,
        uploaded: 40,
        skipped: 2,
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

/// 真的把布局面也做成 430×900（只改 MediaQuery 的话实际还是 800×600），
/// 这样「手机宽度不溢出」才是量过的。
Future<void> pumpTransfers(
  WidgetTester tester,
  AppStore store, {
  Size size = const Size(430, 900),
}) async {
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(wrap(
    ListenableBuilder(
      listenable: store,
      builder: (context, _) => TransfersScreen(store: store),
    ),
    size: size,
  ));
  await tester.pump();
}

void main() {
  testWidgets('传输页列出备份正在上传的两个文件（430dp 不溢出）', (tester) async {
    final store = makeStore(
      files: [
        fileAt('照片/IMG_20261125_074307.heic',
            done: 2516582, total: 2516582, speed: 1048576.5),
        fileAt('视频/VID_20261125_074307.mp4',
            done: 1000000, total: 4000000, encrypted: true),
      ],
    );
    await pumpTransfers(tester, store);

    // 布局面真的是 430dp 宽（不是 flutter_test 默认的 800）。
    expect(tester.getSize(find.byType(TransfersScreen)).width, 430);

    // 标题里的 N 是真实数量，不是被截断后显示的条数。
    expect(find.text('备份当前 2 个文件（上传中 2 · 比对中 0 · 已暂停 0）'), findsOneWidget);
    // 只显示文件名，`file` 里的路径段不出现。
    expect(find.text('IMG_20261125_074307.heic'), findsOneWidget);
    expect(find.text('VID_20261125_074307.mp4'), findsOneWidget);
    expect(find.textContaining('照片/IMG_20261125_074307.heic'), findsNothing);

    // 第一条：已传 / 总量 + 它自己的速度。
    expect(
      find.textContaining(
        '${formatBytesText(2516582).replaceAll(' ', '')}/${formatBytesText(2516582).replaceAll(' ', '')}',
      ),
      findsOneWidget,
    );
    expect(find.textContaining(formatSpeedText(1048576.5).replaceAll(' ', '')), findsOneWidget);
    expect(find.textContaining('1.0MB/s'), findsOneWidget);
    // 第二条速度为 0：只写字节数，不写 0 B/s。
    expect(
      find.text(
        '${formatBytesText(1000000).replaceAll(' ', '')}/${formatBytesText(4000000).replaceAll(' ', '')}',
      ),
      findsOneWidget,
    );
    expect(find.textContaining('0 B/s'), findsNothing);

    // 加密的那个文件带一把小锁。
    expect(find.byIcon(Icons.lock_rounded), findsOneWidget);

    // 卡片 1 条 + 每个文件 1 条进度条。
    expect(find.byType(BngProgress), findsAtLeast(2));
    expect(find.byType(BngProgress), findsNWidgets(3));

    // 队列空但备份在传：空状态要说明文件在上面的列表里。
    expect(find.text('还没有传输任务'), findsOneWidget);
    expect(find.text('备份文件正在上传，见上方列表'), findsOneWidget);
    expect(find.text('在文件页上传或下载，任务会出现在这里'), findsNothing);

    // 430dp 宽下名字 + 右侧文字都排得下，没有 RenderFlex 溢出。
    expect(tester.takeException(), isNull);
    store.dispose();
  });

  testWidgets('没有正在上传的备份文件时不显示这一节', (tester) async {
    final store = makeStore(files: const []);
    await pumpTransfers(tester, store);

    // 备份卡片还在（备份在跑），但文件小节整块都不出现。
    expect(find.text('备份进行中'), findsOneWidget);
    expect(find.textContaining('备份正在上传'), findsNothing);
    expect(find.textContaining('还有'), findsNothing);
    expect(find.byIcon(Icons.lock_rounded), findsNothing);
    // 空状态回到原来的副标题。
    expect(find.text('在文件页上传或下载，任务会出现在这里'), findsOneWidget);
    expect(find.text('备份文件正在上传，见上方列表'), findsNothing);
    expect(tester.takeException(), isNull);
    store.dispose();
  });

  testWidgets('超过 8 个文件只列 8 条，多出来的折成「还有 N 个文件」', (tester) async {
    final store = makeStore(
      files: [
        for (var i = 0; i < 12; i++)
          fileAt('照片/IMG_${1000 + i}.jpg',
              done: (i + 1) * 100000, total: 2000000, speed: 512.0 * (i + 1)),
      ],
    );
    await pumpTransfers(tester, store);

    // 标题用真实数量 12，显示 8 条，剩下 4 条折成一行。
    expect(find.text('备份当前 12 个文件（上传中 12 · 比对中 0 · 已暂停 0）'), findsOneWidget);
    expect(find.text('还有 4 个文件'), findsOneWidget);
    expect(find.text('IMG_1007.jpg'), findsOneWidget);
    expect(find.text('IMG_1008.jpg'), findsNothing);
    expect(find.text('IMG_1011.jpg'), findsNothing);
    // 8 行 + 卡片 1 条。
    expect(find.byType(BngProgress), findsNWidgets(9));
    expect(tester.takeException(), isNull);
    store.dispose();
  });

  test('BackupFileProgress 解析 JSON，名字取最后一段', () {
    final p = BackupFileProgress.fromJson(const {
      'folder': '照片',
      'file': '旅行/2026/IMG_001.heic',
      'remote': '/备份/照片/旅行/2026/IMG_001.heic',
      'done': 3,
      'total': 4,
      'speed': 1024.5,
      'encrypted': true,
    });
    expect(p.folder, '照片');
    expect(p.file, '旅行/2026/IMG_001.heic');
    expect(p.remote, '/备份/照片/旅行/2026/IMG_001.heic');
    expect(p.done, 3);
    expect(p.total, 4);
    expect(p.speed, 1024.5);
    expect(p.encrypted, isTrue);
    expect(p.name, 'IMG_001.heic');
    expect(p.progress, 0.75);

    // 没有 file 时用 remote 的最后一段；total 为 0 时进度算 0。
    final fallback = BackupFileProgress.fromJson(const {
      'remote': '/备份/照片/VID_002.mp4',
    });
    expect(fallback.name, 'VID_002.mp4');
    expect(fallback.progress, 0);
    expect(fallback.encrypted, isFalse);

    // 备份状态里的数组按 remote 顺序原样解析，缺失时为空。
    final status = BackupStatus.fromJson(const {
      'running': true,
      'files': [
        {'file': '照片/a.jpg', 'remote': '/备份/照片/a.jpg'},
        {'file': '照片/b.jpg', 'remote': '/备份/照片/b.jpg'},
      ],
    });
    expect(status.files.map((f) => f.name).toList(), ['a.jpg', 'b.jpg']);
    expect(BackupStatus.fromJson(const {'running': false}).files, isEmpty);
  });
}
