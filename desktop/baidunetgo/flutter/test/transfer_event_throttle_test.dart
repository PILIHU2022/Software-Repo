/// 传输事件的刷新节奏：
///
/// 后端每 50 ms 就可能推一次队列（`changeEvery`），手机上每一次推送都会重画
/// 整棵界面树。这里要求同一份可见状态不重画，并且在 200 ms 内把一串变化攒成
/// 一次重画。
import 'package:baidunetgo/core/models.dart';
import 'package:baidunetgo/core/store.dart';
import 'package:flutter_test/flutter_test.dart';

ApiEvent transferEvent({
  int done = 1024,
  double speed = 1024,
  String state = 'running',
}) => ApiEvent('transfers', {
  'tasks': [
    {
      'id': 1,
      'kind': 'upload',
      'state': state,
      'name': '照片.heic',
      'remote': '/备份/照片.heic',
      'local': '/sdcard/照片.heic',
      'size': 4096,
      'done': done,
      'speed': speed,
    },
  ],
  'down': 0,
  'up': state == 'running' ? 1 : 0,
  'queued': 0,
  'speed': speed,
  'down_speed': 0,
  'up_speed': speed,
  'threads': 4,
  'upload_conns': 4,
  'parallel_down': 2,
  'parallel_up': 2,
});

void main() {
  test('重复推送同一进度不重画，变化的推送攒成一次', () async {
    final store = AppStore();
    var notified = 0;
    store.addListener(() => notified++);

    // 同一份进度推 5 次：只画一次。
    for (var i = 0; i < 5; i++) {
      store.handleEvent(transferEvent());
    }
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(notified, 1);

    // 20 次快速变化：200 ms 内仍然只画一次。
    notified = 0;
    for (var i = 0; i < 20; i++) {
      store.handleEvent(transferEvent(done: 1024 + i * 128, speed: 4096));
    }
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(notified, 1);
    expect(store.transfers.tasks.single.done, 1024 + 19 * 128);

    // 状态变了（上传完成）要画。
    notified = 0;
    store.handleEvent(transferEvent(done: 4096, speed: 0, state: 'done'));
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(notified, 1);
    expect(store.transfers.tasks.single.state, 'done');

    store.dispose();
  });

  test('速度只在小数点后抖动时不重画', () async {
    final store = AppStore();
    var notified = 0;
    store.addListener(() => notified++);

    store.handleEvent(transferEvent(speed: 1024.0));
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(notified, 1);

    notified = 0;
    for (final s in [1024.2, 1024.4, 1023.8]) {
      store.handleEvent(transferEvent(speed: s));
    }
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(notified, 0);

    store.dispose();
  });
}
