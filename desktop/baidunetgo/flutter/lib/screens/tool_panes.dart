/// 工具箱里的分享管理、回收站与离线下载：桌面用主从双栏，窄屏退回单栏列表。
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/models.dart';
import '../core/store.dart';
import '../design/pickers.dart';
import '../design/motion.dart';
import '../design/tokens.dart';
import '../design/widgets.dart';

/// 主从双栏的宽度门槛：低于它时只显示列表，操作按钮放在每一行里。
const double _masterBreakpoint = 720;

// --- 分享管理 ---------------------------------------------------------

class SharesPane extends StatefulWidget {
  const SharesPane({super.key, required this.store});
  final AppStore store;

  @override
  State<SharesPane> createState() => _SharesPaneState();
}

class _SharesPaneState extends State<SharesPane> {
  int? _selectedId;

  AppStore get store => widget.store;

  ShareItem? get _selected {
    final items = store.shareItems;
    if (items.isEmpty) return null;
    for (final s in items) {
      if (s.id == _selectedId) return s;
    }
    return items.first;
  }

  String _linkText(ShareItem s) =>
      s.link.startsWith('http') ? s.link : 'https://pan.baidu.com/s/${s.link}';

  Future<void> _copy(ShareItem s) async {
    await Clipboard.setData(ClipboardData(text: _linkText(s)));
    if (!mounted) return;
    store.toast('已复制分享链接');
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final items = store.shareItems;
        return LayoutBuilder(
          builder: (context, constraints) {
            final wide = constraints.maxWidth >= _masterBreakpoint;
            return Column(
              children: [
                _PaneHeader(
                  title: '分享管理',
                  subtitle: items.isEmpty ? '还没有分享链接' : '${items.length} 条分享链接',
                  actions: [
                    BngButton(
                      '打开分享链接',
                      filled: false,
                      icon: Icons.add_link_rounded,
                      onPressed: () => store.openToolboxTool(6),
                    ),
                    BngIconButton(
                      Icons.refresh_rounded,
                      tooltip: '刷新',
                      onPressed: store.refreshShares,
                    ),
                  ],
                ),
                Expanded(
                  child: items.isEmpty
                      ? const BngEmptyState(
                          icon: Icons.share_rounded,
                          title: '还没有分享链接',
                          subtitle: '在文件页选择文件创建分享，或者打开别人的分享链接',
                        )
                      : wide
                          ? _wideBody(items)
                          : _narrowBody(items),
                ),
              ],
            );
          },
        );
      },
    );
  }

  Widget _wideBody(List<ShareItem> items) {
    final selected = _selected;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          width: 340,
          child: ListView.separated(
            padding: const EdgeInsets.fromLTRB(
              BngSpace.lg,
              BngSpace.xs,
              BngSpace.md,
              BngSpace.xl,
            ),
            itemCount: items.length,
            separatorBuilder: (_, __) =>
                const BngListDivider(height: 10, indent: 8, endIndent: 8),
            itemBuilder: (context, i) => _shareRow(items[i], false),
          ),
        ),
        Container(width: 1, color: c.outline.withValues(alpha: 0.45)),
        Expanded(
          child: selected == null
              ? const SizedBox.shrink()
              : _shareDetail(selected),
        ),
      ],
    );
  }

  Widget _narrowBody(List<ShareItem> items) {
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(
        BngSpace.lg,
        BngSpace.xs,
        BngSpace.lg,
        150,
      ),
      itemCount: items.length,
      separatorBuilder: (_, __) =>
          const BngListDivider(height: 10, indent: 8, endIndent: 8),
      itemBuilder: (context, i) => _shareRow(items[i], true),
    );
  }

  Widget _shareRow(ShareItem s, bool narrow) {
    final selected = !narrow && _selected?.id == s.id;
    return Padding(
      padding: const EdgeInsets.only(bottom: BngSpace.sm),
      child: BngCard(
        key: ValueKey('share-row-${s.id}'),
        color: selected ? c.accent.withValues(alpha: 0.12) : null,
        padding: const EdgeInsets.all(BngSpace.md),
        onTap: narrow ? null : () => setState(() => _selectedId = s.id),
        child: Row(
          children: [
            _IconBadge(
              icon: s.expired ? Icons.link_off_rounded : Icons.link_rounded,
              color: s.expired ? c.muted : c.success,
              size: 36,
            ),
            const SizedBox(width: BngSpace.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    s.path.isEmpty ? '（无路径）' : s.path,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: BngType.small.copyWith(
                      color: s.expired ? c.muted : c.text,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    [
                      if (s.expired)
                        '已失效'
                      else if (s.expires > 0)
                        '到期 ${store.formatTime(s.expires)}'
                      else
                        '永久有效',
                      '浏览 ${s.views}',
                    ].join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: BngType.tiny.copyWith(color: c.muted),
                  ),
                ],
              ),
            ),
            if (narrow) ...[
              const SizedBox(width: BngSpace.xs),
              BngIconButton(
                Icons.copy_rounded,
                tooltip: '复制链接',
                onPressed: () => _copy(s),
              ),
              BngIconButton(
                Icons.link_off_rounded,
                tooltip: '取消分享',
                color: c.danger,
                onPressed: () => store.cancelShare(s.id),
              ),
            ] else
              BngChip(
                label: s.expired ? '已失效' : '有效',
                color: s.expired ? c.muted : c.success,
              ),
          ],
        ),
      ),
    );
  }

  Widget _shareDetail(ShareItem s) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(BngSpace.xl),
      child: Align(
        alignment: Alignment.topLeft,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 620),
          child: BngCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    _IconBadge(
                      icon: s.expired
                          ? Icons.link_off_rounded
                          : Icons.link_rounded,
                      color: s.expired ? c.muted : c.success,
                      size: 46,
                    ),
                    const SizedBox(width: BngSpace.md),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            s.path.isEmpty ? '分享链接' : s.path,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: BngType.heading.copyWith(color: c.text),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            s.expired
                                ? '已失效'
                                : (s.expires > 0
                                    ? '到期 ${store.formatTime(s.expires)}'
                                    : '永久有效'),
                            style: BngType.tiny.copyWith(color: c.muted),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: BngSpace.sm),
                    BngChip(
                      label: s.expired ? '已失效' : '有效',
                      color: s.expired ? c.muted : c.success,
                    ),
                  ],
                ),
                const SizedBox(height: BngSpace.lg),
                _FieldLabel('分享链接'),
                const SizedBox(height: BngSpace.xs),
                _CodeBox(
                  child: SelectableText(
                    _linkText(s),
                    style: BngType.small.copyWith(color: c.text),
                  ),
                ),
                const SizedBox(height: BngSpace.lg),
                Wrap(
                  spacing: BngSpace.xl,
                  runSpacing: BngSpace.sm,
                  children: [
                    _MetaLine(
                      icon: Icons.visibility_rounded,
                      text: '浏览 ${s.views} 次',
                    ),
                    if (s.expires > 0)
                      _MetaLine(
                        icon: Icons.event_rounded,
                        text: store.formatTime(s.expires),
                      ),
                  ],
                ),
                const SizedBox(height: BngSpace.xl),
                Wrap(
                  spacing: BngSpace.sm,
                  runSpacing: BngSpace.sm,
                  children: [
                    BngButton(
                      '复制链接',
                      icon: Icons.copy_rounded,
                      onPressed: () => _copy(s),
                    ),
                    BngButton(
                      '取消分享',
                      filled: false,
                      danger: true,
                      icon: Icons.link_off_rounded,
                      onPressed: () => store.cancelShare(s.id),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// --- 回收站 -----------------------------------------------------------

class RecyclePane extends StatefulWidget {
  const RecyclePane({super.key, required this.store});
  final AppStore store;

  @override
  State<RecyclePane> createState() => _RecyclePaneState();
}

class _RecyclePaneState extends State<RecyclePane> {
  int? _selectedId;

  AppStore get store => widget.store;

  RecycledItem? get _selected {
    final items = store.recycleItems;
    if (items.isEmpty) return null;
    for (final it in items) {
      if (it.id == _selectedId) return it;
    }
    return items.first;
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final items = store.recycleItems;
        return LayoutBuilder(
          builder: (context, constraints) {
            final wide = constraints.maxWidth >= _masterBreakpoint;
            return Column(
              children: [
                _PaneHeader(
                  title: '回收站',
                  subtitle: items.isEmpty
                      ? '删除的文件会先移到这里，30 天内可以还原'
                      : '${items.length} 项 · 30 天内可以还原',
                  actions: [
                    BngIconButton(
                      Icons.refresh_rounded,
                      tooltip: '刷新',
                      onPressed: store.refreshRecycle,
                    ),
                    if (items.isNotEmpty)
                      BngButton(
                        '清空回收站',
                        filled: false,
                        danger: true,
                        icon: Icons.delete_sweep_rounded,
                        onPressed: store.emptyRecycle,
                      ),
                  ],
                ),
                Expanded(
                  child: items.isEmpty
                      ? const BngEmptyState(
                          icon: Icons.delete_outline_rounded,
                          title: '回收站是空的',
                          subtitle: '删除的文件会先移到这里，30 天内可以还原',
                        )
                      : wide
                          ? _wideBody(items)
                          : _narrowBody(items),
                ),
              ],
            );
          },
        );
      },
    );
  }

  Widget _wideBody(List<RecycledItem> items) {
    final selected = _selected;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          width: 340,
          child: ListView.separated(
            padding: const EdgeInsets.fromLTRB(
              BngSpace.lg,
              BngSpace.xs,
              BngSpace.md,
              BngSpace.xl,
            ),
            itemCount: items.length,
            separatorBuilder: (_, __) =>
                const BngListDivider(height: 10, indent: 8, endIndent: 8),
            itemBuilder: (context, i) => _itemRow(items[i], false),
          ),
        ),
        Container(width: 1, color: c.outline.withValues(alpha: 0.45)),
        Expanded(
          child: selected == null
              ? const SizedBox.shrink()
              : _itemDetail(selected),
        ),
      ],
    );
  }

  Widget _narrowBody(List<RecycledItem> items) {
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(
        BngSpace.lg,
        BngSpace.xs,
        BngSpace.lg,
        150,
      ),
      itemCount: items.length,
      separatorBuilder: (_, __) =>
          const BngListDivider(height: 10, indent: 8, endIndent: 8),
      itemBuilder: (context, i) => _itemRow(items[i], true),
    );
  }

  Widget _itemRow(RecycledItem it, bool narrow) {
    final selected = !narrow && _selected?.id == it.id;
    return Padding(
      padding: const EdgeInsets.only(bottom: BngSpace.sm),
      child: BngCard(
        key: ValueKey('recycle-row-${it.id}'),
        color: selected ? c.accent.withValues(alpha: 0.12) : null,
        padding: const EdgeInsets.all(BngSpace.md),
        onTap: narrow ? null : () => setState(() => _selectedId = it.id),
        child: Row(
          children: [
            FileLeading(file: it.file, size: 36),
            const SizedBox(width: BngSpace.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    it.file.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: BngType.small
                        .copyWith(color: c.text, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${store.formatSize(it.file.size)} · 还有 ${it.leftDays} 天',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: BngType.tiny.copyWith(color: c.muted),
                  ),
                ],
              ),
            ),
            if (narrow) ...[
              const SizedBox(width: BngSpace.xs),
              BngButton(
                '还原',
                filled: false,
                compact: true,
                onPressed: () => store.restoreRecycle([it.id]),
              ),
              const SizedBox(width: 6),
              BngIconButton(
                Icons.delete_forever_rounded,
                tooltip: '彻底删除',
                color: c.danger,
                onPressed: () => store.purgeRecycle([it.id]),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _itemDetail(RecycledItem it) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(BngSpace.xl),
      child: Align(
        alignment: Alignment.topLeft,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 620),
          child: BngCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    FileLeading(file: it.file, size: 52),
                    const SizedBox(width: BngSpace.md),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            it.file.name,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: BngType.heading.copyWith(color: c.text),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '${store.formatSize(it.file.size)} · 还有 ${it.leftDays} 天',
                            style: BngType.tiny.copyWith(color: c.muted),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: BngSpace.sm),
                    BngChip(
                      label: '${it.leftDays} 天后清理',
                      color: c.warning,
                    ),
                  ],
                ),
                const SizedBox(height: BngSpace.lg),
                _FieldLabel('原路径'),
                const SizedBox(height: BngSpace.xs),
                _CodeBox(
                  child: SelectableText(
                    it.file.path.isEmpty ? '—' : it.file.path,
                    style: BngType.small.copyWith(color: c.text),
                  ),
                ),
                const SizedBox(height: BngSpace.md),
                Text(
                  '还原后文件会回到原来的位置；超过 30 天未还原的条目会被自动清理。',
                  style: BngType.small.copyWith(color: c.muted),
                ),
                const SizedBox(height: BngSpace.xl),
                Wrap(
                  spacing: BngSpace.sm,
                  runSpacing: BngSpace.sm,
                  children: [
                    BngButton(
                      '还原',
                      icon: Icons.restore_rounded,
                      onPressed: () => store.restoreRecycle([it.id]),
                    ),
                    BngButton(
                      '彻底删除',
                      filled: false,
                      danger: true,
                      icon: Icons.delete_forever_rounded,
                      onPressed: () => store.purgeRecycle([it.id]),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// --- 离线下载 ---------------------------------------------------------

class OfflinePane extends StatefulWidget {
  const OfflinePane({super.key, required this.store});
  final AppStore store;

  @override
  State<OfflinePane> createState() => _OfflinePaneState();
}

class _OfflinePaneState extends State<OfflinePane> {
  int? _selectedId;

  AppStore get store => widget.store;

  OfflineTask? get _selected {
    final items = store.offlineTasks;
    if (items.isEmpty) return null;
    for (final t in items) {
      if (t.id == _selectedId) return t;
    }
    return items.first;
  }

  Future<void> _newOffline() async {
    final source = await showBngPrompt(
      context,
      title: '新建离线下载',
      hint: '磁力链 / HTTP 直链 / 种子地址',
    );
    if (source == null || !mounted) return;
    final dir = await showNetdiskDirPicker(
      context,
      store,
      initial: '/',
      title: '保存到哪个网盘文件夹',
    );
    if (dir == null || !mounted) return;
    await store.addOffline(source, dir);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final items = store.offlineTasks;
        return LayoutBuilder(
          builder: (context, constraints) {
            final wide = constraints.maxWidth >= _masterBreakpoint;
            return Column(
              children: [
                _PaneHeader(
                  title: '离线下载',
                  subtitle: items.isEmpty
                      ? '把磁力链、HTTP 直链或种子交给网盘离线下载'
                      : '${items.length} 个任务',
                  actions: [
                    BngIconButton(
                      Icons.refresh_rounded,
                      tooltip: '刷新',
                      onPressed: store.refreshOfflines,
                    ),
                    BngButton(
                      '新建离线任务',
                      icon: Icons.add_link_rounded,
                      onPressed: _newOffline,
                    ),
                  ],
                ),
                Expanded(
                  child: items.isEmpty
                      ? const BngEmptyState(
                          icon: Icons.cloud_download_rounded,
                          title: '还没有离线任务',
                          subtitle: '点「新建离线任务」粘贴磁力链、HTTP 直链或种子地址',
                        )
                      : wide
                          ? _wideBody(items)
                          : _narrowBody(items),
                ),
              ],
            );
          },
        );
      },
    );
  }

  Widget _wideBody(List<OfflineTask> items) {
    final selected = _selected;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          width: 340,
          child: ListView.separated(
            padding: const EdgeInsets.fromLTRB(
              BngSpace.lg,
              BngSpace.xs,
              BngSpace.md,
              BngSpace.xl,
            ),
            itemCount: items.length,
            separatorBuilder: (_, __) =>
                const BngListDivider(height: 10, indent: 8, endIndent: 8),
            itemBuilder: (context, i) => _taskRow(items[i], false),
          ),
        ),
        Container(width: 1, color: c.outline.withValues(alpha: 0.45)),
        Expanded(
          child: selected == null
              ? const SizedBox.shrink()
              : _taskDetail(selected),
        ),
      ],
    );
  }

  Widget _narrowBody(List<OfflineTask> items) {
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(
        BngSpace.lg,
        BngSpace.xs,
        BngSpace.lg,
        150,
      ),
      itemCount: items.length,
      separatorBuilder: (_, __) =>
          const BngListDivider(height: 10, indent: 8, endIndent: 8),
      itemBuilder: (context, i) => _taskRow(items[i], true),
    );
  }

  Widget _taskRow(OfflineTask t, bool narrow) {
    final selected = !narrow && _selected?.id == t.id;
    final done = t.status == 0;
    final color = done ? c.success : c.accent;
    return Padding(
      padding: const EdgeInsets.only(bottom: BngSpace.sm),
      child: BngCard(
        key: ValueKey('offline-row-${t.id}'),
        color: selected ? c.accent.withValues(alpha: 0.12) : null,
        padding: const EdgeInsets.all(BngSpace.md),
        onTap: narrow ? null : () => setState(() => _selectedId = t.id),
        child: Row(
          children: [
            _IconBadge(
              icon: done
                  ? Icons.check_circle_rounded
                  : Icons.downloading_rounded,
              color: color,
              size: 36,
            ),
            const SizedBox(width: BngSpace.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    t.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: BngType.small
                        .copyWith(color: c.text, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${t.statusText} · ${store.formatSize(t.size)}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: BngType.tiny.copyWith(color: c.muted),
                  ),
                ],
              ),
            ),
            if (narrow) ...[
              BngIconButton(
                Icons.close_rounded,
                tooltip: '取消',
                onPressed: () => store.cancelOffline(t.id),
              ),
              BngIconButton(
                Icons.delete_outline_rounded,
                tooltip: '删除记录',
                color: c.danger,
                onPressed: () => store.deleteOffline(t.id),
              ),
            ] else
              BngChip(
                label: t.statusText.isEmpty
                    ? (done ? '已完成' : '进行中')
                    : t.statusText,
                color: color,
              ),
          ],
        ),
      ),
    );
  }

  Widget _taskDetail(OfflineTask t) {
    final done = t.status == 0;
    final color = done ? c.success : c.accent;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(BngSpace.xl),
      child: Align(
        alignment: Alignment.topLeft,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 620),
          child: BngCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    _IconBadge(
                      icon: done
                          ? Icons.check_circle_rounded
                          : Icons.downloading_rounded,
                      color: color,
                      size: 46,
                    ),
                    const SizedBox(width: BngSpace.md),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            t.name,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: BngType.heading.copyWith(color: c.text),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '${store.formatSize(t.size)}'
                            '${t.savePath.isEmpty ? '' : ' · 保存到 ${t.savePath}'}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: BngType.tiny.copyWith(color: c.muted),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: BngSpace.sm),
                    BngChip(
                      label: t.statusText.isEmpty
                          ? (done ? '已完成' : '进行中')
                          : t.statusText,
                      color: color,
                    ),
                  ],
                ),
                const SizedBox(height: BngSpace.lg),
                _FieldLabel('任务来源'),
                const SizedBox(height: BngSpace.xs),
                _CodeBox(
                  child: SelectableText(
                    t.source.isEmpty ? '—' : t.source,
                    style: BngType.small.copyWith(color: c.text),
                  ),
                ),
                const SizedBox(height: BngSpace.lg),
                _FieldLabel('保存目录'),
                const SizedBox(height: BngSpace.xs),
                _CodeBox(
                  child: SelectableText(
                    t.savePath.isEmpty ? '—' : t.savePath,
                    style: BngType.small.copyWith(color: c.text),
                  ),
                ),
                const SizedBox(height: BngSpace.xl),
                Wrap(
                  spacing: BngSpace.sm,
                  runSpacing: BngSpace.sm,
                  children: [
                    BngButton(
                      '取消',
                      filled: false,
                      icon: Icons.close_rounded,
                      onPressed: () => store.cancelOffline(t.id),
                    ),
                    BngButton(
                      '删除记录',
                      filled: false,
                      danger: true,
                      icon: Icons.delete_outline_rounded,
                      onPressed: () => store.deleteOffline(t.id),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// --- 共用小组件 -------------------------------------------------------

class _PaneHeader extends StatelessWidget {
  const _PaneHeader({
    required this.title,
    required this.subtitle,
    required this.actions,
  });

  final String title;
  final String subtitle;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final narrow = constraints.maxWidth < 640;
        final heading = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: BngType.title.copyWith(color: c.text)),
            const SizedBox(height: 2),
            Text(subtitle, style: BngType.small.copyWith(color: c.muted)),
          ],
        );
        if (narrow) {
          return Padding(
            padding: const EdgeInsets.fromLTRB(
              BngSpace.lg,
              BngSpace.lg,
              BngSpace.lg,
              BngSpace.sm,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                heading,
                const SizedBox(height: BngSpace.sm),
                Wrap(
                  spacing: BngSpace.sm,
                  runSpacing: BngSpace.sm,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: actions,
                ),
              ],
            ),
          );
        }
        return Padding(
          padding: const EdgeInsets.fromLTRB(
            BngSpace.lg,
            BngSpace.lg,
            BngSpace.lg,
            BngSpace.sm,
          ),
          child: Row(
            children: [
              Expanded(child: heading),
              const SizedBox(width: BngSpace.md),
              Wrap(
                spacing: BngSpace.sm,
                runSpacing: BngSpace.sm,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: actions,
              ),
            ],
          ),
        );
      },
    );
  }
}

class _IconBadge extends StatelessWidget {
  const _IconBadge({
    required this.icon,
    required this.color,
    this.size = 40,
  });

  final IconData icon;
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(size * 0.3),
      ),
      child: Icon(icon, color: color, size: size * 0.52),
    );
  }
}

class _FieldLabel extends StatelessWidget {
  const _FieldLabel(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: BngType.tiny.copyWith(
        color: c.muted,
        fontWeight: FontWeight.w600,
      ),
    );
  }
}

class _CodeBox extends StatelessWidget {
  const _CodeBox({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(BngSpace.md),
      decoration: BoxDecoration(
        color: c.surfaceHigh,
        borderRadius: BorderRadius.circular(BngSpace.radiusMd),
        border: Border.all(color: c.outline.withValues(alpha: 0.4)),
      ),
      child: child,
    );
  }
}

class _MetaLine extends StatelessWidget {
  const _MetaLine({required this.icon, required this.text});
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 15, color: c.muted),
        const SizedBox(width: 6),
        Text(text, style: BngType.small.copyWith(color: c.muted)),
      ],
    );
  }
}
