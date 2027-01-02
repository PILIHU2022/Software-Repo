/// 更多：分享管理、回收站、离线下载。桌面走侧栏，手机从文件页的「更多」进入。
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/models.dart';
import '../core/store.dart';
import '../design/pickers.dart';
import '../design/motion.dart';
import '../design/tokens.dart';
import '../design/widgets.dart';
import 'share_open.dart';

class MoreScreen extends StatefulWidget {
  const MoreScreen({super.key, required this.store, this.initial = 0});
  final AppStore store;
  final int initial;

  @override
  State<MoreScreen> createState() => _MoreScreenState();
}

class _MoreScreenState extends State<MoreScreen> {
  late int _tab = widget.initial;
  bool _loaded = false;

  AppStore get store => widget.store;
  static const _labels = ['分享', '回收站', '离线下载'];

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_loaded) {
      _loaded = true;
      _refresh();
    }
  }

  void _refresh() {
    switch (_tab) {
      case 0:
        store.refreshShares();
      case 1:
        store.refreshRecycle();
      case 2:
        store.refreshOfflines();
    }
  }

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.of(context).size.width >= 820;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(
            wide ? BngSpace.lg : BngSpace.md,
            wide ? BngSpace.lg : BngSpace.md,
            BngSpace.md,
            0,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '更多',
                style: (wide ? BngType.display : BngType.title).copyWith(
                  color: c.text,
                ),
              ),
              const SizedBox(height: BngSpace.md),
              BngSegmented(
                labels: _labels,
                index: _tab,
                onChanged: (i) {
                  setState(() => _tab = i);
                  _refresh();
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: BngSpace.sm),
        Expanded(
          child: switch (_tab) {
            0 => _shares(),
            1 => _recycle(),
            _ => _offline(),
          },
        ),
      ],
    );
  }

  // --- 分享 -----------------------------------------------------------

  Widget _shares() {
    final items = store.shareItems;
    final open = BngButton(
      '打开分享链接',
      icon: Icons.add_link_rounded,
      onPressed: _openShareLink,
    );
    if (items.isEmpty) {
      return BngEmptyState(
        icon: Icons.share_rounded,
        title: '还没有分享链接',
        subtitle: '在文件页长按文件，选「分享」创建一条；也可以打开别人的链接',
        action: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            open,
            const SizedBox(height: BngSpace.sm),
            BngButton('刷新', filled: false, onPressed: store.refreshShares),
          ],
        ),
      );
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(
        BngSpace.lg,
        BngSpace.sm,
        BngSpace.lg,
        140,
      ),
      children: [
        Row(
          children: [
            BngButton(
              '打开分享链接',
              filled: false,
              icon: Icons.add_link_rounded,
              onPressed: _openShareLink,
            ),
            const Spacer(),
            BngButton('刷新', filled: false, onPressed: store.refreshShares),
          ],
        ),
        const SizedBox(height: BngSpace.sm),
        for (final s in items) _shareCard(s),
      ],
    );
  }

  Widget _shareCard(ShareItem s) {
    return Padding(
      padding: const EdgeInsets.only(bottom: BngSpace.sm),
      child: BngCard(
        padding: const EdgeInsets.all(BngSpace.md),
        child: Row(
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: c.accent.withValues(alpha: 0.16),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(Icons.link_rounded, color: c.accent, size: 20),
            ),
            const SizedBox(width: BngSpace.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SelectableText(
                    s.link.isEmpty
                        ? '（无链接）'
                        : 'https://pan.baidu.com/s/${s.link}',
                    maxLines: 1,
                    style: BngType.small.copyWith(
                      color: s.expired ? c.muted : c.text,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    [
                      s.path.isEmpty ? '—' : s.path,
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
            BngChip(
              label: s.expired ? '已失效' : '有效',
              color: s.expired ? c.muted : c.success,
            ),
            const SizedBox(width: 6),
            BngIconButton(
              Icons.copy_rounded,
              tooltip: '复制链接',
              onPressed: () async {
                final text = s.link.startsWith('http')
                    ? s.link
                    : 'https://pan.baidu.com/s/${s.link}';
                await Clipboard.setData(ClipboardData(text: text));
                store.toast('已复制分享链接');
              },
            ),
            BngIconButton(
              Icons.link_off_rounded,
              tooltip: '取消分享',
              color: c.danger,
              onPressed: () => store.cancelShare(s.id),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _openShareLink() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => ShareOpenPage(store: store)),
    );
    store.refreshShares();
  }

  // --- 回收站 ---------------------------------------------------------

  Widget _recycle() {
    final items = store.recycleItems;
    if (items.isEmpty) {
      return BngEmptyState(
        icon: Icons.delete_outline_rounded,
        title: '回收站是空的',
        subtitle: '删除的文件会先移到这里，30 天内可以还原',
        action: BngButton('刷新', filled: false, onPressed: store.refreshRecycle),
      );
    }
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: BngSpace.lg),
          child: Row(
            children: [
              Text(
                '${items.length} 项',
                style: BngType.small.copyWith(color: c.muted),
              ),
              const Spacer(),
              BngButton(
                '清空回收站',
                filled: false,
                danger: true,
                onPressed: store.emptyRecycle,
              ),
            ],
          ),
        ),
        Expanded(
          child: ListView.separated(
            padding: const EdgeInsets.fromLTRB(
              BngSpace.lg,
              BngSpace.sm,
              BngSpace.lg,
              140,
            ),
            itemCount: items.length,
            separatorBuilder: (_, __) => const BngListDivider(
              height: 10,
              indent: 8,
              endIndent: 8,
            ),
            itemBuilder: (context, i) {
              final it = items[i];
              return Padding(
                padding: const EdgeInsets.only(bottom: BngSpace.sm),
                child: BngCard(
                  padding: const EdgeInsets.all(BngSpace.md),
                  child: Row(
                    children: [
                      FileLeading(file: it.file, size: 34),
                      const SizedBox(width: BngSpace.md),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              it.file.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: BngType.small.copyWith(color: c.text),
                            ),
                            Text(
                              '${store.formatSize(it.file.size)} · 还有 ${it.leftDays} 天',
                              style: BngType.tiny.copyWith(color: c.muted),
                            ),
                          ],
                        ),
                      ),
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
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  // --- 离线下载 -------------------------------------------------------

  Widget _offline() {
    final items = store.offlineTasks;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: BngSpace.lg),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  '把磁力链、HTTP 直链或种子交给网盘离线下载',
                  style: BngType.tiny.copyWith(color: c.muted),
                ),
              ),
              const SizedBox(width: BngSpace.sm),
              BngButton(
                '新建离线任务',
                icon: Icons.add_link_rounded,
                onPressed: _newOffline,
              ),
            ],
          ),
        ),
        const SizedBox(height: BngSpace.sm),
        Expanded(
          child: items.isEmpty
              ? BngEmptyState(
                  icon: Icons.cloud_download_rounded,
                  title: '还没有离线任务',
                  subtitle: '点「新建离线任务」粘贴链接',
                  action: BngButton(
                    '刷新',
                    filled: false,
                    onPressed: store.refreshOfflines,
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(
                    BngSpace.lg,
                    0,
                    BngSpace.lg,
                    140,
                  ),
                  itemCount: items.length,
                  separatorBuilder: (_, __) => const BngListDivider(
                    height: 10,
                    indent: 8,
                    endIndent: 8,
                  ),
                  itemBuilder: (context, i) {
                    final t = items[i];
                    return Padding(
                      padding: const EdgeInsets.only(bottom: BngSpace.sm),
                      child: BngCard(
                        padding: const EdgeInsets.all(BngSpace.md),
                        child: Row(
                          children: [
                            Icon(
                              t.status == 0
                                  ? Icons.check_circle_rounded
                                  : Icons.downloading_rounded,
                              color: t.status == 0 ? c.success : c.accent,
                              size: 22,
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
                                    style: BngType.small.copyWith(
                                      color: c.text,
                                    ),
                                  ),
                                  Text(
                                    '${t.statusText} · ${store.formatSize(t.size)}'
                                    '${t.savePath.isEmpty ? '' : ' → ${t.savePath}'}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: BngType.tiny.copyWith(
                                      color: c.muted,
                                    ),
                                  ),
                                ],
                              ),
                            ),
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
                          ],
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Future<void> _newOffline() async {
    final source = await showBngPrompt(
      context,
      title: '新建离线下载',
      hint: '磁力链 / HTTP 直链 / 种子地址',
    );
    if (source == null) return;
    final dir = await showNetdiskDirPicker(
      context,
      store,
      initial: '/',
      title: '保存到哪个网盘文件夹',
    );
    if (dir == null) return;
    await store.addOffline(source, dir);
  }
}
