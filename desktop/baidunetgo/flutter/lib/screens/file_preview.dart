/// 共享的文件预览流程：文件页双击 / 查重页右键都走这里，避免复制一份
/// 预览逻辑。覆盖图片、视频、音频、PDF、文本（可编辑）与不可预览格式。
library;

import 'dart:async';

import 'package:flutter/material.dart';

import '../core/models.dart';
import '../core/store.dart';
import '../design/tokens.dart';
import '../design/widgets.dart';
import 'image_viewer_page.dart';
import 'pdf_viewer.dart';
import 'video_player_page.dart';

/// 正在打开或已经打开的预览路径：同一路径只允许一个预览窗口，重复触发
/// 直接返回，不叠多个窗口；请求结束（含失败）在 finally 里释放。
final Set<String> _openPreviews = {};

/// 预览窗口出现之前的获取进度：每条正在打开的路径每 300ms 问一次后端，
/// 列表区顶部只显示最新那条（通常是用户刚点的文件）。
final Map<String, Timer> _previewPolls = {};
final Map<String, PreviewProgress> _previewProgresses = {};
String? _previewFetchPath;

/// 请求路径 / 进度变化时递增，列表页用 [ValueListenableBuilder] 监听并重画
/// 顶部横幅（进度状态不放在列表页 State 里，查重页也能复用同一套流程）。
final ValueNotifier<int> previewLoadingRevision = ValueNotifier<int>(0);

void _notifyPreviewLoading() => previewLoadingRevision.value++;

/// 列表区顶部的获取横幅：打开预览的请求还没回来时显示。没有请求时返回
/// `SizedBox.shrink()`，调用方可以无条件放进 Stack。
Widget previewLoadingBanner(AppStore store) {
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

/// 是否有预览正在请求中（列表页决定是否显示横幅）。
bool get previewFetching => _previewFetchPath != null;

void _startPreviewPolling(AppStore store, String path) {
  if (!store.hasApi) return;
  _previewPolls[path]?.cancel();
  _previewFetchPath = path;
  _notifyPreviewLoading();
  _previewPolls[path] = Timer.periodic(
    const Duration(milliseconds: 300),
    (_) => _pollPreviewProgress(store, path),
  );
  _pollPreviewProgress(store, path);
}

Future<void> _pollPreviewProgress(AppStore store, String path) async {
  if (!_previewPolls.containsKey(path) || !store.hasApi) return;
  try {
    final p = await store.api.previewProgress(path);
    if (!_previewPolls.containsKey(path)) return;
    _previewProgresses[path] = p;
    _notifyPreviewLoading();
  } catch (_) {
    // 后端还没记录这次预览时返回零值或报错都无所谓，下一轮再问。
  }
}

void _stopPreviewPolling(String path) {
  final poll = _previewPolls.remove(path);
  poll?.cancel();
  _previewProgresses.remove(path);
  if (_previewFetchPath == path) _previewFetchPath = null;
  _notifyPreviewLoading();
}

/// 关闭预览窗口：请求失败、页面已卸载、窗口被关闭都走这里，释放路径守卫。
void _releasePreview(String guardKey, String pollPath) {
  _stopPreviewPolling(pollPath);
  _openPreviews.remove(guardKey);
}

/// 去重守卫的 key：正常文件用完整 path；极少数 path 为空的条目用 fsId +
/// 文件名兜底，避免多个空路径条目被误判成同一个预览。
String _previewGuardKey(BngFile file) =>
    file.path.isNotEmpty ? file.path : '${file.fsId}:${file.name}';

/// 打开一个文件的预览。返回的 Future 在预览窗口 / 页面关闭后完成。
///
/// - 不可预览格式（压缩包、安装包等）不调用 `/api/preview`，直接给出
///   「下载后使用其他应用打开」的提示与下载按钮；
/// - 同一路径正在打开或已打开时直接返回，避免叠窗口。
Future<void> previewFile(
  BuildContext context,
  AppStore store,
  BngFile file, {
  VoidCallback? onFetchChanged,
}) async {
  final guardKey = _previewGuardKey(file);
  if (_openPreviews.contains(guardKey)) return;
  _openPreviews.add(guardKey);
  if (!file.isPreviewable) {
    try {
      if (!context.mounted) return;
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => PreviewDialog(
          store: store,
          file: file,
          info: const PreviewInfo(kind: 'other'),
        ),
      );
    } finally {
      _releasePreview(guardKey, file.path);
    }
    return;
  }
  _startPreviewPolling(store, file.path);
  onFetchChanged?.call();
  try {
    final PreviewInfo? info;
    try {
      info = await store.preview(file.path);
    } catch (e) {
      // store.preview 只兜住 ApiException；超时、断网等其它错误在这里
      // 给一次提示，finally 仍会释放守卫。
      _stopPreviewPolling(file.path);
      onFetchChanged?.call();
      if (context.mounted) store.toast('预览失败：$e', 'error');
      return;
    }
    _stopPreviewPolling(file.path);
    onFetchChanged?.call();
    final preview = info;
    if (preview == null || !context.mounted) return;
    if (preview.kind == 'pdf') {
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => PdfViewerPage(store: store, file: file),
        ),
      );
      return;
    }
    if (preview.kind == 'video') {
      final qualities = await store.videoQualities(file.path);
      // 打开之前先问一次网络：移动流量下按设置从最低画质开始，而不是等
      // 10 秒一次的轮询。
      await store.refreshNetwork();
      if (!context.mounted) return;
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
            file: file,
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
            file: file,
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
          .push(ImageViewerPage.route(store: store, file: file, info: preview));
      return;
    }
    await showDialog<void>(
      context: context,
      builder: (dialogContext) =>
          PreviewDialog(store: store, file: file, info: preview),
    );
  } finally {
    // 请求失败、页面已卸载、窗口被关闭：都要放开这个路径，允许再次预览。
    _releasePreview(guardKey, file.path);
    onFetchChanged?.call();
  }
}

/// 文本 / 不可预览格式的预览对话框；文本可编辑并保存。
class PreviewDialog extends StatefulWidget {
  const PreviewDialog({
    super.key,
    required this.store,
    required this.file,
    required this.info,
  });

  final AppStore store;
  final BngFile file;
  final PreviewInfo info;

  @override
  State<PreviewDialog> createState() => _PreviewDialogState();
}

class _PreviewDialogState extends State<PreviewDialog> {
  late final TextEditingController _controller;
  late String _savedText;
  bool _editing = false;
  bool _saving = false;

  AppStore get store => widget.store;
  BngFile get file => widget.file;
  PreviewInfo get info => widget.info;

  bool get _editable => info.kind == 'text' && !info.tooLarge;
  bool get _dirty => _editing && _controller.text != _savedText;

  @override
  void initState() {
    super.initState();
    _savedText = info.text;
    _controller = TextEditingController(text: info.text);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving || !_dirty) return;
    setState(() => _saving = true);
    final ok = await store.saveTextFile(
      file.path,
      file.name,
      _controller.text,
    );
    if (!mounted) return;
    setState(() {
      _saving = false;
      if (ok) {
        _savedText = _controller.text;
        _editing = false;
      }
    });
  }

  Future<void> _requestClose() async {
    if (_saving) return;
    if (!_dirty) {
      Navigator.of(context).pop();
      return;
    }
    final discard = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('放弃修改？'),
        content: const Text('还有未保存的修改，关闭后这些修改会丢失。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('继续编辑'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('放弃修改'),
          ),
        ],
      ),
    );
    if (discard == true && mounted && !_saving) Navigator.of(context).pop();
  }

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
            : _editing
            ? TextField(
                controller: _controller,
                enabled: !_saving,
                maxLines: null,
                expands: true,
                textAlignVertical: TextAlignVertical.top,
                style: BngType.mono.copyWith(color: c.text),
                decoration: InputDecoration(
                  border: InputBorder.none,
                  hintText: '（空文件）',
                  hintStyle: BngType.mono.copyWith(color: c.muted),
                ),
              )
            : SingleChildScrollView(
                child: SelectableText(
                  _savedText,
                  style: BngType.mono.copyWith(color: c.text),
                ),
              );
      default:
        body = BngEmptyState(
          icon: fileIcon(file),
          title: '下载后使用其他应用打开',
          subtitle: '这种文件不能预览',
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
    return PopScope(
      canPop: !_dirty && !_saving,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !_saving) _requestClose();
      },
      child: Dialog(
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
                    if (_editing) ...[
                      TextButton(
                        onPressed: _dirty && !_saving ? _save : null,
                        child: Text(_saving ? '正在保存…' : '保存'),
                      ),
                      TextButton(
                        onPressed: _saving ? null : _requestClose,
                        child: const Text('取消'),
                      ),
                    ] else if (_editable) ...[
                      IconButton(
                        icon: const Icon(Icons.edit_rounded),
                        tooltip: '编辑',
                        color: c.muted,
                        onPressed: () => setState(() => _editing = true),
                      ),
                    ],
                    IconButton(
                      icon: const Icon(Icons.close_rounded),
                      color: c.muted,
                      onPressed: _saving
                          ? null
                          : _editing
                          ? _requestClose
                          : () => Navigator.of(context).pop(),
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
      ),
    );
  }
}
