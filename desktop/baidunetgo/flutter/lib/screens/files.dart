/// 文件页：面包屑、搜索、列表/网格、多选与文件操作、长按详情、预览；
/// 桌面端支持快捷键与拖拽框选。列表行上按住 0.5 秒进入框选待命、1 秒打开
/// 操作菜单（见 [_HoldDragRecognizer] 与 [_FilesScreenState._onHoldStart]）。
library;

import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/core_host.dart';
import '../core/models.dart';
import '../core/store.dart';
import '../design/pickers.dart';
import '../design/tokens.dart';
import '../design/widgets.dart';
import 'image_viewer_page.dart';
import 'more.dart';
import 'pdf_viewer.dart';
import 'share_open.dart';
import 'video_player_page.dart';

/// 列表行高：桌面端框选按固定行高换算命中行。
const double _rowExtent = 68;

/// 按住行 0.5 秒（[_holdActivate]）后进入框选待命，竖向滑过这个距离才真正
/// 开始滑动框选；只横向滑或一直不动，1 秒（[_holdMenuDelay]）到点弹操作菜单。
const double _holdDragSlop = 8;

/// 按住多久进入"可拖拽框选"状态（对应 DragSelectRecyclerView 的
/// long-press activation）。
const Duration _holdActivate = Duration(milliseconds: 500);

/// 进入框选待命后再等多久打开操作菜单：和 [_holdActivate] 相加约 1 秒，
/// 即"长按 1 秒 = 文件操作菜单"（从按下时刻起算）。
const Duration _holdMenuDelay = Duration(milliseconds: 500);

/// 框选时手指离列表上下边缘多近开始自动滚动，以及每帧最多滚多少。
const double _holdDragEdge = 48;
const double _holdDragEdgeMax = 12;
const double _holdDragMaxStep = 20;

/// 列表行的"按住 0.5 秒进入框选、1 秒弹菜单"手势：它只管"手指在行上停住
/// 满 [_holdActivate]"这一件事，之后是框选还是弹操作菜单交给
/// [_FilesScreenState] 的状态机。
///
/// 按下点不在任何一行上（空白、底部留白、下拉刷新区域）时直接不参与手势
/// 竞争，这些地方的单击、滚动和桌面框选行为因此完全不变。
class _HoldDragRecognizer extends LongPressGestureRecognizer {
  _HoldDragRecognizer({
    required this.overRow,
    super.duration,
    super.allowedButtonsFilter,
  });

  /// 按下点是否落在某一行的位置上。
  final bool Function(Offset globalPosition) overRow;

  double _velocityY = 0;
  Duration? _lastStamp;
  double? _lastY;
  int _moveCount = 0;
  double? _downY;
  double _acceptDriftY = 0;

  /// 手指的竖向速度（逻辑像素/秒，正数=向下滑），做指数平滑免得抖。
  double get velocityY => _velocityY;

  /// 收到的移动事件数：上层用它判断"这一帧手指还在动"，
  /// 手指停住时没有移动事件，速度就该退回基线而不是一直保持高速。
  int get moveCount => _moveCount;

  /// 长按成立那一刻手指相对按下点已经漂移了多少（接受前允许 touch slop 的
  /// 漂移，所以竖向滑动的 8 要接着这段漂移算）。
  double get acceptDriftY => _acceptDriftY;

  /// 开始一次按住时清零，别把按下去之前的那点小抖动算成速度。
  void resetVelocity() {
    _velocityY = 0;
    _lastStamp = null;
    _lastY = null;
  }

  @override
  bool isPointerAllowed(PointerDownEvent event) =>
      overRow(event.position) && super.isPointerAllowed(event);

  @override
  void didExceedDeadline() {
    final lastY = _lastY;
    final downY = _downY;
    if (lastY != null && downY != null) _acceptDriftY = lastY - downY;
    super.didExceedDeadline();
  }

  @override
  void handlePrimaryPointer(PointerEvent event) {
    super.handlePrimaryPointer(event);
    if (event is PointerDownEvent) {
      _velocityY = 0;
      _lastStamp = event.timeStamp;
      _lastY = event.position.dy;
      _moveCount = 0;
      _downY = event.position.dy;
      _acceptDriftY = 0;
      return;
    }
    if (event is! PointerMoveEvent) return;
    _moveCount++;
    final stamp = _lastStamp;
    final lastY = _lastY;
    if (stamp != null && lastY != null) {
      final dt = (event.timeStamp - stamp).inMicroseconds / 1e6;
      if (dt > 0) {
        final instant = (event.position.dy - lastY) / dt;
        _velocityY = _velocityY * 0.7 + instant * 0.3;
      }
    }
    _lastStamp = event.timeStamp;
    _lastY = event.position.dy;
  }
}

class FilesScreen extends StatefulWidget {
  const FilesScreen({super.key, required this.store});
  final AppStore store;

  @override
  State<FilesScreen> createState() => _FilesScreenState();
}

class _FilesScreenState extends State<FilesScreen> {
  bool _searchOpen = false;
  bool _searchWholeDisk = false;
  bool _selectionMode = false;
  final TextEditingController _search = TextEditingController();
  final FocusNode _focus = FocusNode(debugLabel: 'files-shortcuts');
  final ScrollController _scroll = ScrollController();

  // 正在打开或已经打开预览的文件：同一路径只允许一个预览窗口。
  final Set<String> _openPreviews = {};
  String? _previewOpening;

  // 预览窗口出现之前的获取进度：每条正在打开的路径每 300ms 问一次后端，
  // 列表区顶部只显示最新那条（通常是用户刚点的文件）。
  final Map<String, Timer> _previewPolls = {};
  final Map<String, PreviewProgress> _previewProgresses = {};
  String? _previewFetchPath;

  // 这个 key 必须稳住：以前每次 build 都 new 一个 GlobalKey，store 一通知
  // （SSE 事件、传输进度）Stack 就整个重建，ListView 的 ScrollPosition 跟着
  // 重新挂到 0，手机上滑列表会"弹回去"——看起来就是列表根本不能滚。
  final GlobalKey _stackKey = GlobalKey();

  // 拖拽框选
  Offset? _marqueeStart;
  Offset? _marqueeNow;
  bool _marqueeCandidate = false;
  bool _marqueeActive = false;
  Set<String> _marqueeBase = {};
  double _scrollOffset = 0;

  // 按住 0.5 秒进入框选待命、1 秒弹操作菜单
  _HoldDragRecognizer? _holdRecognizer;
  bool _holdActive = false;
  bool _dragSelect = false;
  int? _dragAnchor;
  Set<String> _dragBase = {};
  BngFile? _heldFile;
  double _dragLocalY = 0;
  double _edgeSpeed = 0;
  int _lastMoveSeen = 0;
  Timer? _edgeTimer;
  // 框选待命期间（0.5～1 秒）的菜单计时器：到点还没滑就打开操作菜单。
  Timer? _detailsTimer;

  AppStore get store => widget.store;
  bool get _desktop => !PlatformBridge.isAndroid;

  @override
  void initState() {
    super.initState();
    if (store.hasApi && store.listing.files.isEmpty) {
      store.openDir(store.listing.dir);
    }
    if (store.hasApi) store.refreshUndo();
    if (_desktop) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _focus.requestFocus();
      });
    }
  }

  @override
  void dispose() {
    _edgeTimer?.cancel();
    _detailsTimer?.cancel();
    for (final t in _previewPolls.values) {
      t.cancel();
    }
    _previewPolls.clear();
    _previewProgresses.clear();
    _search.dispose();
    _focus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  List<String> get _crumbs {
    final dir = store.searchQuery.isNotEmpty
        ? store.searchDir
        : store.listing.dir;
    final parts = dir.split('/').where((e) => e.isNotEmpty).toList();
    final out = <String>['/'];
    var path = '';
    for (final p in parts) {
      path += '/$p';
      out.add(path);
    }
    return out;
  }

  // --- 打开与预览 -----------------------------------------------------

  /// 单击：桌面端先选中（Ctrl/Cmd 追加），双击才打开；手机端普通点击直接
  /// 打开，进入多选模式后点按勾选。
  void _onRowTap(BngFile f) {
    if (_selectionMode || store.selection.isNotEmpty) {
      store.toggleSelect(f.path);
      return;
    }
    if (!_desktop) {
      _open(f);
      return;
    }
    if (_ctrl || _meta) {
      store.toggleSelect(f.path);
    } else {
      store.setSelection({f.path});
    }
    _focus.requestFocus();
  }

  void _onRowDoubleTap(BngFile f) => _open(f);

  Future<void> _open(BngFile f) async {
    if (f.isDir) {
      store.clearSearch();
      _selectionMode = false;
      await store.openDir(f.path);
      return;
    }
    await _preview(f);
  }

  Future<void> _preview(BngFile f) async {
    // 同一个路径正在打开（异步请求还没回来）或预览已经在屏上：直接返回，
    // 不再发起第二次请求、也不叠第二个窗口。
    if (_openPreviews.contains(f.path) || _previewOpening == f.path) return;
    _openPreviews.add(f.path);
    _previewOpening = f.path;
    // 预览接口本身要先把文本/PDF 下载回来，这段时间界面还没有窗口，用顶部
    // 横幅显示后端进度，别让人以为点了没反应。
    _startPreviewPolling(f.path);
    try {
      final PreviewInfo? info;
      try {
        info = await store.preview(f.path);
      } catch (e) {
        // store.preview 只兜住 ApiException；超时、断网等其它错误在这里
        // 给一次提示，finally 仍会释放守卫。
        _stopPreviewPolling(f.path);
        if (mounted) store.toast('预览失败：$e', 'error');
        return;
      }
      _stopPreviewPolling(f.path);
      final preview = info;
      if (preview == null || !mounted) return;
      if (preview.kind == 'pdf') {
        await Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => PdfViewerPage(store: store, file: f),
          ),
        );
        return;
      }
      if (preview.kind == 'video') {
        final qualities = await store.videoQualities(f.path);
        // 打开之前先问一次网络：移动流量下按设置从最低画质开始，而不是等
        // 10 秒一次的轮询。
        await store.refreshNetwork();
        if (!mounted) return;
        final list = qualities.isEmpty
            ? [VideoQuality(type: 'original', label: '原画', url: preview.url)]
            : qualities;
        // 画质列表是 [原画, ...转码从高到低]，最低画质就是最后一档。
        final lowest = store.preferLowestVideo;
        await Navigator.of(context).push(
          MaterialPageRoute<void>(
            fullscreenDialog: true,
            builder: (_) => VideoPlayerPage(
              store: store,
              file: f,
              qualities: list,
              initialQuality: lowest ? lowestQualityIndex(list) : 0,
            ),
          ),
        );
        return;
      }
      if (preview.kind == 'audio') {
        // 音频复用视频播放页的音频模式：Android 上的播放器是应用级的，退出
        // 页面后继续播，外壳顶栏接着显示进度。
        await Navigator.of(context).push(
          MaterialPageRoute<void>(
            fullscreenDialog: true,
            builder: (_) => VideoPlayerPage.audio(
              store: store,
              file: f,
              url: preview.url,
              mime: preview.mime,
            ),
          ),
        );
        return;
      }
      if (preview.kind == 'image') {
        // 图片走全屏浮层（文件列表在 60% 黑遮罩后面），不再是对话框。
        await Navigator.of(context)
            .push(ImageViewerPage.route(store: store, file: f, info: preview));
        return;
      }
      await showDialog<void>(
        context: context,
        builder: (context) =>
            _PreviewDialog(store: store, file: f, info: preview),
      );
    } finally {
      // 请求失败、页面已卸载、窗口被关闭：都要放开这个路径，允许再次预览。
      _stopPreviewPolling(f.path);
      if (_previewOpening == f.path) _previewOpening = null;
      _openPreviews.remove(f.path);
      if (mounted) setState(() {});
    }
  }

  // --- 预览获取进度 -----------------------------------------------------

  void _startPreviewPolling(String path) {
    if (!store.hasApi) return;
    _previewPolls[path]?.cancel();
    _previewFetchPath = path;
    _previewPolls[path] = Timer.periodic(
      const Duration(milliseconds: 300),
      (_) => _pollPreviewProgress(path),
    );
    // 立刻先问一次，同时让横幅（不确定进度）马上出现。
    if (mounted) setState(() {});
    _pollPreviewProgress(path);
  }

  Future<void> _pollPreviewProgress(String path) async {
    if (!mounted || !_previewPolls.containsKey(path) || !store.hasApi) return;
    try {
      final p = await store.api.previewProgress(path);
      if (!mounted || !_previewPolls.containsKey(path)) return;
      setState(() => _previewProgresses[path] = p);
    } catch (_) {
      // 后端还没记录这次预览时返回零值或报错都无所谓，下一轮再问。
    }
  }

  void _stopPreviewPolling(String path) {
    final poll = _previewPolls.remove(path);
    poll?.cancel();
    final hadPoll = poll != null;
    final hadProgress = _previewProgresses.remove(path) != null;
    final wasFetching = _previewFetchPath == path;
    if (wasFetching) _previewFetchPath = null;
    if ((hadPoll || hadProgress || wasFetching) && mounted) setState(() {});
  }

  /// 列表区顶部的获取横幅：打开预览的请求还没回来时显示。
  Widget _previewBanner() {
    final path = _previewFetchPath;
    if (path == null || !store.hasApi) return const SizedBox.shrink();
    final p = _previewProgresses[path];
    return PreviewLoadingBanner(
      label: '正在打开预览',
      percent: p == null ? null : previewProgressFraction(p),
      done: p?.done ?? 0,
      total: p?.total ?? 0,
      speed: p?.speed ?? 0,
    );
  }

  // --- 长按：详细信息 + 操作 ------------------------------------------

  Future<void> _showDetails(BngFile f) async {
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (context) => _DetailsDialog(
        store: store,
        file: f,
        onPreview: () => _preview(f),
        onDownload: () => store.downloadPaths([f.path]),
        onShare: () => store.createShare([f.path]),
        onRename: () => _rename(f),
        onDelete: () => _delete([f]),
        onCopyPath: () async {
          await Clipboard.setData(ClipboardData(text: f.path));
          store.toast('已复制路径');
        },
        onOpenDir: f.isDir ? () => store.openDir(f.path) : null,
      ),
    );
  }

  Future<void> _rename(BngFile f) async {
    final name = await showBngPrompt(
      context,
      title: '重命名',
      initial: f.name,
      hint: '新名称',
    );
    if (name == null) return;
    await store.rename(f.path, name);
  }

  Future<void> _delete(List<BngFile> files) async {
    if (files.isEmpty) return;
    final ok = await showBngConfirm(
      context,
      title: '移到回收站？',
      message: files.length == 1 ? files.first.name : '已选 ${files.length} 项',
      confirm: '删除',
      danger: true,
    );
    if (!ok) return;
    await store.run(() async {
      await store.api.delete(files.map((e) => e.path).toList());
      await store.refreshListing();
    }, success: '已移到回收站');
  }

  Future<void> _newFolder() async {
    final name = await showBngPrompt(
      context,
      title: '新建文件夹',
      hint: '文件夹名称',
      label: '创建',
    );
    if (name == null) return;
    await store.mkdir(name);
  }

  Future<void> _upload() async {
    if (PlatformBridge.isAndroid) {
      final paths = await PlatformBridge.pickFiles();
      if (paths.isEmpty) return;
      await store.uploadPaths(paths);
    } else {
      final picked = await showLocalFilePicker(context, store);
      if (picked.isEmpty) return;
      await store.uploadPaths(picked);
    }
  }

  Future<void> _uploadFolder() async {
    final path = await showLocalDirPicker(context, store, title: '选择要上传的文件夹');
    if (path == null) return;
    await store.uploadPaths([path]);
  }

  // --- 快捷键（桌面端） -----------------------------------------------

  bool get _ctrl => HardwareKeyboard.instance.isControlPressed;
  bool get _meta => HardwareKeyboard.instance.isMetaPressed;
  bool get _mod => _ctrl || _meta;
  bool get _shift => HardwareKeyboard.instance.isShiftPressed;

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    if (!_desktop) return KeyEventResult.ignored;
    final key = event.logicalKey;

    if (key == LogicalKeyboardKey.escape) {
      if (_searchOpen) {
        _search.clear();
        store.clearSearch();
        setState(() => _searchOpen = false);
      } else if (store.selection.isNotEmpty) {
        store.clearSelection();
      }
      return KeyEventResult.handled;
    }
    // 搜索框有焦点时，除了 Esc 之外的键留给输入法。
    if (_searchOpen) return KeyEventResult.ignored;

    if (_mod && key == LogicalKeyboardKey.keyZ) {
      store.undo();
      return KeyEventResult.handled;
    }
    if (_mod && key == LogicalKeyboardKey.keyA) {
      store.selectAll();
      return KeyEventResult.handled;
    }
    if (_mod && _shift && key == LogicalKeyboardKey.keyC) {
      final paths = store.selectedPaths;
      if (paths.isNotEmpty) {
        Clipboard.setData(ClipboardData(text: paths.join('\n')));
        store.toast('已复制路径');
      }
      return KeyEventResult.handled;
    }
    if (_mod && key == LogicalKeyboardKey.keyC) {
      final paths = store.selectedPaths;
      if (paths.isNotEmpty) store.putClipboard(paths, cut: false);
      return KeyEventResult.handled;
    }
    if (_mod && key == LogicalKeyboardKey.keyX) {
      final paths = store.selectedPaths;
      if (paths.isNotEmpty) store.putClipboard(paths, cut: true);
      return KeyEventResult.handled;
    }
    if (_mod && key == LogicalKeyboardKey.keyV) {
      store.pasteClipboard(store.listing.dir);
      return KeyEventResult.handled;
    }
    if (_mod && _shift && key == LogicalKeyboardKey.keyV) {
      _openClipboardShare();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.f5 ||
        (_mod && key == LogicalKeyboardKey.keyR)) {
      store.refreshListing();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.delete ||
        key == LogicalKeyboardKey.backspace) {
      final files = store.selectedFiles;
      if (files.isNotEmpty) _delete(files);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.f2) {
      final files = store.selectedFiles;
      if (files.length == 1) _rename(files.first);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.enter) {
      final files = store.selectedFiles;
      if (files.length == 1) _open(files.first);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.space) {
      final files = store.selectedFiles;
      if (files.length == 1 && !files.first.isDir) _preview(files.first);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp &&
        (HardwareKeyboard.instance.isAltPressed || _mod)) {
      _goUp();
      return KeyEventResult.handled;
    }
    if (_mod && key == LogicalKeyboardKey.keyD) {
      store.downloadSelected();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  Future<void> _goUp() async {
    final dir = store.listing.dir;
    final parent = dir.substring(0, dir.lastIndexOf('/'));
    await store.openDir(parent.isEmpty ? '/' : parent);
  }

  // --- 拖拽框选 -------------------------------------------------------

  void _marqueeDown(PointerDownEvent e, int fileCount) {
    // 行号换算统一走 _rowAt（含顶部留白）：不在任何一行上才算空白处。
    _marqueeCandidate = _rowAt(e.localPosition.dy, fileCount) == null;
    _marqueeBase = _shift || _mod ? Set.of(store.selection) : <String>{};
    _marqueeStart = e.localPosition;
    _marqueeNow = e.localPosition;
    _marqueeActive = false;
  }

  void _marqueeMove(PointerMoveEvent e, List<BngFile> files) {
    if (!_marqueeCandidate || _marqueeStart == null) return;
    _marqueeNow = e.localPosition;
    final start = _marqueeStart!;
    final moved = (e.localPosition - start).distance;
    if (!_marqueeActive && moved < 6) return;
    setState(() => _marqueeActive = true);
    _applyMarquee(files);
  }

  void _applyMarquee(List<BngFile> files) {
    final rect = _marqueeRect();
    final next = Set<String>.of(_marqueeBase);
    for (var i = 0; i < files.length; i++) {
      final top = BngSpace.xs + i * _rowExtent - _scrollOffset;
      final row = Rect.fromLTWH(0, top, 1e6, _rowExtent);
      if (rect.overlaps(row)) next.add(files[i].path);
    }
    store.setSelection(next);
  }

  Rect _marqueeRect() {
    final a = _marqueeStart ?? Offset.zero;
    final b = _marqueeNow ?? a;
    return Rect.fromPoints(a, b);
  }

  void _marqueeUp(List<BngFile> files) {
    if (_marqueeActive) {
      _applyMarquee(files);
    } else if (_marqueeCandidate && !_shift && !_mod) {
      store.clearSelection();
    }
    _marqueeCandidate = false;
    _marqueeActive = false;
    _marqueeStart = null;
    _marqueeNow = null;
    if (mounted) setState(() {});
  }

  // --- 按住 0.5 秒框选、1 秒弹菜单：多选 --------------------------------
  //
  // 列表行上的手势对齐 DragSelectRecyclerView 的两个阶段：
  //   · 按住 0.5 秒进入"框选待命"（只给一下震动提示，界面上什么都不变）；
  //     竖向滑过 8 就进入滑动框选：锚点行立即选中，手指滑到哪一行，就从
  //     锚点连成一段区间；贴着上下边缘时会自动滚动，一直选到列表尽头；
  //   · 从按下算起满 1 秒还没滑，直接弹出该条目的操作菜单（不等松手），
  //     随后结束按住状态，抬手/移动都不再重复触发；
  //   · 0.5～1 秒之间没滑就松手，只当"激活了框选又放弃"：保持原选中项
  //     不变、不弹菜单（操作菜单已经归 1 秒那条路）。
  // 框选期间选择条必须等松手后再出现：它插进布局会把列表往下挤一截，
  // 手指底下那一行跟着变，选中的区间就跟着错位了。
  //
  // 快速点按/滑动不受影响：识别器在手指移动超过 touch slop 时自己退出竞争，
  // 由列表的滚动识别器接管；按下点不在行上时识别器根本不参与竞争。

  double get _scrollPx => _scroll.hasClients ? _scroll.offset : _scrollOffset;

  /// 全局坐标换算成列表坐标（Stack 与 Listener、行高换算用同一坐标系）。
  double? _localListY(Offset global) {
    final box = _stackKey.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return null;
    return box.globalToLocal(global).dy;
  }

  /// 列表坐标 -> 行号（顶部留白 BngSpace.xs，行高 68）；不在任何一行上返回 null。
  int? _rowAt(double localY, int count) {
    if (count <= 0) return null;
    final i = ((localY + _scrollPx - BngSpace.xs) / _rowExtent).floor();
    return i < 0 || i >= count ? null : i;
  }

  /// 同上，但手指滑到列表外（底部留白、边缘之外）时贴到最近的一行。
  int _clampedRow(double localY, int count) =>
      ((localY + _scrollPx - BngSpace.xs) / _rowExtent)
          .floor()
          .clamp(0, count - 1)
          .toInt();

  /// 按下点是否落在某一行上。
  bool _overRow(Offset global) {
    final y = _localListY(global);
    return y != null && _rowAt(y, store.visibleFiles.length) != null;
  }

  void _onHoldStart(LongPressStartDetails d) {
    final files = store.visibleFiles;
    final y = _localListY(d.globalPosition);
    final i = y == null ? null : _rowAt(y, files.length);
    if (i == null) return;
    _heldFile = files[i];
    _dragAnchor = i;
    _dragBase = Set<String>.of(store.selection);
    _dragLocalY = y!;
    _holdActive = true;
    _dragSelect = false;
    _holdRecognizer?.resetVelocity();
    _lastMoveSeen = _holdRecognizer?.moveCount ?? 0;
    // 震动只是提示"可以上下滑框选、也可以继续按住等操作菜单"，失败（比如测试
    // 环境没有平台实现）不影响手势本身。
    HapticFeedback.mediumImpact().ignore();
    // 长按成立（约 0.5 秒）之后再等 [_holdMenuDelay]，从按下算起约 1 秒；
    // 这期间上下滑过 [_holdDragSlop] 就取消它、转入框选。
    _detailsTimer?.cancel();
    _detailsTimer = Timer(_holdMenuDelay, _openHeldDetails);
  }

  /// 长按满 1 秒还没开始滑动：直接打开该条目的操作菜单，不用等松手。
  /// 打开前先结束按住状态，之后手指的移动/抬起都不会重复触发（也不会再
  /// 因为松手弹一次菜单）。
  void _openHeldDetails() {
    _detailsTimer = null;
    final held = _heldFile;
    if (!_holdActive || !mounted || _dragSelect || held == null) return;
    _endHold();
    _showDetails(held);
  }

  void _onHoldMove(LongPressMoveUpdateDetails d) {
    if (!_holdActive || !mounted) return;
    final y = _localListY(d.globalPosition);
    if (y == null) return;
    _dragLocalY = y;
    if (!_dragSelect) {
      // 只横向滑或没动：仍只是"框选待命"，等 1 秒到点弹操作菜单。
      // 阈值从"长按成立那一刻"算起，按下到成立之间允许的 touch slop 不算。
      final drift =
          d.offsetFromOrigin.dy - (_holdRecognizer?.acceptDriftY ?? 0);
      if (drift.abs() < _holdDragSlop) return;
      // 真的开始框选了：操作菜单那条路取消，松手只保留选择。
      _detailsTimer?.cancel();
      _detailsTimer = null;
      setState(() => _dragSelect = true);
      _startEdgeScroll();
    }
    _selectRange();
  }

  /// 选择 = 开始框选时的快照 ∪ 锚点到当前行的连续区间（锚点固定，可双向长）。
  void _selectRange() {
    final files = store.visibleFiles;
    final anchor = _dragAnchor;
    if (anchor == null || files.isEmpty) return;
    final a = anchor.clamp(0, files.length - 1).toInt();
    final b = _clampedRow(_dragLocalY, files.length);
    final lo = a <= b ? a : b;
    final hi = a <= b ? b : a;
    final next = Set<String>.of(_dragBase);
    for (var i = lo; i <= hi; i++) {
      next.add(files[i].path);
    }
    store.setSelection(next);
  }

  void _startEdgeScroll() {
    _edgeTimer?.cancel();
    _edgeSpeed = 0;
    _edgeTimer = Timer.periodic(
      const Duration(milliseconds: 16),
      (_) => _edgeScrollTick(),
    );
  }

  /// 手指贴着上下边缘时持续滚动，并把新滚到手指下面的行并入选择。
  /// 滚多快 = 离边缘多近 × 手指现在滑多快（手指停住就按 0.5 倍基线继续滚）。
  void _edgeScrollTick() {
    if (!_dragSelect || !mounted) {
      _edgeTimer?.cancel();
      _edgeTimer = null;
      return;
    }
    // 框选途中列表被换成 loading/空状态：ListView 和识别器一起没了，
    // 不会再回调 End/Cancel，这里自己收尾，否则定时器一直跑、选择条不出现。
    final box = _stackKey.currentContext?.findRenderObject();
    if (!_scroll.hasClients || box is! RenderBox || !box.hasSize) {
      _endHold();
      return;
    }
    // 这一帧有没有新的移动事件：有就用手速度，没有就当手指停住了。
    var fingerSpeed = 0.0;
    final rec = _holdRecognizer;
    if (rec != null) {
      if (rec.moveCount != _lastMoveSeen) fingerSpeed = rec.velocityY;
      _lastMoveSeen = rec.moveCount;
    }
    final step = _edgeStep(_dragLocalY, box.size.height, fingerSpeed);
    if (step == 0) return;
    final pos = _scroll.position;
    final target = (_scroll.offset + step)
        .clamp(pos.minScrollExtent, pos.maxScrollExtent)
        .toDouble();
    if ((target - _scroll.offset).abs() < 0.5) return;
    _scroll.jumpTo(target);
    _scrollOffset = target;
    _selectRange();
  }

  /// 每帧的滚动位移（带符号，负=向上滚）。
  ///
  /// 两个系数相乘：靠近边缘的程度（进入 48 以内从 0 涨到 1，滑到列表外就是 1），
  /// 以及手指竖向速度（|v|/1200，钳在 0.5～2.5：快滑更快、慢滑更慢、停住最慢）。
  /// 再让实际速度每帧朝目标速度靠 1/4，于是有"加速/减速"的过渡而不是瞬间跳变。
  double _edgeStep(double localY, double height, double velocityY) {
    final bool up = localY < _holdDragEdge;
    final bool down = localY > height - _holdDragEdge;
    if (!up && !down) {
      _edgeSpeed = 0;
      return 0;
    }
    final over = up
        ? _holdDragEdge - localY
        : localY - (height - _holdDragEdge);
    final ramp = (over / _holdDragEdge).clamp(0.0, 1.0).toDouble();
    final gain = (0.5 + velocityY.abs() / 1200).clamp(0.5, 2.5).toDouble();
    var target = ramp * gain * _holdDragEdgeMax;
    if (target < 1) target = 1;
    if (target > _holdDragMaxStep) target = _holdDragMaxStep;
    _edgeSpeed += (target - _edgeSpeed) * 0.25;
    if (_edgeSpeed < 1) _edgeSpeed = 1;
    return up ? -_edgeSpeed : _edgeSpeed;
  }

  void _onHoldEnd(LongPressEndDetails d) {
    // 松手时的三种情况：
    // - 已经滑过（_dragSelect）：框选结束，选择保留、选择条出现，不弹菜单；
    // - 1 秒到点：菜单已经由 _openHeldDetails 弹出并清掉了按住状态，这里收尾；
    // - 0.5～1 秒之间没滑就松手：只是"激活了框选又放弃"，按
    //   DragSelectRecyclerView 的语义保持原选中项不变、不弹菜单——操作菜单
    //   已经归 1 秒那条路，松手再弹会变成两个入口、还会误伤"点一下想取消"。
    _endHold();
  }

  /// 结束按住/框选状态；框选过的话补一次 setState，让延后的选择条出现。
  void _endHold() {
    _edgeTimer?.cancel();
    _edgeTimer = null;
    _detailsTimer?.cancel();
    _detailsTimer = null;
    final wasDrag = _dragSelect;
    _edgeSpeed = 0;
    _holdActive = false;
    _dragSelect = false;
    _dragAnchor = null;
    _dragBase = {};
    _heldFile = null;
    if (wasDrag && mounted) setState(() {});
  }

  // --- 界面 -----------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.of(context).size.width >= 820;
    return Focus(
      focusNode: _focus,
      onKeyEvent: _onKey,
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onTap: _desktop ? () => _focus.requestFocus() : null,
        child: Column(
          children: [
            _header(wide),
            _UploadStrip(store: store, dir: store.listing.dir),
            // 框选期间先不显示选择条：它插进来会把列表往下挤，手指下面的行
            // 跟着变，选中的区间就错位了。松手后 _dragSelect 归 false，正常显示。
            // 反过来，开始框选时本来就有选择条（_dragBase 非空）就不能藏：
            // 藏掉一样会让列表跳一截。
            if (store.selection.isNotEmpty &&
                (!_dragSelect || _dragBase.isNotEmpty))
              SelectionBar(
                store: store,
                count: store.selection.length,
                children: [
                  BngIconButton(
                    Icons.download_rounded,
                    tooltip: '下载',
                    onPressed: store.downloadSelected,
                  ),
                  BngIconButton(
                    Icons.drive_file_move_rounded,
                    tooltip: '移动到…',
                    onPressed: _pickMove,
                  ),
                  BngIconButton(
                    Icons.copy_rounded,
                    tooltip: '复制到…',
                    onPressed: _pickCopy,
                  ),
                  BngIconButton(
                    Icons.share_rounded,
                    tooltip: '分享',
                    onPressed: () async {
                      final paths = store.selectedPaths;
                      await store.createShare(paths);
                    },
                  ),
                  BngIconButton(
                    Icons.select_all_rounded,
                    tooltip: '全选',
                    onPressed: store.selectAll,
                  ),
                  BngIconButton(
                    Icons.delete_outline_rounded,
                    tooltip: '删除',
                    color: c.danger,
                    onPressed: () => _delete(store.selectedFiles),
                  ),
                ],
              ),
            Expanded(
              child: Stack(
                children: [
                  Positioned.fill(child: _body(wide)),
                  if (_previewFetchPath != null && store.hasApi)
                    Positioned(
                      left: BngSpace.md,
                      right: BngSpace.md,
                      top: BngSpace.sm,
                      child: IgnorePointer(
                        child: Center(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 560),
                            child: _previewBanner(),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _header(bool wide) {
    return Padding(
      padding: EdgeInsets.fromLTRB(
        wide ? BngSpace.lg : BngSpace.md,
        wide ? BngSpace.lg : BngSpace.md,
        BngSpace.md,
        0,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              if (store.listing.dir != '/' && store.searchQuery.isEmpty)
                Padding(
                  padding: const EdgeInsets.only(right: 4),
                  child: BngIconButton(
                    Icons.arrow_back_rounded,
                    tooltip: '返回上一级',
                    onPressed: _goUp,
                  ),
                ),
              Expanded(
                child: Text(
                  _titleForDir(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: (wide ? BngType.display : BngType.title).copyWith(
                    color: c.text,
                  ),
                ),
              ),
              if (!wide)
                BngIconButton(
                  Icons.search_rounded,
                  tooltip: '搜索',
                  selected: _searchOpen,
                  onPressed: () => setState(() => _searchOpen = !_searchOpen),
                ),
            ],
          ),
          const SizedBox(height: BngSpace.sm),
          _actionRow(wide),
          if (_searchOpen) _searchField(),
          _breadcrumb(),
          _searchStatusLine(),
        ],
      ),
    );
  }

  String _titleForDir() {
    if (store.searchQuery.isNotEmpty) return '搜索「${store.searchQuery}」';
    final dir = store.listing.dir;
    if (dir == '/') return '我的网盘';
    final parts = dir.split('/').where((e) => e.isNotEmpty).toList();
    return parts.isEmpty ? '我的网盘' : parts.last;
  }

  /// Phones scroll the tool buttons sideways while 新建 / 上传 stays pinned at the
  /// row's end: it is the primary action, and a pill scrolled out of view left a
  /// stray blue sliver at the screen's edge.
  Widget _actionRow(bool wide) {
    return Row(
      children: [
        Expanded(child: _toolRow(wide)),
        const SizedBox(width: 8),
        _addButton(),
      ],
    );
  }

  Widget _toolRow(bool wide) {
    return SizedBox(
      height: 42,
      child: ListView(
        scrollDirection: Axis.horizontal,
        children: [
          _sortButton(),
          const SizedBox(width: 6),
          BngIconButton(
            store.gridView ? Icons.view_list_rounded : Icons.grid_view_rounded,
            tooltip: store.gridView ? '列表视图' : '网格视图',
            onPressed: () => store.setGridView(!store.gridView),
          ),
          const SizedBox(width: 6),
          BngIconButton(
            Icons.refresh_rounded,
            tooltip: '刷新',
            onPressed: store.refreshListing,
          ),
          if (wide) ...[
            const SizedBox(width: 6),
            BngIconButton(
              Icons.search_rounded,
              tooltip: '搜索',
              selected: _searchOpen,
              onPressed: () => setState(() => _searchOpen = !_searchOpen),
            ),
          ],
          const SizedBox(width: 6),
          if (!_desktop)
            BngIconButton(
              Icons.widgets_rounded,
              tooltip: '更多（分享 / 回收站 / 离线下载）',
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => Scaffold(
                    backgroundColor: c.background,
                    body: SafeArea(child: MoreScreen(store: store)),
                  ),
                ),
              ),
            ),
          if (!_desktop) const SizedBox(width: 6),
          BngIconButton(
            Icons.checklist_rounded,
            tooltip: _selectionMode ? '退出多选' : '多选',
            selected: _selectionMode,
            onPressed: () {
              setState(() => _selectionMode = !_selectionMode);
              if (!_selectionMode) store.clearSelection();
            },
          ),
          if (!_desktop) const SizedBox(width: 0),
          BngIconButton(
            Icons.undo_rounded,
            tooltip: store.undoDepth > 0 ? '撤销「${store.undoLabel}」' : '撤销',
            onPressed: store.undoDepth > 0 ? store.undo : null,
          ),
          const SizedBox(width: 6),
          BngIconButton(
            Icons.link_rounded,
            tooltip: '打开剪贴板里的分享链接',
            onPressed: _openClipboardShare,
          ),
        ],
      ),
    );
  }

  /// 读剪贴板里的分享链接并打开（只有用户明确点按钮/按键时才读，与桌面版一致）。
  Future<void> _openClipboardShare() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text ?? '';
    String link = '';
    final m = RegExp(r'https?://pan\.baidu\.com/s/[A-Za-z0-9_\-]+')
        .firstMatch(text);
    if (m != null) link = m.group(0)!;
    if (!mounted) return;
    if (link.isEmpty) {
      store.toast('剪贴板里没有百度网盘分享链接', 'warning');
      return;
    }
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ShareOpenPage(store: store, initialLink: link),
      ),
    );
  }

  Widget _breadcrumb() {
    return Padding(
      padding: const EdgeInsets.only(top: BngSpace.sm, bottom: BngSpace.sm),
      child: SizedBox(
        height: 34,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          itemCount: _crumbs.length,
          separatorBuilder: (_, __) =>
              Icon(Icons.chevron_right_rounded, size: 16, color: c.muted),
          itemBuilder: (context, i) {
            final path = _crumbs[i];
            final label = i == 0
                ? '我的网盘'
                : path.split('/').where((e) => e.isNotEmpty).last;
            final selected = i == _crumbs.length - 1;
            return GestureDetector(
              onTap: () => store.openDir(path),
              child: Container(
                alignment: Alignment.center,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                decoration: BoxDecoration(
                  color: selected
                      ? c.accent.withValues(alpha: 0.16)
                      : c.surfaceHigh,
                  borderRadius: BorderRadius.circular(BngSpace.radiusPill),
                ),
                child: Text(
                  label,
                  style: BngType.small.copyWith(
                    color: selected ? c.accent : c.muted,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  /// 搜索时的一行缓存/搜索状态。
  ///
  /// 高度固定（含 40dp 的刷新按钮命中区），store 通知引起的重建不会让下面
  /// 的列表上下跳；建索引期间按钮保留但禁用，卡住时仍能通过它重试。
  Widget _searchStatusLine() {
    if (store.searchQuery.isEmpty) return const SizedBox.shrink();
    final fromCache = store.searchSource == 'cache';
    final indexing = store.searchIndexing;
    final failed = store.searchFailed;
    final searching = store.searching;
    var text = '网盘搜索';
    if (failed) {
      text = '搜索失败';
    } else if (searching) {
      text = '正在搜索…';
    } else if (fromCache) {
      text = '本地缓存 · 已缓存 ${store.indexedFiles} 个文件';
      if (store.searchStale) text += ' · 可能不是最新';
      if (indexing) text += ' · 正在建立本地目录缓存…';
    } else if (indexing) {
      text = '正在建立本地目录缓存…';
    }
    final busy = indexing || searching;
    return SizedBox(
      height: 40,
      child: Row(
        children: [
          const SizedBox(width: 2),
          if (busy)
            const SizedBox(
              width: 12,
              height: 12,
              child: CircularProgressIndicator(
                strokeWidth: 1.5,
                color: Colors.grey,
              ),
            )
          else if (failed)
            Icon(Icons.error_outline_rounded, size: 14, color: c.danger)
          else
            Icon(
              fromCache ? Icons.bolt_rounded : Icons.cloud_outlined,
              size: 14,
              color: c.muted,
            ),
          const SizedBox(width: 5),
          Expanded(
            child: Text(
              text,
              key: const ValueKey('search-cache-status'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: BngType.tiny.copyWith(color: failed ? c.danger : c.muted),
            ),
          ),
          Tooltip(
            message: '刷新本地索引',
            child: InkResponse(
              radius: 20,
              // 建索引期间图标压暗表示"忙"，但仍可点击重建：后端/SSE 漏掉
              // index 事件时，searchIndexing 可能一直卡在 true，这个入口是
              // 用户唯一能把它恢复回来的地方，所以不做成不可点。
              onTap: () => store.refreshIndex(),
              child: SizedBox(
                width: 40,
                height: 40,
                child: Center(
                  child: Icon(
                    Icons.refresh_rounded,
                    size: 16,
                    color: indexing ? c.muted.withValues(alpha: 0.55) : c.muted,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _searchField() {
    return Padding(
      padding: const EdgeInsets.only(top: BngSpace.sm, bottom: BngSpace.xs),
      child: Row(
        children: [
          Expanded(
            child: TextField(
              controller: _search,
              autofocus: true,
              style: BngType.body.copyWith(color: c.text),
              decoration: InputDecoration(
                hintText: '搜索文件名',
                hintStyle: BngType.body.copyWith(color: c.muted),
                prefixIcon: Icon(
                  Icons.search_rounded,
                  color: c.muted,
                  size: 20,
                ),
                suffixIcon: IconButton(
                  icon: Icon(Icons.close_rounded, color: c.muted, size: 18),
                  onPressed: () {
                    _search.clear();
                    store.clearSearch();
                  },
                ),
                filled: true,
                fillColor: c.surfaceHigh,
                contentPadding: const EdgeInsets.symmetric(vertical: 10),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(BngSpace.radiusPill),
                  borderSide: BorderSide.none,
                ),
              ),
              onSubmitted: (q) {
                if (q.trim().isEmpty) {
                  store.clearSearch();
                } else {
                  store.search(q.trim(), wholeDisk: _searchWholeDisk);
                }
              },
            ),
          ),
          const SizedBox(width: BngSpace.sm),
          BngSegmented(
            labels: const ['当前文件夹', '全盘'],
            index: _searchWholeDisk ? 1 : 0,
            compact: true,
            onChanged: (i) {
              setState(() => _searchWholeDisk = i == 1);
              if (_search.text.trim().isNotEmpty) {
                store.search(_search.text.trim(), wholeDisk: i == 1);
              }
            },
          ),
        ],
      ),
    );
  }

  Widget _sortButton() {
    return PopupMenuButton<String>(
      tooltip: '排序',
      color: c.surfaceHigh,
      onSelected: (v) {
        final parts = v.split(':');
        store.setSort(parts[0], desc: parts.length > 1);
      },
      itemBuilder: (context) => [
        _sortItem('name', false, '名称 ↑'),
        _sortItem('name', true, '名称 ↓'),
        _sortItem('time', false, '时间 ↑'),
        _sortItem('time', true, '时间 ↓'),
        _sortItem('size', false, '大小 ↑'),
        _sortItem('size', true, '大小 ↓'),
      ],
      child: Material(
        color: c.surfaceHigh,
        shape: const CircleBorder(),
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Icon(Icons.sort_rounded, size: 19, color: c.muted),
        ),
      ),
    );
  }

  PopupMenuItem<String> _sortItem(String by, bool desc, String label) {
    final selected = store.sortBy == by && store.sortDesc == desc;
    return PopupMenuItem<String>(
      value: '$by:${desc ? 1 : 0}',
      child: Row(
        children: [
          SizedBox(
            width: 20,
            child: selected
                ? Icon(Icons.check_rounded, size: 16, color: c.accent)
                : null,
          ),
          Text(label),
        ],
      ),
    );
  }

  Widget _addButton() {
    return PopupMenuButton<String>(
      tooltip: '新建与上传',
      color: c.surfaceHigh,
      onSelected: (v) {
        switch (v) {
          case 'folder':
            _newFolder();
          case 'upload':
            _upload();
          case 'uploadFolder':
            _uploadFolder();
        }
      },
      itemBuilder: (context) => const [
        PopupMenuItem(
          value: 'folder',
          child: ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.create_new_folder_rounded),
            title: Text('新建文件夹'),
          ),
        ),
        PopupMenuItem(
          value: 'upload',
          child: ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.upload_file_rounded),
            title: Text('上传文件'),
          ),
        ),
        PopupMenuItem(
          value: 'uploadFolder',
          child: ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.drive_folder_upload_rounded),
            title: Text('上传文件夹'),
          ),
        ),
      ],
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
        decoration: BoxDecoration(
          color: c.accent,
          borderRadius: BorderRadius.circular(BngSpace.radiusPill),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.add_rounded, size: 18, color: c.onAccent),
            const SizedBox(width: 4),
            Text(
              '新建 / 上传',
              style: BngType.small.copyWith(
                color: c.onAccent,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _body(bool wide) {
    if (store.listLoading && store.visibleFiles.isEmpty) {
      return const BngLoading(label: '正在读取目录…');
    }
    final files = store.visibleFiles;
    if (files.isEmpty) {
      if (store.searchQuery.isNotEmpty) {
        if (store.searching) {
          return const BngLoading(label: '正在搜索…');
        }
        if (store.searchFailed) {
          return const BngEmptyState(
            icon: Icons.cloud_off_rounded,
            title: '搜索失败',
            subtitle: '请检查网络连接后重试',
          );
        }
        return BngEmptyState(
          icon: Icons.search_off_rounded,
          title: '没有找到「${store.searchQuery}」',
          subtitle: store.searchMore ? '结果太多，只列出了一部分' : null,
        );
      }
      return BngEmptyState(
        icon: Icons.folder_open_rounded,
        title: '这里还空着',
        subtitle: '上传文件，或新建一个文件夹',
        action: BngButton(
          '上传文件',
          icon: Icons.upload_file_rounded,
          onPressed: _upload,
        ),
      );
    }
    Widget content;
    if (store.gridView) {
      content = RefreshIndicator(
        color: c.accent,
        onRefresh: store.refreshListing,
        child: GridView.builder(
          padding: const EdgeInsets.fromLTRB(
            BngSpace.lg,
            BngSpace.sm,
            BngSpace.lg,
            140,
          ),
          gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
            maxCrossAxisExtent: 150,
            mainAxisExtent: 150,
            crossAxisSpacing: 10,
            mainAxisSpacing: 10,
          ),
          itemCount: files.length,
          itemBuilder: (context, i) => FileTile(
            file: files[i],
            selected: store.selection.contains(files[i].path),
            onTap: () => _onRowTap(files[i]),
            onDoubleTap: _desktop ? () => _onRowDoubleTap(files[i]) : null,
            onLongPress: () => _showDetails(files[i]),
          ),
        ),
      );
    } else {
      content = _listView(files);
    }
    if (store.searchQuery.isNotEmpty && store.searchMore) {
      return Column(
        children: [
          Expanded(child: content),
          const _SearchMoreFooter(),
        ],
      );
    }
    return content;
  }

  Widget _listView(List<BngFile> files) {
    return RefreshIndicator(
      color: c.accent,
      onRefresh: store.refreshListing,
      child: RawGestureDetector(
        // 语义动作只在行上提供（见 itemBuilder 的 Semantics）：否则这里会挂一个
        // 覆盖整个列表的长按动作，TalkBack 长按会按几何中心开中间那一行的详情。
        excludeFromSemantics: true,
        gestures: <Type, GestureRecognizerFactory>{
          _HoldDragRecognizer:
              GestureRecognizerFactoryWithHandlers<_HoldDragRecognizer>(
                () => _holdRecognizer = _HoldDragRecognizer(
                  // 0.5 秒进入框选待命；再 0.5 秒（从按下算起共 1 秒）由
                  // _detailsTimer 打开操作菜单，见 _onHoldStart。
                  duration: _holdActivate,
                  allowedButtonsFilter: (buttons) => buttons == kPrimaryButton,
                  overRow: _overRow,
                ),
                (r) {
                  _holdRecognizer = r;
                  r
                    ..onLongPressStart = _onHoldStart
                    ..onLongPressMoveUpdate = _onHoldMove
                    ..onLongPressEnd = _onHoldEnd
                    ..onLongPressCancel = _endHold;
                },
              ),
        },
        child: Listener(
          onPointerDown: (e) => _marqueeDown(e, files.length),
          onPointerMove: (e) => _marqueeMove(e, files),
          onPointerUp: (_) => _marqueeUp(files),
          onPointerCancel: (e) {
            _marqueeUp(files);
            // 长按识别器在已赢得竞争后被取消时不再回调，这里兜底收尾；
            // 只认主指针，别让第二根手指/手掌的 cancel 结束正在进行的框选。
            if (e.pointer == _holdRecognizer?.primaryPointer) _endHold();
          },
          child: NotificationListener<ScrollNotification>(
            onNotification: (n) {
              _scrollOffset = n.metrics.pixels;
              return false;
            },
            child: Stack(
              key: _stackKey,
              children: [
                ListView.builder(
                  controller: _scroll,
                  physics: _marqueeActive || _dragSelect
                      ? const NeverScrollableScrollPhysics()
                      : const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.fromLTRB(
                    BngSpace.sm,
                    BngSpace.xs,
                    BngSpace.sm,
                    140,
                  ),
                  itemExtent: _rowExtent,
                  itemCount: files.length,
                  itemBuilder: (context, i) => Semantics(
                    // 行原有的长按菜单在无障碍里还要有：补一个语义动作，
                    // 不恢复 500 ms 的手势（列表上 0.5 秒按住是框选门限，
                    // 操作菜单要按住 1 秒）。
                    onLongPress: () => _showDetails(files[i]),
                    child: FileRow(
                      file: files[i],
                      selected: store.selection.contains(files[i].path),
                      store: store,
                      selectionMode:
                          _selectionMode || store.selection.isNotEmpty,
                      onTap: () => _onRowTap(files[i]),
                      onDoubleTap: _desktop
                          ? () => _onRowDoubleTap(files[i])
                          : null,
                    ),
                  ),
                ),
                if (_marqueeActive && _marqueeStart != null)
                  Positioned.fromRect(
                    rect: _marqueeRect(),
                    child: IgnorePointer(
                      child: Container(
                        decoration: BoxDecoration(
                          color: c.accent.withValues(alpha: 0.12),
                          border: Border.all(color: c.accent, width: 1),
                          borderRadius: BorderRadius.circular(6),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _pickMove() async {
    final dir = await showNetdiskDirPicker(
      context,
      store,
      initial: store.listing.dir,
      title: '移动到哪里',
    );
    if (dir == null) return;
    await store.moveTo(dir);
  }

  Future<void> _pickCopy() async {
    final dir = await showNetdiskDirPicker(
      context,
      store,
      initial: store.listing.dir,
      title: '复制到哪里',
    );
    if (dir == null) return;
    await store.copyTo(dir);
  }
}

/// 长按/详情：完整信息 + 常用操作；信息过长时整行换行显示。
class _DetailsDialog extends StatelessWidget {
  const _DetailsDialog({
    required this.store,
    required this.file,
    required this.onPreview,
    required this.onDownload,
    required this.onShare,
    required this.onRename,
    required this.onDelete,
    required this.onCopyPath,
    this.onOpenDir,
  });

  final AppStore store;
  final BngFile file;
  final VoidCallback onPreview;
  final VoidCallback onDownload;
  final VoidCallback onShare;
  final VoidCallback onRename;
  final VoidCallback onDelete;
  final VoidCallback onCopyPath;
  final VoidCallback? onOpenDir;

  @override
  Widget build(BuildContext context) {
    final actions = <Widget>[
      if (file.isDir && onOpenDir != null)
        _action(context, Icons.folder_open_rounded, '打开', onOpenDir!),
      if (!file.isDir)
        _action(context, Icons.visibility_rounded, '预览', onPreview),
      if (!file.isDir)
        _action(context, Icons.download_rounded, '下载', onDownload),
      _action(context, Icons.share_rounded, '分享', onShare),
      _action(
        context,
        Icons.drive_file_rename_outline_rounded,
        '重命名',
        onRename,
      ),
      _action(context, Icons.link_rounded, '复制路径', onCopyPath),
      _action(
        context,
        Icons.delete_outline_rounded,
        '删除',
        onDelete,
        danger: true,
      ),
    ];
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
                const SizedBox(height: BngSpace.lg),
                Wrap(spacing: 8, runSpacing: 8, children: actions),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _action(
    BuildContext context,
    IconData icon,
    String label,
    VoidCallback onPressed, {
    bool danger = false,
  }) {
    return BngButton(
      label,
      icon: icon,
      filled: false,
      danger: danger,
      onPressed: () {
        Navigator.of(context).pop();
        onPressed();
      },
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

/// 图片/文本预览。
class _PreviewDialog extends StatelessWidget {
  const _PreviewDialog({
    required this.store,
    required this.file,
    required this.info,
  });

  final AppStore store;
  final BngFile file;
  final PreviewInfo info;

  @override
  Widget build(BuildContext context) {
    Widget body;
    switch (info.kind) {
      case 'image':
        body = InteractiveViewer(
          maxScale: 5,
          child: Image.network(
            info.url,
            fit: BoxFit.contain,
            loadingBuilder: (context, child, p) => p == null
                ? child
                : const SizedBox(
                    height: 260,
                    child: BngLoading(label: '正在载入图片…'),
                  ),
            errorBuilder: (_, __, ___) => const BngEmptyState(
              icon: Icons.broken_image_rounded,
              title: '图片载入失败',
            ),
          ),
        );
      case 'text':
        body = info.tooLarge
            ? BngEmptyState(
                icon: Icons.description_rounded,
                title: '文件太大，无法在应用内预览',
                subtitle: '可以先下载到本机',
                action: BngButton(
                  '下载',
                  icon: Icons.download_rounded,
                  onPressed: () {
                    store.downloadPaths([file.path]);
                    Navigator.of(context).pop();
                  },
                ),
              )
            : SingleChildScrollView(
                child: SelectableText(
                  info.text,
                  style: BngType.mono.copyWith(color: c.text),
                ),
              );
      default:
        body = BngEmptyState(
          icon: fileIcon(file),
          title: '这种文件不能预览',
          subtitle: '可以先下载到本机再打开',
          action: BngButton(
            '下载',
            icon: Icons.download_rounded,
            onPressed: () {
              store.downloadPaths([file.path]);
              Navigator.of(context).pop();
            },
          ),
        );
    }
    return Dialog(
      insetPadding: const EdgeInsets.all(24),
      backgroundColor: c.surfaceHigh,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(BngSpace.radiusXl),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 860, maxHeight: 700),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 12, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      file.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: BngType.bodyStrong.copyWith(color: c.text),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close_rounded),
                    color: c.muted,
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
            Flexible(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
                child: body,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 搜索结果被截断时的列表页脚。
class _SearchMoreFooter extends StatelessWidget {
  const _SearchMoreFooter();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(BngSpace.lg, 6, BngSpace.lg, 8),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.info_outline_rounded, size: 13, color: c.muted),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              '结果太多，只列出了一部分',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: BngType.tiny.copyWith(color: c.muted),
            ),
          ),
        ],
      ),
    );
  }
}

/// 当前目录里正在上传的文件：每个文件一条进度、速度与已传 / 总量。
///
/// 传输页仍能看全部队列，这一条让"点完上传、页面里什么都没有"不再发生：
/// 上传一开始就出现在目标文件夹的顶部，点它打开传输页。目录为根时覆盖
/// 整个网盘的上传，其它目录只看本目录子树里的任务。
class _UploadStrip extends StatelessWidget {
  const _UploadStrip({required this.store, required this.dir});

  final AppStore store;
  final String dir;

  List<TransferTask> tasks() => store.transfers.tasks
      .where((t) =>
          t.kind == 'upload' &&
          t.isPending &&
          (dir == '/' || t.remote.startsWith('$dir/')))
      .toList();

  @override
  Widget build(BuildContext context) {
    final list = tasks();
    if (list.isEmpty) return const SizedBox.shrink();
    final speed =
        list.where((t) => t.isActive).fold<double>(0, (a, t) => a + t.speed);
    final shown = list.take(3).toList();
    return Padding(
      padding: const EdgeInsets.fromLTRB(
          BngSpace.md, 0, BngSpace.md, BngSpace.xs),
      child: BngCard(
        onTap: () => store.selectTab(1),
        padding: const EdgeInsets.fromLTRB(
            BngSpace.md, 10, BngSpace.md, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(Icons.upload_rounded, size: 16, color: c.accent),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    '正在上传 ${list.length} 个文件',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: BngType.small
                        .copyWith(color: c.text, fontWeight: FontWeight.w600),
                  ),
                ),
                const SizedBox(width: 8),
                if (speed > 0)
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 110),
                    child: Text(
                      formatSpeedText(speed),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: BngType.tiny.copyWith(color: c.accent),
                    ),
                  ),
                const SizedBox(width: 8),
                Text('查看', style: BngType.tiny.copyWith(color: c.accent)),
                Icon(Icons.chevron_right_rounded, size: 16, color: c.accent),
              ],
            ),
            for (final t in shown) ...[
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      t.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: BngType.tiny.copyWith(color: c.text),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      [
                        if (t.isPaused) '已暂停',
                        if (t.isQueued) '排队中',
                        if (t.isActive && t.speed > 0) formatSpeedText(t.speed),
                        '${formatBytesText(t.done)} / ${formatBytesText(t.size)}',
                      ].join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.end,
                      style: BngType.tiny.copyWith(color: c.muted),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              BngProgress(value: t.progress, height: 4),
            ],
            if (list.length > shown.length)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  '还有 ${list.length - shown.length} 个文件，在传输页查看',
                  style: BngType.tiny.copyWith(color: c.muted),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
