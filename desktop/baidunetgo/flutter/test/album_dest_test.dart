/// 相册逐项选择：加密方式（跟随全局/加密/不加密）与上传路径的读取、写入。
import 'package:baidunetgo/core/api.dart';
import 'package:baidunetgo/core/models.dart';
import 'package:baidunetgo/core/store.dart';
import 'package:flutter_test/flutter_test.dart';

/// 记录保存结果的假客户端：不连任何端口。
class _RecordingApi extends ApiClient {
  _RecordingApi() : super(const CoreEndpoint(1, 'test-token'));

  AppSettings saved = const AppSettings({});
  int saveCalls = 0;

  @override
  Future<AppSettings> saveSettings(AppSettings s) async {
    saved = s;
    saveCalls++;
    return s;
  }

  @override
  Future<BackupStatus> backupStatus() async => const BackupStatus();
}

void main() {
  test('album_dest 读成 id → 路径，空路径与坏数据忽略', () {
    final store = AppStore();
    store.settings = const AppSettings({
      'backup': {
        'album_dest': {'2': '/备份/相册', '3': '', '4': null},
      },
    });

    expect(store.albumDestMap, {'2': '/备份/相册'});
    expect(store.albumDest('2'), '/备份/相册');
    expect(store.albumDest('3'), '');
    expect(store.albumDest('4'), '');
    expect(store.albumDest('5'), '');

    final bad = AppStore();
    bad.settings = const AppSettings({
      'backup': {'album_dest': 'bad'},
    });
    expect(bad.albumDestMap, isEmpty);
  });

  test('相册加密：没设置的跟随全局，单独设置的按自己的', () {
    final store = AppStore();
    store.settings = const AppSettings({
      'backup': {
        'encrypt': true,
        'album_encrypt': {'2': false, '3': true},
      },
    });

    expect(store.albumEncryptEffective('1'), isTrue); // 跟随全局开
    expect(store.albumEncryptEffective('2'), isFalse);
    expect(store.albumEncryptEffective('3'), isTrue);
    expect(store.albumEncryptOverridden('1'), isFalse);
    expect(store.albumEncryptOverridden('2'), isTrue);

    // 旧接口 albumEncrypted 仍按「缺省 true」判断，保持兼容。
    expect(store.albumEncrypted('1'), isTrue);
    expect(store.albumEncrypted('2'), isFalse);

    store.settings = const AppSettings({
      'backup': {'encrypt': false},
    });
    expect(store.albumEncryptEffective('1'), isFalse);
    expect(store.albumEncrypted('1'), isTrue, reason: '旧接口的缺省值不变');
  });

  test('setAlbumOptions 一次写入加密方式与上传路径', () async {
    final api = _RecordingApi();
    final store = AppStore(api: api);
    store.settings = const AppSettings({
      'backup': {'encrypt': false},
    });

    await store.setAlbumOptions('7', encrypt: true, dest: '/备份/相册');
    expect(api.saveCalls, 1, reason: '两项必须在同一次 patch 里写回');
    expect(store.settings.backup['album_encrypt'], {'7': true});
    expect(store.settings.backup['album_dest'], {'7': '/备份/相册'});

    // dest 为空、encrypt 为 null：这一项的两条覆盖都删除。
    await store.setAlbumOptions('7', encrypt: null, dest: '');
    expect(store.settings.backup['album_encrypt'], isEmpty);
    expect(store.settings.backup['album_dest'], isEmpty);
  });

  test('setAlbumEncrypted 支持 null（跟随全局），全局关闭时也能写', () async {
    final api = _RecordingApi();
    final store = AppStore(api: api);
    store.settings = const AppSettings({
      'backup': {'encrypt': false},
    });

    await store.setAlbumEncrypted('9', true);
    expect(store.albumEncryptMap, {'9': true});

    await store.setAlbumEncrypted('9', null);
    expect(store.albumEncryptMap, isEmpty);

    await store.setAlbumEncrypted('9', false);
    expect(store.albumEncryptMap, {'9': false});
  });
}
