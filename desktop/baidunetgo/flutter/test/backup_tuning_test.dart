/// 备份并发数 / 线程数设置：
///
/// - settings.json 的 backup.parallel（同时比对 / 上传的文件数）与
///   backup.threads（单文件上传的分片线程数）缺省 / 0 回退 2 / 4，范围 1..16；
/// - 备份页设置区能改这两项，写的是 backup map，不动全局下载 / 上传的
///   threads / parallel / parallel_upload / upload。
import 'package:baidunetgo/core/api.dart';
import 'package:baidunetgo/core/models.dart';
import 'package:baidunetgo/core/store.dart';
import 'package:baidunetgo/design/tokens.dart';
import 'package:baidunetgo/screens/backup.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 记住保存结果的假客户端。
class _FakeApi extends ApiClient {
  _FakeApi() : super(const CoreEndpoint(1, 'test-token'));

  AppSettings saved = const AppSettings({});

  @override
  Future<AppSettings> saveSettings(AppSettings s) async {
    saved = s;
    return s;
  }

  @override
  Future<BackupStatus> backupStatus() async => const BackupStatus();
}

/// 不启动核心、不读真实相册的 store。
class _FakeStore extends AppStore {
  _FakeStore(this.fake, {AppSettings? initial}) : super(api: fake) {
    if (initial != null) settings = initial;
  }

  final _FakeApi fake;

  @override
  bool get isAndroid => false;

  @override
  Future<void> refreshBackup() async {}

  @override
  Future<void> loadAlbums() async {}
}

Widget wrap(AppStore store) {
  bngTheme = BngTheme(
    BngColors.dark(const Color(0xFF5B8DEF)),
    AppThemeMode.dark,
  );
  return MaterialApp(
    theme: bngTheme.toThemeData(),
    home: Scaffold(
      body: ListenableBuilder(
        listenable: store,
        builder: (_, __) => BackupScreen(store: store),
      ),
    ),
  );
}

Future<void> pumpBackup(WidgetTester tester, AppStore store) async {
  tester.view.physicalSize = const Size(1000, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(wrap(store));
  await tester.pump();
}

void main() {
  test('AppSettings 读取 backup.parallel / backup.threads 并夹在 1..16', () {
    const defaults = AppSettings({});
    expect(defaults.backupParallel, 2);
    expect(defaults.backupThreads, 4);

    final set = AppSettings.fromJson(const {
      'backup': {'parallel': 8, 'threads': 12},
    });
    expect(set.backupParallel, 8);
    expect(set.backupThreads, 12);

    final zero = AppSettings.fromJson(const {
      'backup': {'parallel': 0, 'threads': 0},
    });
    expect(zero.backupParallel, 2);
    expect(zero.backupThreads, 4);

    final one = AppSettings.fromJson(const {
      'backup': {'parallel': 1, 'threads': 1},
    });
    expect(one.backupParallel, 1);
    expect(one.backupThreads, 1);

    // 超过上限夹到 16；负数 / 非法值回退默认。
    final high = AppSettings.fromJson(const {
      'backup': {'parallel': 99, 'threads': 100},
    });
    expect(high.backupParallel, 16);
    expect(high.backupThreads, 16);

    final negative = AppSettings.fromJson(const {
      'backup': {'parallel': -1, 'threads': -2},
    });
    expect(negative.backupParallel, 2);
    expect(negative.backupThreads, 4);

    // 字符串数字也能读（旧设置文件偶尔是字符串）。
    final str = AppSettings.fromJson(const {
      'backup': {'parallel': '6', 'threads': '3'},
    });
    expect(str.backupParallel, 6);
    expect(str.backupThreads, 3);

    // 全局 threads / parallel / parallel_upload / upload 不是备份设置。
    final global = AppSettings.fromJson(const {
      'threads': 8,
      'parallel': 3,
      'parallel_upload': 3,
      'upload': 4,
    });
    expect(global.backupParallel, 2);
    expect(global.backupThreads, 4);
  });

  testWidgets('备份页设置区显示并发数 / 线程数并可修改', (tester) async {
    final api = _FakeApi();
    final store = _FakeStore(
      api,
      initial: const AppSettings({
        'threads': 8,
        'parallel': 3,
        'parallel_upload': 3,
        'upload': 4,
        'backup': {
          'auto': false,
          'interval': 60,
          'dest': '/备份',
          'parallel': 2,
          'threads': 4,
        },
      }),
    );
    await pumpBackup(tester, store);

    expect(find.text('备份并发数'), findsOneWidget);
    expect(find.text('同时比对和上传的文件数'), findsOneWidget);
    expect(find.text('备份线程数'), findsOneWidget);
    expect(find.text('单个文件上传的分片线程数'), findsOneWidget);
    expect(find.text('2 个'), findsOneWidget);
    expect(find.text('4 线程'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // 改并发数：走 backup.parallel，保留 backup 里其他键。
    await tester.tap(find.byKey(const ValueKey('backup-parallel-choice')));
    await tester.pumpAndSettle();
    expect(find.text('8 个'), findsOneWidget);
    await tester.tap(find.text('8 个'));
    await tester.pumpAndSettle();

    expect(api.saved.backup['parallel'], 8);
    expect(store.settings.backupParallel, 8);
    expect(find.text('8 个'), findsOneWidget);
    expect(api.saved.backup['threads'], 4);
    expect(api.saved.backup['interval'], 60);
    expect(api.saved.backup['dest'], '/备份');
    // 全局传输设置一个都没被改。
    expect(api.saved.raw['threads'], 8);
    expect(api.saved.raw['parallel'], 3);
    expect(api.saved.raw['parallel_upload'], 3);
    expect(api.saved.raw['upload'], 4);

    // 改线程数：走 backup.threads，并发数保持刚选的 8。
    await tester.tap(find.byKey(const ValueKey('backup-threads-choice')));
    await tester.pumpAndSettle();
    expect(find.text('12 线程'), findsOneWidget);
    await tester.tap(find.text('12 线程'));
    await tester.pumpAndSettle();

    expect(api.saved.backup['threads'], 12);
    expect(api.saved.backup['parallel'], 8);
    expect(store.settings.backupThreads, 12);
    expect(find.text('12 线程'), findsOneWidget);
    expect(api.saved.raw['threads'], 8);
    expect(api.saved.raw['parallel'], 3);
    expect(api.saved.raw['parallel_upload'], 3);
    expect(api.saved.raw['upload'], 4);
    expect(tester.takeException(), isNull);
    store.dispose();
  });

  testWidgets('当前值不在档位里时也照常显示并保留在菜单中', (tester) async {
    final api = _FakeApi();
    final store = _FakeStore(
      api,
      initial: const AppSettings({
        'backup': {'parallel': 5, 'threads': 7},
      }),
    );
    await pumpBackup(tester, store);

    expect(find.text('5 个'), findsOneWidget);
    expect(find.text('7 线程'), findsOneWidget);

    // 5 不在预设档位里，但菜单里仍保留 5，并混排在 4 和 6 之间。
    await tester.tap(find.byKey(const ValueKey('backup-parallel-choice')));
    await tester.pumpAndSettle();
    expect(find.text('5 个'), findsNWidgets(2));
    expect(find.text('6 个'), findsOneWidget);
    await tester.tap(find.text('16 个'));
    await tester.pumpAndSettle();

    expect(api.saved.backup['parallel'], 16);
    expect(store.settings.backupParallel, 16);
    expect(find.text('16 个'), findsOneWidget);
    expect(tester.takeException(), isNull);
    store.dispose();
  });
}
