/// 相册逐项加密选择的读取规则：设置里没有记录的相册沿用旧行为（加密），
/// 明确记为 false 的相册才是常规备份。
import 'package:baidunetgo/core/models.dart';
import 'package:baidunetgo/core/store.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('相册加密缺省为 true，显式 false 才走常规备份', () {
    final store = AppStore();
    store.settings = const AppSettings({
      'backup': {
        'encrypt': true,
        'album_encrypt': {'2': false, '3': true},
      },
    });

    expect(store.albumEncryptMap, {'2': false, '3': true});
    // 没有记录的相册（包括以后新出现的）沿用旧版本行为。
    expect(store.albumEncrypted('1'), isTrue);
    expect(store.albumEncrypted('2'), isFalse);
    expect(store.albumEncrypted('3'), isTrue);
  });

  test('album_encrypt 不是对象时按空表处理', () {
    final store = AppStore();
    store.settings = const AppSettings({
      'backup': {'encrypt': true, 'album_encrypt': 'bad'},
    });

    expect(store.albumEncryptMap, isEmpty);
    expect(store.albumEncrypted('1'), isTrue);
  });
}
