/// BaiduNetGo 的 Flutter 界面入口：先在进程内启动 Go 核心，再显示界面。
library;

import 'dart:io';

import 'package:flutter/material.dart';

import 'core/models.dart';
import 'core/store.dart';
import 'design/shell.dart';
import 'design/tokens.dart';
import 'design/widgets.dart';
import 'design/motion.dart';
import 'screens/login.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  final fake = const bool.fromEnvironment('BNG_FAKE', defaultValue: false) ||
      Platform.environment['BAIDUNETGO_FAKE'] != null;
  // 调试/截图用：启动时停在第几个标签（0 文件 … 4 设置、5 工具箱）。
  final tab = int.tryParse(Platform.environment['BNG_START_TAB'] ?? '') ?? 0;
  runApp(BngApp(fake: fake, startTab: tab));
}

/// 根组件：持有 store，按阶段切换登录/主界面。
class BngApp extends StatefulWidget {
  const BngApp({super.key, required this.fake, this.startTab = 0});
  final bool fake;
  final int startTab;

  @override
  State<BngApp> createState() => _BngAppState();
}

final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();

class _BngAppState extends State<BngApp> with WidgetsBindingObserver {
  final AppStore store = AppStore();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    store.confirmFn = (title, message) async {
      final ctx = navigatorKey.currentContext;
      if (ctx == null) return false;
      return showBngConfirm(ctx, title: title, message: message, danger: true);
    };
    store.conflictFn = (names) async {
      final ctx = navigatorKey.currentContext;
      if (ctx == null) return null;
      return showConflictDialog(ctx, names);
    };
    store.selectedTab = widget.startTab.clamp(0, 5);
    store.boot(fake: widget.fake);
    store.addListener(_onStore);
  }

  String _lastTheme = '';
  String _lastAccent = '';

  @override
  void didChangePlatformBrightness() {
    if (mounted) setState(() {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // 回到前台重新问一次网络与省电状态：从 Wi-Fi 走到移动数据之后，画质
    // 与自动备份都要马上按新状态来。
    if (state == AppLifecycleState.resumed) store.refreshNetwork();
  }

  /// 只有主题相关的设置变了才重建 MaterialApp；其余状态变化由树里的
  /// ListenableBuilder 处理，避免每个 SSE 事件都重建整个路由树。
  void _onStore() {
    final theme = store.themeName;
    final accent = store.accent.toARGB32().toRadixString(16);
    if (theme == _lastTheme && accent == _lastAccent) return;
    _lastTheme = theme;
    _lastAccent = accent;
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    store.removeListener(_onStore);
    store.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final accent = store.accent;
    final setting = store.themeName;
    final mode = setting == 'light'
        ? AppThemeMode.light
        : setting == 'dark'
            ? AppThemeMode.dark
            : (Platform.isAndroid ? AppThemeMode.system : AppThemeMode.dark);
    final platformLight = WidgetsBinding
            .instance.platformDispatcher.platformBrightness ==
        Brightness.light;
    final light = mode == AppThemeMode.light ||
        (mode == AppThemeMode.system && platformLight);
    bngTheme = BngTheme(
      light ? BngColors.light(accent) : BngColors.dark(accent),
      mode,
    );
    return MaterialApp(
      navigatorKey: navigatorKey,
      title: 'BaiduNetGo',
      debugShowCheckedModeBanner: false,
      theme: bngTheme.toThemeData(),
      home: StoreScope(
        store: store,
        child: ListenableBuilder(
          listenable: store,
          builder: (context, _) {
            final home = bngHome(store);
            final phaseKey = store.booting ||
                    store.status.phase == CorePhase.booting
                ? 'booting'
                : store.coreFailed
                    ? 'core-error'
                    : store.status.phase != CorePhase.ready
                        ? 'login'
                        : 'ready';
            return _StageTransition(key: ValueKey(phaseKey), child: home);
          },
        ),
      ),
    );
  }
}

/// 启动 → 登录 → 主界面的阶段切换：只对新阶段做轻微上滑入场（不叠放两份
/// 页面，也不用首帧全透明的 Opacity 挡用户点击），尊重系统关闭动画设置。
class _StageTransition extends StatelessWidget {
  const _StageTransition({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final disabled = bngAnimationsDisabled(context);
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 0, end: 1),
      duration: disabled ? Duration.zero : BngMotion.panel,
      curve: BngMotion.curveDecelerate,
      child: child,
      builder: (context, value, child) => Transform.translate(
        offset: Offset(0, 12 * (1 - value)),
        child: child,
      ),
    );
  }
}

/// 把 store 传给子树。
class StoreScope extends InheritedNotifier<AppStore> {
  const StoreScope({
    super.key,
    required AppStore store,
    required super.child,
  }) : super(notifier: store);

  static AppStore of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<StoreScope>();
    assert(scope != null, 'StoreScope 不在组件树里');
    return scope!.notifier!;
  }
}

/// 按启动阶段选首页：启动中给启动页，未登录给登录页，其余给主外壳。
///
/// 核心恢复已保存的会话时要联网校验 Cookie，这段时间它仍报 booting——先给
/// 启动页，否则会闪一下登录页再跳进文件页。
Widget bngHome(AppStore store) {
  if (store.booting || store.status.phase == CorePhase.booting) {
    return const _SplashScreen();
  }
  if (store.coreFailed) return _CoreErrorScreen(store: store);
  if (store.status.phase != CorePhase.ready) return LoginScreen(store: store);
  return AppShell(store: store);
}

class _SplashScreen extends StatelessWidget {
  const _SplashScreen();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: c.background,
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 84,
              height: 84,
              decoration: BoxDecoration(
                color: c.accent.withValues(alpha: 0.16),
                borderRadius: BorderRadius.circular(24),
              ),
              child: Icon(Icons.cloud_rounded, size: 44, color: c.accent),
            ),
            const SizedBox(height: 18),
            Text('BaiduNetGo', style: BngType.title.copyWith(color: c.text)),
            const SizedBox(height: 24),
            const BngLoading(label: '正在启动核心…'),
          ],
        ),
      ),
    );
  }
}

class _CoreErrorScreen extends StatelessWidget {
  const _CoreErrorScreen({required this.store});
  final AppStore store;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: c.background,
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: BngCard(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.error_outline_rounded, size: 40, color: c.danger),
                const SizedBox(height: 12),
                Text('无法启动后端', style: BngType.heading.copyWith(color: c.text)),
                const SizedBox(height: 8),
                Text(store.coreError,
                    textAlign: TextAlign.center,
                    style: BngType.small.copyWith(color: c.muted)),
                const SizedBox(height: 16),
                Text('桌面版需要 libbngcore.so 与可执行文件放在一起；Android 需要 libbngcore.so 打进 jniLibs。',
                    textAlign: TextAlign.center,
                    style: BngType.tiny.copyWith(color: c.muted)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
