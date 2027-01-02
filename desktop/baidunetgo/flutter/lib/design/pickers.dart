/// 目录选择器：网盘目录（选择备份到/移动/复制目标）与本机目录（桌面端
/// 选择备份文件夹、下载位置）。所有需要选目录的地方都用它们，不再让用户
/// 手输入路径。
library;

import 'package:flutter/material.dart';

import '../core/core_host.dart';
import '../core/models.dart';
import '../core/store.dart';
import 'tokens.dart';
import 'motion.dart';
import 'widgets.dart';
import 'folder_picker_window.dart';

/// 选择一个网盘目录；取消返回 null。
Future<String?> showNetdiskDirPicker(
  BuildContext context,
  AppStore store, {
  String initial = '/',
  String title = '选择网盘文件夹',
}) {
  return showBngDialog<String>(
    context: context,
    builder: (_) => _NetdiskDirPicker(store: store, initial: initial, title: title),
  );
}

/// 选择本机文件（可多选）；取消返回空列表。Android 走系统文件选择器，
/// 桌面优先用系统原生文件选择器，不可用时回落到本机目录浏览器（由 Go 核心读文件系统）。
Future<List<String>> showLocalFilePicker(
  BuildContext context,
  AppStore store, {
  String title = '选择要上传的文件',
}) async {
  if (PlatformBridge.isAndroid) {
    return PlatformBridge.pickFiles();
  }
  final native = await PlatformBridge.pickNativeFiles(
    allowMultiple: true,
    title: title,
  );
  if (native != null) return native;
  if (!context.mounted) return const [];
  final picked = await showDialog<List<String>>(
    context: context,
    builder: (_) => _LocalFilePicker(store: store, title: title),
  );
  return picked ?? const [];
}

/// 选择一个本机目录；取消返回 null。Android 走系统的 SAF 目录选择器，
/// 桌面默认打开应用内大窗口目录选择器（右上角「使用此文件夹」）；传
/// `useNative: true` 时优先用系统原生目录选择器，不可用时回落大窗口。
Future<String?> showLocalDirPicker(
  BuildContext context,
  AppStore store, {
  String initial = '',
  String title = '选择本机文件夹',
  bool useNative = false,
}) async {
  if (PlatformBridge.isAndroid) {
    final picked = await PlatformBridge.pickFolders();
    return picked.isEmpty ? null : picked.first;
  }
  if (useNative) {
    final native = await PlatformBridge.pickNativeDirectory(title: title);
    if (native != null) return native;
  }
  if (!context.mounted) return null;
  return showBngDialog<String>(
    context: context,
    builder: (_) =>
        _LocalDirPicker(store: store, initial: initial, title: title),
  );
}

/// 网盘路径面包屑：根目录显示「我的网盘」，每一级祖先可直接点击跳转。
Widget _netdiskBreadcrumb(
  String dir,
  ValueChanged<String> onNavigate,
) {
  final clean = dir.isEmpty ? '/' : dir;
  final segments = clean.split('/').where((e) => e.isNotEmpty).toList();
  final paths = <String>[
    '/',
    for (var i = 0; i < segments.length; i++)
      '/${segments.sublist(0, i + 1).join('/')}',
  ];
  final labels = <String>['我的网盘', ...segments];
  return SizedBox(
    height: 28,
    child: ListView.separated(
      scrollDirection: Axis.horizontal,
      itemCount: labels.length,
      separatorBuilder: (_, __) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Icon(Icons.chevron_right_rounded, size: 14, color: c.muted),
      ),
      itemBuilder: (context, i) {
        final selected = i == labels.length - 1;
        return GestureDetector(
          onTap: selected ? null : () => onNavigate(paths[i]),
          child: Container(
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              color: selected ? c.accent.withValues(alpha: 0.14) : c.surface,
              borderRadius: BorderRadius.circular(BngSpace.radiusPill),
            ),
            child: Text(
              labels[i],
              style: BngType.small.copyWith(
                color: selected ? c.accent : c.muted,
              ),
            ),
          ),
        );
      },
    ),
  );
}

Widget _localPlaceChip(LocalDir place, VoidCallback onTap) {
  return GestureDetector(
    onTap: onTap,
    child: MouseRegion(
      cursor: SystemMouseCursors.click,
      child: BngChip(label: place.name),
    ),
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
  List<BngFile> _entries = const [];
  bool _loading = true;
  String _error = '';
  String _filter = '';

  @override
  void initState() {
    super.initState();
    _load(_dir);
  }

  Future<void> _load(String dir) async {
    setState(() {
      _dir = dir;
      _filter = '';
      _loading = true;
      _error = '';
    });
    try {
      final files = await widget.store.api.list(dir);
      if (!mounted) return;
      setState(() {
        _entries = files;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e is ApiException ? e.message : e.toString();
      });
    }
  }

  List<BngFile> _filtered(bool folders) {
    final query = _filter.trim().toLowerCase();
    final items = _entries
        .where((f) => folders ? f.isDir : !f.isDir)
        .where(
          (f) => query.isEmpty || f.name.toLowerCase().contains(query),
        )
        .toList();
    items.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return items;
  }

  @override
  Widget build(BuildContext context) {
    final up = _dir != '/';
    final dirs = _filtered(true);
    final files = _filtered(false);
    final parent = up ? _dir.substring(0, _dir.lastIndexOf('/')) : '/';
    return FolderPickerWindow(
      title: widget.title,
      pathLabel: _dir,
      breadcrumb: _netdiskBreadcrumb(_dir, _load),
      canGoUp: up,
      onGoUp: () => _load(parent.isEmpty ? '/' : parent),
      confirmEnabled: !_loading && _error.isEmpty,
      onConfirm: () => Navigator.of(context).pop(_dir),
      onFilterChanged: (value) => setState(() => _filter = value),
      child: _loading
          ? const BngLoading(label: '正在读取文件夹…')
          : _error.isNotEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(BngSpace.lg),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          _error,
                          textAlign: TextAlign.center,
                          style: BngType.small.copyWith(color: c.danger),
                        ),
                        const SizedBox(height: BngSpace.md),
                        BngButton(
                          '重试',
                          filled: false,
                          onPressed: () => _load(_dir),
                        ),
                      ],
                    ),
                  ),
                )
              : dirs.isEmpty && files.isEmpty
                  ? Center(
                      child: Text(
                        _filter.trim().isNotEmpty ? '没有匹配的内容' : '这里没有子文件夹',
                        style: BngType.small.copyWith(color: c.muted),
                      ),
                    )
                  : ListView.builder(
                      itemCount: (dirs.length + files.length) * 2 - 1,
                      itemBuilder: (context, index) {
                        if (index.isOdd) {
                          return const BngListDivider(
                            indent: 56,
                            endIndent: 16,
                          );
                        }
                        final row = index ~/ 2;
                        if (row < dirs.length) {
                          final d = dirs[row];
                          return ListTile(
                            key: ValueKey('netdisk-dir-${d.path}'),
                            leading:
                                Icon(Icons.folder_rounded, color: c.folder),
                            title: Text(
                              d.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: BngType.body.copyWith(color: c.text),
                            ),
                            trailing: Icon(
                              Icons.chevron_right_rounded,
                              size: 18,
                              color: c.muted,
                            ),
                            onTap: () => _load(d.path),
                          );
                        }
                        final f = files[row - dirs.length];
                        return ListTile(
                          key: ValueKey('netdisk-file-${f.path}'),
                          enabled: true,
                          leading: Icon(
                            Icons.insert_drive_file_outlined,
                            color: c.muted,
                          ),
                          title: Text(
                            f.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: BngType.body.copyWith(color: c.text),
                          ),
                          subtitle: Text(
                            '文件 · ${widget.store.formatSize(f.size)}',
                            style: BngType.small.copyWith(color: c.muted),
                          ),
                          onTap: null,
                        );
                      },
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
  String _filter = '';
  late String _requestedPath = widget.initial;

  @override
  void initState() {
    super.initState();
    _load(widget.initial);
  }

  Future<void> _load(String path) async {
    setState(() {
      _requestedPath = path;
      _filter = '';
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

  List<LocalDir> _filteredDirs(LocalListing? listing) {
    final query = _filter.trim().toLowerCase();
    return [
      for (final d in listing?.dirs ?? const <LocalDir>[])
        if (query.isEmpty || d.name.toLowerCase().contains(query)) d,
    ];
  }

  List<LocalDir> _filteredFiles(LocalListing? listing) {
    final query = _filter.trim().toLowerCase();
    return [
      for (final f in listing?.files ?? const <LocalDir>[])
        if (query.isEmpty || f.name.toLowerCase().contains(query)) f,
    ];
  }

  @override
  Widget build(BuildContext context) {
    final listing = _listing;
    final dirs = _filteredDirs(listing);
    final files = _filteredFiles(listing);
    final currentPath = listing?.path ?? widget.initial;
    final canGoUp = listing != null && listing.parent.isNotEmpty;
    return FolderPickerWindow(
      title: widget.title,
      pathLabel: currentPath.isEmpty ? '…' : currentPath,
      canGoUp: canGoUp,
      onGoUp: canGoUp ? () => _load(listing.parent) : null,
      places: [
        for (final p in listing?.places ?? const <LocalDir>[])
          _localPlaceChip(p, () => _load(p.path)),
      ],
      confirmEnabled: listing != null && !_loading && _error.isEmpty,
      onConfirm: listing == null
          ? null
          : () => Navigator.of(context).pop(listing.path),
      onFilterChanged: (value) => setState(() => _filter = value),
      child: _loading && listing == null
          ? const BngLoading(label: '正在读取文件夹…')
          : _error.isNotEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(BngSpace.lg),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          _error,
                          textAlign: TextAlign.center,
                          style: BngType.small.copyWith(color: c.danger),
                        ),
                        const SizedBox(height: BngSpace.md),
                        BngButton(
                          '重试',
                          filled: false,
                          onPressed: () => _load(_requestedPath),
                        ),
                      ],
                    ),
                  ),
                )
              : dirs.isEmpty && files.isEmpty
                  ? Center(
                      child: Text(
                        _filter.trim().isNotEmpty
                            ? '没有匹配的内容'
                            : '这里没有子文件夹',
                        style: BngType.small.copyWith(color: c.muted),
                      ),
                    )
                  : ListView.builder(
                      itemCount: (dirs.length + files.length) * 2 - 1,
                      itemBuilder: (context, index) {
                        if (index.isOdd) {
                          return const BngListDivider(
                            indent: 56,
                            endIndent: 16,
                          );
                        }
                        final row = index ~/ 2;
                        if (row < dirs.length) {
                          final d = dirs[row];
                          return ListTile(
                            key: ValueKey('local-dir-${d.path}'),
                            leading:
                                Icon(Icons.folder_rounded, color: c.folder),
                            title: Text(
                              d.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: BngType.body.copyWith(color: c.text),
                            ),
                            trailing: Icon(
                              Icons.chevron_right_rounded,
                              size: 18,
                              color: c.muted,
                            ),
                            onTap: () => _load(d.path),
                          );
                        }
                        final f = files[row - dirs.length];
                        return ListTile(
                          key: ValueKey('local-file-${f.path}'),
                          enabled: true,
                          leading: Icon(
                            Icons.insert_drive_file_outlined,
                            color: c.muted,
                          ),
                          title: Text(
                            f.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: BngType.body.copyWith(color: c.text),
                          ),
                          trailing: Text(
                            '文件',
                            style: BngType.small.copyWith(color: c.muted),
                          ),
                          onTap: null,
                        );
                      },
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
                            for (var i = 0;
                                i < (listing?.dirs.length ?? 0);
                                i++) ...[
                              if (i > 0)
                                const BngListDivider(indent: 56, height: 1),
                              ListTile(
                                leading: Icon(Icons.folder_rounded,
                                    color: c.folder),
                                title: Text(listing!.dirs[i].name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: BngType.body.copyWith(color: c.text)),
                                trailing: const Icon(Icons.chevron_right_rounded,
                                    size: 18),
                                onTap: () => _load(listing.dirs[i].path),
                              ),
                            ],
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
