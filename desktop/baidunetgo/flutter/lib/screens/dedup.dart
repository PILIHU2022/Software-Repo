/// 查重页：扫描网盘重复文件，按重复组或按文件夹查看，选择副本移入回收站。
library;

import 'package:flutter/material.dart';

import '../core/models.dart';
import '../core/store.dart';
import '../design/motion.dart';
import '../design/tokens.dart';
import '../design/widgets.dart';
import 'file_preview.dart';

class DedupScreen extends StatefulWidget {
  const DedupScreen({super.key, required this.store});
  final AppStore store;

  @override
  State<DedupScreen> createState() => _DedupScreenState();
}

class _DedupScreenState extends State<DedupScreen> {
  AppStore get store => widget.store;

  @override
  void initState() {
    super.initState();
    store.refreshDedup();
  }

  @override
  Widget build(BuildContext context) {
    final dedup = store.dedup;
    final wide = MediaQuery.of(context).size.width >= 820;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(BngSpace.lg, BngSpace.lg, BngSpace.lg, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text('查重', style: BngType.display.copyWith(color: c.text)),
                  const Spacer(),
                  if (dedup.cached && !dedup.running) ...[
                    Text(
                      '当前使用缓存',
                      style: BngType.tiny.copyWith(color: c.muted),
                    ),
                    const SizedBox(width: BngSpace.sm),
                  ],
                  if (dedup.running)
                    BngButton('停止扫描',
                        filled: false,
                        icon: Icons.stop_rounded,
                        onPressed: store.cancelDedup)
                  else
                    BngButton(dedup.cached ? '手动刷新' : '重新扫描',
                        icon: Icons.search_rounded,
                        onPressed: () => store.scanDedup('/')),
                ],
              ),
              const SizedBox(height: BngSpace.md),
              Row(
                children: [
                  BngChip(
                    label: '${dedup.groups.length} 组重复',
                    icon: Icons.content_copy_rounded,
                  ),
                  const SizedBox(width: BngSpace.sm),
                  BngChip(
                    label: '可省 ${store.formatSize(dedup.reclaim)}',
                    color: c.success,
                    icon: Icons.savings_rounded,
                  ),
                  const SizedBox(width: BngSpace.sm),
                  if (dedup.stale)
                    BngChip(label: '网盘有变动，建议重扫', color: c.warning),
                  const Spacer(),
                  if (wide)
                    BngSegmented(
                      labels: const ['按重复组', '按文件夹'],
                      index: store.dedupByFolder ? 1 : 0,
                      compact: true,
                      onChanged: (i) => store.setDedupByFolder(i == 1),
                    ),
                ],
              ),
              const SizedBox(height: BngSpace.sm),
              Text(
                dedup.running
                    ? '正在扫描… ${dedup.dirs} 个文件夹 / ${dedup.files} 个文件'
                    : (dedup.scannedAt.isEmpty
                        ? '还没有扫描过，点「重新扫描」开始'
                        : '上次扫描：${_shortTime(dedup.scannedAt)} · ${dedup.files} 个文件 · 跳过 ${dedup.skipped}'),
                style: BngType.tiny.copyWith(color: c.muted),
              ),
              if (dedup.running) ...[
                const SizedBox(height: BngSpace.sm),
                BngProgress(value: dedup.files <= 0 ? 0 : 0.5),
              ],
              const SizedBox(height: BngSpace.sm),
              Wrap(
                spacing: BngSpace.sm,
                runSpacing: BngSpace.sm,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  BngButton('按默认选择',
                      filled: false,
                      icon: Icons.auto_awesome_rounded,
                      onPressed: store.chooseDedupDefaults),
                  BngButton('全不选',
                      filled: false, onPressed: store.clearDedupChosen),
                  BngButton(
                    '移入回收站（${store.dedupChosen.length}）',
                    icon: Icons.delete_outline_rounded,
                    danger: true,
                    onPressed: store.dedupChosen.isEmpty
                        ? null
                        : store.deleteDedupChosen,
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: BngSpace.sm),
        Expanded(child: _groups()),
      ],
    );
  }

  String _shortTime(String iso) {
    final t = DateTime.tryParse(iso);
    if (t == null) return iso;
    final local = t.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${local.month}-${two(local.day)} ${two(local.hour)}:${two(local.minute)}';
  }

  Widget _groups() {
    final groups = store.dedup.groups;
    if (groups.isEmpty) {
      return BngEmptyState(
        icon: Icons.content_copy_rounded,
        title: store.dedup.running ? '正在扫描…' : '没有发现重复文件',
        subtitle: '按文件大小和 MD5 判断，不会读取文件内容',
        action: store.dedup.running
            ? null
            : BngButton('扫描整个网盘',
                icon: Icons.search_rounded, onPressed: () => store.scanDedup('/')),
      );
    }
    final byFolder = store.dedupByFolder;
    final items = <Widget>[];
    if (!byFolder) {
      for (final g in groups) {
        items.add(_groupCard(g));
      }
    } else {
      final folders = <String, List<(DedupGroup, BngFile)>>{};
      for (final g in groups) {
        for (final f in g.files) {
          final dir = f.path.contains('/')
              ? f.path.substring(0, f.path.lastIndexOf('/'))
              : '/';
          folders.putIfAbsent(dir.isEmpty ? '/' : dir, () => []).add((g, f));
        }
      }
      for (final e in folders.entries) {
        items.add(BngCard(
          padding: const EdgeInsets.all(BngSpace.md),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.folder_rounded, size: 18, color: c.folder),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(e.key,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: BngType.bodyStrong.copyWith(color: c.text)),
                  ),
                  Text('${e.value.length} 个副本',
                      style: BngType.tiny.copyWith(color: c.muted)),
                ],
              ),
              for (final pair in e.value) _fileRow(pair.$2, pair.$1),
            ],
          ),
        ));
        items.add(const SizedBox(height: BngSpace.sm));
      }
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(
          BngSpace.lg, BngSpace.sm, BngSpace.lg, 140),
      children: items,
    );
  }

  Widget _groupCard(DedupGroup g) {
    final collapsed = store.collapsedGroups.contains(g.key);
    return Padding(
      padding: const EdgeInsets.only(bottom: BngSpace.sm),
      child: BngCard(
        padding: const EdgeInsets.all(BngSpace.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            InkWell(
              onTap: () => store.toggleGroupCollapsed(g.key),
              borderRadius: BorderRadius.circular(8),
              child: Row(
                children: [
                  Icon(
                    collapsed
                        ? Icons.chevron_right_rounded
                        : Icons.expand_more_rounded,
                    size: 20,
                    color: c.muted,
                  ),
                  const SizedBox(width: 4),
                  // 标题按剩余宽度伸缩：宽屏上紧跟着可省 chip（和原来的桌面排版
                  // 一样），手机上「N 份相同内容 · 大小」和 MD5 原来硬排在同一个
                  // Row 里、整行放不下而溢出，现在它缩到剩余宽度里最多折两行，
                  // 再多才省略，chip 因此始终留在行内。
                  Flexible(
                    child: Text(
                      '${g.files.length} 份相同内容 · ${store.formatSize(g.size)}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: BngType.bodyStrong.copyWith(color: c.text),
                    ),
                  ),
                  const SizedBox(width: BngSpace.sm),
                  BngChip(label: '可省 ${store.formatSize(g.reclaim)}', color: c.success),
                ],
              ),
            ),
            // MD5 单独一行，缩进到标题下面（箭头 20 + 间距 4），等宽小字灰显：
            // 32 位在手机上一行放不下，现在按字符折成两行完整显示，而不是被
            // Row 推出右边缘只剩前几位。
            const SizedBox(height: BngSpace.xs),
            Padding(
              padding: const EdgeInsets.only(left: 24),
              child: Text(g.md5,
                  style: BngType.mono.copyWith(color: c.muted)),
            ),
            if (!collapsed) ...[
              const SizedBox(height: BngSpace.xs),
              for (var i = 0; i < g.files.length; i++) ...[
                if (i > 0)
                  const BngListDivider(indent: 56, endIndent: 8, height: 1),
                _fileRow(g.files[i], g),
              ],
            ],
          ],
        ),
      ),
    );
  }

  Widget _fileRow(BngFile f, DedupGroup g) {
    final chosen = store.dedupChosen.contains(f.path);
    return BngPressable(
      scale: 0.99,
      child: Padding(
        padding: const EdgeInsets.only(top: 2),
        child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onSecondaryTap: () {
          previewFile(context, store, f);
        },
        child: Material(
          color: chosen ? c.danger.withValues(alpha: 0.08) : Colors.transparent,
          borderRadius: BorderRadius.circular(BngSpace.radiusSm),
          child: InkWell(
            borderRadius: BorderRadius.circular(BngSpace.radiusSm),
            onTap: () => store.toggleDedupChosen(f.path),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
              child: Row(
                children: [
                  Icon(
                    chosen ? Icons.check_circle_rounded : Icons.radio_button_unchecked,
                    size: 18,
                    color: chosen ? c.danger : c.muted,
                  ),
                  const SizedBox(width: BngSpace.sm),
                  FileLeading(file: f, size: 30, thumbnail: false),
                  const SizedBox(width: BngSpace.sm),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(f.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: BngType.small.copyWith(color: c.text)),
                        Text(f.path,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: BngType.tiny.copyWith(color: c.muted)),
                      ],
                    ),
                  ),
                  Text(store.formatTime(f.mtime),
                      style: BngType.tiny.copyWith(color: c.muted)),
                ],
              ),
            ),
          ),
        ),
      ),
      ),
    );
  }
}
