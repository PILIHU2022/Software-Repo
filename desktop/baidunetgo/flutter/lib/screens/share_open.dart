/// 打开别人的分享链接：输入链接与提取码，浏览分享里的文件，勾选后转存到网盘。
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/models.dart';
import '../core/store.dart';
import '../design/pickers.dart';
import '../design/motion.dart';
import '../design/tokens.dart';
import '../design/widgets.dart';

class ShareOpenPage extends StatefulWidget {
  const ShareOpenPage({super.key, required this.store, this.initialLink = ''});
  final AppStore store;
  final String initialLink;

  @override
  State<ShareOpenPage> createState() => _ShareOpenPageState();
}

class _ShareOpenPageState extends State<ShareOpenPage> {
  late final TextEditingController _link =
      TextEditingController(text: widget.initialLink);
  final TextEditingController _pwd = TextEditingController();
  bool _opening = false;
  String _error = '';
  String _dir = '/';
  final Set<String> _chosen = {};

  AppStore get store => widget.store;

  @override
  void dispose() {
    _link.dispose();
    _pwd.dispose();
    super.dispose();
  }

  /// 从一段文字里抓出链接和提取码（用户经常整段粘过来）。
  void _parsePaste(String text) {
    final linkMatch =
        RegExp(r'https?://pan\.baidu\.com/s/[A-Za-z0-9_\-]+').firstMatch(text);
    final pwdMatch = RegExp(r'(?:pwd|提取码|码)[=:：\s]*([A-Za-z0-9]{4})')
        .firstMatch(text);
    if (linkMatch != null) _link.text = linkMatch.group(0)!;
    if (pwdMatch != null) _pwd.text = pwdMatch.group(1)!;
    setState(() {});
  }

  Future<void> _open() async {
    final link = _link.text.trim();
    if (link.isEmpty) {
      setState(() => _error = '请先粘贴分享链接');
      return;
    }
    setState(() {
      _opening = true;
      _error = '';
    });
    final err = await store.openShare(link, _pwd.text.trim());
    if (!mounted) return;
    setState(() {
      _opening = false;
      _error = err ?? '';
      _dir = '/';
      _chosen.clear();
    });
  }

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text ?? '';
    if (text.isEmpty) return;
    _parsePaste(text);
  }

  Future<void> _into(BngFile f) async {
    setState(() => _dir = f.path.isEmpty ? '/${f.name}' : f.path);
    await store.openShareDir(_dir);
    if (mounted) setState(() {});
  }

  Future<void> _up() async {
    final parent = _dir.substring(0, _dir.lastIndexOf('/'));
    setState(() => _dir = parent.isEmpty ? '/' : parent);
    await store.openShareDir(_dir);
    if (mounted) setState(() {});
  }

  Future<void> _save() async {
    if (_chosen.isEmpty) {
      store.toast('请先选择要保存的文件', 'warning');
      return;
    }
    final dir = await showNetdiskDirPicker(context, store,
        initial: '/', title: '转存到哪个网盘文件夹');
    if (dir == null) return;
    final share = store.openedShare;
    if (share == null) return;
    final ids = store.openedShareFiles
        .where((f) => _chosen.contains(f.path))
        .map((f) => f.fsId)
        .toList();
    if (ids.isEmpty) return;
    await store.run(() async {
      await store.api.saveShare(share.token, ids, dir);
      _chosen.clear();
    }, success: '已转存 ${ids.length} 项到「$dir」');
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final share = store.openedShare;
    return Scaffold(
      backgroundColor: c.background,
      appBar: AppBar(
        backgroundColor: c.surface,
        surfaceTintColor: Colors.transparent,
        foregroundColor: c.text,
        title: const Text('打开分享链接'),
      ),
      body: share == null ? _form() : _browser(share),
    );
  }

  Widget _form() {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(BngSpace.lg),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: BngCard(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Container(
                      width: 42,
                      height: 42,
                      decoration: BoxDecoration(
                        color: c.accent.withValues(alpha: 0.16),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Icon(Icons.link_rounded, color: c.accent),
                    ),
                    const SizedBox(width: BngSpace.md),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('打开别人的分享',
                              style: BngType.heading.copyWith(color: c.text)),
                          Text('粘贴链接和提取码，浏览后转存到自己的网盘',
                              style: BngType.tiny.copyWith(color: c.muted)),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: BngSpace.lg),
                TextField(
                  controller: _link,
                  style: BngType.small.copyWith(color: c.text),
                  decoration: _decoration('https://pan.baidu.com/s/…'),
                ),
                const SizedBox(height: BngSpace.sm),
                TextField(
                  controller: _pwd,
                  maxLength: 4,
                  style: BngType.small.copyWith(color: c.text),
                  decoration: _decoration('提取码（没有可留空）'),
                ),
                if (_error.isNotEmpty) ...[
                  const SizedBox(height: BngSpace.xs),
                  Text(_error, style: BngType.small.copyWith(color: c.danger)),
                ],
                const SizedBox(height: BngSpace.md),
                Row(
                  children: [
                    BngButton('粘贴并识别', filled: false,
                        icon: Icons.content_paste_rounded, onPressed: _paste),
                    const Spacer(),
                    BngButton('打开', icon: Icons.login_rounded,
                        busy: _opening, onPressed: _open),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  InputDecoration _decoration(String hint) => InputDecoration(
        hintText: hint,
        hintStyle: BngType.small.copyWith(color: c.muted),
        filled: true,
        fillColor: c.surfaceHigh,
        counterText: '',
        contentPadding:
            const EdgeInsets.symmetric(horizontal: BngSpace.md, vertical: 12),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(BngSpace.radiusMd),
          borderSide: BorderSide.none,
        ),
      );

  Widget _browser(OpenedShare share) {
    final files = store.openedShareFiles;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(BngSpace.lg, BngSpace.md, BngSpace.lg, 0),
          child: Row(
            children: [
              if (_dir != '/')
                BngIconButton(Icons.arrow_upward_rounded,
                    tooltip: '上一级', onPressed: _up),
              Expanded(
                child: Text(
                  '${share.owner.isEmpty ? '分享' : share.owner} · $_dir',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: BngType.small.copyWith(color: c.muted),
                ),
              ),
              Text('已选 ${_chosen.length}',
                  style: BngType.small.copyWith(color: c.muted)),
            ],
          ),
        ),
        const SizedBox(height: BngSpace.sm),
        Expanded(
          child: files.isEmpty
              ? const BngEmptyState(
                  icon: Icons.folder_open_rounded, title: '这个分享是空的')
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(
                      BngSpace.lg, 0, BngSpace.lg, 100),
                  itemCount: files.length,
                  separatorBuilder: (_, __) => const BngListDivider(
                    indent: 68,
                    endIndent: 16,
                  ),
                  itemBuilder: (context, i) {
                    final f = files[i];
                    final checked = _chosen.contains(f.path);
                    return FileRow(
                      file: f,
                      selected: checked,
                      store: store,
                      selectionMode: true,
                      onTap: () {
                        if (f.isDir) {
                          _into(f);
                        } else {
                          setState(() {
                            if (!_chosen.remove(f.path)) _chosen.add(f.path);
                          });
                        }
                      },
                    );
                  },
                ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
                BngSpace.lg, BngSpace.sm, BngSpace.lg, BngSpace.md),
            child: Row(
              children: [
                BngButton('全选', filled: false, onPressed: () {
                  setState(() {
                    for (final f in files) {
                      if (!f.isDir) _chosen.add(f.path);
                    }
                  });
                }),
                const SizedBox(width: BngSpace.sm),
                BngButton('全不选', filled: false,
                    onPressed: () => setState(_chosen.clear)),
                const Spacer(),
                BngButton('转存到网盘',
                    icon: Icons.save_alt_rounded,
                    onPressed: _chosen.isEmpty ? null : _save),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
