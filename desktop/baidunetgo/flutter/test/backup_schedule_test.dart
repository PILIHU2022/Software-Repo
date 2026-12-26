import 'package:baidunetgo/core/core_host.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const backupChannel = MethodChannel('com.pengstem.baidunetgo/backup');
  const platformChannel = MethodChannel('com.pengstem.baidunetgo/platform');
  late List<MethodCall> calls;

  setUp(() {
    calls = [];
    PlatformBridge.debugIsAndroidOverride = true;
  });

  tearDown(() {
    PlatformBridge.debugIsAndroidOverride = null;
    final messenger = TestDefaultBinaryMessengerBinding
        .instance
        .defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(backupChannel, null);
    messenger.setMockMethodCallHandler(platformChannel, null);
  });

  test('BackupSchedule 解析调度结果与默认值', () {
    final info = BackupSchedule.fromJson({
      'scheduled': true,
      'nextRun': '2026-12-26T00:00:00Z',
    });
    expect(info.scheduled, isTrue);
    expect(info.nextRun, '2026-12-26T00:00:00Z');
    expect(
      const BackupSchedule(),
      const BackupSchedule(scheduled: false, nextRun: ''),
    );
  });

  test('scheduleBackup 把设置传给宿主并解析下次运行时间', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(backupChannel, (call) async {
          calls.add(call);
          return {
            'scheduled': true,
            'nextRun': '2026-12-26T01:30:00Z',
          };
        });
    final info = await PlatformBridge.scheduleBackup(
      auto: true,
      intervalMinutes: 60,
      wifiOnly: true,
    );
    expect(info.scheduled, isTrue);
    expect(info.nextRun, '2026-12-26T01:30:00Z');
    expect(calls.single.method, 'schedule');
    expect(calls.single.arguments, {
      'auto': true,
      'intervalMinutes': 60,
      'wifiOnly': true,
    });
  });

  test('手动前台服务与调度查询走备份通道', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(backupChannel, (call) async {
          calls.add(call);
          return switch (call.method) {
            'startForeground' => true,
            'info' => {'scheduled': false, 'nextRun': ''},
            _ => null,
          };
        });
    expect(await PlatformBridge.startBackupService(), isTrue);
    final info = await PlatformBridge.backupScheduleInfo(intervalMinutes: 15);
    expect(info.scheduled, isFalse);
    await PlatformBridge.stopBackupService();
    expect(
      calls.map((c) => c.method).toList(),
      ['startForeground', 'info', 'stopForeground'],
    );
  });

  test('stageFolders 通过平台通道刷新 SAF 暂存', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(platformChannel, (call) async {
          calls.add(call);
          return [
            '/data/user/0/com.pengstem.baidunetgo/files/saf/abc/photos',
          ];
        });
    final paths = await PlatformBridge.stageFolders();
    expect(paths, [
      '/data/user/0/com.pengstem.baidunetgo/files/saf/abc/photos',
    ]);
    expect(calls.single.method, 'stageFolders');
  });
}
