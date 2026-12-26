/// 目录选择器：网盘目录（选择备份到/移动/复制目标）与本机目录（桌面端
/// 选择备份文件夹、下载位置）。所有需要选目录的地方都用它们，不再让用户
/// 手输入路径。
library;

import 'package:flutter/material.dart';

import '../core/core_host.dart';
import '../core/models.dart';
import '../core/store.dart';
import 'tokens.dart';
import 'widgets.dart';

/// 选择一个网盘目录；取消返回 null。
Future<String?> showNetdiskDirPicker(
  BuildContext context,
  AppStore store, {
  String initial = '/',
  String title = '选择网盘文件夹',
}) {
  return showDialog<String>(
    context: context,
    builder: (_) => _NetdiskDirPicker(store: store, initial: initial, title: title),
  );
}

/// 选择本机文件（可多选）；取消返回空列表。Android 走系统文件选择器，
/// 桌面用本机目录浏览器（由 Go 核心读文件系统）。
Future<List<String>> showLocalFilePicker(
  BuildContext context,
  AppStore store, {
  String title = '选择要上传的文件',
}) async {
  if (PlatformBridge.isAndroid) {
    return PlatformBridge.pickFiles();
  }
  if (!context.mounted) return const [];
  final picked = await showDialog<List<String>>(
    context: context,
    builder: (_) => _LocalFilePicker(store: store, title: title),
  );
  return picked ?? const [];
}

/// 选择一个本机目录；取消返回 null。Android 走系统的 SAF 目录选择器，
/// 桌面列出本机目录（由 Go 核心读文件系统，不需要手输路径）。
Future<String?> showLocalDirPicker(
  BuildContext context,
  AppStore store, {
  String initial = '',
  String title = '选择本机文件夹',
}) async {
  if (PlatformBridge.isAndroid) {
    final picked = await PlatformBridge.pickFolders();
    return picked.isEmpty ? null : picked.first;
  }
  if (!context.mounted) return null;
  return showDialog<String>(
    context: context,
    builder: (_) =>
        _LocalDirPicker(store: store, initial: initial, title: title),
  );
}

class _NetdiskDirPicker extends StatefulWidget {
  const _NetdiskDirPicker({
    required this.store,
    required this.initial,
    required this.title,
  });

  final AppStore store;
  final String initial;
  final String title;

  @override
  State<_NetdiskDirPicker> createState() => _NetdiskDirPickerState();
}

class _NetdiskDirPickerState extends State<_NetdiskDirPicker> {
  late String _dir = widget.initial.isEmpty ? '/' : widget.initial;
  List<BngFile> _dirs = const [];
  bool _loading = true;
  String _error = '';

  @override
  void initState() {
    super.initState();
    _load(_dir);
  }

  Future<void> _load(String dir) async {
    setState(() {
      _dir = dir;
      _loading = true;
      _error = '';
    });
    try {
      final files = await widget.store.api.list(dir);
      if (!mounted) return;
      setState(() {
        _dirs = files.where((f) => f.isDir).toList();
        _loading = false;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.message;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final up = _dir != '/';
    return Dialog(
      insetPadding: const EdgeInsets.all(24),
      backgroundColor: c.surfaceHigh,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(BngSpace.radiusXl),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560, maxHeight: 640),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 12, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(widget.title,
                        style: BngType.heading.copyWith(color: c.text)),
                  ),
                  BngIconButton(
                    up ? Icons.arrow_upward_rounded : Icons.home_rounded,
                    tooltip: up ? '上一级' : '根目录',
                    onPressed: () {
                      final parent = up
                          ? _dir.substring(0, _dir.lastIndexOf('/'))
                          : '/';
                      _load(parent.isEmpty ? '/' : parent);
                    },
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Row(
                children: [
                  Icon(Icons.folder_rounded, size: 16, color: c.folder),
                  const SizedBox(width: 6),
                  Expanded(
                    child: SelectableText(
                      _dir,
                      maxLines: 2,
                      style: BngType.small.copyWith(color: c.muted),
                    ),
                  ),
                ],
              ),
            ),
            const Divider(height: 24),
            Flexible(
              child: _loading
                  ? const BngLoading(label: '正在读取文件夹…')
                  : _error.isNotEmpty
                      ? Center(
                          child: Text(_error,
                              style: BngType.small.copyWith(color: c.danger)),
                        )
                      : _dirs.isEmpty
                          ? Center(
                              child: Text('这里没有子文件夹',
                                  style:
                                      BngType.small.copyWith(color: c.muted)),
                            )
                          : ListView.builder(
                              itemCount: _dirs.length,
                              itemBuilder: (context, i) {
                                final d = _dirs[i];
                                return ListTile(
                                  leading:
                                      Icon(Icons.folder_rounded, color: c.folder),
                                  title: Text(d.name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: BngType.body.copyWith(color: c.text)),
                                  trailing: const Icon(Icons.chevron_right_rounded,
                                      size: 18),
                                  onTap: () => _load(d.path),
                                );
                              },
                            ),
            ),
            Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  BngButton('取消',
                      filled: false, onPressed: () => Navigator.of(context).pop()),
                  const SizedBox(width: BngSpace.sm),
                  BngButton('选择此文件夹',
                      onPressed: () => Navigator.of(context).pop(_dir)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LocalDirPicker extends StatefulWidget {
  const _LocalDirPicker({
    required this.store,
    required this.initial,
    required this.title,
  });
  final AppStore store;
  final String initial;
  final String title;

  @override
  State<_LocalDirPicker> createState() => _LocalDirPickerState();
}

class _LocalDirPickerState extends State<_LocalDirPicker> {
  LocalListing? _listing;
  bool _loading = true;
  String _error = '';

  @override
  void initState() {
    super.initState();
    _load(widget.initial);
  }

  Future<void> _load(String path) async {
    setState(() {
      _loading = true;
      _error = '';
    });
    try {
      final listing = await widget.store.api.localfs(path: path);
      if (!mounted) return;
      setState(() {
        _listing = listing;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.toString();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final listing = _listing;
    return Dialog(
      insetPadding: const EdgeInsets.all(24),
      backgroundColor: c.surfaceHigh,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(BngSpace.radiusXl),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560, maxHeight: 640),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 12, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(widget.title,
                        style: BngType.heading.copyWith(color: c.text)),
                  ),
                  if ((listing?.parent ?? '').isNotEmpty)
                    BngIconButton(Icons.arrow_upward_rounded,
                        tooltip: '上一级',
                        onPressed: () => _load(listing!.parent)),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Row(
                children: [
                  Icon(Icons.folder_open_rounded, size: 16, color: c.folder),
                  const SizedBox(width: 6),
                  Expanded(
                    child: SelectableText(
                      _listing?.path ?? '…',
                      maxLines: 2,
                      style: BngType.small.copyWith(color: c.muted),
                    ),
                  ),
                ],
              ),
            ),
            if ((listing?.places ?? const []).isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                child: Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final p in listing!.places)
                      GestureDetector(
                        onTap: () => _load(p.path),
                        child: BngChip(label: p.name),
                      ),
                  ],
                ),
              ),
            const Divider(height: 20),
            Flexible(
              child: _loading
                  ? const BngLoading(label: '正在读取文件夹…')
                  : _error.isNotEmpty
                      ? Center(
                          child: Text(_error,
                              style: BngType.small.copyWith(color: c.danger)),
                        )
                      : (listing?.dirs ?? const []).isEmpty
                          ? Center(
                              child: Text('这里没有子文件夹',
                                  style: BngType.small.copyWith(color: c.muted)),
                            )
                          : ListView.builder(
                              itemCount: listing!.dirs.length,
                              itemBuilder: (context, i) {
                                final d = listing.dirs[i];
                                return ListTile(
                                  leading:
                                      Icon(Icons.folder_rounded, color: c.folder),
                                  title: Text(d.name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: BngType.body.copyWith(color: c.text)),
                                  trailing:
                                      const Icon(Icons.chevron_right_rounded, size: 18),
                                  onTap: () => _load(d.path),
                                );
                              },
                            ),
            ),
            Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  BngButton('取消',
                      filled: false, onPressed: () => Navigator.of(context).pop()),
                  const SizedBox(width: BngSpace.sm),
                  BngButton('选择此文件夹',
                      onPressed: listing == null
                          ? null
                          : () => Navigator.of(context).pop(listing.path)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LocalFilePicker extends StatefulWidget {
  const _LocalFilePicker({required this.store, required this.title});
  final AppStore store;
  final String title;

  @override
  State<_LocalFilePicker> createState() => _LocalFilePickerState();
}

class _LocalFilePickerState extends State<_LocalFilePicker> {
  LocalListing? _listing;
  final Set<String> _chosen = {};
  bool _loading = true;
  String _error = '';

  @override
  void initState() {
    super.initState();
    _load('');
  }

  Future<void> _load(String path) async {
    setState(() {
      _loading = true;
      _error = '';
    });
    try {
      final listing = await widget.store.api.localfs(path: path, files: true);
      if (!mounted) return;
      setState(() {
        _listing = listing;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.toString();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final listing = _listing;
    return Dialog(
      insetPadding: const EdgeInsets.all(24),
      backgroundColor: c.surfaceHigh,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(BngSpace.radiusXl),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 600, maxHeight: 680),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 12, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(widget.title,
                        style: BngType.heading.copyWith(color: c.text)),
                  ),
                  if ((listing?.parent ?? '').isNotEmpty)
                    BngIconButton(Icons.arrow_upward_rounded,
                        tooltip: '上一级',
                        onPressed: () => _load(listing!.parent)),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Row(
                children: [
                  Icon(Icons.folder_open_rounded, size: 16, color: c.folder),
                  const SizedBox(width: 6),
                  Expanded(
                    child: SelectableText(
                      _listing?.path ?? '…',
                      maxLines: 2,
                      style: BngType.small.copyWith(color: c.muted),
                    ),
                  ),
                ],
              ),
            ),
            if ((listing?.places ?? const []).isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                child: Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final p in listing!.places)
                      GestureDetector(
                        onTap: () => _load(p.path),
                        child: BngChip(label: p.name),
                      ),
                  ],
                ),
              ),
            const Divider(height: 20),
            Flexible(
              child: _loading
                  ? const BngLoading(label: '正在读取文件夹…')
                  : _error.isNotEmpty
                      ? Center(
                          child: Text(_error,
                              style: BngType.small.copyWith(color: c.danger)),
                        )
                      : ListView(
                          children: [
                            for (final d in listing?.dirs ?? const <LocalDir>[])
                              ListTile(
                                leading:
                                    Icon(Icons.folder_rounded, color: c.folder),
                                title: Text(d.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: BngType.body.copyWith(color: c.text)),
                                trailing: const Icon(Icons.chevron_right_rounded,
                                    size: 18),
                                onTap: () => _load(d.path),
                              ),
                            for (final f in listing?.files ?? const <LocalDir>[])
                              CheckboxListTile(
                                value: _chosen.contains(f.path),
                                activeColor: c.accent,
                                dense: true,
                                secondary:
                                    Icon(Icons.insert_drive_file_rounded,
                                        size: 20, color: c.muted),
                                title: Text(f.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style:
                                        BngType.body.copyWith(color: c.text)),
                                onChanged: (_) => setState(() {
                                  if (!_chosen.remove(f.path)) {
                                    _chosen.add(f.path);
                                  }
                                }),
                              ),
                            if ((listing?.dirs ?? const []).isEmpty &&
                                (listing?.files ?? const []).isEmpty)
                              Padding(
                                padding: const EdgeInsets.all(24),
                                child: Center(
                                  child: Text('这个文件夹是空的',
                                      style: BngType.small
                                          .copyWith(color: c.muted)),
                                ),
                              ),
                          ],
                        ),
            ),
            Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  Text('已选 ${_chosen.length} 个文件',
                      style: BngType.small.copyWith(color: c.muted)),
                  const Spacer(),
                  BngButton('取消',
                      filled: false,
                      onPressed: () => Navigator.of(context).pop()),
                  const SizedBox(width: BngSpace.sm),
                  BngButton('上传选中',
                      onPressed: _chosen.isEmpty
                          ? null
                          : () => Navigator.of(context)
                              .pop(_chosen.toList(growable: false))),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
