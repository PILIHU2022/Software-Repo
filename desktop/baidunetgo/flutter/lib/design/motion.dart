/// Material 3 动效与列表分割线基础组件。
///
/// 与 `tokens.dart` 的 [BngMotion] 配套使用。这里所有过渡组件都只保留
/// **一份** child（不用 `AnimatedSwitcher` 保留退场旧树），避免页面或列表
/// 切换的第一帧在组件树里同时出现两份相同文案，破坏既有测试与无障碍焦点。
library;

import 'package:flutter/material.dart';

import 'tokens.dart';

/// 系统或 MediaQuery 要求关闭动画时为 true（无障碍“移除动画”）。
bool bngAnimationsDisabled(BuildContext context) {
  return MediaQuery.maybeOf(context)?.disableAnimations ?? false;
}

/// 被动按压反馈：用 `Listener` 观察指针而不参与手势竞技场，因此包在
/// `InkWell`/`BngCard`/列表行外层不会抢走点击、长按或拖拽框选手势。
class BngPressable extends StatefulWidget {
  const BngPressable({
    super.key,
    required this.child,
    this.enabled = true,
    this.scale = 0.985,
  });

  final Widget child;
  final bool enabled;
  final double scale;

  @override
  State<BngPressable> createState() => _BngPressableState();
}

class _BngPressableState extends State<BngPressable> {
  bool _pressed = false;

  void _setPressed(bool value) {
    if (_pressed == value || !mounted) return;
    setState(() => _pressed = value);
  }

  @override
  Widget build(BuildContext context) {
    final disabled = bngAnimationsDisabled(context);
    final active = widget.enabled && !disabled && _pressed;
    return Listener(
      behavior: HitTestBehavior.deferToChild,
      onPointerDown: (_) {
        if (widget.enabled) _setPressed(true);
      },
      onPointerUp: (_) => _setPressed(false),
      onPointerCancel: (_) => _setPressed(false),
      child: AnimatedScale(
        scale: active ? widget.scale : 1.0,
        duration: disabled ? Duration.zero : BngMotion.press,
        curve: active ? BngMotion.curveDecelerate : BngMotion.curve,
        child: widget.child,
      ),
    );
  }
}

/// 给 [child] 加一层轻量入场过渡；外层传 [ValueKey] 切换时在首帧就替换
/// 旧 child（不叠放两份树），只对新 child 做透明度/轻微位移插值。
class BngKeyedTransition extends StatelessWidget {
  const BngKeyedTransition({
    super.key,
    required this.child,
    this.duration = BngMotion.switcher,
    this.beginOffset = Offset.zero,
  });

  final Widget child;
  final Duration duration;
  final Offset beginOffset;

  @override
  Widget build(BuildContext context) {
    final disabled = bngAnimationsDisabled(context);
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 0, end: 1),
      duration: disabled ? Duration.zero : duration,
      curve: BngMotion.curveDecelerate,
      child: child,
      builder: (context, value, child) {
        final t = value.clamp(0.0, 1.0).toDouble();
        return Opacity(
          opacity: t,
          child: Transform.translate(
            offset: Offset(beginOffset.dx * (1 - t), beginOffset.dy * (1 - t)),
            child: child,
          ),
        );
      },
    );
  }
}

/// 对话框 / 内嵌浮层的 M3 容器入场（淡入 + 0.92→1 缩放 + 轻微上移）。
class BngDialogEntrance extends StatelessWidget {
  const BngDialogEntrance({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final disabled = bngAnimationsDisabled(context);
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 0, end: 1),
      duration: disabled ? Duration.zero : BngMotion.panel,
      curve: BngMotion.curveDecelerate,
      child: child,
      builder: (context, value, child) {
        final t = value.clamp(0.0, 1.0).toDouble();
        return Opacity(
          opacity: t,
          child: Transform.translate(
            offset: Offset(0, 8 * (1 - t)),
            child: Transform.scale(scale: 0.92 + 0.08 * t, child: child),
          ),
        );
      },
    );
  }
}

/// Material 3 页面转场：进入页淡入并从右侧轻微滑入（强调减速曲线），
/// 被覆盖页轻微左移并淡出（强调加速曲线），适合桌面宽屏与窄屏共用。
class BngPageTransitionsBuilder extends PageTransitionsBuilder {
  const BngPageTransitionsBuilder();

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (bngAnimationsDisabled(context)) return child;
    final enterCurve = CurvedAnimation(
      parent: animation,
      curve: BngMotion.curveDecelerate,
    );
    final exitCurve = CurvedAnimation(
      parent: secondaryAnimation,
      curve: BngMotion.curveAccelerate,
    );
    return FadeTransition(
      opacity: Tween<double>(begin: 1, end: 0).animate(exitCurve),
      child: SlideTransition(
        position: Tween<Offset>(
          begin: Offset.zero,
          end: const Offset(-0.03, 0),
        ).animate(exitCurve),
        child: FadeTransition(
          opacity: enterCurve,
          child: SlideTransition(
            position: Tween<Offset>(
              begin: const Offset(0.04, 0),
              end: Offset.zero,
            ).animate(enterCurve),
            child: child,
          ),
        ),
      ),
    );
  }
}

/// 显式 M3 页面路由；普通 `MaterialPageRoute` 也会走
/// `BngTheme.toThemeData()` 里配置的 [BngPageTransitionsBuilder]。
Route<T> bngPageRoute<T>({
  required WidgetBuilder builder,
  RouteSettings? settings,
  bool fullscreenDialog = false,
}) {
  return PageRouteBuilder<T>(
    settings: settings,
    fullscreenDialog: fullscreenDialog,
    transitionDuration: BngMotion.enter,
    reverseTransitionDuration: BngMotion.fade,
    pageBuilder: (context, _, __) => builder(context),
    transitionsBuilder: (context, animation, secondaryAnimation, child) {
      if (bngAnimationsDisabled(context)) return child;
      final enter = CurvedAnimation(
        parent: animation,
        curve: BngMotion.curveDecelerate,
      );
      final exit = CurvedAnimation(
        parent: secondaryAnimation,
        curve: BngMotion.curveAccelerate,
      );
      return FadeTransition(
        opacity: Tween<double>(begin: 1, end: 0).animate(exit),
        child: SlideTransition(
          position: Tween<Offset>(
            begin: Offset.zero,
            end: const Offset(-0.03, 0),
          ).animate(exit),
          child: FadeTransition(
            opacity: enter,
            child: SlideTransition(
              position: Tween<Offset>(
                begin: const Offset(0.04, 0),
                end: Offset.zero,
              ).animate(enter),
              child: child,
            ),
          ),
        ),
      );
    },
  );
}

/// 带 M3 容器过渡的 `showDialog` 包装（替代默认过渡，时长保持在 200ms
/// 左右，兼容既有测试在 300ms 后断言对话框内容的节奏）。
Future<T?> showBngDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool barrierDismissible = true,
  bool useRootNavigator = false,
}) {
  final disabled = bngAnimationsDisabled(context);
  final navigator = Navigator.of(context, rootNavigator: useRootNavigator);
  final themes = InheritedTheme.capture(from: context, to: navigator.context);
  return navigator.push<T>(
    RawDialogRoute<T>(
      settings: const RouteSettings(name: 'bng-dialog'),
      barrierDismissible: barrierDismissible,
      barrierColor:
          Theme.of(context).dialogTheme.barrierColor ?? Colors.black54,
      barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
      transitionDuration: disabled ? Duration.zero : BngMotion.panel,
      pageBuilder: (routeContext, animation, secondaryAnimation) {
        Widget dialog = Builder(builder: builder);
        dialog = themes.wrap(dialog);
        return SafeArea(child: dialog);
      },
      transitionBuilder: (context, animation, secondaryAnimation, child) {
        final curved = CurvedAnimation(
          parent: animation,
          curve: BngMotion.curveDecelerate,
        );
        return FadeTransition(
          opacity: curved,
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.92, end: 1).animate(curved),
            child: child,
          ),
        );
      },
    ),
  );
}

/// 文件与列表行的统一分割线：1dp、`outline` 45% 透明度，不额外撑大行高
/// 以外的间距（调用方决定放在行尾底部还是 `ListView.separated`）。
class BngListDivider extends StatelessWidget {
  const BngListDivider({
    super.key,
    this.indent = 0,
    this.endIndent = 0,
    this.height = 1,
  });

  final double indent;
  final double endIndent;
  final double height;

  @override
  Widget build(BuildContext context) {
    return Divider(
      height: height,
      thickness: 1,
      indent: indent,
      endIndent: endIndent,
      color: bngTheme.colors.outline.withValues(alpha: 0.45),
    );
  }
}
