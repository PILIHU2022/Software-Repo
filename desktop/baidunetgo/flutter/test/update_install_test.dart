/// 「更新」分组的 Android 安装入口：下载好 APK 后出现「安装更新」，点击把
/// 文件路径交给平台通道（Kotlin 侧用 PackageInstaller 按更新覆盖安装，保留
/// 数据与登录状态）；桌面端不出现这个按钮。
import 'package:baidunetgo/core/core_host.dart';
import 'package:baidunetgo/core/models.dart';
import 'package:baidunetgo/core/store.dart';
import 'package:baidunetgo/design/tokens.dart';
import 'package:baidunetgo/screens/settings.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const MethodChannel platform =
    MethodChannel('com.pengstem.baidunetgo/platform');

Widget wrap(AppStore store) {
  bngTheme = BngTheme(BngColors.dark(const Color(0xFF5B8DEF)), AppThemeMode.dark);
  return MaterialApp(
    theme: bngTheme.toThemeData(),
    home: Scaffold(
      // 设置页是 StatelessWidget，测试里靠 ListenableBuilder 跟着 store 重建。
      body: ListenableBuilder(
        listenable: store,
        builder: (context, child) => SettingsScreen(store: store),
      ),
    ),
  );
}

AppStore makeStore({String updateFile = ''}) => AppStore()
  ..status = const CoreStatus(phase: CorePhase.ready, version: '0.9.1')
  ..updateFile = updateFile;

/// 设置页是长列表，用一块足够高的屏幕让「更新」分组进入首屏并被构建。
void useTallScreen(WidgetTester tester) {
  tester.view.physicalSize = const Size(1200, 4800);
  tester.view.devicePixelRatio = 3.0;
  addTearDown(tester.view.reset);
}

void main() {
  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(platform, null);
  });

  tearDown(() {
    PlatformBridge.debugIsAndroidOverride = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(platform, null);
  });

  testWidgets('Android 已下载更新包时出现「安装更新」，点击走平台通道', (tester) async {
    useTallScreen(tester);
    PlatformBridge.debugIsAndroidOverride = true;
    final calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(platform, (call) async {
      calls.add(call);
      return <String, dynamic>{
        'state': 'started',
        'message': '已打开系统安装界面，请在弹窗里确认更新。',
      };
    });
    final store = makeStore(
        updateFile:
            '/data/data/com.pengstem.baidunetgo/files/downloads/BaiduNetGo-1.0.0.apk');
    await tester.pumpWidget(wrap(store));
    await tester.pump();

    expect(find.text('安装更新'), findsOneWidget);
    expect(find.textContaining('不会卸载'), findsOneWidget);

    await tester.tap(find.text('安装更新'));
    await tester.pumpAndSettle();

    final installCall = calls.firstWhere((c) => c.method == 'installUpdate');
    expect(installCall.arguments, {'path': store.updateFile});
    expect(store.updateInstallState, 'started');
    expect(find.textContaining('系统安装界面'), findsOneWidget);
    store.dispose();
  });

  testWidgets('没有下载更新包时不显示「安装更新」', (tester) async {
    useTallScreen(tester);
    PlatformBridge.debugIsAndroidOverride = true;
    final store = makeStore();
    await tester.pumpWidget(wrap(store));
    await tester.pump();

    expect(find.text('安装更新'), findsNothing);
    expect(find.text('检查更新'), findsOneWidget);
    store.dispose();
  });

  testWidgets('桌面端不显示「安装更新」', (tester) async {
    useTallScreen(tester);
    PlatformBridge.debugIsAndroidOverride = false;
    final store = makeStore(updateFile: '/tmp/BaiduNetGo-1.0.0.tar.gz');
    await tester.pumpWidget(wrap(store));
    await tester.pump();

    expect(find.text('安装更新'), findsNothing);
    expect(find.text('更新应用'), findsOneWidget);
    expect(find.textContaining('不会卸载'), findsNothing);
    expect(find.text('检查更新'), findsOneWidget);
    store.dispose();
  });

  testWidgets('桌面端下载更新包后可通过「更新应用」触发平台更新逻辑', (tester) async {
    useTallScreen(tester);
    PlatformBridge.debugIsAndroidOverride = false;
    final store = _DesktopUpdateStore(
      updateFile: '/tmp/BaiduNetGo-1.0.0.tar.gz',
    );
    await tester.pumpWidget(wrap(store));
    await tester.pump();

    await tester.tap(find.text('更新应用'));
    await tester.pump();
    expect(store.desktopInstallCalls, 1);
    store.dispose();
  });

  testWidgets('未允许安装未知应用时给出「去设置」入口', (tester) async {
    useTallScreen(tester);
    PlatformBridge.debugIsAndroidOverride = true;
    final calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(platform, (call) async {
      calls.add(call);
      if (call.method == 'openInstallPermission') return true;
      return <String, dynamic>{
        'state': 'permission',
        'message': '还没有允许 BaiduNetGo 安装未知应用。请在「设置 → 应用 → '
            '特殊应用权限 → 安装未知应用」里允许本应用。',
      };
    });
    final store = makeStore(
        updateFile:
            '/data/data/com.pengstem.baidunetgo/files/downloads/BaiduNetGo-1.0.0.apk');
    await tester.pumpWidget(wrap(store));
    await tester.pump();

    await tester.tap(find.text('安装更新'));
    await tester.pumpAndSettle();

    expect(find.text('需要允许安装未知应用'), findsOneWidget);

    await tester.tap(find.text('去设置'));
    await tester.pumpAndSettle();
    expect(calls.map((c) => c.method), contains('openInstallPermission'));
    store.dispose();
  });
}

class _DesktopUpdateStore extends AppStore {
  _DesktopUpdateStore({required String updateFile}) {
    status = const CoreStatus(phase: CorePhase.ready, version: '0.9.1');
    this.updateFile = updateFile;
  }

  int desktopInstallCalls = 0;

  @override
  Future<void> installDesktopUpdate() async {
    desktopInstallCalls++;
  }
}
