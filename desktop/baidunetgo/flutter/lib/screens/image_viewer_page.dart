/// 图片查看器：不是对话框，而是一个非不透明路由，图片后面的文件列表透
/// 过 60% 的黑色遮罩仍然看得见。
///
/// 交互：
/// - 双指 / 滚轮缩放（InteractiveViewer 1×–5×），双击在 1× / 2.5× 之间切换，
///   缩放走对数尺度平滑动画并以触点/视口中心为不动点；
/// - 顶部胶囊提供缩小、实时缩放百分比（点击复位）和放大；
/// - 单击图片在显示/隐藏顶部与底部工具栏之间切换（淡入淡出 + 轻微位移）；
/// - 底部居中的悬浮工具栏：移动、删除、查看详细信息；
/// - 键盘：Esc 关闭，+/- 缩放，0 复位（工具栏按钮也能用 Tab 聚焦、回车触发）。
library;

import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/core_host.dart';
import '../core/models.dart';
import '../core/store.dart';
import '../design/motion.dart';
import '../design/pickers.dart';
import '../design/tokens.dart';
import '../design/widgets.dart';

class ImageViewerPage extends StatefulWidget {
  const ImageViewerPage({
    super.key,
    required this.store,
    required this.file,
    required this.info,
  });

  /// 「背景透明度 60%」按 60% 不透明的深色遮罩实现（alpha 0.6）：图片背后
  /// 的文件列表还在，但被压暗到不会抢注意力，浅色的关闭/工具栏图标也清楚。
  /// 如果按「透出 60%」理解（alpha 0.4）文字会看不清，这里选前者。
  static const double backgroundOpacity = 0.6;

  /// 双击放大到的倍数；再双击一次回到 1×。
  static const double zoomedScale = 2.5;

  /// 应用内解码器大概率读不了的图片格式：失败时说明原因，并在 Android
  /// 上把图片存到缓存后交给系统里的其他应用打开。
  static const Set<String> possiblyUndecodable = {
    'svg',
    'tif',
    'tiff',
    'heic',
    'heif',
    'avif',
  };

  static const Duration zoomDuration = Duration(milliseconds: 240);

  final AppStore store;
  final BngFile file;
  final PreviewInfo info;

  /// 全屏浮层路由：`opaque: false` 让下层文件列表继续绘制，遮罩由页面自己画。
  static Route<void> route({
    required AppStore store,
    required BngFile file,
    required PreviewInfo info,
  }) {
    return PageRouteBuilder<void>(
      opaque: false,
      barrierColor: Colors.transparent,
      transitionDuration: BngMotion.panel,
      reverseTransitionDuration: BngMotion.fade,
      pageBuilder: (context, animation, secondaryAnimation) =>
          ImageViewerPage(store: store, file: file, info: info),
      transitionsBuilder: (context, animation, secondaryAnimation, child) {
        final curved = CurvedAnimation(
          parent: animation,
          curve: BngMotion.curveDecelerate,
          reverseCurve: BngMotion.curveAccelerate,
        );
        final reducedMotion =
            MediaQuery.maybeOf(context)?.disableAnimations ?? false;
        return FadeTransition(
          opacity: curved,
          child: ScaleTransition(
            scale: reducedMotion
                ? const AlwaysStoppedAnimation<double>(1)
                : Tween<double>(begin: 0.94, end: 1).animate(curved),
            child: child,
          ),
        );
      },
    );
  }

  @override
  State<ImageViewerPage> createState() => _ImageViewerPageState();
}

class _ImageViewerPageState extends State<ImageViewerPage>
    with SingleTickerProviderStateMixin {
  final TransformationController _transform = TransformationController();
  late final AnimationController _zoomController;
  Matrix4 _zoomBegin = Matrix4.identity();
  Matrix4 _zoomEnd = Matrix4.identity();
  Key _imageKey = UniqueKey();
  Offset? _doubleTapAt;
  bool _openingExternally = false;
  bool _chromeVisible = true;

  /// 图片分块下载的最新进度；非 null 时顶部显示横幅，首帧到达后清空。
  PreviewFetch? _fetch;
  bool _imageLoaded = false;
  DateTime? _lastProgressPaint;
  int? _lastProgressPercent;

  AppStore get _store => widget.store;

  /// 当前文件所在的目录；移动的目标等于它时不做任何事。
  String get _parentDir {
    final path = widget.file.path;
    final i = path.lastIndexOf('/');
    return i <= 0 ? '/' : path.substring(0, i);
  }

  double get _scale => _transform.value.getMaxScaleOnAxis();

  @override
  void initState() {
    super.initState();
    _zoomController = AnimationController(
      vsync: this,
      duration: ImageViewerPage.zoomDuration,
    )..addListener(_onZoomTick);
  }

  @override
  void dispose() {
    _zoomController.dispose();
    _transform.dispose();
    super.dispose();
  }

  void _onZoomTick() {
    if (!mounted) return;
    final t = BngMotion.curve.transform(_zoomController.value);
    final s0 = _zoomBegin.getMaxScaleOnAxis().clamp(0.01, 100.0).toDouble();
    final s1 = _zoomEnd.getMaxScaleOnAxis().clamp(0.01, 100.0).toDouble();
    // 对数尺度插值：从 1× 到 5× 与从 5× 到 1× 的视觉缩放速度对称，
    // 也不会像线性倍数插值那样前段猛冲后段拖沓。
    final scale = s0 * math.pow(s1 / s0, t).toDouble();
    final tx = _zoomBegin.storage[12] +
        (_zoomEnd.storage[12] - _zoomBegin.storage[12]) * t;
    final ty = _zoomBegin.storage[13] +
        (_zoomEnd.storage[13] - _zoomBegin.storage[13]) * t;
    final out = Matrix4.identity();
    out.storage[0] = scale;
    out.storage[5] = scale;
    out.storage[12] = tx;
    out.storage[13] = ty;
    _transform.value = out;
  }

  void _animateTo(Matrix4 target) {
    final current = _transform.value;
    final scaleDelta = (_scale - target.getMaxScaleOnAxis()).abs();
    final dx = (current.storage[12] - target.storage[12]).abs();
    final dy = (current.storage[13] - target.storage[13]).abs();
    if (scaleDelta < 0.001 && dx < 0.5 && dy < 0.5) return;
    if (!mounted || bngAnimationsDisabled(context)) {
      _zoomController.stop();
      _transform.value = target;
      return;
    }
    _zoomBegin = Matrix4.copy(current);
    _zoomEnd = target;
    _zoomController.forward(from: 0);
  }

  /// 以 [focal]（视口坐标）为不动点缩放到 [scale]。
  Matrix4 _matrixFor(Offset focal, double scale) {
    final scene = MatrixUtils.transformPoint(
      Matrix4.inverted(_transform.value),
      focal,
    );
    return Matrix4.identity()
      ..translateByDouble(focal.dx, focal.dy, 0, 1)
      ..scaleByDouble(scale, scale, 1, 1)
      ..translateByDouble(-scene.dx, -scene.dy, 0, 1);
  }

  void _zoomTo(double scale, Offset focal) {
    final clamped = scale.clamp(1.0, 5.0);
    if (clamped <= 1.001) {
      _animateTo(Matrix4.identity());
    } else {
      _animateTo(_matrixFor(focal, clamped));
    }
  }

  void _resetZoom() => _animateTo(Matrix4.identity());

  void _zoomStep(double factor) {
    final target = (_scale * factor).clamp(1.0, 5.0);
    if ((target - _scale).abs() < 0.01) return;
    _zoomTo(target, MediaQuery.sizeOf(context).center(Offset.zero));
  }

  void _toggleZoom() {
    if (_scale > 1.05) {
      _animateTo(Matrix4.identity());
      return;
    }
    _zoomTo(
      ImageViewerPage.zoomedScale,
      _doubleTapAt ?? MediaQuery.sizeOf(context).center(Offset.zero),
    );
  }

  void _close() {
    final navigator = Navigator.of(context);
    if (navigator.canPop()) navigator.pop();
  }

  Future<void> _retry() async {
    // 失败的图片可能还在缓存里，先丢掉再换一个 key 重新请求。
    await NetworkImage(widget.info.url).evict();
    if (!mounted) return;
    setState(() {
      _imageKey = UniqueKey();
      _fetch = null;
      _imageLoaded = false;
      _lastProgressPaint = null;
      _lastProgressPercent = null;
    });
  }

  /// 文件扩展名（小写，不带点）：错误提示按它给出格式说明。
  String get _ext {
    final name = widget.file.name;
    final i = name.lastIndexOf('.');
    return i < 0 ? '' : name.substring(i + 1).toLowerCase();
  }

  /// 这个格式值得提示「可能无法在应用内解码」。
  bool get _mayNotDecode => ImageViewerPage.possiblyUndecodable.contains(_ext);

  /// 把图片下载到应用缓存，再交给系统里的其他应用打开。Image.network
  /// 走 Flutter 自己的解码器，HEIC/TIFF/SVG 这类格式可能不在其中；系统
  /// 里装了能解码的应用时，这条路仍然能看图。
  Future<void> _openWithOtherApp() async {
    if (!PlatformBridge.isAndroid || _openingExternally) return;
    final url = widget.info.url;
    if (url.isEmpty) {
      _store.toast('图片地址为空，无法用其他应用打开', 'error');
      return;
    }
    setState(() => _openingExternally = true);
    File? local;
    File? partial;
    try {
      final dirs = await PlatformBridge.appDirs();
      final dir = Directory('${dirs.cache}/preview');
      await dir.create(recursive: true);
      final name = widget.file.name.replaceAll(RegExp(r'[/\\]'), '_');
      final target = File('${dir.path}/$name');
      final part = File('${target.path}.part');
      local = target;
      partial = part;
      final client = HttpClient();
      client.connectionTimeout = const Duration(seconds: 15);
      try {
        final request = await client.getUrl(Uri.parse(url));
        final response = await request.close();
        if (response.statusCode != HttpStatus.ok) {
          throw HttpException(
            'HTTP ${response.statusCode}',
            uri: Uri.parse(url),
          );
        }
        await response.pipe(part.openWrite());
      } finally {
        client.close(force: true);
      }
      await part.rename(target.path);
      await PlatformBridge.openFile(target.path, mime: widget.info.mime);
    } catch (_) {
      for (final f in [partial, local]) {
        try {
          await f?.delete();
        } catch (_) {}
      }
      _store.toast('图片下载到本地失败，无法用其他应用打开', 'error');
    } finally {
      if (mounted) setState(() => _openingExternally = false);
    }
  }

  // --- 工具栏动作 -----------------------------------------------------

  Future<void> _move() async {
    final target = await showNetdiskDirPicker(
      context,
      _store,
      initial: _parentDir,
      title: '移动到',
    );
    if (target == null || !mounted) return;
    if (target == _parentDir) return;
    final moved = await _store.movePaths([widget.file.path], target);
    if (!moved || !mounted) return;
    Navigator.of(context).pop();
    await _store.refreshListing();
  }

  Future<void> _delete() async {
    final ok = await showBngConfirm(
      context,
      title: '移到回收站？',
      message: widget.file.name,
      confirm: '删除',
      danger: true,
    );
    if (!ok || !mounted) return;
    final deleted = await _store.deletePaths([widget.file.path]);
    if (!deleted || !mounted) return;
    Navigator.of(context).pop();
    await _store.refreshListing();
  }

  Future<void> _showDetails() async {
    await showDialog<void>(
      context: context,
      builder: (_) => _ImageDetailsDialog(store: _store, file: widget.file),
    );
  }

  // --- 界面 -----------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Material(
        type: MaterialType.transparency,
        child: CallbackShortcuts(
          bindings: <ShortcutActivator, VoidCallback>{
            const SingleActivator(LogicalKeyboardKey.escape): _close,
            const SingleActivator(LogicalKeyboardKey.equal): () =>
                _zoomStep(1.25),
            const SingleActivator(LogicalKeyboardKey.add): () =>
                _zoomStep(1.25),
            const SingleActivator(LogicalKeyboardKey.numpadAdd): () =>
                _zoomStep(1.25),
            const SingleActivator(LogicalKeyboardKey.minus): () =>
                _zoomStep(0.8),
            const SingleActivator(LogicalKeyboardKey.numpadSubtract): () =>
                _zoomStep(0.8),
            const SingleActivator(LogicalKeyboardKey.digit0): _resetZoom,
            const SingleActivator(LogicalKeyboardKey.numpad0): _resetZoom,
          },
          child: Focus(
            autofocus: true,
            child: Stack(
              fit: StackFit.expand,
              children: [
                // 60% 不透明黑：文件列表还在后面，只是被压暗。
                Positioned.fill(
                  child: Container(
                    key: const ValueKey('image-viewer-backdrop'),
                    color: Colors.black.withValues(
                      alpha: ImageViewerPage.backgroundOpacity,
                    ),
                  ),
                ),
                Positioned.fill(child: _zoomable(size)),
                Positioned(
                  left: 0,
                  right: 0,
                  top: 0,
                  child: _animatedChrome(
                    key: const ValueKey('image-viewer-top-chrome'),
                    child: _topArea(),
                    hiddenDy: -0.08,
                  ),
                ),
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: _animatedChrome(
                    key: const ValueKey('image-viewer-bottom-chrome'),
                    child: _toolbar(),
                    hiddenDy: 0.08,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _zoomable(Size size) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => setState(() => _chromeVisible = !_chromeVisible),
      onDoubleTapDown: (details) => _doubleTapAt = details.localPosition,
      onDoubleTap: _toggleZoom,
      child: InteractiveViewer(
        transformationController: _transform,
        minScale: 1,
        maxScale: 5,
        panEnabled: true,
        scaleEnabled: true,
        onInteractionStart: (_) => _zoomController.stop(),
        child: SizedBox(
          width: size.width,
          height: size.height,
          child: Center(child: _image()),
        ),
      ),
    );
  }

  Widget _image() {
    final disabled = bngAnimationsDisabled(context);
    return AnimatedScale(
      scale: _imageLoaded ? 1.0 : 0.985,
      duration: disabled ? Duration.zero : BngMotion.enter,
      curve: BngMotion.curveDecelerate,
      child: BngTrackedNetworkImage(
        key: _imageKey,
        image: NetworkImage(widget.info.url),
        fit: BoxFit.contain,
        loadingBuilder: (context, progress) => const BngLoading(label: '正在载入图片…'),
        errorBuilder: (context, error, stackTrace) => _errorState(),
        onProgress: (fetch) {
          if (!mounted || _imageLoaded) return;
          // 分块事件很密（每个网络块一次），父级每块都 setState 会白白重建
          // 整个浮层；只在整数百分位变化或满 150ms 时刷新横幅（子组件内部
          // 仍在每块更新自己的计数）。
          final percent = fetch.fraction == null
              ? null
              : (fetch.fraction! * 100).floor();
          final now = DateTime.now();
          final due =
              _fetch == null ||
              percent != _lastProgressPercent ||
              _lastProgressPaint == null ||
              now.difference(_lastProgressPaint!) >=
                  const Duration(milliseconds: 150);
          if (!due) return;
          _lastProgressPaint = now;
          _lastProgressPercent = percent;
          setState(() => _fetch = fetch);
        },
        onLoaded: () {
          if (!mounted) return;
          setState(() {
            _imageLoaded = true;
            _fetch = null;
          });
        },
        onError: (_, __) {
          if (!mounted || _fetch == null) return;
          setState(() => _fetch = null);
        },
      ),
    );
  }

  /// 错误态：放在主题色的圆角面板上，浅色主题下文字也看得清。
  Widget _errorState() {
    final mayNotDecode = _mayNotDecode;
    return Center(
      child: Container(
        margin: const EdgeInsets.all(BngSpace.xl),
        padding: const EdgeInsets.all(BngSpace.xl),
        constraints: const BoxConstraints(maxWidth: 400),
        decoration: BoxDecoration(
          color: c.surfaceHigh.withValues(alpha: 0.96),
          borderRadius: BorderRadius.circular(BngSpace.radiusXl),
          border: Border.all(color: c.outline.withValues(alpha: 0.6)),
        ),
        child: BngEmptyState(
          icon: Icons.broken_image_rounded,
          title: '图片载入失败',
          subtitle: mayNotDecode
              ? '链接可能已过期，或网络暂时不可用\n'
                    '该格式可能无法在应用内解码（${_ext.toUpperCase()}）'
              : '链接可能已过期，或网络暂时不可用',
          action: Wrap(
            alignment: WrapAlignment.center,
            spacing: BngSpace.sm,
            runSpacing: BngSpace.sm,
            children: [
              BngButton('重试', icon: Icons.refresh_rounded, onPressed: _retry),
              if (mayNotDecode && PlatformBridge.isAndroid)
                BngButton(
                  '用其他应用打开',
                  icon: Icons.open_in_new_rounded,
                  filled: false,
                  busy: _openingExternally,
                  onPressed: _openingExternally ? null : _openWithOtherApp,
                ),
            ],
          ),
        ),
      ),
    );
  }

  /// 顶部：文件名与关闭按钮，下面是下载进度横幅（有分块事件时）。
  Widget _topArea() {
    final fetch = _fetch;
    return SafeArea(
      bottom: false,
      minimum: const EdgeInsets.all(BngSpace.md),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _topBar(),
          if (fetch != null)
            Padding(
              padding: const EdgeInsets.only(top: BngSpace.sm),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 560),
                  child: PreviewLoadingBanner(
                    label: '正在获取图片',
                    percent: fetch.fraction,
                    done: fetch.loaded,
                    total: fetch.total ?? 0,
                    speed: fetch.speed,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _animatedChrome({
    Key? key,
    required Widget child,
    required double hiddenDy,
  }) {
    final disabled = bngAnimationsDisabled(context);
    final duration = disabled ? Duration.zero : BngMotion.panel;
    final curve = _chromeVisible
        ? BngMotion.curveDecelerate
        : BngMotion.curveAccelerate;
    return IgnorePointer(
      key: key,
      ignoring: !_chromeVisible,
      child: ExcludeSemantics(
        excluding: !_chromeVisible,
        child: AnimatedOpacity(
          opacity: _chromeVisible ? 1.0 : 0.0,
          duration: duration,
          curve: curve,
          child: AnimatedSlide(
            offset: _chromeVisible ? Offset.zero : Offset(0, hiddenDy),
            duration: duration,
            curve: curve,
            child: child,
          ),
        ),
      ),
    );
  }

  Widget _zoomControls() {
    return ValueListenableBuilder<Matrix4>(
      valueListenable: _transform,
      builder: (context, value, _) {
        final scale = value.getMaxScaleOnAxis();
        final canZoomOut = scale > 1.001;
        final canZoomIn = scale < 4.999;
        return Container(
          decoration: BoxDecoration(
            color: c.surfaceHigher.withValues(alpha: 0.92),
            borderRadius: BorderRadius.circular(BngSpace.radiusPill),
            border: Border.all(color: c.outline.withValues(alpha: 0.7)),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 2),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                tooltip: '缩小',
                onPressed: canZoomOut ? () => _zoomStep(0.8) : null,
                icon: const Icon(Icons.remove_rounded),
                iconSize: 18,
                color: c.text,
                disabledColor: c.muted.withValues(alpha: 0.45),
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints.tightFor(width: 36, height: 36),
              ),
              Tooltip(
                message: '重置缩放',
                child: InkWell(
                  borderRadius: BorderRadius.circular(BngSpace.radiusPill),
                  onTap: _resetZoom,
                  child: Container(
                    key: const ValueKey('image-viewer-zoom-percent'),
                    constraints: const BoxConstraints(
                      minWidth: 52,
                      minHeight: 36,
                    ),
                    alignment: Alignment.center,
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    child: Text(
                      '${(scale * 100).round()}%',
                      style: BngType.bodyStrong.copyWith(color: c.text),
                    ),
                  ),
                ),
              ),
              IconButton(
                tooltip: '放大',
                onPressed: canZoomIn ? () => _zoomStep(1.25) : null,
                icon: const Icon(Icons.add_rounded),
                iconSize: 18,
                color: c.text,
                disabledColor: c.muted.withValues(alpha: 0.45),
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints.tightFor(width: 36, height: 36),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _topBar() {
    return Row(
      children: [
        Expanded(
          child: Align(
            alignment: Alignment.centerLeft,
            child: Container(
              padding: const EdgeInsets.symmetric(
                horizontal: BngSpace.md,
                vertical: 8,
              ),
              decoration: BoxDecoration(
                color: c.surfaceHigher.withValues(alpha: 0.82),
                borderRadius: BorderRadius.circular(BngSpace.radiusPill),
              ),
              child: Text(
                widget.file.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: BngType.bodyStrong.copyWith(color: c.text),
              ),
            ),
          ),
        ),
        const SizedBox(width: BngSpace.sm),
        _zoomControls(),
        const SizedBox(width: BngSpace.sm),
        BngIconButton(Icons.close_rounded, tooltip: '关闭', onPressed: _close),
      ],
    );
  }

  Widget _toolbar() {
    return SafeArea(
      top: false,
      minimum: const EdgeInsets.only(
        left: BngSpace.md,
        right: BngSpace.md,
        bottom: BngSpace.lg,
      ),
      child: Center(
        child: Container(
          padding: const EdgeInsets.all(BngSpace.xs),
          decoration: BoxDecoration(
            color: c.surfaceHigher.withValues(alpha: 0.92),
            borderRadius: BorderRadius.circular(BngSpace.radiusPill),
            border: Border.all(color: c.outline.withValues(alpha: 0.7)),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.35),
                blurRadius: 24,
                offset: const Offset(0, 8),
              ),
            ],
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _ToolAction(
                icon: Icons.drive_file_move_rounded,
                label: '移动',
                onPressed: _move,
              ),
              _ToolAction(
                icon: Icons.delete_outline_rounded,
                label: '删除',
                onPressed: _delete,
                danger: true,
              ),
              _ToolAction(
                icon: Icons.info_outline_rounded,
                label: '查看详细信息',
                onPressed: _showDetails,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 工具栏上的一个动作：图标在上、中文标签在下；Tooltip 兼作鼠标提示，
/// InkWell 自带聚焦与回车/空格触发。
class _ToolAction extends StatelessWidget {
  const _ToolAction({
    required this.icon,
    required this.label,
    required this.onPressed,
    this.danger = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onPressed;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final fg = danger ? c.danger : c.text;
    return Tooltip(
      message: label,
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(BngSpace.radiusLg),
        child: InkWell(
          borderRadius: BorderRadius.circular(BngSpace.radiusLg),
          onTap: onPressed,
          hoverColor: fg.withValues(alpha: 0.10),
          focusColor: fg.withValues(alpha: 0.14),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 22, color: fg),
                const SizedBox(height: 4),
                Text(
                  label,
                  style: BngType.tiny.copyWith(
                    color: fg,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 详细信息：和文件页长按的详情框同一套样式，但自包含在这里，不动
/// `files.dart` 里的私有 `_DetailsDialog`。
class _ImageDetailsDialog extends StatelessWidget {
  const _ImageDetailsDialog({required this.store, required this.file});

  final AppStore store;
  final BngFile file;

  @override
  Widget build(BuildContext context) {
    return Dialog(
      insetPadding: const EdgeInsets.all(20),
      backgroundColor: c.surfaceHigh,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(BngSpace.radiusXl),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: SingleChildScrollView(
          child: Padding(
            padding: const EdgeInsets.all(BngSpace.xl),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    FileLeading(file: file, size: 44),
                    const SizedBox(width: BngSpace.md),
                    Expanded(
                      child: SelectableText(
                        file.name,
                        style: BngType.heading.copyWith(color: c.text),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close_rounded),
                      color: c.muted,
                      tooltip: '关闭',
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                  ],
                ),
                const SizedBox(height: BngSpace.md),
                BngInfoRow(label: '位置', value: file.path),
                BngInfoRow(
                  label: '大小',
                  value: file.isDir ? '文件夹' : store.formatSize(file.size),
                ),
                BngInfoRow(label: '修改时间', value: store.formatTime(file.mtime)),
                if (file.ctime > 0)
                  BngInfoRow(
                    label: '创建时间',
                    value: store.formatTime(file.ctime),
                  ),
                if (file.md5.isNotEmpty)
                  BngInfoRow(label: 'MD5', value: file.md5, mono: true),
                BngInfoRow(label: '类型', value: _kindLabel(file)),
              ],
            ),
          ),
        ),
      ),
    );
  }

  String _kindLabel(BngFile f) {
    switch (f.kind) {
      case 'folder':
        return '文件夹';
      case 'image':
        return '图片';
      case 'video':
        return '视频';
      case 'pdf':
        return 'PDF';
      case 'audio':
        return '音频';
      case 'archive':
        return '压缩包';
      case 'app':
        return '安装包';
      case 'text':
        return '文本';
      default:
        return f.ext.isEmpty ? '文件' : '${f.ext} 文件';
    }
  }
}
