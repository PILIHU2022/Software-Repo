/// 备份上传进度与速度：
///
/// - `BackupStatus.fromJson` 解析顶层 `uploadSpeed`，旧后端缺省为 0；
/// - 备份进度卡片只在运行中、未暂停且速度 > 0 时显示总上传速度，暂停 /
///   停下 / 速度为 0 时不显示残留速度；
/// - 传输页的备份文件行在 uploading 时显示百分比与速度，paused 时显示
///   百分比但不显示残留速度；长文件名、长说明换行且 360dp 不溢出。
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

BackupStatus cardStatus({
  bool running = true,
  bool paused = false,
  double uploadSpeed = 0,
  String phase = '',
  String note = '',
  int phaseSeconds = 0,
}) => BackupStatus(
  running: running,
  paused: paused,
  uploadSpeed: uploadSpeed,
  phase: phase,
  note: note,
  phaseSeconds: phaseSeconds,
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

BackupStatus transferStatus(List<BackupFileProgress> files) => BackupStatus(
  running: true,
  uploadSpeed: 0,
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

AppStore makeStore(BackupStatus backup) => AppStore()
  ..booting = false
  ..status = const CoreStatus(phase: CorePhase.ready, version: 'test')
  ..backup = backup;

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

Finder inTransferList(Finder inner) => find.descendant(
  of: find.byType(ListView),
  matching: inner,
);

void main() {
  test('BackupStatus 解析 uploadSpeed，缺省为 0', () {
    final s = BackupStatus.fromJson(const {
      'running': true,
      'uploadSpeed': 1234567.5,
    });
    expect(s.uploadSpeed, 1234567.5);
    expect(
      BackupStatus.fromJson(const {'uploadSpeed': 2048}).uploadSpeed,
      2048.0,
    );
    final old = BackupStatus.fromJson(const {'running': true});
    expect(old.uploadSpeed, 0);
    expect(const BackupStatus().uploadSpeed, 0);
  });

  testWidgets('卡片显示总上传速度，暂停 / 停下 / 速度为 0 时不显示', (tester) async {
    const speed = 2097152.0;
    final expected = '上传 ${formatSpeedText(speed)}';

    await pumpCard(
      tester,
      cardStatus(uploadSpeed: speed),
      size: const Size(360, 800),
    );
    expect(find.text(expected), findsOneWidget);
    expect(tester.takeException(), isNull);

    // 暂停时即使后端还残留着 uploadSpeed，也不显示停住之前的速度。
    await pumpCard(
      tester,
      cardStatus(paused: true, uploadSpeed: speed),
      size: const Size(360, 800),
    );
    expect(find.text(expected), findsNothing);
    expect(find.textContaining('MB/s'), findsNothing);
    expect(tester.takeException(), isNull);

    // 已经停下 / 速度为 0：不显示。
    await pumpCard(tester, cardStatus(running: false, uploadSpeed: speed));
    expect(find.text(expected), findsNothing);
    await pumpCard(tester, cardStatus(uploadSpeed: 0));
    expect(find.text(expected), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('卡片阶段说明长文本换行，360dp 不溢出', (tester) async {
    final longNote = '正在读取云端备份目录并核对远端文件名，' * 8;
    await pumpCard(
      tester,
      cardStatus(
        uploadSpeed: 1048576.5,
        phase: 'index',
        note: longNote,
        phaseSeconds: 12,
      ),
      size: const Size(360, 800),
    );
    final phase = tester.widget<Text>(find.textContaining(longNote));
    expect(phase.maxLines, 4);
    expect(phase.softWrap, isTrue);
    expect(find.textContaining(formatSpeedText(1048576.5)), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('文件行 uploading 显示百分比与速度，paused 显示百分比但不显示速度', (
    tester,
  ) async {
    final store = makeStore(
      transferStatus([
        fileAt(
          '照片/a.heic',
          state: 'uploading',
          done: 500,
          total: 1000,
          speed: 1048576.5,
        ),
        fileAt(
          '照片/b.heic',
          state: 'paused',
          done: 250,
          total: 1000,
          speed: 1048576.5,
        ),
      ]),
    );
    await pumpTransfers(tester, store, size: const Size(360, 800));

    expect(inTransferList(find.text('50%')), findsOneWidget);
    expect(inTransferList(find.text('25%')), findsOneWidget);
    final tightSpeed = formatSpeedText(1048576.5).replaceAll(' ', '');
    expect(inTransferList(find.textContaining(tightSpeed)), findsOneWidget);
    expect(inTransferList(find.textContaining('500B/1000B')), findsOneWidget);
    expect(inTransferList(find.textContaining('250B/1000B')), findsOneWidget);
    // paused 行不带残留速度：整个页面里速度只出现在 uploading 那一条上。
    expect(find.textContaining(tightSpeed), findsOneWidget);
    expect(tester.takeException(), isNull);
    store.dispose();
  });

  testWidgets('长文件名与长说明在 360dp 下换行不溢出', (tester) async {
    final uploadName = '${'超长照片文件名' * 8}.heic';
    final failedName = '${'超长失败文件名' * 8}.heic';
    final skippedName = '${'超长跳过文件名' * 8}.heic';
    final failedNote = '上传失败：网络连接中断，请检查网络后重试。' * 10;
    final skippedNote = '内容未变，跳过（原因很长）' * 8;
    for (final size in const [Size(430, 900), Size(360, 800)]) {
      final store = makeStore(
        transferStatus([
          fileAt(
            '照片/$uploadName',
            state: 'uploading',
            done: 500,
            total: 1000,
            speed: 1048576.5,
          ),
          fileAt('照片/$failedName', state: 'failed', note: failedNote),
          fileAt('照片/$skippedName', state: 'skipped', note: skippedNote),
        ]),
      );
      await pumpTransfers(tester, store, size: size);

      expect(tester.takeException(), isNull, reason: '$size 下有溢出 / 例外');
      final name = tester.widget<Text>(find.text(uploadName));
      expect(name.maxLines, 2);
      expect(name.softWrap, isTrue);
      final failed = tester.widget<Text>(find.text(failedNote));
      expect(failed.maxLines, 8);
      expect(failed.softWrap, isTrue);
      final skipped = tester.widget<Text>(find.text(skippedNote));
      expect(skipped.maxLines, 4);
      expect(skipped.softWrap, isTrue);
      expect(inTransferList(find.text('50%')), findsOneWidget);
      store.dispose();
    }
  });
}
