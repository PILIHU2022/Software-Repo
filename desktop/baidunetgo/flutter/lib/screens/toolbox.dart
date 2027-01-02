/// 工具箱：把 Android 的备份、查重、分享、回收站、离线下载集中到一个入口。
///
/// 桌面宽屏采用多列网格 + 主从双栏，窄屏自动退回单列列表；备份与查重继续
/// 复用已有页面，分享 / 回收站 / 离线下载使用桌面主从布局。
library;

import 'package:flutter/material.dart';

import '../core/store.dart';
import '../design/motion.dart';
import '../design/tokens.dart';
import '../design/widgets.dart';
import 'backup.dart';
import 'dedup.dart';
import 'share_open.dart';
import 'tool_panes.dart';

class _ToolEntry {
  const _ToolEntry({
    required this.subpage,
    required this.title,
    required this.description,
    required this.icon,
    this.keywords = const [],
  });

  final int subpage;
  final String title;
  final String description;
  final IconData icon;
  final List<String> keywords;
}

const _tools = <_ToolEntry>[
  _ToolEntry(
    subpage: 1,
    title: '备份',
    description: '把本地文件夹与相册定时备份到网盘，支持 OpenPGP 加密与密钥签名',
    icon: Icons.cloud_upload_rounded,
    keywords: ['backup', '自动备份', '定时', '加密'],
  ),
  _ToolEntry(
    subpage: 2,
    title: '查重',
    description: '按文件大小与 MD5 找出重复文件，安全清理多余的副本',
    icon: Icons.content_copy_rounded,
    keywords: ['dedup', '重复', 'md5'],
  ),
  _ToolEntry(
    subpage: 3,
    title: '分享管理',
    description: '管理已创建的分享链接、查看有效期与浏览量，随时取消分享',
    icon: Icons.share_rounded,
    keywords: ['share', '链接', '有效期'],
  ),
  _ToolEntry(
    subpage: 4,
    title: '回收站',
    description: '还原误删的文件，或彻底清理回收站里不需要的内容',
    icon: Icons.delete_outline_rounded,
    keywords: ['recycle', '删除', '还原', '清空'],
  ),
  _ToolEntry(
    subpage: 5,
    title: '离线下载',
    description: '添加磁力链、HTTP 直链或种子地址，交给网盘离线下载',
    icon: Icons.cloud_download_rounded,
    keywords: ['offline', '磁力', 'http', '种子', 'bt'],
  ),
  _ToolEntry(
    subpage: 6,
    title: '打开分享链接',
    description: '粘贴别人的百度网盘分享链接和提取码，浏览后转存到自己的网盘',
    icon: Icons.link_rounded,
    keywords: ['share', '转存', '提取码'],
  ),
];

class ToolboxScreen extends StatefulWidget {
  const ToolboxScreen({super.key, required this.store});
  final AppStore store;

  @override
  State<ToolboxScreen> createState() => _ToolboxScreenState();
}

class _ToolboxScreenState extends State<ToolboxScreen> {
  final TextEditingController _search = TextEditingController();
  int _lastSubpage = 0;

  AppStore get store => widget.store;

  @override
  void initState() {
    super.initState();
    _lastSubpage = store.toolboxSubpage;
    _search.text = store.toolboxQuery;
    store.addListener(_onStoreChanged);
    _refreshFor(_lastSubpage);
  }

  @override
  void didUpdateWidget(covariant ToolboxScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.store != widget.store) {
      oldWidget.store.removeListener(_onStoreChanged);
      widget.store.addListener(_onStoreChanged);
      _lastSubpage = widget.store.toolboxSubpage;
      _refreshFor(_lastSubpage);
    }
  }

  @override
  void dispose() {
    store.removeListener(_onStoreChanged);
    _search.dispose();
    super.dispose();
  }

  void _onStoreChanged() {
    final q = store.toolboxQuery;
    if (q != _search.text) {
      _search.value = TextEditingValue(
        text: q,
        selection: TextSelection.collapsed(offset: q.length),
      );
    }
    final sub = store.toolboxSubpage;
    if (sub != _lastSubpage) {
      _lastSubpage = sub;
      _refreshFor(sub);
    }
  }

  void _refreshFor(int subpage) {
    switch (subpage) {
      case 0:
        store.refreshBackup();
      case 2:
        store.refreshDedup();
      case 3:
        store.refreshShares();
      case 4:
        store.refreshRecycle();
      case 5:
        store.refreshOfflines();
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final sub = store.toolboxSubpage;
        if (sub == 0) return _home(context);
        return Column(
          children: [
            _subpageBar(context, sub),
            Expanded(child: _subpageBody(context, sub)),
          ],
        );
      },
    );
  }

  // --- 工具箱首页 -----------------------------------------------------

  Widget _home(BuildContext context) {
    final pad = MediaQuery.of(context).size.width >= 820
        ? BngSpace.xl
        : BngSpace.lg;
    final narrowShell = MediaQuery.of(context).size.width < 820;
    final query = store.toolboxQuery.trim().toLowerCase();
    final tools = _tools.where((t) {
      if (query.isEmpty) return true;
      return t.title.toLowerCase().contains(query) ||
          t.description.toLowerCase().contains(query) ||
          t.keywords.any((k) => k.toLowerCase().contains(query));
    }).toList(growable: false);

    return LayoutBuilder(
      builder: (context, constraints) {
        final compactHeader = constraints.maxWidth < 720;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(pad, pad, pad, BngSpace.md),
              child: compactHeader
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: _heading(compact: true),
                            ),
                            _layoutToggle(),
                          ],
                        ),
                        const SizedBox(height: BngSpace.md),
                        _searchField(),
                      ],
                    )
                  : Row(
                      children: [
                        Expanded(child: _heading(compact: false)),
                        const SizedBox(width: BngSpace.md),
                        SizedBox(width: 300, child: _searchField()),
                        const SizedBox(width: BngSpace.sm),
                        _layoutToggle(),
                      ],
                    ),
            ),
            Expanded(
              child: ListView(
                padding: EdgeInsets.fromLTRB(
                  pad,
                  0,
                  pad,
                  narrowShell ? 150 : BngSpace.xl,
                ),
                children: [
                  _backupOverview(),
                  const SizedBox(height: BngSpace.xl),
                  Row(
                    children: [
                      Text(
                        '全部工具',
                        style: BngType.bodyStrong.copyWith(
                          color: c.muted,
                          fontSize: 13,
                        ),
                      ),
                      const SizedBox(width: BngSpace.sm),
                      Text(
                        '${tools.length}',
                        style: BngType.tiny.copyWith(color: c.muted),
                      ),
                    ],
                  ),
                  const SizedBox(height: BngSpace.sm),
                  if (tools.isEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: BngSpace.xl),
                      child: BngEmptyState(
                        icon: Icons.search_off_rounded,
                        title: '没有匹配的工具',
                        subtitle: '换个关键词试试，或清空搜索查看全部工具',
                        action: BngButton(
                          '清空搜索',
                          filled: false,
                          onPressed: () {
                            _search.clear();
                            store.setToolboxQuery('');
                          },
                        ),
                      ),
                    )
                  else if (store.toolboxGrid)
                    _toolGrid(tools, constraints.maxWidth)
                  else
                    BngCard(
                      padding: EdgeInsets.zero,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          for (var i = 0; i < tools.length; i++) ...[
                            if (i > 0)
                              const BngListDivider(
                                indent: BngSpace.lg,
                                endIndent: BngSpace.lg,
                              ),
                            _toolRow(tools[i]),
                          ],
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _heading({required bool compact}) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '工具箱',
          style: (compact ? BngType.title : BngType.display)
              .copyWith(color: c.text),
        ),
        const SizedBox(height: 4),
        Text(
          '备份、查重、分享、回收站与离线下载集中在这里',
          style: BngType.small.copyWith(color: c.muted),
        ),
      ],
    );
  }

  Widget _layoutToggle() {
    return BngIconButton(
      store.toolboxGrid ? Icons.view_list_rounded : Icons.grid_view_rounded,
      key: const ValueKey('toolbox-layout-toggle'),
      tooltip: store.toolboxGrid ? '列表视图' : '网格视图',
      selected: !store.toolboxGrid,
      onPressed: () => store.setToolboxLayout(grid: !store.toolboxGrid),
    );
  }

  Widget _searchField() {
    return TextField(
      key: const ValueKey('toolbox-search-field'),
      controller: _search,
      onChanged: store.setToolboxQuery,
      style: BngType.small.copyWith(color: c.text),
      decoration: InputDecoration(
        hintText: '搜索工具…',
        hintStyle: BngType.small.copyWith(color: c.muted),
        prefixIcon: Icon(Icons.search_rounded, color: c.muted, size: 19),
        suffixIcon: store.toolboxQuery.isEmpty
            ? null
            : IconButton(
                tooltip: '清空搜索',
                icon: Icon(Icons.close_rounded, color: c.muted, size: 17),
                onPressed: () {
                  _search.clear();
                  store.setToolboxQuery('');
                },
              ),
        filled: true,
        fillColor: c.surfaceHigh,
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(vertical: 10),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(BngSpace.radiusPill),
          borderSide: BorderSide.none,
        ),
      ),
    );
  }

  Widget _backupOverview() {
    final b = store.backup;
    final s = store.settings;
    final running = b.running || b.paused;
    final folders = s.backupFolders.length;
    final subtitle = folders == 0
        ? '还没有配置备份文件夹'
        : '$folders 个文件夹 · ${s.backupEncrypt ? '已加密' : '未加密'}';
    final statusLabel = b.paused
        ? '已暂停'
        : (b.running
            ? '备份中'
            : (s.backupAuto ? '自动备份已开启' : '自动备份未开启'));
    final statusColor = b.paused
        ? c.warning
        : (b.running ? c.accent : (s.backupAuto ? c.success : c.muted));
    final total = b.progress.total;
    final done = b.progress.done;
    final fraction = total > 0 ? (done / total).clamp(0.0, 1.0) : 0.0;
    final last =
        b.lastRun.isEmpty ? '上次备份：从未' : '上次备份：${_shortTime(b.lastRun)}';
    final next = store.backupNextRun.isEmpty
        ? ''
        : ' · 下次自动备份 ${_shortTime(store.backupNextRun)}';

    return BngCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _ToolIcon(
                icon: Icons.backup_rounded,
                color: c.accent,
                size: 42,
              ),
              const SizedBox(width: BngSpace.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: BngSpace.sm,
                      runSpacing: BngSpace.xs,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          '自动备份',
                          style: BngType.heading.copyWith(color: c.text),
                        ),
                        BngChip(label: statusLabel, color: statusColor),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      subtitle,
                      style: BngType.small.copyWith(color: c.muted),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: BngSpace.sm),
              BngButton(
                '进入备份',
                filled: false,
                icon: Icons.arrow_forward_rounded,
                onPressed: () => store.openToolboxTool(1),
              ),
            ],
          ),
          const SizedBox(height: BngSpace.md),
          if (running) ...[
            BngProgress(value: fraction, height: 6),
            const SizedBox(height: BngSpace.sm),
            Text(
              '已上传 ${b.uploaded} 个 · 跳过 ${b.skipped} 个 · 失败 ${b.failed} 个'
              '${total > 0 ? ' · ${store.formatSize(done)} / ${store.formatSize(total)}' : ''}',
              style: BngType.tiny.copyWith(color: c.muted),
            ),
          ] else
            Text(
              '$last$next'
              '${b.lastError.isNotEmpty ? ' · 上次失败：${b.lastError}' : ''}',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: BngType.tiny.copyWith(
                color: b.lastError.isNotEmpty ? c.danger : c.muted,
              ),
            ),
        ],
      ),
    );
  }

  Widget _toolGrid(List<_ToolEntry> tools, double width) {
    final columns = width >= 1040 ? 3 : (width >= 640 ? 2 : 1);
    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      padding: EdgeInsets.zero,
      itemCount: tools.length,
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: columns,
        crossAxisSpacing: BngSpace.md,
        mainAxisSpacing: BngSpace.md,
        mainAxisExtent: 150,
      ),
      itemBuilder: (context, i) => _toolCard(tools[i]),
    );
  }

  Widget _toolCard(_ToolEntry t) {
    final color = _toolColor(t.subpage);
    return BngPressable(
      key: ValueKey('toolbox-tool-${t.subpage}'),
      scale: 0.98,
      child: BngCard(
        padding: const EdgeInsets.all(BngSpace.lg),
        onTap: () => store.openToolboxTool(t.subpage),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                _ToolIcon(icon: t.icon, color: color),
                const SizedBox(width: BngSpace.md),
                Expanded(
                  child: Text(
                    t.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: BngType.heading.copyWith(color: c.text),
                  ),
                ),
                if (t.subpage == 1 &&
                    (store.backup.running || store.backup.paused))
                  Padding(
                    padding: const EdgeInsets.only(left: 6),
                    child: BngChip(
                      label: store.backup.paused ? '已暂停' : '备份中',
                      color: store.backup.paused ? c.warning : c.success,
                    ),
                  ),
                const SizedBox(width: 4),
                Icon(Icons.arrow_forward_rounded, size: 18, color: c.muted),
              ],
            ),
            const SizedBox(height: BngSpace.md),
            Expanded(
              child: Text(
                t.description,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: BngType.small.copyWith(color: c.muted),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _toolRow(_ToolEntry t) {
    final color = _toolColor(t.subpage);
    return BngPressable(
      scale: 0.99,
      child: Material(
        key: ValueKey('toolbox-tool-${t.subpage}'),
        type: MaterialType.transparency,
        child: InkWell(
          onTap: () => store.openToolboxTool(t.subpage),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: BngSpace.lg,
              vertical: BngSpace.md,
            ),
            child: Row(
              children: [
            _ToolIcon(icon: t.icon, color: color, size: 40),
            const SizedBox(width: BngSpace.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          t.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: BngType.bodyStrong.copyWith(color: c.text),
                        ),
                      ),
                      if (t.subpage == 1 &&
                          (store.backup.running || store.backup.paused)) ...[
                        const SizedBox(width: BngSpace.sm),
                        BngChip(
                          label: store.backup.paused ? '已暂停' : '备份中',
                          color: store.backup.paused
                              ? c.warning
                              : c.success,
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    t.description,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: BngType.small.copyWith(color: c.muted),
                  ),
                ],
              ),
            ),
            const SizedBox(width: BngSpace.sm),
            Icon(Icons.chevron_right_rounded, color: c.muted),
          ],
            ),
          ),
        ),
      ),
    );
  }

  // --- 子页面 ---------------------------------------------------------

  Widget _subpageBar(BuildContext context, int sub) {
    final wide = MediaQuery.of(context).size.width >= 820;
    final entry = _toolEntryFor(sub);
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: wide ? BngSpace.xl : BngSpace.md,
        vertical: BngSpace.sm,
      ),
      decoration: BoxDecoration(
        color: c.background,
        border: Border(
          bottom: BorderSide(color: c.outline.withValues(alpha: 0.35)),
        ),
      ),
      child: Row(
        children: [
          BngIconButton(
            Icons.arrow_back_rounded,
            key: const ValueKey('toolbox-back-button'),
            tooltip: '返回工具箱',
            onPressed: store.backToToolbox,
          ),
          const SizedBox(width: BngSpace.sm),
          _ToolIcon(
            icon: entry.icon,
            color: _toolColor(sub),
            size: 28,
          ),
          const SizedBox(width: BngSpace.sm),
          Text('工具箱', style: BngType.small.copyWith(color: c.muted)),
        ],
      ),
    );
  }

  Widget _subpageBody(BuildContext context, int sub) {
    return switch (sub) {
      1 => BackupScreen(store: store),
      2 => DedupScreen(store: store),
      3 => SharesPane(store: store),
      4 => RecyclePane(store: store),
      5 => OfflinePane(store: store),
      6 => ShareOpenPage(store: store),
      _ => _home(context),
    };
  }

  _ToolEntry _toolEntryFor(int subpage) {
    for (final t in _tools) {
      if (t.subpage == subpage) return t;
    }
    return _tools.first;
  }

  String _shortTime(String raw) {
    final t = DateTime.tryParse(raw);
    if (t == null) return raw;
    final local = t.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${local.month}-${two(local.day)} '
        '${two(local.hour)}:${two(local.minute)}';
  }

  Color _toolColor(int subpage) {
    switch (subpage) {
      case 1:
        return c.accent;
      case 2:
        return c.warning;
      case 3:
        return c.success;
      case 4:
        return c.danger;
      case 5:
        return c.video;
      case 6:
        return c.image;
    }
    return c.accent;
  }
}

class _ToolIcon extends StatelessWidget {
  const _ToolIcon({
    required this.icon,
    required this.color,
    this.size = 42,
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
