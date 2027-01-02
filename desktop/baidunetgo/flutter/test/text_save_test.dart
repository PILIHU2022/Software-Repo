/// 文本编辑保存的文件名校验：不依赖后端，路径分隔符与 . / .. 直接拒绝。
import 'package:baidunetgo/core/store.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('saveTextFile 拒绝非法文件名且不发起上传', () async {
    for (final name in ['', '..', '.', 'dir/a.txt', r'dir\a.txt']) {
      final store = AppStore();
      expect(await store.saveTextFile('/a.txt', name, 'x'), isFalse, reason: name);
      expect(store.toasts.single.text, contains('文件名无效'), reason: name);
      store.dispose();
    }
  });
}
