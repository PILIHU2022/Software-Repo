/// 流量 / 省电感知：
///
/// - Android 的 `networkState` 平台通道解析成 [NetworkStatus]，通道出错时
///   回落到中性值（不计流量、没有省电）；
/// - `AppStore.preferLowestVideo` 只由「移动流量 + 设置里的开关」决定，省电
///   模式不影响画质；
/// - 最低画质就是画质列表的最后一档；
/// - 播放页按 `initialQuality` 起步并说明是自动选的，手动换画质后说明撤掉；
/// - 设置页「网络与省电」的当前网络行与三个开关，桌面不显示这一组；
/// - 备份页写出自动备份被跳过的原因。
library;

import 'package:baidunetgo/core/api.dart';
import 'package:baidunetgo/core/core_host.dart';
import 'package:baidunetgo/core/models.dart';
import 'package:baidunetgo/core/store.dart';
import 'package:baidunetgo/design/tokens.dart';
import 'package:baidunetgo/screens/backup.dart';
import 'package:baidunetgo/screens/settings.dart';
import 'package:baidunetgo/screens/video_player_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const MethodChannel _platform = MethodChannel(
  'com.pengstem.baidunetgo/platform',
);

/// 记录 setNetworkState 的假客户端。
class _NetworkApi extends ApiClient {
  _NetworkApi() : super(const CoreEndpoint(1, 'test-token'));

  final List<Map<String, bool>> pushed = [];

  @override
  Future<void> setNetworkState({
    required bool metered,
    required bool powerSave,
  }) async {
    pushed.add({'metered': metered, 'powerSave': powerSave});
  }

  @override
  Future<BackupStatus> backupStatus() async => const BackupStatus();

  @override
  Future<TransferState> transfers() async => const TransferState();
}

/// 记录设置写入的 store：不改后端，只记住键与值。
class _SettingsStore extends AppStore {
  _SettingsStore() {
    status = const CoreStatus(phase: CorePhase.ready, version: 'test');
  }

  final List<Map<String, dynamic>> patches = [];

  @override
  Future<void> patchSettings(Map<String, dynamic> values) async {
    patches.add(values);
    var next = settings;
    values.forEach((key, value) => next = next.withValue(key, value));
    settings = next;
    notifyListeners();
  }
}

/// 备份页用的假客户端：状态由测试给定，其余动作返回它。
class _BackupApi extends ApiClient {
  _BackupApi(this.current) : super(const CoreEndpoint(1, 'test-token'));

  BackupStatus current;

  @override
  Future<BackupStatus> backupStatus() async => current;

  @override
  Future<TransferState> transfers() async => const TransferState();
}

AppStore makeStore({
  NetworkStatus network = const NetworkStatus(),
  Map<String, dynamic> settings = const {},
}) => AppStore()
  ..network = network
  ..settings = AppSettings(settings);

Widget wrap(Widget child) {
  bngTheme = BngTheme(
    BngColors.dark(const Color(0xFF5B8DEF)),
    AppThemeMode.dark,
  );
  return MaterialApp(
    theme: bngTheme.toThemeData(),
    home: Scaffold(body: child),
  );
}

/// 设置页是长列表：给一块足够高的屏幕，让「网络与省电」进入首屏并被构建。
void useTallScreen(WidgetTester tester) {
  tester.view.physicalSize = const Size(1200, 5200);
  tester.view.devicePixelRatio = 3.0;
  addTearDown(tester.view.reset);
}

void main() {
  const metered = NetworkStatus(connected: true, metered: true);
  const wifi = NetworkStatus(connected: true, wifi: true);

  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_platform, null);
  });

  tearDown(() {
    PlatformBridge.debugIsAndroidOverride = null;
    PlatformBridge.debugNetworkOverride = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_platform, null);
  });

  group('PlatformBridge.networkState', () {
    test('解析 Android 通道给的状态', () async {
      PlatformBridge.debugIsAndroidOverride = true;
      var calls = 0;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_platform, (call) async {
        calls++;
        expect(call.method, 'networkState');
        return <String, dynamic>{
          'connected': true,
          'wifi': false,
          'metered': true,
          'powerSave': true,
        };
      });
      final st = await PlatformBridge.networkState();
      expect(calls, 1);
      expect(st.connected, isTrue);
      expect(st.wifi, isFalse);
      expect(st.metered, isTrue);
      expect(st.powerSave, isTrue);
    });

    test('通道失败时回落到中性值，不挡住播放', () async {
      PlatformBridge.debugIsAndroidOverride = true;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_platform, (call) async {
        throw PlatformException(code: 'unavailable');
      });
      final st = await PlatformBridge.networkState();
      expect(st.connected, isFalse);
      expect(st.metered, isFalse);
      expect(st.powerSave, isFalse);
    });

    test('桌面不问通道，直接给中性值', () async {
      PlatformBridge.debugIsAndroidOverride = false;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_platform, (call) async {
        fail('桌面不该调用 ${call.method}');
      });
      final st = await PlatformBridge.networkState();
      expect(st, const NetworkStatus());
    });

    test('测试用的 debugNetworkOverride 优先', () async {
      PlatformBridge.debugIsAndroidOverride = true;
      PlatformBridge.debugNetworkOverride = metered;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_platform, (call) async {
        fail('有覆盖值时不该调用通道');
      });
      expect(await PlatformBridge.networkState(), metered);
    });
  });

  group('AppSettings 的三个默认开启开关', () {
    test('缺键读成开启，显式 false 才关', () {
      final empty = AppSettings(const {});
      expect(empty.lowestOnCellular, isTrue);
      expect(empty.wifiOnly, isTrue);
      expect(empty.noBackupOnPowerSave, isTrue);

      final off = AppSettings(const {
        'lowest_on_cellular': false,
        'wifi_only': false,
        'no_backup_on_power_save': false,
      });
      expect(off.lowestOnCellular, isFalse);
      expect(off.wifiOnly, isFalse);
      expect(off.noBackupOnPowerSave, isFalse);
    });
  });

  group('AppStore.preferLowestVideo', () {
    test('移动流量 + 默认开关 → 最低画质', () {
      final store = makeStore(network: metered);
      expect(store.onCellular, isTrue);
      expect(store.preferLowestVideo, isTrue);
      store.dispose();
    });

    test('移动流量但开关关掉 → 正常画质', () {
      final store = makeStore(
        network: metered,
        settings: const {'lowest_on_cellular': false},
      );
      expect(store.preferLowestVideo, isFalse);
      store.dispose();
    });

    test('Wi-Fi → 正常画质', () {
      final store = makeStore(network: wifi);
      expect(store.onCellular, isFalse);
      expect(store.preferLowestVideo, isFalse);
      store.dispose();
    });

    test('省电模式 + Wi-Fi → 仍是正常画质', () {
      final store = makeStore(
        network: const NetworkStatus(
          connected: true,
          wifi: true,
          powerSave: true,
        ),
      );
      expect(store.preferLowestVideo, isFalse);
      store.dispose();
    });

    test('省电模式下走流量 → 仍然最低画质', () {
      final store = makeStore(
        network: const NetworkStatus(
          connected: true,
          metered: true,
          powerSave: true,
        ),
      );
      expect(store.preferLowestVideo, isTrue);
      store.dispose();
    });

    test('没连网时不算流量', () {
      final store = makeStore(
        network: const NetworkStatus(metered: true),
      );
      expect(store.onCellular, isFalse);
      expect(store.preferLowestVideo, isFalse);
      store.dispose();
    });
  });

  group('lowestQualityIndex', () {
    test('只有原画时仍是 0', () {
      expect(lowestQualityIndex(const []), 0);
      expect(
        lowestQualityIndex(const [VideoQuality(type: 'original')]),
        0,
      );
    });

    test('多档时是最后一档', () {
      const qualities = [
        VideoQuality(type: 'original', label: '原画'),
        VideoQuality(type: 'M3U8_AUTO_1080', label: '超清 1080P'),
        VideoQuality(type: 'M3U8_AUTO_720', label: '高清 720P'),
        VideoQuality(type: 'M3U8_AUTO_480', label: '流畅 480P'),
        VideoQuality(type: 'M3U8_AUTO_360', label: '省流 360P'),
      ];
      expect(lowestQualityIndex(qualities), 4);
      expect(qualities[lowestQualityIndex(qualities)].label, '省流 360P');
    });
  });

  group('AppStore.refreshNetwork', () {
    test('推完整状态给核心，值没变不重复通知', () async {
      final api = _NetworkApi();
      final store = AppStore(api: api);
      var notified = 0;
      store.addListener(() => notified++);

      PlatformBridge.debugNetworkOverride = metered;
      await store.refreshNetwork();
      expect(store.network, metered);
      expect(api.pushed.last, {'metered': true, 'powerSave': false});
      expect(notified, 1);

      // 同一个值再来一次：不通知，但照旧推给核心（核心不留旧值）。
      await store.refreshNetwork();
      expect(notified, 1);
      expect(api.pushed.length, 2);

      PlatformBridge.debugNetworkOverride = const NetworkStatus(
        connected: true,
        wifi: true,
        powerSave: true,
      );
      await store.refreshNetwork();
      expect(api.pushed.last, {'metered': false, 'powerSave': true});
      expect(notified, 2);
      store.dispose();
    });
  });

  group('播放页的初始画质', () {
    const qualities = [
      VideoQuality(type: 'original', label: '原画', url: 'http://127.0.0.1:1/a'),
      VideoQuality(type: 'M3U8_AUTO_1080', label: '超清 1080P', url: 'http://127.0.0.1:1/b'),
      VideoQuality(type: 'M3U8_AUTO_720', label: '高清 720P', url: 'http://127.0.0.1:1/c'),
      VideoQuality(type: 'M3U8_AUTO_480', label: '流畅 480P', url: 'http://127.0.0.1:1/d'),
      VideoQuality(type: 'M3U8_AUTO_360', label: '省流 360P', url: 'http://127.0.0.1:1/e'),
    ];

    testWidgets('按初始画质起步并说明是移动流量下自动选的', (tester) async {
      PlatformBridge.debugIsAndroidOverride = true;
      final store = makeStore(network: metered);
      final file = BngFile(
        name: '影片.mp4',
        path: '/影片.mp4',
        isDir: false,
        size: 1024,
      );
      await tester.pumpWidget(wrap(VideoPlayerPage(
        store: store,
        file: file,
        qualities: qualities,
        initialQuality: lowestQualityIndex(qualities),
      )));
      await tester.pump(const Duration(milliseconds: 200));

      expect(
        find.byKey(const ValueKey('video-quality-hint')),
        findsOneWidget,
      );
      expect(find.text('移动流量下已选最低画质'), findsOneWidget);
      final menu = tester.widget<PopupMenuButton<int>>(
        find.byType(PopupMenuButton<int>),
      );
      expect(menu.initialValue, 4, reason: '应从最低画质开始');

      // 手动换成原画：提示撤掉，画质停在用户选的那一档。
      await tester.tap(find.text('原画'));
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.byKey(const ValueKey('video-quality-hint')), findsNothing);
      final after = tester.widget<PopupMenuButton<int>>(
        find.byType(PopupMenuButton<int>),
      );
      expect(after.initialValue, 0, reason: '手动选的画质不应被改回来');

      // 卸载页面，停掉进度轮询的 Timer。
      await tester.pumpWidget(const SizedBox());
      store.dispose();
    });

    testWidgets('没有自动挑选时不显示提示，从原画开始', (tester) async {
      PlatformBridge.debugIsAndroidOverride = true;
      final store = makeStore(network: wifi);
      final file = BngFile(
        name: '影片.mp4',
        path: '/影片.mp4',
        isDir: false,
        size: 1024,
      );
      await tester.pumpWidget(wrap(VideoPlayerPage(
        store: store,
        file: file,
        qualities: qualities,
      )));
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.byKey(const ValueKey('video-quality-hint')), findsNothing);
      final menu = tester.widget<PopupMenuButton<int>>(
        find.byType(PopupMenuButton<int>),
      );
      expect(menu.initialValue, 0);

      await tester.pumpWidget(const SizedBox());
      store.dispose();
    });
  });

  group('设置页「网络与省电」', () {
    testWidgets('Android 上显示当前网络与三个开关，切换写入对应的键', (tester) async {
      PlatformBridge.debugIsAndroidOverride = true;
      useTallScreen(tester);
      final store = _SettingsStore()
        ..network = const NetworkStatus(
          connected: true,
          metered: true,
          powerSave: true,
        );
      await tester.pumpWidget(wrap(ListenableBuilder(
        listenable: store,
        builder: (context, _) => SettingsScreen(store: store),
      )));
      await tester.pump();

      expect(find.text('网络与省电'), findsOneWidget);
      expect(find.text('当前网络'), findsOneWidget);
      expect(find.textContaining('移动流量'), findsWidgets);
      expect(find.textContaining('省电模式开启'), findsOneWidget);
      for (final row in const [
        '流量下播放最低画质',
        '流量下不自动备份',
        '省电模式下不自动备份',
      ]) {
        expect(find.text(row), findsOneWidget, reason: '缺少开关「$row」');
      }

      final switches = find.byType(Switch);
      expect(switches, findsNWidgets(3));
      expect(
        tester.widgetList<Switch>(switches).every((s) => s.value),
        isTrue,
        reason: '三个开关默认都开着',
      );

      await tester.tap(switches.at(0));
      await tester.pump();
      expect(store.patches.last, {'lowest_on_cellular': false});

      await tester.tap(find.byType(Switch).at(1));
      await tester.pump();
      expect(store.patches.last, {'wifi_only': false});

      await tester.tap(find.byType(Switch).at(2));
      await tester.pump();
      expect(store.patches.last, {'no_backup_on_power_save': false});

      store.dispose();
    });

    testWidgets('桌面不显示这一组', (tester) async {
      PlatformBridge.debugIsAndroidOverride = false;
      useTallScreen(tester);
      final store = _SettingsStore();
      await tester.pumpWidget(wrap(ListenableBuilder(
        listenable: store,
        builder: (context, _) => SettingsScreen(store: store),
      )));
      await tester.pump();
      expect(find.text('网络与省电'), findsNothing);
      expect(find.text('当前网络'), findsNothing);
      expect(find.byType(Switch), findsNothing);
      store.dispose();
    });
  });

  group('备份页的跳过说明', () {
    Widget backupScreen(AppStore store) => wrap(ListenableBuilder(
      listenable: store,
      builder: (context, _) => BackupScreen(store: store),
    ));

    testWidgets('移动流量下说明自动备份不会运行、手动不受影响', (tester) async {
      PlatformBridge.debugIsAndroidOverride = true;
      useTallScreen(tester);
      final api = _BackupApi(const BackupStatus(autoBlocked: 'mobile'));
      final store = AppStore(api: api)
        ..status = const CoreStatus(phase: CorePhase.ready, version: 'test')
        ..backup = api.current;
      await tester.pumpWidget(backupScreen(store));
      await tester.pump();

      expect(find.byKey(const ValueKey('backup-auto-blocked')), findsOneWidget);
      expect(find.textContaining('当前是移动流量'), findsOneWidget);
      expect(find.textContaining('手动备份不受影响'), findsOneWidget);
      expect(find.textContaining('网络与省电'), findsOneWidget);
      store.dispose();
    });

    testWidgets('没有跳过时不显示说明', (tester) async {
      PlatformBridge.debugIsAndroidOverride = true;
      useTallScreen(tester);
      final api = _BackupApi(const BackupStatus());
      final store = AppStore(api: api)
        ..status = const CoreStatus(phase: CorePhase.ready, version: 'test');
      await tester.pumpWidget(backupScreen(store));
      await tester.pump();
      expect(find.byKey(const ValueKey('backup-auto-blocked')), findsNothing);
      store.dispose();
    });
  });
}
