import 'package:baidunetgo/core/models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('文件 JSON 解析', () {
    final f = BngFile.fromJson({
      'name': '照片.JPG',
      'path': '/相册/照片.JPG',
      'isDir': false,
      'size': 2048,
      'md5': 'abc',
      'mtime': 1700000000,
      'ctime': 1690000000,
      'thumb': 'https://example/thumb',
      'category': 3,
      'fsId': 42,
    });
    expect(f.name, '照片.JPG');
    expect(f.isDir, isFalse);
    expect(f.size, 2048);
    expect(f.isImage, isTrue);
    expect(f.kind, 'image');
    expect(f.fsId, 42);
  });

  test('文件夹不当作图片', () {
    final f = BngFile.fromJson({'name': '照片', 'path': '/照片', 'isDir': true});
    expect(f.kind, 'folder');
    expect(f.isImage, isFalse);
    expect(f.isPreviewable, isFalse);
  });

  test('可预览格式与 Go 预览分类一致', () {
    for (final name in [
      'a.md',
      'a.txt',
      'a.jpg',
      'a.wmv',
      'a.mp3',
      'a.pdf',
      'a.svg',
    ]) {
      expect(isPreviewableName(name), isTrue, reason: name);
    }
    for (final name in [
      'a.zip',
      'a.rar',
      'a.exe',
      'a.apk',
      'a.3gp',
      'README',
    ]) {
      expect(isPreviewableName(name), isFalse, reason: name);
    }
    // 目录即使名字带文本扩展名也不能预览。
    final dir = BngFile.fromJson({
      'name': 'a.txt',
      'path': '/a.txt',
      'isDir': true,
    });
    expect(dir.isPreviewable, isFalse);
    expect(
      BngFile(
        name: 'a.txt',
        path: '/a.txt',
        isDir: false,
        size: 0,
      ).isPreviewable,
      isTrue,
    );
    expect(
      BngFile(
        name: 'a.zip',
        path: '/a.zip',
        isDir: false,
        size: 0,
      ).isPreviewable,
      isFalse,
    );
  });

  test('状态与配额', () {
    final st = CoreStatus.fromJson({
      'phase': 'ready',
      'fake': true,
      'version': '0.9.1',
      'user': {'uid': 7, 'name': '测试', 'vip': 2, 'vipLabel': 'SVIP'},
      'quota': {'used': 5, 'total': 10},
    });
    expect(st.phase, CorePhase.ready);
    expect(st.fake, isTrue);
    expect(st.user?.name, '测试');
    expect(st.user?.vipLabel, 'SVIP');
    expect(st.quota?.fraction, 0.5);
  });

  test('传输任务与进度', () {
    final s = TransferState.fromJson({
      'tasks': [
        {
          'id': 1,
          'kind': 'download',
          'state': 'running',
          'name': 'a.bin',
          'size': 100,
          'done': 25,
          'speed': 1024.0,
        },
      ],
      'down': 1,
      'up': 0,
      'queued': 2,
      'speed': 1024.0,
      'down_speed': 1024.0,
      'up_speed': 0.0,
      'threads': 6,
      'upload_conns': 3,
      'parallel_down': 2,
      'parallel_up': 1,
    });
    expect(s.tasks.single.progress, 0.25);
    expect(s.active, 1);
    expect(s.anyActive, isTrue);
    expect(s.queued, 2);
    expect(s.downSpeed, 1024.0);
    expect(s.upSpeed, 0.0);
    expect(s.threads, 6);
    expect(s.uploadConns, 3);
    expect(s.parallelDown, 2);
    expect(s.parallelUp, 1);
  });

  test('设置读写与备份字段', () {
    final s = AppSettings.fromJson({
      'threads': 8,
      'parallel': 3,
      'backup': {
        'auto': true,
        'interval': 60,
        'encrypt': true,
        'encrypt_mode': 'both',
        'folders': [
          {'local': '/home/a', 'remote': 'a'},
        ],
      },
    });
    expect(s.threads, 8);
    expect(s.parallel, 3);
    // 旧设置只有 parallel 时，两个方向各自回落到它。
    expect(s.parallelDown, 3);
    expect(s.parallelUp, 3);
    final own = s.withValue('parallel_download', 5);
    expect(own.parallelDown, 5);
    expect(own.parallelUp, 3);
    expect(s.backupAuto, isTrue);
    expect(s.backupInterval, 60);
    expect(s.backupEncrypt, isTrue);
    expect(s.backupEncryptMode, 'both');
    expect(s.backupFolders.single['local'], '/home/a');
    final next = s.withValue('threads', 12);
    expect(next.threads, 12);
    expect(s.threads, 8);
  });

  test('备份状态与冲突', () {
    final b = BackupStatus.fromJson({
      'running': true,
      'progress': {'file': 'a.txt', 'done': 5, 'total': 10, 'uploaded': 1},
      'recipients': [
        {'id': 'ABCDEF12', 'name': '张三'},
      ],
      'signer': {'id': '11112222', 'name': '签名'},
      'passSet': true,
    });
    expect(b.running, isTrue);
    expect(b.progress.fileProgress, 0.5);
    expect(b.passSet, isTrue);
    expect(b.recipients.single.displayName, contains('张三'));
    expect(b.signer?.id, '11112222');
    final c = BackupConflict.fromJson({
      'local': '/a/x',
      'rel': 'x',
      'remote': '/备份/x',
      'localSize': 1,
      'remoteSize': 2,
    });
    expect(c.rel, 'x');
    expect(c.remoteSize, 2);
  });

  test('查重状态', () {
    final d = DedupStatus.fromJson({
      'groups': [
        {
          'size': 10,
          'md5': 'aa',
          'reclaim': 10,
          'files': [
            {
              'name': 'a',
              'path': '/a',
              'isDir': false,
              'size': 10,
              'md5': 'aa',
            },
            {
              'name': 'b',
              'path': '/b',
              'isDir': false,
              'size': 10,
              'md5': 'aa',
            },
          ],
        },
      ],
      'reclaim': 10,
      'files': 2,
    });
    expect(d.groups.single.files.length, 2);
    expect(d.groups.single.key, '10:aa');
    expect(d.reclaim, 10);
  });

  test('事件类型', () {
    final e = ApiEvent('transfers', {'down': 1});
    expect(e.type, 'transfers');
    expect(e.data['down'], 1);
  });
}
