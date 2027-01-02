/// 备份上传速度展示：
///
/// - 新后端在 BackupStatus 顶层给 speed（所有上传中文件的聚合速度，字节/秒）；
/// - 老后端没有顶层 speed 时，卡片兜底累加 files 里正在上传的文件速度
///   （旧数据没有 state，按上传中算）；
/// - 速度只在运行中、非暂停时展示，用 formatSpeedText 格式化成「1.2 MB/s」。
import 'package:baidunetgo/core/models.dart';
import 'package:baidunetgo/design/backup_status_card.dart';
import 'package:baidunetgo/design/tokens.dart';
import 'package:baidunetgo/design/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget wrap(Widget child) {
  bngTheme = BngTheme(
    BngColors.dark(const Color(0xFF5B8DEF)),
    AppThemeMode.dark,
  );
  return MaterialApp(
    theme: bngTheme.toThemeData(),
    home: MediaQuery(
      data: const MediaQueryData(size: Size(430, 900)),
      child: Scaffold(body: child),
    ),
  );
}

BackupFileProgress fileAt(String path, {String state = '', double speed = 0}) =>
    BackupFileProgress(
      folder: '照片',
      file: path,
      remote: '/备份/$path',
      state: state,
      speed: speed,
    );

BackupStatus backupWith({
  bool running = true,
  bool paused = false,
  double speed = 0,
  List<BackupFileProgress> files = const [],
}) => BackupStatus(
  running: running,
  paused: paused,
  plan: 100,
  remaining: 40,
  speed: speed,
  files: files,
  progress: const BackupProgress(
    folder: '照片',
    file: '照片/IMG_001.jpg',
    remote: '/备份/照片/IMG_001.jpg',
    files: 100,
    uploaded: 20,
    skipped: 1,
  ),
);

Future<void> pumpCard(WidgetTester tester, BackupStatus backup) async {
  await tester.pumpWidget(wrap(BackupProgressCard(backup: backup)));
  await tester.pump();
}

void main() {
  test('BackupStatus 解析顶层 speed，缺省 / 非数字回退 0', () {
    final s = BackupStatus.fromJson(const {
      'running': true,
      'plan': 100,
      'remaining': 40,
      'speed': 1887436.8,
    });
    expect(s.speed, 1887436.8);
    expect(s.uploadSpeed, 1887436.8);

    // JSON 里的整数也按 double 解析。
    final intSpeed = BackupStatus.fromJson(const {'speed': 1024});
    expect(intSpeed.speed, 1024.0);

    // 老后端没有 speed：默认 0，没有文件速度时聚合速度也是 0。
    final old = BackupStatus.fromJson(const {'running': true});
    expect(old.speed, 0.0);
    expect(old.uploadSpeed, 0.0);
    expect(const BackupStatus().speed, 0.0);
  });

  testWidgets('顶层 speed > 0 时直接展示，不再叠加单文件速度', (tester) async {
    final backup = backupWith(
      speed: 1887436.8,
      files: [fileAt('照片/IMG_001.heic', state: 'uploading', speed: 1048576.5)],
    );
    // 顶层 speed 优先，回去加文件速度会变成 2.8 MB/s。
    expect(backup.uploadSpeed, 1887436.8);
    await pumpCard(tester, backup);

    expect(find.text('上传 ${formatSpeedText(1887436.8)}'), findsOneWidget);
    expect(find.text('上传 1.8 MB/s'), findsOneWidget);
    expect(find.text('1.0 MB/s'), findsNothing);
    expect(find.byKey(const ValueKey('backup-upload-speed')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('顶层 speed 为 0 时兜底累加正在上传的文件速度', (tester) async {
    final backup = backupWith(
      files: [
        // 两个上传中、一个旧后端没有 state 的文件计入。
        fileAt('照片/a.heic', state: 'uploading', speed: 512 * 1024),
        fileAt('照片/b.heic', state: 'uploading', speed: 512 * 1024),
        fileAt('照片/c.heic', state: '', speed: 512 * 1024),
        // 比对中 / 暂停 / 跳过 / 失败的速度不算上传速度。
        fileAt('照片/d.heic', state: 'hashing', speed: 2 * 1024 * 1024),
        fileAt('照片/e.heic', state: 'paused', speed: 3 * 1024 * 1024),
        fileAt('照片/f.heic', state: 'skipped', speed: 4 * 1024 * 1024),
        fileAt('照片/g.heic', state: 'failed', speed: 5 * 1024 * 1024),
      ],
    );
    expect(backup.uploadSpeed, closeTo(1.5 * 1024 * 1024, 0.001));
    await pumpCard(tester, backup);

    expect(find.text('上传 1.5 MB/s'), findsOneWidget);
    expect(find.textContaining('2.0 MB/s'), findsNothing);
    expect(find.textContaining('14.0 MB/s'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('只有比对中文件有速度时不显示上传速度', (tester) async {
    final backup = backupWith(
      files: [fileAt('照片/a.heic', state: 'hashing', speed: 2 * 1024 * 1024)],
    );
    expect(backup.uploadSpeed, 0.0);
    await pumpCard(tester, backup);

    expect(find.byKey(const ValueKey('backup-upload-speed')), findsNothing);
    expect(find.textContaining('B/s'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('速度为 0 或未运行时不给速度标签', (tester) async {
    // 运行中、速度为 0：不显示 0 B/s。
    await pumpCard(tester, backupWith());
    expect(find.byKey(const ValueKey('backup-upload-speed')), findsNothing);
    expect(find.textContaining('B/s'), findsNothing);

    // 暂停：即使残留 speed 也不显示（暂停时没有上传在走）。
    await pumpCard(tester, backupWith(paused: true, speed: 1887436.8));
    expect(find.byKey(const ValueKey('backup-upload-speed')), findsNothing);
    expect(find.textContaining('MB/s'), findsNothing);

    // 已结束：同样不显示。
    await pumpCard(tester, backupWith(running: false, speed: 1887436.8));
    expect(find.byKey(const ValueKey('backup-upload-speed')), findsNothing);
    expect(find.textContaining('MB/s'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
