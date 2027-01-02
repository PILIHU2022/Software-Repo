/// 只暂停 / 取消某一个备份文件：
///
/// - 传输页的备份文件列表，每条右边有逐文件按钮：上传中 / 比对中是「暂停这个
///   文件」+「取消上传这个文件」，单独暂停后换成「继续上传」+「取消上传这个
///   文件」，已跳过 / 失败 / 已取消只留状态名；
/// - 整个备份停下来后不给按钮；
/// - 点按钮走 store 的 pauseBackupFile / resumeBackupFile / cancelBackupFile，
///   它们再 POST 到 `/api/backup/file/{pause,resume,cancel}`；
/// - 卡片在「已处理 X / Y 个文件」边上多写「剩余 N 项」，`plan` 为 0 或没有
///   剩余时不写。
import 'package:baidunetgo/core/api.dart';
import 'package:baidunetgo/core/models.dart';
import 'package:baidunetgo/core/store.dart';
import 'package:baidunetgo/design/backup_status_card.dart';
import 'package:baidunetgo/design/tokens.dart';
import 'package:baidunetgo/screens/transfers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

BackupFileProgress fileAt(
  String path, {
  String state = '',
  String note = '',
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
  state: state,
  note: note,
);

BackupStatus backupWith(
  List<BackupFileProgress> files, {
  bool running = true,
  bool paused = false,
  int plan = 0,
  int remaining = 0,
}) => BackupStatus(
  running: running,
  paused: paused,
  plan: plan,
  remaining: remaining,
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

/// 记录逐文件暂停 / 继续 / 取消的 store：界面点按钮时它该被调用。
class _FakeStore extends AppStore {
  _FakeStore(BackupStatus backup) {
    booting = false;
    status = const CoreStatus(phase: CorePhase.ready, version: 'test');
    this.backup = backup;
  }

  final List<String> pausedRemotes = [];
  final List<String> resumedRemotes = [];
  final List<String> canceledRemotes = [];

  @override
  Future<void> pauseBackupFile(String remote) async => pausedRemotes.add(remote);

  @override
  Future<void> resumeBackupFile(String remote) async =>
      resumedRemotes.add(remote);

  @override
  Future<void> cancelBackupFile(String remote) async =>
      canceledRemotes.add(remote);
}

/// 记录 POST 的假客户端：返回带 plan / remaining 的备份状态。
class _FakeApi extends ApiClient {
  _FakeApi() : super(const CoreEndpoint(1, 'test-token'));

  final List<(String, Object?)> calls = [];
  Map<String, dynamic> reply = const {
    'running': true,
    'plan': 1000,
    'remaining': 900,
    'progress': {'files': 100, 'uploaded': 40, 'skipped': 2},
  };
  ApiException? fail;

  @override
  Future<dynamic> post(
    String path, {
    Object? body,
    Duration timeout = const Duration(seconds: 120),
  }) async {
    calls.add((path, body));
    if (fail != null) throw fail!;
    switch (path) {
      case '/api/backup/file/pause':
      case '/api/backup/file/resume':
      case '/api/backup/file/cancel':
        return reply;
    }
    throw StateError('unexpected POST $path');
  }
}

void setTheme() {
  bngTheme = BngTheme(BngColors.dark(const Color(0xFF5B8DEF)), AppThemeMode.dark);
}

Widget wrap(Widget child, {Size size = const Size(430, 900)}) => MaterialApp(
  theme: bngTheme.toThemeData(),
  home: MediaQuery(
    data: MediaQueryData(size: size),
    child: Scaffold(body: child),
  ),
);

/// 只找列表里的文字：页面顶部还有「进行中 / 已完成 / 失败」筛选标签，
/// 直接 `find.text('失败')` 会把它一起数进来。
Finder inTransferList(String text) => find.descendant(
  of: find.byType(ListView),
  matching: find.text(text),
);

/// 真的把布局面做成手机尺寸，这样「不溢出」是量过的。
Future<void> pumpTransfers(
  WidgetTester tester,
  AppStore store, {
  Size size = const Size(430, 900),
}) async {
  setTheme();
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

Future<void> pumpCard(
  WidgetTester tester,
  BackupStatus backup, {
  bool onTap = false,
  Size size = const Size(430, 900),
}) async {
  setTheme();
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(wrap(
    Padding(
      padding: const EdgeInsets.all(BngSpace.lg),
      child: BackupProgressCard(
        backup: backup,
        onTap: onTap ? () {} : null,
        onPause: () {},
        onStop: () {},
      ),
    ),
    size: size,
  ));
  await tester.pump();
}

/// 一条混合列表：上传中、比对中、单独暂停、已跳过、失败、已取消各一条。
List<BackupFileProgress> mixedFiles() => [
  fileAt('照片/a.上传中.heic',
      state: 'uploading', done: 2516582, total: 4000000, speed: 1048576.5),
  fileAt('照片/b.比对中.heic', state: 'hashing', note: '正在算本机 MD5'),
  fileAt('照片/c.暂停.heic',
      state: 'paused', note: '已暂停', done: 1000, total: 4000000),
  fileAt('照片/d.跳过.heic', state: 'skipped', note: '内容未变，跳过'),
  fileAt('照片/e.失败.heic', state: 'failed', note: '网络错误'),
  fileAt('照片/f.取消.heic', state: 'canceled', note: '已取消上传'),
];

void main() {
  testWidgets('上传中 / 比对中给暂停 + 取消，单独暂停给继续 + 取消，其余只留状态', (tester) async {
    final store = _FakeStore(backupWith(mixedFiles()));
    await pumpTransfers(tester, store);
    expect(tester.getSize(find.byType(TransfersScreen)).width, 430);

    // 上传中 + 比对中两枚「暂停这个文件」；单独暂停的那条是「继续上传」。
    expect(find.byTooltip('暂停这个文件'), findsNWidgets(2));
    expect(find.byTooltip('继续上传'), findsOneWidget);
    // 三条能操作的各有一枚「取消上传这个文件」。
    expect(find.byTooltip('取消上传这个文件'), findsNWidgets(3));

    // 状态名照旧：比对中 / 已暂停 / 已跳过 / 失败 / 已取消。
    expect(inTransferList('比对中'), findsOneWidget);
    expect(inTransferList('已暂停'), findsOneWidget);
    expect(inTransferList('已跳过'), findsOneWidget);
    expect(inTransferList('失败'), findsOneWidget);
    expect(inTransferList('已取消'), findsOneWidget);
    // 「已取消」已经说完了，不再重复后端那句「已取消上传」。
    expect(find.text('已取消上传'), findsNothing);
    // 跳过 / 失败的原因照旧写出来。
    expect(find.text('内容未变，跳过'), findsOneWidget);
    expect(find.text('网络错误'), findsOneWidget);

    // 点「暂停这个文件」→ store 收到的是这一行的完整网盘路径。
    await tester.tap(find.byTooltip('暂停这个文件').first);
    await tester.pump();
    expect(store.pausedRemotes, ['/备份/照片/a.上传中.heic']);

    // 点「继续上传」→ resumeBackupFile。
    await tester.tap(find.byTooltip('继续上传'));
    await tester.pump();
    expect(store.resumedRemotes, ['/备份/照片/c.暂停.heic']);

    // 第三条取消按钮属于暂停的那一行。
    await tester.tap(find.byTooltip('取消上传这个文件').at(2));
    await tester.pump();
    expect(store.canceledRemotes, ['/备份/照片/c.暂停.heic']);

    expect(tester.takeException(), isNull);
    store.dispose();
  });

  testWidgets('备份停了就不给逐文件按钮，只剩状态名', (tester) async {
    // running 为假：列表里残留的文件不再能单独暂停 / 取消。
    final store = _FakeStore(backupWith(mixedFiles(), running: false));
    await pumpTransfers(tester, store);

    expect(find.byTooltip('暂停这个文件'), findsNothing);
    expect(find.byTooltip('继续上传'), findsNothing);
    expect(find.byTooltip('取消上传这个文件'), findsNothing);
    // 名字和状态还在，不是整块消失。
    expect(find.text('a.上传中.heic'), findsOneWidget);
    expect(inTransferList('已取消'), findsOneWidget);
    expect(tester.takeException(), isNull);
    store.dispose();
  });

  testWidgets('430dp 与 360dp 下超长文件名 + 超长字节/速度也不溢出', (tester) async {
    final longName = '${'超长的照片文件名' * 8}.heic';
    for (final size in const [Size(430, 900), Size(360, 800)]) {
      final store = _FakeStore(backupWith([
        fileAt(longName,
            state: 'uploading',
            done: 9876543210,
            total: 12345678901,
            speed: 123456789.9,
            encrypted: true),
        fileAt('照片/$longName',
            state: 'hashing', note: '正在算本机 MD5（很长的说明文字重复几次）' * 4),
        fileAt(longName, state: 'paused', note: '已暂停', total: 12345678901),
        fileAt(longName,
            state: 'skipped', note: '内容未变，跳过（很长的原因）' * 4),
      ]));
      await pumpTransfers(tester, store, size: size);
      expect(tester.takeException(), isNull, reason: '$size 下有溢出 / 例外');
      // 按钮在窄屏上照旧出现。
      expect(find.byTooltip('暂停这个文件'), findsNWidgets(2));
      expect(find.byTooltip('继续上传'), findsOneWidget);
      // 按钮整枚都在屏幕里，而且点击区不小于 32×32。
      for (final tooltip in const ['暂停这个文件', '继续上传', '取消上传这个文件']) {
        final buttons = find.byTooltip(tooltip);
        for (var i = 0; i < buttons.evaluate().length; i++) {
          final rect = tester.getRect(buttons.at(i));
          expect(rect.left, greaterThanOrEqualTo(0), reason: '$size $tooltip');
          expect(rect.right, lessThanOrEqualTo(size.width),
              reason: '$size $tooltip 被挤出右边缘');
          expect(rect.width, greaterThanOrEqualTo(32), reason: '$size $tooltip');
          expect(rect.height, greaterThanOrEqualTo(32), reason: '$size $tooltip');
        }
      }
      store.dispose();
    }
  });

  test('store 的逐文件动作 POST 到对应接口并刷新 backup', () async {
    final api = _FakeApi();
    final store = AppStore(api: api)
      ..backup = backupWith(const [], plan: 100, remaining: 40);

    await store.pauseBackupFile('/备份/照片/a.jpg');
    expect(api.calls.single.$1, '/api/backup/file/pause');
    expect(api.calls.single.$2, {'remote': '/备份/照片/a.jpg'});
    // 接口返回的整份状态（含 plan / remaining）直接生效。
    expect(store.backup.plan, 1000);
    expect(store.backup.remaining, 900);

    api.calls.clear();
    await store.resumeBackupFile('/备份/照片/a.jpg');
    expect(api.calls.single.$1, '/api/backup/file/resume');
    expect(api.calls.single.$2, {'remote': '/备份/照片/a.jpg'});

    api.calls.clear();
    await store.cancelBackupFile('/备份/照片/a.jpg');
    expect(api.calls.single.$1, '/api/backup/file/cancel');
    expect(api.calls.single.$2, {'remote': '/备份/照片/a.jpg'});

    // 失败按 run 的约定变成一条错误提示，不抛到界面。
    api.fail = ApiException('这个文件已经不在备份里了', 409);
    await store.cancelBackupFile('/备份/照片/a.jpg');
    expect(store.toasts.last.level, 'error');
    expect(store.toasts.last.text, '这个文件已经不在备份里了');
    store.dispose();
  });

  testWidgets('卡片显示「剩余 N 项」，plan 为 0 或没有剩余时不显示', (tester) async {
    await pumpCard(
      tester,
      backupWith(const [], plan: 100, remaining: 58),
      onTap: true,
    );
    expect(find.textContaining('已处理 42 / 100 个文件'), findsOneWidget);
    expect(find.text('剩余 58 项'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // 360dp 的手机上「已处理 … · 剩余 N 项 · 查看传输」也排得下。
    await pumpCard(
      tester,
      backupWith(const [], plan: 100, remaining: 58),
      onTap: true,
      size: const Size(360, 800),
    );
    expect(find.text('剩余 58 项'), findsOneWidget);
    expect(find.text('查看传输'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // 还在扫描（plan 为 0）或者已经做完（remaining 为 0）：不写这一项。
    await pumpCard(tester, backupWith(const [], plan: 0, remaining: 58));
    expect(find.textContaining('剩余'), findsNothing);

    await pumpCard(tester, backupWith(const [], plan: 100, remaining: 0));
    expect(find.textContaining('剩余'), findsNothing);
    // plan>0 时按整体口径算已处理数：remaining 为 0 表示这一轮已全部处理完，
    // 不再用逐文件计数（uploaded+skipped+failed=42）覆盖它。
    expect(find.textContaining('已处理 100 / 100 个文件'), findsOneWidget);
  });

  test('BackupStatus 解析 plan / remaining 和 paused / canceled 状态', () {
    final s = BackupStatus.fromJson(const {
      'running': true,
      'plan': 120,
      'remaining': 37,
      'files': [
        {'file': 'a.jpg', 'remote': '/备份/a.jpg', 'state': 'paused', 'note': '已暂停'},
        {'file': 'b.jpg', 'remote': '/备份/b.jpg', 'state': 'canceled', 'note': '已取消上传'},
      ],
    });
    expect(s.plan, 120);
    expect(s.remaining, 37);
    expect(s.files[0].state, 'paused');
    expect(s.files[0].note, '已暂停');
    expect(s.files[1].state, 'canceled');
    expect(s.files[1].note, '已取消上传');

    // 老后端没有这两个字段：默认 0，界面据此不显示「剩余 N 项」。
    final old = BackupStatus.fromJson(const {'running': true});
    expect(old.plan, 0);
    expect(old.remaining, 0);
    expect(const BackupStatus().plan, 0);
    expect(const BackupStatus().remaining, 0);
  });
}
