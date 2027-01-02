/// 备份是**逐个处理文件**的：一个一个算本机 MD5、上传，内容没变的直接跳过，
/// 失败的留一行原因。以前传输页只列「正在上传」，跳过的只剩一个数字，用户
/// 看不到它在推进、也不知道卡在比对阶段是为什么。
///
/// 现在：
/// - 卡片在「已处理 X / Y 个文件」下面多一行「现在在做什么 · 已 N 秒 / 分钟 / 小时」（暂停时不显示）；
/// - 列表按 `state` 显示：上传中（字节 / 速度 / 进度条）、比对中、已跳过、失败，
///   后三种不画进度条，原因写在名字下面；
/// - 标题按有没有在比对 / 上传区分「备份当前 N 个文件（上传中 … · 比对中 … · 已暂停 …）」
///   和「备份最近处理 N 个文件」。
import 'package:baidunetgo/core/models.dart';
import 'package:baidunetgo/core/store.dart';
import 'package:baidunetgo/design/backup_status_card.dart';
import 'package:baidunetgo/design/tokens.dart';
import 'package:baidunetgo/design/widgets.dart';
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

AppStore makeStore(
  List<BackupFileProgress> files, {
  bool running = true,
  bool paused = false,
  String phase = '',
  String note = '',
  int phaseSeconds = 0,
}) {
  final store = AppStore()
    ..booting = false
    ..status = CoreStatus(phase: CorePhase.ready, version: 'test');
  store.backup = BackupStatus(
    running: running,
    paused: paused,
    phase: phase,
    note: note,
    phaseSeconds: phaseSeconds,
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

/// 只找列表里的文字：页面顶部还有「进行中 / 已完成 / 失败」筛选标签，
/// 直接 `find.text('失败')` 会把它一起数进来。
Finder inTransferList(String text) => find.descendant(
  of: find.byType(ListView),
  matching: find.text(text),
);

void main() {
  testWidgets('卡片说明当前阶段与已持续秒数，列表按状态逐个显示', (tester) async {
    final store = makeStore(
      [
        // 备份一次只跑一个阶段的活：这里把四种状态各放一条，模拟批处理里的样子。
        fileAt('照片/IMG_0001.heic',
            state: 'hashing', note: '正在算本机 MD5'),
        fileAt('照片/IMG_0002.heic',
            state: 'skipped', note: '内容未变，跳过'),
        fileAt('照片/IMG_0003.heic',
            state: 'failed', note: '网络错误，稍后重试'),
        fileAt('照片/IMG_0004.heic',
            state: 'uploading',
            done: 2516582,
            total: 2516582,
            speed: 1048576.5),
      ],
      phase: 'hash',
      note: '正在算本机 MD5',
      phaseSeconds: 12,
    );
    await pumpTransfers(tester, store);

    expect(tester.getSize(find.byType(TransfersScreen)).width, 430);

    // 卡片：现在在做什么 + 已经卡了多久（这正是用户问的「比对阶段卡住」）。
    expect(find.text('正在算本机 MD5 · 已 12 秒'), findsOneWidget);

    // 还有文件在处理时按各状态分开写数量，不把跳过 / 失败也算成正在上传。
    expect(
      inTransferList('备份当前 4 个文件（上传中 1 · 比对中 1 · 已暂停 0）'),
      findsOneWidget,
    );

    // 三种状态各出现一次：比对中（蓝）、已跳过（灰）、失败（红）。
    expect(inTransferList('比对中'), findsOneWidget);
    expect(inTransferList('已跳过'), findsOneWidget);
    expect(inTransferList('失败'), findsOneWidget);

    // 每种状态下面的原因都写出来了。
    expect(find.text('内容未变，跳过'), findsOneWidget);
    expect(find.text('网络错误，稍后重试'), findsOneWidget);

    // 只有卡片和上传中的那一行有进度条：比对中 / 已跳过 / 失败都没有字节在走。
    expect(find.byType(BngProgress), findsNWidgets(2));

    // 文件名字都列全了（不只是上传中的那一个）。
    expect(find.text('IMG_0001.heic'), findsOneWidget);
    expect(find.text('IMG_0002.heic'), findsOneWidget);
    expect(find.text('IMG_0003.heic'), findsOneWidget);
    expect(find.text('IMG_0004.heic'), findsOneWidget);

    expect(tester.takeException(), isNull);
    store.dispose();
  });

  testWidgets('全是跳过 / 失败时标题说「最近处理」，不谎称正在上传', (tester) async {
    final store = makeStore(
      [
        fileAt('照片/a.heic', state: 'skipped', note: '内容未变，跳过'),
        fileAt('照片/b.heic', state: 'skipped', note: '内容未变，跳过'),
        fileAt('照片/c.heic', state: 'failed', note: '磁盘已满'),
      ],
      phase: 'upload',
      note: '正在上传',
      phaseSeconds: 4,
    );
    await pumpTransfers(tester, store);

    expect(inTransferList('备份最近处理 3 个文件'), findsOneWidget);
    expect(find.textContaining('备份正在上传'), findsNothing);
    expect(find.textContaining('备份当前'), findsNothing);
    // 上传阶段的说明照样在（阶段行不依赖文件列表）。
    expect(find.text('正在上传 · 已 4 秒'), findsOneWidget);
    // 空任务区的副标题也不该说正在上传。
    expect(find.text('备份刚处理过的文件见上方列表'), findsOneWidget);
    expect(find.text('备份文件正在上传，见上方列表'), findsNothing);

    expect(tester.takeException(), isNull);
    store.dispose();
  });

  testWidgets('note 为空时用阶段默认名，秒数 < 2 不写「已 N 秒」', (tester) async {
    final store = makeStore(
      const [],
      phase: 'index',
      note: '',
      phaseSeconds: 1,
    );
    await pumpTransfers(tester, store);

    expect(find.text('读取云端目录'), findsOneWidget);
    expect(find.textContaining('已 1 秒'), findsNothing);
    expect(tester.takeException(), isNull);
    store.dispose();
  });

  testWidgets('阶段计时满 1 分钟改用分钟、满 1 小时改用小时', (tester) async {
    Future<void> pumpWith(int seconds) => pumpTransfers(
      tester,
      makeStore(
        const [],
        phase: 'upload',
        note: '正在上传',
        phaseSeconds: seconds,
      ),
    );

    await pumpWith(59);
    expect(find.text('正在上传 · 已 59 秒'), findsOneWidget);
    await pumpWith(60);
    expect(find.text('正在上传 · 已 1 分钟'), findsOneWidget);
    expect(find.textContaining('已 60 秒'), findsNothing);
    await pumpWith(3599);
    expect(find.text('正在上传 · 已 59 分钟'), findsOneWidget);
    await pumpWith(3600);
    expect(find.text('正在上传 · 已 1 小时'), findsOneWidget);
    expect(find.textContaining('已 3600 秒'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  test('formatPhaseElapsed 整数取整边界', () {
    expect(formatPhaseElapsed('上传中', 1), '上传中');
    expect(formatPhaseElapsed('上传中', 59), '上传中 · 已 59 秒');
    expect(formatPhaseElapsed('上传中', 60), '上传中 · 已 1 分钟');
    expect(formatPhaseElapsed('上传中', 119), '上传中 · 已 1 分钟');
    expect(formatPhaseElapsed('上传中', 3599), '上传中 · 已 59 分钟');
    expect(formatPhaseElapsed('上传中', 3600), '上传中 · 已 1 小时');
    expect(formatPhaseElapsed('上传中', 7199), '上传中 · 已 1 小时');
    expect(formatPhaseElapsed('上传中', 7200), '上传中 · 已 2 小时');
  });

  testWidgets('混合状态标题按实际上传中 / 比对中 / 已暂停数量写，360dp 不溢出', (tester) async {
    final store = makeStore(
      [
        fileAt('照片/a.heic', state: 'uploading'),
        fileAt('照片/b.heic', state: 'uploading'),
        fileAt('照片/c.heic', state: 'hashing'),
        fileAt('照片/d.heic', state: 'paused'),
        fileAt('照片/e.heic', state: 'skipped'),
        fileAt('照片/f.heic', state: 'failed'),
      ],
      phase: 'upload',
      note: '正在上传',
      phaseSeconds: 75,
    );
    await pumpTransfers(tester, store, size: const Size(360, 900));

    expect(
      inTransferList('备份当前 6 个文件（上传中 2 · 比对中 1 · 已暂停 1）'),
      findsOneWidget,
    );
    expect(find.text('正在上传 · 已 1 分钟'), findsOneWidget);
    expect(tester.takeException(), isNull);
    store.dispose();
  });

  testWidgets('暂停时不显示阶段行，暂停提示照旧', (tester) async {
    final store = makeStore(
      const [],
      running: false,
      paused: true,
      phase: 'compare',
      note: '等待确认冲突',
      phaseSeconds: 30,
    );
    await pumpTransfers(tester, store);

    expect(find.textContaining('等待确认冲突'), findsNothing);
    expect(find.text('备份已暂停，已上传的文件不会重复'), findsOneWidget);
    expect(tester.takeException(), isNull);
    store.dispose();
  });

  test('模型解析 state / note / phase / phaseSeconds', () {
    final f = BackupFileProgress.fromJson(const {
      'folder': '照片',
      'file': '照片/a.heic',
      'done': 0,
      'total': 0,
      'state': 'skipped',
      'note': '内容未变，跳过',
    });
    expect(f.state, 'skipped');
    expect(f.note, '内容未变，跳过');

    // 旧后端没有这两个字段：空串，界面按「正在上传」的老样式显示。
    final old = BackupFileProgress.fromJson(const {'file': 'a.heic'});
    expect(old.state, '');
    expect(old.note, '');

    final p = BackupProgress.fromJson(const {
      'phase': 'upload',
      'note': '正在上传',
      'files': 3,
    });
    expect(p.phase, 'upload');
    expect(p.note, '正在上传');
    expect(BackupProgress.fromJson(const {}).phase, '');

    // 后端把阶段放在 BackupStatus 顶层，不在 progress 里。
    final s = BackupStatus.fromJson(const {
      'running': true,
      'phase': 'hash',
      'note': '正在算本机 MD5',
      'phaseSeconds': 23,
      'progress': {'phase': 'upload', 'files': 10},
      'files': [
        {'file': 'a.heic', 'state': 'hashing', 'note': '正在算本机 MD5'},
      ],
    });
    expect(s.phase, 'hash');
    expect(s.note, '正在算本机 MD5');
    expect(s.phaseSeconds, 23);
    expect(s.files.single.state, 'hashing');
    expect(s.files.single.note, '正在算本机 MD5');

    // 没给 phaseSeconds 时默认 0（界面因此不写秒数）。
    final absent = BackupStatus.fromJson(const {'running': true});
    expect(absent.phase, '');
    expect(absent.note, '');
    expect(absent.phaseSeconds, 0);
  });
}
