/// 备份冲突的恢复与完成清除：
///
/// - BackupStatus 解析 pendingConflicts / conflictRunId（含两边时间与完整 MD5）；
/// - SSE backup 事件与 refreshBackup 都会把挂起的冲突恢复成 conflictRequest，
///   重开页面 / 错过 backup-conflicts 事件时弹窗仍会出现；
/// - 备份结束（running=false）自动清空 conflictRequest，对应后端删掉冲突缓存；
/// - 老后端（running=true 但没有 pendingConflicts）不误清 SSE 已设置的询问。
import 'package:baidunetgo/core/api.dart';
import 'package:baidunetgo/core/models.dart';
import 'package:baidunetgo/core/store.dart';
import 'package:flutter_test/flutter_test.dart';

const _localMd5 = 'ab12cd34deadbeefdeadbeefdeadbeef';
const _remoteMd5 = 'ffffffffffffffffffffffffffffffff';

const _conflictJson = {
  'folder': '照片',
  'local': '/sdcard/照片/IMG_001.jpg',
  'rel': '照片/IMG_001.jpg',
  'remote': '/备份/照片/IMG_001.jpg',
  'localSize': 1234,
  'remoteSize': 5678,
  'localMod': '2026-01-01T10:00:00+08:00',
  'remoteMod': '2026-01-02T11:30:00+08:00',
  'localCreated': '2025-12-31T09:00:00+08:00',
  'remoteCreated': '2025-12-30T08:00:00+08:00',
  'localMd5': _localMd5,
  'remoteMd5': _remoteMd5,
  'encrypted': false,
};

ApiEvent backupEvent({
  bool running = true,
  int conflictRunId = 0,
  List<Map<String, dynamic>> pending = const [],
}) => ApiEvent('backup', {
  'running': running,
  if (conflictRunId > 0) 'conflictRunId': conflictRunId,
  if (pending.isNotEmpty) 'pendingConflicts': pending,
});

class _FakeApi extends ApiClient {
  _FakeApi(this.current) : super(const CoreEndpoint(1, 'test-token'));

  BackupStatus current;
  int statusCalls = 0;

  @override
  Future<BackupStatus> backupStatus() async {
    statusCalls++;
    return current;
  }
}

void main() {
  test('BackupStatus 解析 pendingConflicts 与 conflictRunId，老后端缺省为空', () {
    final s = BackupStatus.fromJson(const {
      'running': true,
      'conflictRunId': 42,
      'pendingConflicts': [_conflictJson],
    });
    expect(s.running, isTrue);
    expect(s.conflictRunId, 42);
    expect(s.pendingConflicts, hasLength(1));
    final c = s.pendingConflicts.single;
    expect(c.rel, '照片/IMG_001.jpg');
    expect(c.local, '/sdcard/照片/IMG_001.jpg');
    expect(c.remote, '/备份/照片/IMG_001.jpg');
    expect(c.localSize, 1234);
    expect(c.remoteSize, 5678);
    expect(c.localMod, '2026-01-01T10:00:00+08:00');
    expect(c.remoteMod, '2026-01-02T11:30:00+08:00');
    expect(c.localCreated, '2025-12-31T09:00:00+08:00');
    expect(c.remoteCreated, '2025-12-30T08:00:00+08:00');
    expect(c.localMd5, _localMd5);
    expect(c.remoteMd5, _remoteMd5);
    expect(c.encrypted, isFalse);
    expect(c.sameMd5, isFalse);

    // 老后端没有这两个字段：默认空列表 / 0，不抛异常。
    final old = BackupStatus.fromJson(const {'running': true});
    expect(old.pendingConflicts, isEmpty);
    expect(old.conflictRunId, 0);
    expect(const BackupStatus().pendingConflicts, isEmpty);
    expect(const BackupStatus().conflictRunId, 0);
  });

  test('SSE backup 事件带 pendingConflicts 时自动恢复 conflictRequest', () {
    final store = AppStore();
    var notified = 0;
    store.addListener(() => notified++);
    store.handleEvent(
      backupEvent(running: true, conflictRunId: 42, pending: [_conflictJson]),
    );

    expect(store.backup.running, isTrue);
    expect(store.conflictRequest, isNotNull);
    expect(store.conflictRequest!.runId, 42);
    expect(store.conflictRequest!.conflicts, hasLength(1));
    expect(store.conflictRequest!.conflicts.single.rel, '照片/IMG_001.jpg');
    expect(store.conflictRequest!.conflicts.single.localMod, isNotEmpty);
    expect(notified, greaterThan(0));
    store.dispose();
  });

  test('SSE backup 事件 running=false 时清空 conflictRequest（备份完成 / 停止）', () {
    final store = AppStore()
      ..conflictRequest = const ConflictRequest(42, [
        BackupConflict(rel: '照片/IMG_001.jpg'),
      ]);
    var notified = 0;
    store.addListener(() => notified++);
    // 即使状态里还残留 pendingConflicts，running=false 也按已结束清掉。
    store.handleEvent(
      backupEvent(running: false, conflictRunId: 42, pending: [_conflictJson]),
    );

    expect(store.conflictRequest, isNull);
    expect(store.backup.running, isFalse);
    expect(notified, greaterThan(0));
    store.dispose();
  });

  test('老后端 running=true 且没有 pendingConflicts 时不清 SSE 已设的询问', () {
    final store = AppStore();
    // 老后端仍通过 backup-conflicts 事件询问。
    store.handleEvent(
      const ApiEvent('backup-conflicts', {
        'runId': 7,
        'conflicts': [_conflictJson],
      }),
    );
    expect(store.conflictRequest, isNotNull);
    expect(store.conflictRequest!.runId, 7);

    // 之后的 backup 状态没有 pendingConflicts（老字段）：不能把弹窗清掉。
    store.handleEvent(backupEvent(running: true));
    expect(store.conflictRequest, isNotNull);
    expect(store.conflictRequest!.runId, 7);
    expect(store.conflictRequest!.conflicts.single.rel, '照片/IMG_001.jpg');

    // 显式空列表也一样：运行中不清。
    store.handleEvent(
      const ApiEvent('backup', {'running': true, 'pendingConflicts': []}),
    );
    expect(store.conflictRequest, isNotNull);

    // 备份结束后才清。
    store.handleEvent(backupEvent(running: false));
    expect(store.conflictRequest, isNull);
    store.dispose();
  });

  test('runId 变化时替换为新的冲突询问，相同 runId 不重复覆盖', () {
    final store = AppStore();
    store.handleEvent(
      backupEvent(running: true, conflictRunId: 1, pending: [_conflictJson]),
    );
    expect(store.conflictRequest!.runId, 1);
    expect(store.conflictRequest!.conflicts.single.rel, '照片/IMG_001.jpg');

    store.handleEvent(
      backupEvent(
        running: true,
        conflictRunId: 2,
        pending: [
          {
            'folder': '视频',
            'rel': '视频/VID_001.mp4',
            'localMd5': _localMd5,
            'remoteMd5': _remoteMd5,
          },
        ],
      ),
    );
    expect(store.conflictRequest!.runId, 2);
    expect(store.conflictRequest!.conflicts.single.rel, '视频/VID_001.mp4');
    store.dispose();
  });

  test('refreshBackup 用 pendingConflicts 恢复弹窗，并在跑完后清空', () async {
    final api = _FakeApi(
      BackupStatus.fromJson(const {
        'running': true,
        'conflictRunId': 99,
        'pendingConflicts': [_conflictJson],
      }),
    );
    final store = AppStore(api: api);
    expect(store.conflictRequest, isNull);

    await store.refreshBackup();
    expect(api.statusCalls, 1);
    expect(store.conflictRequest, isNotNull);
    expect(store.conflictRequest!.runId, 99);
    expect(store.conflictRequest!.conflicts.single.rel, '照片/IMG_001.jpg');
    expect(store.conflictRequest!.conflicts.single.remoteMd5, _remoteMd5);

    // 运行中的普通状态（pending 为空）不误清已有询问（老后端 / 已恢复的）。
    api.current = const BackupStatus(running: true);
    await store.refreshBackup();
    expect(store.conflictRequest, isNotNull);
    expect(store.conflictRequest!.runId, 99);

    // 备份完成：刷新后自动清空。
    api.current = const BackupStatus(running: false);
    await store.refreshBackup();
    expect(store.conflictRequest, isNull);
    store.dispose();
  });

  test('refreshBackup 在 runId 变化时换成新的冲突询问', () async {
    final api = _FakeApi(
      BackupStatus.fromJson(const {'running': true, 'conflictRunId': 1}),
    );
    final store = AppStore(api: api)
      ..conflictRequest = const ConflictRequest(1, [
        BackupConflict(rel: '旧冲突.jpg'),
      ]);
    api.current = BackupStatus.fromJson(const {
      'running': true,
      'conflictRunId': 2,
      'pendingConflicts': [_conflictJson],
    });
    await store.refreshBackup();
    expect(store.conflictRequest!.runId, 2);
    expect(store.conflictRequest!.conflicts.single.rel, '照片/IMG_001.jpg');
    store.dispose();
  });
}
