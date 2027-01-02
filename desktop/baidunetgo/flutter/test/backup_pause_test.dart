/// 备份暂停 / 继续：
///
/// - 卡片主体是整个备份的总进度（大号百分比 + 「已处理 X / Y 个文件」）；
/// - 运行中卡片和备份页顶部都给「暂停」，暂停后换成「继续」并提示已上传的
///   文件不会重复；
/// - 点这两个按钮会走 store 的 pauseBackup / resumeBackup（假客户端记录调用）。
import 'package:baidunetgo/core/api.dart';
import 'package:baidunetgo/core/models.dart';
import 'package:baidunetgo/core/store.dart';
import 'package:baidunetgo/design/tokens.dart';
import 'package:baidunetgo/screens/backup.dart';
import 'package:baidunetgo/screens/transfers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _running = BackupStatus(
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

const _paused = BackupStatus(
  running: false,
  paused: true,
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

/// 记录 pause / resume 的假客户端；返回的总是最新的备份状态。
class _FakeApi extends ApiClient {
  _FakeApi(this.current) : super(const CoreEndpoint(1, 'test-token'));

  BackupStatus current;
  int pauses = 0;
  int resumes = 0;

  @override
  Future<BackupStatus> backupStatus() async => current;

  @override
  Future<TransferState> transfers() async => const TransferState();

  @override
  Future<BackupStatus> pauseBackup() async {
    pauses++;
    current = _paused;
    return current;
  }

  @override
  Future<BackupStatus> resumeBackup() async {
    resumes++;
    current = _running;
    return current;
  }
}

AppStore makeStore(_FakeApi api, BackupStatus backup) =>
    AppStore(api: api)
      ..status = const CoreStatus(phase: CorePhase.ready, version: 'test')
      ..backup = backup;

Future<void> pumpScreen(
  WidgetTester tester,
  Widget Function(AppStore) build,
  AppStore store,
) async {
  bngTheme = BngTheme(
    BngColors.dark(const Color(0xFF5B8DEF)),
    AppThemeMode.dark,
  );
  const size = Size(430, 900);
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(MaterialApp(
    theme: bngTheme.toThemeData(),
    home: MediaQuery(
      data: const MediaQueryData(size: size),
      child: ListenableBuilder(
        listenable: store,
        builder: (context, _) => Scaffold(body: build(store)),
      ),
    ),
  ));
  await tester.pump();
  await tester.pump();
}

void main() {
  testWidgets('运行中的备份页：顶部是暂停 + 停止，卡片显示总进度', (tester) async {
    final api = _FakeApi(_running);
    final store = makeStore(api, _running);
    await pumpScreen(tester, (s) => BackupScreen(store: s), store);

    expect(find.text('备份进行中'), findsOneWidget);
    expect(find.text('42%'), findsOneWidget);
    expect(find.textContaining('已处理 42 / 100 个文件'), findsOneWidget);
    expect(find.textContaining('已上传 40 个 · 跳过 2 个 · 失败 0 个'), findsOneWidget);

    // 运行中：顶部有暂停和停止，没有继续，也没有「立即备份」。
    expect(find.text('暂停'), findsOneWidget);
    expect(find.text('停止'), findsOneWidget);
    expect(find.text('继续'), findsNothing);
    expect(find.text('立即备份'), findsNothing);

    await tester.tap(find.text('暂停'));
    await tester.pump();
    expect(api.pauses, 1);
    // 假客户端返回已暂停：界面换成继续，并出现那句提示。
    expect(find.text('继续'), findsOneWidget);
    expect(find.text('暂停'), findsNothing);
    expect(find.text('备份已暂停'), findsOneWidget);
    expect(find.text('备份已暂停，已上传的文件不会重复'), findsOneWidget);
    store.dispose();
  });

  testWidgets('暂停中的备份页：继续 + 停止和暂停提示', (tester) async {
    final api = _FakeApi(_paused);
    final store = makeStore(api, _paused);
    await pumpScreen(tester, (s) => BackupScreen(store: s), store);

    expect(find.text('备份已暂停'), findsOneWidget);
    expect(find.text('继续'), findsOneWidget);
    expect(find.text('停止'), findsOneWidget);
    expect(find.text('暂停'), findsNothing);
    expect(find.text('立即备份'), findsNothing);
    expect(find.text('备份已暂停，已上传的文件不会重复'), findsOneWidget);
    expect(find.text('42%'), findsOneWidget);
    expect(find.textContaining('已处理 42 / 100 个文件'), findsOneWidget);

    await tester.tap(find.text('继续'));
    await tester.pump();
    expect(api.resumes, 1);
    expect(find.text('暂停'), findsOneWidget);
    expect(find.text('继续'), findsNothing);
    store.dispose();
  });

  testWidgets('传输页卡片：运行中显示暂停 / 停止，点暂停后变继续', (tester) async {
    final api = _FakeApi(_running);
    final store = makeStore(api, _running);
    await pumpScreen(tester, (s) => TransfersScreen(store: s), store);

    expect(find.text('备份进行中'), findsOneWidget);
    expect(find.text('42%'), findsOneWidget);
    expect(find.textContaining('已处理 42 / 100 个文件'), findsOneWidget);
    expect(find.text('暂停'), findsOneWidget);
    expect(find.text('停止'), findsOneWidget);
    expect(find.text('继续'), findsNothing);
    expect(find.text('备份已暂停，已上传的文件不会重复'), findsNothing);

    await tester.tap(find.text('暂停'));
    await tester.pump();
    expect(api.pauses, 1);
    expect(find.text('继续'), findsOneWidget);
    expect(find.text('停止'), findsOneWidget);
    expect(find.text('暂停'), findsNothing);
    expect(find.text('备份已暂停，已上传的文件不会重复'), findsOneWidget);
    expect(find.textContaining('已处理 42 / 100 个文件'), findsOneWidget);
    store.dispose();
  });

  testWidgets('传输页卡片：暂停中显示继续 / 停止与提示', (tester) async {
    final api = _FakeApi(_paused);
    final store = makeStore(api, _paused);
    await pumpScreen(tester, (s) => TransfersScreen(store: s), store);

    expect(find.text('备份已暂停'), findsOneWidget);
    expect(find.text('继续'), findsOneWidget);
    expect(find.text('停止'), findsOneWidget);
    expect(find.text('暂停'), findsNothing);
    expect(find.text('备份已暂停，已上传的文件不会重复'), findsOneWidget);

    await tester.tap(find.text('继续'));
    await tester.pump();
    expect(api.resumes, 1);
    expect(find.text('暂停'), findsOneWidget);
    expect(find.text('继续'), findsNothing);
    store.dispose();
  });

  test('BackupStatus 解析 paused 字段', () {
    expect(BackupStatus.fromJson(const {'paused': true}).paused, isTrue);
    expect(BackupStatus.fromJson(const {}).paused, isFalse);
    expect(const BackupStatus().paused, isFalse);
  });
}
