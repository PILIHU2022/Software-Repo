/// 自适应外壳：宽屏用侧栏，窄屏用底部导航（上方带常用工具快捷条）。
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/audio_playback.dart';
import '../core/models.dart';
import '../core/store.dart';
import 'tokens.dart';
import 'widgets.dart';
import '../screens/backup.dart';
import '../screens/dedup.dart';
import '../screens/files.dart';
import '../screens/settings.dart';
import '../screens/toolbox.dart';
import '../screens/transfers.dart';
import '../screens/video_player_page.dart';
import 'motion.dart';

/// 主导航：选中下标沿用旧映射（0 文件 / 1 传输 / 4 设置），工具箱是 5。
const _primaryTabs = [
  (index: 0, label: '文件', icon: Icons.folder_rounded),
  (index: 1, label: '传输', icon: Icons.swap_vert_rounded),
  (index: 5, label: '工具箱', icon: Icons.widgets_rounded),
  (index: 4, label: '设置', icon: Icons.settings_rounded),
];

/// 手机底部导航上方的常用快捷条。备份 / 查重仍是高频入口，其余工具从
/// 工具箱首页进入，避免和首页卡片文案重复。
const _quickTools = [
  (subpage: 1, label: '备份', icon: Icons.cloud_upload_rounded),
  (subpage: 2, label: '查重', icon: Icons.content_copy_rounded),
];

/// 主界面外壳。
class AppShell extends StatefulWidget {
  const AppShell({super.key, required this.store});
  final AppStore store;

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  AppStore get store => widget.store;

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.of(context).size.width >= 820;
    final pageIndex = store.selectedTab.clamp(0, 5);
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        _handleBack(context);
      },
      child: _shellBody(context, wide, pageIndex),
    );
  }

  /// 返回键的行为：文件页在子目录时回到上一级；有选择/搜索时先清掉；
  /// 工具箱子页回到工具箱首页；其他页面回到文件页；再按一次才退出应用。
  void _handleBack(BuildContext context) {
    if (store.selectedTab == 0) {
      if (store.selection.isNotEmpty) {
        store.clearSelection();
        return;
      }
      if (store.searchQuery.isNotEmpty) {
        store.clearSearch();
        return;
      }
      final dir = store.listing.dir;
      if (dir != '/') {
        final parent = dir.substring(0, dir.lastIndexOf('/'));
        store.openDir(parent.isEmpty ? '/' : parent);
        return;
      }
    } else if (store.selectedTab == 5 && store.toolboxSubpage != 0) {
      store.backToToolbox();
      return;
    } else {
      store.selectTab(0);
      return;
    }
    // 网盘根目录且没有待取消的状态：交给系统退出。
    SystemNavigator.pop();
  }

  Widget _shellBody(BuildContext context, bool wide, int pageIndex) {
    final page = switch (pageIndex) {
      0 => FilesScreen(store: store),
      1 => TransfersScreen(store: store),
      2 => BackupScreen(store: store),
      3 => DedupScreen(store: store),
      4 => SettingsScreen(store: store),
      _ => ToolboxScreen(store: store),
    };

    return Scaffold(
      backgroundColor: c.background,
      body: SafeArea(
        child: Column(
          children: [
            // 音频顶栏固定在整个外壳最上方（宽屏窄屏都一样），有会话时才出现。
            _AudioTopBar(store: store),
            Expanded(
              child: Stack(
                children: [
                  wide
                      ? Row(
                          children: [
                            _Sidebar(store: store),
                            Expanded(
                              child: _ShellPageEntrance(
                                key: ValueKey('shell-page-$pageIndex'),
                                child: page,
                              ),
                            ),
                          ],
                        )
                      : _ShellPageEntrance(
                          key: ValueKey('shell-page-$pageIndex'),
                          child: page,
                        ),
                  if (!wide)
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      child: _BottomNav(store: store),
                    ),
                  if (!wide)
                    Positioned(
                      right: 14,
                      bottom: 122,
                      child: TransferSpeedPill(store: store, compact: true),
                    ),
                  ToastHost(store: store),
                  if (store.conflictRequest != null)
                    _ConflictDialog(store: store),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 宽屏侧栏。
class _Sidebar extends StatelessWidget {
  const _Sidebar({required this.store});
  final AppStore store;

  @override
  Widget build(BuildContext context) {
    final status = store.status;
    return Container(
      width: BngSpace.sidebar,
      padding: const EdgeInsets.fromLTRB(
        BngSpace.md,
        BngSpace.lg,
        BngSpace.md,
        BngSpace.lg,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: BngSpace.sm),
            child: Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: c.accent,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(Icons.cloud_rounded, color: c.onAccent, size: 24),
                ),
                const SizedBox(width: BngSpace.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'BaiduNetGo',
                        style: BngType.bodyStrong.copyWith(
                          color: c.text,
                          fontSize: 15,
                        ),
                      ),
                      Text(
                        status.fake ? '假网盘演示' : '我的网盘',
                        style: BngType.tiny.copyWith(color: c.muted),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: BngSpace.lg),
          Expanded(
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final t in _primaryTabs)
                    _NavItem(
                      key: ValueKey('sidebar-tab-${t.index}'),
                      label: t.label,
                      icon: t.icon,
                      selected: _primarySelected(store, t.index),
                      badge: _badge(store, t.index),
                      onTap: () => _select(store, t.index),
                    ),
                ],
              ),
            ),
          ),
          // 矮窗口里侧栏本来就紧：胶囊只在还有地方时出现，免得把账户卡挤出窗口。
          if (MediaQuery.sizeOf(context).height >= 600)
            Padding(
              padding: const EdgeInsets.only(bottom: BngSpace.md),
              child: TransferSpeedPill(store: store),
            ),
          _AccountCard(store: store),
        ],
      ),
    );
  }

  void _select(AppStore store, int i) {
    if (i == 5) {
      _openToolboxHome(store);
      return;
    }
    store.selectTab(i);
    _afterSelect(store, i);
  }
}

void _openToolboxHome(AppStore store) {
  store.openToolboxTool(0);
  store.refreshBackup();
  if (store.isAndroid) store.loadAlbums();
}

void _openToolboxTool(AppStore store, int subpage) {
  store.openToolboxTool(subpage);
  if (subpage == 1) {
    store.refreshBackup();
    if (store.isAndroid) store.loadAlbums();
  } else if (subpage == 2) {
    store.refreshDedup();
  }
}

bool _toolSelected(AppStore store, int subpage) {
  if (store.selectedTab == 5 && store.toolboxSubpage == subpage) return true;
  if (store.selectedTab == 2 && subpage == 1) return true;
  if (store.selectedTab == 3 && subpage == 2) return true;
  return false;
}

bool _primarySelected(AppStore store, int index) {
  if (index == 5) {
    return store.selectedTab == 5 ||
        store.selectedTab == 2 ||
        store.selectedTab == 3;
  }
  return store.selectedTab == index;
}

void _afterSelect(AppStore store, int i) {
  switch (i) {
    case 1:
      store.refreshTransfers();
    case 2:
      store.refreshBackup();
      if (store.isAndroid) store.loadAlbums();
    case 3:
      store.refreshDedup();
  }
}

int? _badge(AppStore store, int i) {
  switch (i) {
    case 1:
      final n = store.transfers.active;
      return n > 0 ? n : null;
    case 3:
      final g = store.dedup.groups.length;
      return g > 0 ? g : null;
  }
  return null;
}

class _ShellPageEntrance extends StatelessWidget {
  const _ShellPageEntrance({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (bngAnimationsDisabled(context)) return child;
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 0, end: 1),
      duration: BngMotion.panel,
      curve: BngMotion.curveDecelerate,
      child: child,
      builder: (context, value, child) => Transform.translate(
        offset: Offset(0, 10 * (1 - value)),
        child: child,
      ),
    );
  }
}

class _NavItem extends StatefulWidget {
  const _NavItem({
    super.key,
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
    this.badge,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;
  final int? badge;

  @override
  State<_NavItem> createState() => _NavItemState();
}

class _NavItemState extends State<_NavItem> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final selected = widget.selected;
    final bg = selected
        ? c.accent
        : _hovered
        ? c.accent.withValues(alpha: 0.08)
        : Colors.transparent;
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: BngPressable(
        scale: 0.98,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: AnimatedContainer(
            duration: BngMotion.panel,
            curve: BngMotion.curveDecelerate,
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(BngSpace.radiusMd),
            ),
            child: Material(
              type: MaterialType.transparency,
              child: InkWell(
                borderRadius: BorderRadius.circular(BngSpace.radiusMd),
                onTap: widget.onTap,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: BngSpace.md,
                    vertical: 11,
                  ),
                  child: Row(
                    children: [
                      AnimatedContainer(
                        duration: BngMotion.fade,
                        curve: BngMotion.curve,
                        width: 3,
                        height: selected ? 20 : 0,
                        margin: EdgeInsets.only(right: selected ? 8 : 0),
                        decoration: BoxDecoration(
                          color: selected ? c.onAccent : c.accent,
                          borderRadius: BorderRadius.circular(3),
                        ),
                      ),
                      Icon(
                        widget.icon,
                        size: 20,
                        color: selected ? c.onAccent : c.muted,
                      ),
                      const SizedBox(width: BngSpace.md),
                      Expanded(
                        child: Text(
                          widget.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: BngType.body.copyWith(
                            color: selected ? c.onAccent : c.text,
                            fontWeight: selected
                                ? FontWeight.w600
                                : FontWeight.w500,
                          ),
                        ),
                      ),
                      if (widget.badge != null) ...[
                        const SizedBox(width: BngSpace.xs),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: selected
                                ? c.onAccent.withValues(alpha: 0.22)
                                : c.surfaceHigher,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            '${widget.badge}',
                            style: BngType.tiny.copyWith(
                              color: selected ? c.onAccent : c.muted,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 侧栏底部的账户卡片。
class _AccountCard extends StatelessWidget {
  const _AccountCard({required this.store});
  final AppStore store;

  @override
  Widget build(BuildContext context) {
    final user = store.status.user;
    final quota = store.status.quota;
    return BngCard(
      padding: const EdgeInsets.all(BngSpace.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              _Avatar(url: user?.avatarUrl ?? '', size: 34),
              const SizedBox(width: BngSpace.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      user?.name ?? '未登录',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: BngType.small.copyWith(
                        color: c.text,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if ((user?.vipLabel ?? '').isNotEmpty)
                      Text(
                        user!.vipLabel,
                        style: BngType.tiny.copyWith(color: c.warning),
                      ),
                  ],
                ),
              ),
            ],
          ),
          if (quota != null) ...[
            const SizedBox(height: BngSpace.sm),
            BngProgress(value: quota.fraction, height: 5),
            const SizedBox(height: 5),
            Text(
              '${store.formatSize(quota.used)} / ${store.formatSize(quota.total)}',
              style: BngType.tiny.copyWith(color: c.muted),
            ),
          ],
        ],
      ),
    );
  }
}

/// 头像。
class _Avatar extends StatelessWidget {
  const _Avatar({required this.url, required this.size});
  final String url;
  final double size;

  @override
  Widget build(BuildContext context) {
    if (url.isNotEmpty) {
      return ClipOval(
        child: Image.network(
          url,
          width: size,
          height: size,
          fit: BoxFit.cover,
          errorBuilder: (_, __, ___) => _fallback(),
        ),
      );
    }
    return _fallback();
  }

  Widget _fallback() => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      color: c.accent.withValues(alpha: 0.18),
      shape: BoxShape.circle,
    ),
    child: Icon(Icons.person_rounded, size: size * 0.55, color: c.accent),
  );
}

/// 窄屏底部导航。
class _BottomNav extends StatelessWidget {
  const _BottomNav({required this.store});
  final AppStore store;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
            decoration: BoxDecoration(
              color: c.surfaceHigh.withValues(alpha: 0.96),
              borderRadius: BorderRadius.circular(BngSpace.radiusPill),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.2),
                  blurRadius: 18,
                  offset: const Offset(0, 6),
                ),
              ],
            ),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final t in _quickTools)
                    _QuickToolButton(
                      key: ValueKey('quick-tool-${t.subpage}'),
                      label: t.label,
                      icon: t.icon,
                      selected: _toolSelected(store, t.subpage),
                      onTap: () => _openToolboxTool(store, t.subpage),
                    ),
                ],
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
          child: Container(
            decoration: BoxDecoration(
              color: c.surfaceHigh.withValues(alpha: 0.96),
              borderRadius: BorderRadius.circular(BngSpace.radiusPill),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.25),
                  blurRadius: 24,
                  offset: const Offset(0, 8),
                ),
              ],
            ),
            child: NavigationBar(
              height: 66,
              backgroundColor: Colors.transparent,
              indicatorColor: c.accent.withValues(alpha: 0.22),
              labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
              selectedIndex: _bottomIndex(store),
              onDestinationSelected: (i) => _bottomSelect(store, i),
              destinations: [
                for (final t in _primaryTabs)
                  NavigationDestination(
                    icon: Icon(t.icon, color: c.muted),
                    selectedIcon: Icon(t.icon, color: c.accent),
                    label: t.label,
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

int _bottomIndex(AppStore store) {
  switch (store.selectedTab) {
    case 0:
      return 0;
    case 1:
      return 1;
    case 4:
      return 3;
    default:
      return 2;
  }
}

void _bottomSelect(AppStore store, int i) {
  switch (i) {
    case 0:
      store.selectTab(0);
    case 1:
      store.selectTab(1);
      _afterSelect(store, 1);
    case 2:
      _openToolboxHome(store);
    case 3:
      store.selectTab(4);
  }
}

class _QuickToolButton extends StatelessWidget {
  const _QuickToolButton({
    super.key,
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return BngPressable(
      scale: 0.95,
      child: AnimatedContainer(
        duration: BngMotion.fade,
        curve: BngMotion.curve,
        decoration: BoxDecoration(
          color: selected
              ? c.accent.withValues(alpha: 0.18)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(BngSpace.radiusPill),
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: BorderRadius.circular(BngSpace.radiusPill),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, size: 13, color: selected ? c.accent : c.muted),
                  const SizedBox(width: 4),
                  Text(
                    label,
                    style: BngType.tiny.copyWith(
                      color: selected ? c.accent : c.text,
                      fontWeight: FontWeight.w600,
                    ),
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

/// 备份冲突里的时间（RFC3339）转成本机 `YYYY-MM-DD HH:MM`。
///
/// 空串是平台或网盘没有给时间，显示「—」；解析不了的字符串原样显示，免得把
/// 空时间画成 1970 年。
String _conflictTimeText(String iso) {
  final raw = iso.trim();
  if (raw.isEmpty) return '—';
  final t = DateTime.tryParse(raw);
  if (t == null) return raw;
  final local = t.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${local.year}-${two(local.month)}-${two(local.day)} '
      '${two(local.hour)}:${two(local.minute)}';
}

/// 备份冲突的全局询问。
class _ConflictDialog extends StatefulWidget {
  const _ConflictDialog({required this.store});
  final AppStore store;

  @override
  State<_ConflictDialog> createState() => _ConflictDialogState();
}

class _ConflictDialogState extends State<_ConflictDialog> {
  List<int>? _choices;
  int _forRun = -1;

  @override
  Widget build(BuildContext context) {
    final store = widget.store;
    final req = store.conflictRequest!;
    if (_forRun != req.runId) {
      _forRun = req.runId;
      _choices = List<int>.filled(req.conflicts.length, 1); // 默认跳过
    }
    final choices = _choices!;
    final anySameMd5 = req.conflicts.any((f) => f.sameMd5);
    return Positioned.fill(
      child: Container(
        color: Colors.black.withValues(alpha: 0.55),
        alignment: Alignment.center,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640, maxHeight: 620),
          child: Builder(
            builder: (context) {
              final card = BngCard(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text('备份冲突', style: BngType.title.copyWith(color: c.text)),
                    const SizedBox(height: 6),
                    Text(
                      '云端已有 ${req.conflicts.length} 个同名文件：覆盖=上传本机版本，跳过=保留云端版本。'
                      '${anySameMd5 ? '标着「MD5 相同」的与云端内容完全一致（内容 MD5 相同：云端副本非本应用记录或元数据不同，可直接跳过）。' : ''}',
                      style: BngType.small.copyWith(color: c.muted),
                    ),
                    const SizedBox(height: BngSpace.md),
                    Flexible(
                      child: ListView.separated(
                        shrinkWrap: true,
                        itemCount: req.conflicts.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 6),
                        itemBuilder: (context, i) =>
                            _conflictRow(store, req.conflicts[i], i, choices),
                      ),
                    ),
                    const SizedBox(height: BngSpace.lg),
                    // 页面 / 窗口变窄时两个按钮自动换行，不会把「保存并继续上传」挤出屏幕。
                    Wrap(
                      alignment: WrapAlignment.end,
                      spacing: BngSpace.sm,
                      runSpacing: BngSpace.sm,
                      children: [
                        BngButton(
                          '取消（停止备份）',
                          filled: false,
                          onPressed: () => store.cancelConflicts(),
                        ),
                        BngButton(
                          '保存并继续上传',
                          onPressed: () =>
                              store.answerConflicts(req.runId, choices),
                        ),
                      ],
                    ),
                  ],
                ),
              );
              if (!bngAnimationsDisabled(context)) {
                return TweenAnimationBuilder<double>(
                  tween: Tween<double>(begin: 0, end: 1),
                  duration: BngMotion.panel,
                  curve: BngMotion.curveDecelerate,
                  child: card,
                  builder: (context, value, child) => Transform.scale(
                    scale: 0.94 + 0.06 * value,
                    child: Transform.translate(
                      offset: Offset(0, 10 * (1 - value)),
                      child: child,
                    ),
                  ),
                );
              }
              return card;
            },
          ),
        ),
      ),
    );
  }

  /// 一条冲突：文件名、两边的大小 / 时间、完整 MD5 与处理选择。
  ///
  /// 窄屏上不能把「覆盖 / 跳过」挤在文件信息右边（会溢出），所以信息占满整行、
  /// 选择控件放下面，并用 Wrap 保证按钮 / 分段控件能换行。
  Widget _conflictRow(
    AppStore store,
    BackupConflict f,
    int i,
    List<int> choices,
  ) {
    final localMd5 = f.localMd5.trim();
    final remoteMd5 = f.remoteMd5.trim();
    final localLine = [
      '本机 ${store.formatSize(f.localSize)}',
      '修改 ${_conflictTimeText(f.localMod)}',
      if (f.localCreated.trim().isNotEmpty)
        '创建 ${_conflictTimeText(f.localCreated)}',
    ].join(' · ');
    final remoteLine = [
      '云端 ${store.formatSize(f.remoteSize)}',
      '修改 ${_conflictTimeText(f.remoteMod)}',
      if (f.remoteCreated.trim().isNotEmpty)
        '创建 ${_conflictTimeText(f.remoteCreated)}',
    ].join(' · ');
    final md5Note = _md5Note(f);
    return Container(
      padding: const EdgeInsets.all(BngSpace.md),
      decoration: BoxDecoration(
        color: c.surfaceHigh,
        borderRadius: BorderRadius.circular(BngSpace.radiusMd),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            f.rel.isEmpty ? f.local : f.rel,
            maxLines: 3,
            softWrap: true,
            overflow: TextOverflow.ellipsis,
            style: BngType.small.copyWith(color: c.text),
          ),
          const SizedBox(height: 4),
          // 本机 / 云端的大小与时间分行；时间从 RFC3339 转成本机时间。
          Text(
            localLine,
            softWrap: true,
            style: BngType.tiny.copyWith(color: c.muted),
          ),
          Text(
            remoteLine,
            softWrap: true,
            style: BngType.tiny.copyWith(color: c.muted),
          ),
          const SizedBox(height: 4),
          // 完整 MD5 分行展示，等宽字体方便逐位对照；窄屏允许折行。
          Text(
            '本机 MD5：${localMd5.isEmpty ? '—' : localMd5}',
            softWrap: true,
            style: BngType.mono.copyWith(fontSize: 11, color: c.muted),
          ),
          Text(
            '云端 MD5：${remoteMd5.isEmpty ? '—' : remoteMd5}',
            softWrap: true,
            style: BngType.mono.copyWith(fontSize: 11, color: c.muted),
          ),
          if (f.sameMd5) ...[
            const SizedBox(height: 6),
            Wrap(
              spacing: BngSpace.sm,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                BngChip(
                  label: 'MD5 相同',
                  icon: Icons.check_rounded,
                  color: c.success,
                ),
              ],
            ),
          ],
          if (md5Note != null) ...[
            const SizedBox(height: 4),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 1),
                  child: Icon(
                    Icons.info_outline_rounded,
                    size: 12,
                    color: c.muted,
                  ),
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: Text(
                    md5Note,
                    softWrap: true,
                    style: BngType.tiny.copyWith(color: c.muted),
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(height: BngSpace.sm),
          Wrap(
            alignment: WrapAlignment.end,
            spacing: BngSpace.sm,
            runSpacing: BngSpace.sm,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              BngSegmented(
                labels: const ['覆盖', '跳过'],
                index: choices[i],
                compact: true,
                onChanged: (v) => setState(() => choices[i] = v),
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// 两边 MD5 为什么看起来一样 / 不一样，或为什么不能比较。
  String? _md5Note(BackupConflict f) {
    if (f.encrypted) {
      return '加密备份：云端是 OpenPGP（.gpg）密文，大小与云端 MD5 都是密文值，不能和本机明文比较。';
    }
    if (f.remoteMd5.trim().isEmpty) {
      return '云端没有提供 MD5，无法判断两份内容是否一致。';
    }
    if (f.localMd5.trim().isEmpty) {
      return '本机没有提供 MD5，无法判断两份内容是否一致。';
    }
    return null;
  }
}

/// 全局网速胶囊：有传输在跑时浮在外壳上，显示下载 / 上传的速度与任务数；
/// 点一下跳到传输页。没有传输时什么都不画。
class TransferSpeedPill extends StatelessWidget {
  const TransferSpeedPill({
    super.key,
    required this.store,
    this.compact = false,
  });

  final AppStore store;

  /// 手机上的浮层用更窄的内边距，桌面侧栏里稍宽。
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final t = store.transfers;
    if (!t.anyActive) return const SizedBox.shrink();
    final chip = BngType.tiny.copyWith(
      color: c.text,
      fontWeight: FontWeight.w600,
    );
    final speeds = <Widget>[];
    Widget speed(IconData icon, double bytes, Color color) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 13, color: color),
        const SizedBox(width: 3),
        Text(formatSpeedText(bytes), style: chip),
      ],
    );
    if (t.downSpeed > 0)
      speeds.add(speed(Icons.download_rounded, t.downSpeed, c.success));
    if (t.upSpeed > 0)
      speeds.add(speed(Icons.upload_rounded, t.upSpeed, c.accent));
    if (speeds.isEmpty) {
      speeds.add(
        Text(
          t.queued > 0 ? '排队 ${t.queued}' : '连接中…',
          style: chip.copyWith(color: c.muted),
        ),
      );
    }
    speeds.add(
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
        decoration: BoxDecoration(
          color: c.accent.withValues(alpha: 0.18),
          borderRadius: BorderRadius.circular(BngSpace.radiusPill),
        ),
        child: Text(
          '${t.active} 项',
          style: BngType.tiny.copyWith(
            color: c.accent,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
    return Material(
      color: c.surfaceHigh.withValues(alpha: 0.96),
      borderRadius: BorderRadius.circular(BngSpace.radiusPill),
      elevation: 2,
      child: InkWell(
        borderRadius: BorderRadius.circular(BngSpace.radiusPill),
        onTap: () => store.selectTab(1),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: compact
                ? MediaQuery.sizeOf(context).width * 0.82
                : BngSpace.sidebar,
          ),
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: compact ? 12 : 14,
              vertical: 8,
            ),
            child: Wrap(
              spacing: 10,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: speeds,
            ),
          ),
        ),
      ),
    );
  }
}

/// 应用级音频顶栏：有音频会话时固定在外壳最上方（宽屏、窄屏都一样），在页面
/// 内容之上。左边是播放/暂停（缓冲时转圈），中间是文件名、已播/总时长、一条
/// 进度条和最下面一行状态（播放中 / 缓冲 / 暂停 / 播完 / 失败，带类型与大小），
/// 最右侧是关闭按钮：停止播放并收起顶栏。点中间那块回到音频播放页。
///
/// 它监听的是 [AppStore.audio] 而不是 AppStore：播放进度每 500 ms 变一次，
/// 不能让整个外壳跟着重画。
class _AudioTopBar extends StatelessWidget {
  const _AudioTopBar({required this.store});
  final AppStore store;

  @override
  Widget build(BuildContext context) {
    final audio = store.audio;
    return ListenableBuilder(
      listenable: audio,
      builder: (context, _) {
        if (!audio.active) return const SizedBox.shrink();
        final state = audio.state;
        final file = audio.file;
        return Material(
          key: const ValueKey('audio-topbar'),
          color: c.surfaceHigh,
          elevation: 2,
          child: Container(
            decoration: BoxDecoration(
              border: Border(
                bottom: BorderSide(color: c.outline.withValues(alpha: 0.6)),
              ),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
            child: Row(
              children: [
                _playButton(audio, state),
                Expanded(
                  child: InkWell(
                    key: const ValueKey('audio-topbar-info'),
                    borderRadius: BorderRadius.circular(BngSpace.radiusSm),
                    onTap: () => _openPlayer(context),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 6,
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  file?.name ?? '音频',
                                  key: const ValueKey('audio-topbar-name'),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: BngType.small.copyWith(
                                    color: c.text,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                              const SizedBox(width: BngSpace.sm),
                              Text(
                                '${audioClock(state.position)} / '
                                '${audioClock(state.duration)}',
                                key: const ValueKey('audio-topbar-time'),
                                style: BngType.tiny.copyWith(
                                  color: c.muted,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          ClipRRect(
                            borderRadius: BorderRadius.circular(999),
                            child: LinearProgressIndicator(
                              key: const ValueKey('audio-topbar-progress'),
                              value: state.progress,
                              minHeight: 4,
                              backgroundColor: c.progressTrack,
                              valueColor: AlwaysStoppedAnimation(
                                c.progressFill(
                                  state.hasError ? c.danger : c.accent,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            _statusText(audio, state),
                            key: const ValueKey('audio-topbar-status'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: BngType.tiny.copyWith(
                              color: state.hasError ? c.danger : c.muted,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                IconButton(
                  key: const ValueKey('audio-topbar-close'),
                  tooltip: '关闭播放',
                  icon: const Icon(Icons.close_rounded),
                  color: c.muted,
                  visualDensity: VisualDensity.compact,
                  onPressed: () => store.audio.stop(),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _playButton(AudioPlaybackController audio, AudioPlaybackState state) {
    final Widget icon;
    if (state.buffering && !audio.showPause && !state.hasError) {
      // 刚开始缓冲：转个圈比一直显示「播放」诚实。
      icon = SizedBox(
        width: 18,
        height: 18,
        child: CircularProgressIndicator(strokeWidth: 2, color: c.accent),
      );
    } else {
      icon = Icon(
        state.ended
            ? Icons.replay_rounded
            : (audio.showPause
                  ? Icons.pause_rounded
                  : Icons.play_arrow_rounded),
        size: 24,
        color: state.hasError ? c.danger : c.accent,
      );
    }
    return IconButton(
      key: const ValueKey('audio-topbar-play'),
      tooltip: audio.showPause ? '暂停' : '播放',
      visualDensity: VisualDensity.compact,
      onPressed: audio.toggle,
      icon: icon,
    );
  }

  /// 第二行状态：「正在播放 · WAV 音频 · 153 KB」。出错时只说错误。
  ///
  /// 文件类型与大小放在这里（而不是另起一行），430 与 360 宽的手机上都放得下。
  String _statusText(AudioPlaybackController audio, AudioPlaybackState state) {
    if (audio.error.isNotEmpty) {
      final code = state.errorCode;
      return code.isEmpty ? audio.error : '${audio.error}（$code）';
    }
    final file = audio.file;
    final info = file == null
        ? '音频'
        : '${audioTypeLabel(audio.mime, file.name)} · '
              '${formatBytesText(file.size)}';
    if (state.buffering && !audio.showPause) {
      return state.hasDuration
          ? '正在缓冲 ${state.bufferedPercent}% · $info'
          : '正在缓冲… · $info';
    }
    if (state.ended) return '已播完 · $info';
    if (audio.showPause) return '正在播放 · $info';
    return '已暂停 · $info';
  }

  /// 点顶栏中间回到音频播放页（同一个会话，不会从头开始）。
  void _openPlayer(BuildContext context) {
    final audio = store.audio;
    final file = audio.file;
    if (file == null || audio.url.isEmpty) return;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        fullscreenDialog: true,
        builder: (_) => VideoPlayerPage.audio(
          store: store,
          file: file,
          url: audio.url,
          mime: audio.mime,
        ),
      ),
    );
  }
}
