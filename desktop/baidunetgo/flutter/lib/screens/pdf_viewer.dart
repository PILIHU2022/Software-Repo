/// PDF 阅读：Go 侧用 PDFium（wazero）把页面渲染成 PNG，Flutter 逐页显示，
/// 支持缩放与页码跳转。
///
/// 打开时轮询 `/api/preview/progress`，在页面加载期间于顶部显示获取进度与
/// 速度；文档就绪后 AppBar 里显示当前页（视口中心所在页），滚动时更新。
library;

import 'dart:async';

import 'package:flutter/material.dart';

import '../core/models.dart';
import '../core/store.dart';
import '../design/tokens.dart';
import '../design/widgets.dart';

class PdfViewerPage extends StatefulWidget {
  const PdfViewerPage({super.key, required this.store, required this.file});
  final AppStore store;
  final BngFile file;

  @override
  State<PdfViewerPage> createState() => _PdfViewerPageState();
}

class _PdfViewerPageState extends State<PdfViewerPage> {
  PdfDoc? _doc;
  bool _loading = true;
  String _error = '';
  final ScrollController _scroll = ScrollController();
  double _zoom = 1.0;
  // 每页自己的缩放变换，由工具栏的放大/缩小统一改写；父级持有并释放它们。
  final Map<int, TransformationController> _transforms = {};

  // 获取进度：文档信息还没回来时每 300ms 问一次后端，就绪/失败/销毁后停止。
  static const Duration _pollInterval = Duration(milliseconds: 300);
  Timer? _pollTimer;
  bool _pollInFlight = false;
  PreviewProgress? _progress;

  // 当前页（0 起）：视口中心所在的页，滚动时更新。
  int _currentPage = 0;
  double _displayWidth = 0;

  AppStore get store => widget.store;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    _startProgressPolling();
    _load();
  }

  @override
  void dispose() {
    _stopProgressPolling();
    _scroll.removeListener(_onScroll);
    _scroll.dispose();
    for (final t in _transforms.values) {
      t.dispose();
    }
    _transforms.clear();
    super.dispose();
  }

  Future<void> _load() async {
    if (!store.hasApi) return;
    try {
      final doc = await store.api.pdfInfo(widget.file.path);
      if (!mounted) return;
      setState(() {
        _doc = doc;
        _loading = false;
        _progress = null;
        _currentPage = 0;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e is ApiException
            ? e.message
            : e is TimeoutException
            ? '预览加载超时，请稍后重试'
            : '预览加载失败：$e';
      });
    } finally {
      _stopProgressPolling();
    }
  }

  // --- 获取进度 ---------------------------------------------------------

  void _startProgressPolling() {
    if (!store.hasApi) return;
    _pollTimer ??= Timer.periodic(_pollInterval, (_) => _pollProgress());
    _pollProgress();
  }

  void _stopProgressPolling() {
    _pollTimer?.cancel();
    _pollTimer = null;
  }

  Future<void> _pollProgress() async {
    if (!mounted || !_loading || _pollInFlight || !store.hasApi) return;
    _pollInFlight = true;
    try {
      final p = await store.api.previewProgress(widget.file.path);
      if (!mounted || !_loading) return;
      setState(() => _progress = p);
      // 已经取完（解析中/就绪）或失败：不用再问了；失败由页信息那边的错误
      // 处理负责显示。
      if (p.phase == 'ready' || p.phase == 'error') _stopProgressPolling();
    } catch (_) {
      // 后端还没开始记录这次预览时返回零值或报错都无所谓，下一轮再问。
    } finally {
      _pollInFlight = false;
    }
  }

  /// 进度条比例（0..1）；总大小未知时为 null，显示不确定动画。
  double? get _progressFraction {
    final p = _progress;
    if (p == null) return null;
    return previewProgressFraction(p);
  }

  // --- 当前页 -----------------------------------------------------------

  /// 每页在列表里的显示高度：图片以容器宽度铺满、按 PDF 页面比例缩放。
  double _pageHeight(PdfDoc doc, int index, double width) {
    if (index < doc.pages.length) {
      final p = doc.pages[index];
      if (p.length >= 2 && p[0] > 0 && p[1] > 0) return width * p[1] / p[0];
    }
    // 页尺寸缺失时按 A4 竖版估一个，保证间距与页码仍可用。
    return width * 1.414;
  }

  /// [offset] 与 [viewportHeight] 给出的视口中心落在第几页（0 起）。
  ///
  /// 列表顶/底用边界收口：横版页很短时，视口中心在 offset 0 就已经越过
  /// 第一页，直接按中心算会一打开就显示"第 2 页"；滚到两端时也分别固定为
  /// 第一页/最后一页。
  int _pageAt(double offset, double viewportHeight, double maxScrollExtent) {
    final doc = _doc;
    if (doc == null || doc.count <= 0) return 0;
    if (offset <= BngSpace.md) return 0;
    if (maxScrollExtent > 0 && offset >= maxScrollExtent - 0.5) {
      return doc.count - 1;
    }
    final width = _displayWidth > 0 ? _displayWidth : 900.0;
    final center = offset + viewportHeight / 2;
    var top = BngSpace.md;
    for (var i = 0; i < doc.count; i++) {
      final h = _pageHeight(doc, i, width);
      if (center < top + h) return i;
      top += h + BngSpace.md;
    }
    return doc.count - 1;
  }

  void _onScroll() {
    if (!mounted || !_scroll.hasClients) return;
    final next = _pageAt(
      _scroll.offset,
      _scroll.position.viewportDimension,
      _scroll.position.maxScrollExtent,
    );
    if (next != _currentPage) setState(() => _currentPage = next);
  }

  /// 工具栏缩放：直接改每页 InteractiveViewer 的变换，绝不触碰图片地址，
  /// 所以不会让核心重新渲染任何一页。
  void _zoomTo(double zoom) {
    final z = zoom.clamp(0.5, 3.0);
    setState(() => _zoom = z);
    final m = Matrix4.diagonal3Values(z, z, 1);
    for (final t in _transforms.values) {
      t.value = m;
    }
  }

  TransformationController _transformFor(int index) => _transforms.putIfAbsent(
    index,
    () => TransformationController(Matrix4.diagonal3Values(_zoom, _zoom, 1)),
  );

  /// 页面按屏幕分辨率渲染：手机（逻辑宽约 400、dpr 3）约 1800 px，桌面约
  /// 1200–2000 px。它只看窗口大小，不看 [_zoom]——缩放由 InteractiveViewer
  /// 在本地做，不必让核心把每一页重新渲染一遍。
  int _renderWidth(BuildContext context) {
    final mq = MediaQuery.maybeOf(context);
    final logical = mq?.size.width ?? 900.0;
    final dpr = mq?.devicePixelRatio ?? 1.0;
    final px = (logical * dpr * 1.5).round();
    if (px < 800) return 800;
    if (px > 2000) return 2000;
    return px;
  }

  @override
  Widget build(BuildContext context) {
    final doc = _doc;
    final width = _renderWidth(context);
    final media = MediaQuery.maybeOf(context);
    _displayWidth = media?.size.width ?? 900.0;
    final viewportHeight = _scroll.hasClients
        ? _scroll.position.viewportDimension
        : (media?.size.height ?? 600.0) - kToolbarHeight;
    final currentPage = _pageAt(
      _scroll.hasClients ? _scroll.offset : 0,
      viewportHeight,
      _scroll.hasClients ? _scroll.position.maxScrollExtent : 0,
    );
    _currentPage = currentPage;
    final count = doc?.count ?? 0;
    final narrow = (media?.size.width ?? 900.0) < 480;
    return Scaffold(
      backgroundColor: c.background,
      appBar: AppBar(
        backgroundColor: c.surface,
        surfaceTintColor: Colors.transparent,
        foregroundColor: c.text,
        title: Row(
          children: [
            Flexible(
              child: Text(
                widget.file.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (doc != null && count > 0) ...[
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  '第 ${_currentPage + 1} / $count 页',
                  key: const ValueKey('pdf-current-page'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: BngType.small.copyWith(
                    color: c.muted,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ],
        ),
        actions: [
          if (doc != null && count > 0 && !narrow) ...[
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Center(
                child: Text(
                  '共 $count 页',
                  style: BngType.small.copyWith(color: c.muted),
                ),
              ),
            ),
          ],
          IconButton(
            tooltip: '缩小',
            icon: const Icon(Icons.zoom_out_rounded),
            onPressed: () => _zoomTo(_zoom - 0.25),
          ),
          IconButton(
            tooltip: '放大',
            icon: const Icon(Icons.zoom_in_rounded),
            onPressed: () => _zoomTo(_zoom + 0.25),
          ),
        ],
        bottom: doc != null && count > 0
            ? PreferredSize(
                preferredSize: const Size.fromHeight(3),
                child: LinearProgressIndicator(
                  key: const ValueKey('pdf-page-progress'),
                  value: (_currentPage + 1) / count,
                  minHeight: 3,
                  backgroundColor: c.progressTrack,
                  valueColor: AlwaysStoppedAnimation(c.progressFill()),
                ),
              )
            : null,
      ),
      body: _loading
          ? _loadingBody()
          : _error.isNotEmpty
          ? BngEmptyState(
              icon: Icons.picture_as_pdf_rounded,
              title: '无法预览 PDF',
              subtitle: _error,
              action: BngButton(
                '下载到本机',
                icon: Icons.download_rounded,
                onPressed: () => store.downloadPaths([widget.file.path]),
              ),
            )
          : doc == null || doc.count == 0
          ? const BngEmptyState(
              icon: Icons.picture_as_pdf_rounded,
              title: 'PDF 没有页面',
            )
          : ListView.builder(
              controller: _scroll,
              padding: const EdgeInsets.symmetric(vertical: BngSpace.md),
              itemCount: doc.count,
              itemBuilder: (context, i) => Padding(
                padding: const EdgeInsets.only(bottom: BngSpace.md),
                child: Center(
                  child: _PdfPage(
                    store: store,
                    path: widget.file.path,
                    index: i,
                    width: width,
                    displayHeight: _pageHeight(doc, i, _displayWidth),
                    transform: _transformFor(i),
                  ),
                ),
              ),
            ),
    );
  }

  /// 加载中：顶部进度横幅 + 居中的渲染提示。
  Widget _loadingBody() {
    final p = _progress;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
            BngSpace.md,
            BngSpace.md,
            BngSpace.md,
            0,
          ),
          child: PreviewLoadingBanner(
            label: p?.phase == 'parsing' ? '正在解析 PDF' : '正在获取 PDF',
            percent: _progressFraction,
            done: p?.done ?? 0,
            total: p?.total ?? 0,
            speed: p?.speed ?? 0,
          ),
        ),
        const Expanded(child: BngLoading(label: '正在渲染 PDF…')),
      ],
    );
  }
}

/// 文档的一页，自己管住加载失败后的重试；缩放变换由父级统一持有。
///
/// 失败时显示"第 N 页渲染失败"和一个重试按钮；重试只清掉这一页的缓存再
/// 换一个 key 重新加载，不会自动循环。图片请求必须带 X-BNG-Token 头（后端
/// 也接受 GET 的 token 查询参数，两条路都留着以防其中一条被代理剥掉）。
class _PdfPage extends StatefulWidget {
  const _PdfPage({
    required this.store,
    required this.path,
    required this.index,
    required this.width,
    required this.displayHeight,
    required this.transform,
  });

  final AppStore store;
  final String path;
  final int index;
  final int width;

  /// 这一页在列表里占的高度，加载/失败时也保留，页码与滚动位置才不会跳。
  final double displayHeight;
  final TransformationController transform;

  @override
  State<_PdfPage> createState() => _PdfPageState();
}

class _PdfPageState extends State<_PdfPage> {
  int _attempt = 0;

  String get _url => widget.store.api.pdfPageUrl(
    widget.path,
    widget.index,
    width: widget.width,
  );

  /// 清掉这一页的图片缓存，换 key 重新请求一次；只在用户点"重试"时发生。
  Future<void> _retry() async {
    await NetworkImage(_url).evict();
    if (!mounted) return;
    setState(() => _attempt++);
  }

  @override
  Widget build(BuildContext context) {
    final url = _url;
    final token = widget.store.api.endpoint.token;
    return InteractiveViewer(
      transformationController: widget.transform,
      minScale: 0.5,
      maxScale: 4,
      child: Image.network(
        url,
        key: ValueKey('pdf-page-${widget.index}-$_attempt'),
        headers: {'X-BNG-Token': token},
        fit: BoxFit.contain,
        loadingBuilder: (context, child, progress) => progress == null
            ? child
            : SizedBox(
                width: double.infinity,
                height: widget.displayHeight,
                child: BngLoading(label: '第 ${widget.index + 1} 页 渲染中…'),
              ),
        errorBuilder: (_, __, ___) => SizedBox(
          width: double.infinity,
          height: widget.displayHeight,
          child: Align(
            alignment: Alignment.topCenter,
            child: Padding(
              padding: const EdgeInsets.only(top: BngSpace.xl),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '第 ${widget.index + 1} 页渲染失败',
                    style: BngType.small.copyWith(color: c.danger),
                  ),
                  const SizedBox(height: BngSpace.sm),
                  BngButton(
                    '重试',
                    icon: Icons.refresh_rounded,
                    onPressed: _retry,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
