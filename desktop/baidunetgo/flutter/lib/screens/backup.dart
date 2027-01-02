/// 备份页：文件夹备份与相册备份（Android），加密方式与密钥，运行进度。
library;

import 'package:flutter/material.dart';

import '../core/core_host.dart';
import '../core/models.dart';
import '../core/store.dart';
import '../design/backup_status_card.dart';
import '../design/tokens.dart';
import '../design/pickers.dart';
import '../design/widgets.dart';

class BackupScreen extends StatefulWidget {
  const BackupScreen({super.key, required this.store});
  final AppStore store;

  @override
  State<BackupScreen> createState() => _BackupScreenState();
}

class _BackupScreenState extends State<BackupScreen> {
  int _segment = 0; // 0 文件夹 1 相册

  AppStore get store => widget.store;

  @override
  void initState() {
    super.initState();
    store.refreshBackup();
    if (store.isAndroid) store.loadAlbums();
  }

  @override
  Widget build(BuildContext context) {
    final backup = store.backup;
    return ListView(
      padding: const EdgeInsets.fromLTRB(
        BngSpace.lg,
        BngSpace.lg,
        BngSpace.lg,
        140,
      ),
      children: [
        Row(
          children: [
            Text('备份', style: BngType.display.copyWith(color: c.text)),
            const Spacer(),
            if (backup.running || backup.paused) ...[
              if (backup.paused)
                BngButton(
                  '继续',
                  filled: false,
                  icon: Icons.play_arrow_rounded,
                  onPressed: store.resumeBackup,
                )
              else
                BngButton(
                  '暂停',
                  filled: false,
                  icon: Icons.pause_rounded,
                  onPressed: store.pauseBackup,
                ),
              const SizedBox(width: BngSpace.sm),
              BngButton(
                '停止',
                filled: false,
                icon: Icons.stop_rounded,
                onPressed: store.cancelBackup,
              ),
            ] else
              BngButton(
                '立即备份',
                icon: Icons.play_arrow_rounded,
                onPressed: _segment == 1 ? _backupAlbums : store.startBackup,
              ),
          ],
        ),
        const SizedBox(height: BngSpace.md),
        if (store.isAndroid)
          BngSegmented(
            labels: const ['文件夹备份', '相册备份'],
            index: _segment,
            onChanged: (i) => setState(() => _segment = i),
          ),
        if (backup.running || backup.paused) ...[
          const SizedBox(height: BngSpace.lg),
          BackupProgressCard(backup: backup, onTap: () => store.selectTab(1)),
        ],
        const SizedBox(height: BngSpace.lg),
        _summaryCard(backup),
        const SizedBox(height: BngSpace.lg),
        _settingsCard(backup, store.settings),
        const SizedBox(height: BngSpace.lg),
        _encryptionCard(backup),
        if (_segment == 0) ...[
          const SizedBox(height: BngSpace.lg),
          _foldersCard(),
        ] else ...[
          const SizedBox(height: BngSpace.lg),
          _albumsCard(),
        ],
        if (backup.lastError.isNotEmpty) ...[
          const SizedBox(height: BngSpace.lg),
          _errorCard(backup),
        ],
      ],
    );
  }

  Widget _summaryCard(BackupStatus backup) {
    return BngCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: BngSpace.xl,
            runSpacing: BngSpace.sm,
            children: [
              _metric('上传', '${backup.uploaded}'),
              _metric('跳过', '${backup.skipped}'),
              _metric('失败', '${backup.failed}', danger: backup.failed > 0),
              _metric('已记录', '${backup.entries}'),
            ],
          ),
          const SizedBox(height: BngSpace.sm),
          Text(
            backup.lastRun.isEmpty
                ? '还没有运行过备份'
                : '上次备份 ${_shortTime(backup.lastRun)}',
            style: BngType.small.copyWith(color: c.muted),
          ),
          if (store.backupNextRun.isNotEmpty)
            Text(
              '下次自动备份 ${_shortTime(store.backupNextRun)}',
              style: BngType.tiny.copyWith(color: c.muted),
            ),
        ],
      ),
    );
  }

  Widget _metric(String label, String value, {bool danger = false}) {
    return Padding(
      padding: const EdgeInsets.only(right: BngSpace.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            value,
            style: BngType.title.copyWith(
              color: danger ? c.danger : c.text,
              fontSize: 18,
            ),
          ),
          Text(label, style: BngType.tiny.copyWith(color: c.muted)),
        ],
      ),
    );
  }

  String _shortTime(String iso) {
    final t = DateTime.tryParse(iso);
    if (t == null) return iso;
    final local = t.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${local.month}-${two(local.day)} ${two(local.hour)}:${two(local.minute)}';
  }

  /// 自动备份此刻被跳过时的说明：说清为什么、手动备份不受影响、去哪改。
  String _autoBlockedText(String reason) {
    final why = reason == 'power-save' ? '当前是省电模式' : '当前是移动流量';
    return '$why，自动备份不会运行；手动备份不受影响。'
        '可以在设置页「网络与省电」里更改。';
  }

  Widget _settingsCard(BackupStatus backup, AppSettings settings) {
    return BngCard(
      padding: EdgeInsets.zero,
      child: Column(
        children: [
          BngSettingRow(
            title: '自动备份',
            subtitle: '按下面的间隔自动运行，打开应用时会先备份一次',
            icon: Icons.schedule_rounded,
            trailing: Switch(
              value: settings.backupAuto,
              activeThumbColor: c.accent,
              onChanged: (v) => store.patchBackup({'auto': v}),
            ),
          ),
          // 移动流量 / 省电模式下自动备份会被跳过：写清原因，也写清手动不受
          // 影响、去哪里改。
          if (backup.autoBlocked.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(
                BngSpace.lg,
                0,
                BngSpace.lg,
                BngSpace.md,
              ),
              child: Text(
                _autoBlockedText(backup.autoBlocked),
                key: const ValueKey('backup-auto-blocked'),
                style: BngType.tiny.copyWith(color: c.warning),
              ),
            ),
          Divider(
            height: 1,
            thickness: 1,
            indent: 16,
            endIndent: 16,
            color: c.outline.withValues(alpha: 0.4),
          ),
          BngSettingRow(
            title: '备份间隔',
            subtitle: '文件夹与相册共用',
            icon: Icons.timer_rounded,
            trailing: _intervalChoice(settings),
          ),
          Divider(
            height: 1,
            thickness: 1,
            indent: 16,
            endIndent: 16,
            color: c.outline.withValues(alpha: 0.4),
          ),
          BngSettingRow(
            title: '备份并发数',
            subtitle: '同时比对和上传的文件数',
            icon: Icons.view_module_rounded,
            trailing: _backupNumberChoice(
              key: const ValueKey('backup-parallel-choice'),
              value: settings.backupParallel,
              options: const [1, 2, 4, 6, 8, 12, 16],
              unit: '个',
              onChanged: (v) => store.patchBackup({'parallel': v}),
            ),
          ),
          const Divider(height: 1),
          BngSettingRow(
            title: '备份线程数',
            subtitle: '单个文件上传的分片线程数',
            icon: Icons.account_tree_rounded,
            trailing: _backupNumberChoice(
              key: const ValueKey('backup-threads-choice'),
              value: settings.backupThreads,
              options: const [1, 2, 4, 8, 12, 16],
              unit: '线程',
              onChanged: (v) => store.patchBackup({'threads': v}),
            ),
          ),
          const Divider(height: 1),
          BngSettingRow(
            title: '备份到',
            subtitle: settings.backupDest.isEmpty ? '/备份' : settings.backupDest,
            icon: Icons.cloud_rounded,
            onTap: () async {
              final dest = await showNetdiskDirPicker(
                context,
                store,
                initial: settings.backupDest.isEmpty
                    ? '/备份'
                    : settings.backupDest,
                title: '备份到哪个网盘文件夹',
              );
              if (dest != null) {
                await store.patchBackup({'dest': dest});
              }
            },
          ),
        ],
      ),
    );
  }

  Widget _intervalChoice(AppSettings settings) {
    final minutes = settings.backupInterval;
    final labels = const {
      0: '仅手动',
      15: '15 分钟',
      30: '30 分钟',
      60: '1 小时',
      360: '6 小时',
      1440: '24 小时',
    };
    return PopupMenuButton<int>(
      color: c.surfaceHigh,
      initialValue: minutes,
      onSelected: (v) => store.patchBackup({'interval': v}),
      itemBuilder: (context) => [
        for (final e in labels.entries)
          PopupMenuItem(value: e.key, child: Text(e.value)),
      ],
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            labels[minutes] ?? '仅手动',
            style: BngType.small.copyWith(color: c.accent),
          ),
          Icon(Icons.expand_more_rounded, size: 18, color: c.muted),
        ],
      ),
    );
  }

  /// 备份并发数 / 线程数的选择菜单：档位固定，但当前值不在档位里（旧设置或
  /// 以后新增的档位）时也照常显示并保留在菜单里，不会被静默改掉。
  Widget _backupNumberChoice({
    required Key key,
    required int value,
    required List<int> options,
    required String unit,
    required ValueChanged<int> onChanged,
  }) {
    final choices = {...options, value}.toList()..sort();
    return PopupMenuButton<int>(
      key: key,
      color: c.surfaceHigh,
      initialValue: value,
      onSelected: onChanged,
      itemBuilder: (context) => [
        for (final n in choices)
          PopupMenuItem(value: n, child: Text('$n $unit')),
      ],
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('$value $unit', style: BngType.small.copyWith(color: c.accent)),
          Icon(Icons.expand_more_rounded, size: 18, color: c.muted),
        ],
      ),
    );
  }

  Widget _encryptionCard(BackupStatus backup) {
    final settings = store.settings;
    final mode = settings.backupEncryptMode;
    return BngCard(
      padding: EdgeInsets.zero,
      child: Column(
        children: [
          BngSettingRow(
            title: '加密备份',
            subtitle:
                '每个文件加 .gpg 后缀，OpenPGP（RFC 9580）加密；sq 或兼容工具可解开，旧文件仍可用 gpg',
            icon: Icons.lock_rounded,
            trailing: Switch(
              value: settings.backupEncrypt,
              activeThumbColor: c.accent,
              onChanged: (v) => store.patchBackup({'encrypt': v}),
            ),
          ),
          if (settings.backupEncrypt) ...[
            Divider(
              height: 1,
              thickness: 1,
              indent: 16,
              endIndent: 16,
              color: c.outline.withValues(alpha: 0.4),
            ),
            BngSettingRow(
              title: '加密方式',
              subtitle: mode == 'keys'
                  ? '只用收件人公钥'
                  : (mode == 'both' ? '密码 + 收件人公钥' : '只用密码'),
              icon: Icons.key_rounded,
              trailing: _modeChoice(mode),
            ),
            if (mode != 'keys')
              BngSettingRow(
                title: '加密密码',
                subtitle: backup.passSet ? '已设置' : '还没有设置',
                icon: Icons.password_rounded,
                trailing: BngIconButton(
                  backup.passSet ? Icons.edit_rounded : Icons.add_rounded,
                  tooltip: backup.passSet ? '修改密码' : '设置密码',
                  onPressed: _editPassphrase,
                ),
              ),
            if (mode != 'passphrase')
              BngSettingRow(
                title: '收件人公钥',
                subtitle: backup.recipients.isEmpty
                    ? '还没有导入'
                    : backup.recipients.map((k) => k.displayName).join('、'),
                icon: Icons.group_rounded,
                trailing: BngIconButton(
                  Icons.add_rounded,
                  tooltip: '导入公钥',
                  onPressed: _importRecipient,
                ),
              ),
            BngSettingRow(
              title: '签名',
              subtitle: backup.signer == null
                  ? '没有签名私钥'
                  : '使用 ${backup.signer!.displayName}',
              icon: Icons.verified_rounded,
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (backup.signer != null)
                    BngIconButton(
                      Icons.delete_outline_rounded,
                      tooltip: '移除签名密钥',
                      color: c.danger,
                      onPressed: () => store.removeBackupKey(
                        'signer',
                        backup.signer!.fingerprint.isNotEmpty
                            ? backup.signer!.fingerprint
                            : backup.signer!.id,
                      ),
                    ),
                  Switch(
                    value: settings.backupSign,
                    activeThumbColor: c.accent,
                    onChanged: (v) => store.patchBackup({'sign': v}),
                  ),
                ],
              ),
            ),
            // 签名私钥的导入入口：只有「加密备份」开着、又选了「签名」时才
            // 出现——没有加密就签不出 .gpg，不选签名也不需要私钥，否则只是
            // 多一行噪音。入口就在加密备份这一组设置里，紧跟着签名开关。
            if (settings.backupSign)
              BngSettingRow(
                title: '签名私钥',
                subtitle: backup.signer == null
                    ? '还没有导入，签名前需要导入私钥'
                    : '使用 ${backup.signer!.displayName}',
                icon: Icons.key_rounded,
                trailing: BngIconButton(
                  backup.signer == null
                      ? Icons.add_rounded
                      : Icons.sync_rounded,
                  tooltip: '导入签名私钥',
                  color: backup.signer == null ? c.accent : null,
                  onPressed: _importSigner,
                ),
              ),
            if (backup.recipients.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                child: Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final k in backup.recipients)
                      InputChip(
                        label: Text(
                          k.displayName,
                          style: BngType.tiny.copyWith(color: c.text),
                        ),
                        backgroundColor: c.surfaceHigh,
                        onDeleted: () =>
                            store.removeBackupKey('recipient', k.id),
                      ),
                  ],
                ),
              ),
          ],
        ],
      ),
    );
  }

  Widget _modeChoice(String mode) {
    return PopupMenuButton<String>(
      color: c.surfaceHigh,
      initialValue: mode,
      onSelected: (v) => store.patchBackup({'encrypt_mode': v}),
      itemBuilder: (context) => const [
        PopupMenuItem(value: 'passphrase', child: Text('仅密码')),
        PopupMenuItem(value: 'keys', child: Text('收件人密钥')),
        PopupMenuItem(value: 'both', child: Text('密码 + 密钥')),
      ],
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(switch (mode) {
            'keys' => '收件人密钥',
            'both' => '密码 + 密钥',
            _ => '仅密码',
          }, style: BngType.small.copyWith(color: c.accent)),
          Icon(Icons.expand_more_rounded, size: 18, color: c.muted),
        ],
      ),
    );
  }

  Future<void> _editPassphrase() async {
    final pass = await showBngPrompt(
      context,
      title: '设置备份密码',
      hint: '至少 8 个字符，可以留空清除',
      label: '保存',
    );
    if (pass == null) return;
    await store.setBackupPassphrase(pass);
  }

  Future<void> _importRecipient() async {
    final data = await _pasteArmored(
      '导入收件人公钥',
      hint: '粘贴 OpenPGP 公钥（gpg --armor --export 或 sq cert export 导出）',
    );
    if (data == null) return;
    await store.importBackupKey('recipient', data);
  }

  /// 导入签名私钥（armored），先问私钥口令再交给核心验证并保存。
  Future<void> _importSigner() async {
    final data = await _pasteArmored(
      '导入签名私钥',
      hint:
          '粘贴 OpenPGP 私钥（gpg --armor --export-secret-keys 或 sq key export 导出）',
    );
    if (data == null) return;
    final pass = await showBngPrompt(
      context,
      title: '私钥口令',
      hint: '私钥保护口令，没有就留空',
      label: '确定',
    );
    await store.importBackupKey('signer', data, passphrase: pass ?? '');
  }

  Future<String?> _pasteArmored(String title, {String hint = ''}) async {
    final controller = TextEditingController();
    final result = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: SizedBox(
          width: 520,
          height: 220,
          child: TextField(
            controller: controller,
            maxLines: null,
            expands: true,
            style: BngType.mono.copyWith(color: c.text, fontSize: 11),
            decoration: InputDecoration(
              hintText: hint,
              filled: true,
              fillColor: c.surfaceHigh,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(BngSpace.radiusMd),
                borderSide: BorderSide.none,
              ),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text('取消', style: TextStyle(color: c.muted)),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(controller.text),
            child: Text('导入', style: TextStyle(color: c.accent)),
          ),
        ],
      ),
    );
    controller.dispose();
    if (result == null || result.trim().isEmpty) return null;
    return result.trim();
  }

  Widget _foldersCard() {
    final folders = store.settings.backupFolders;
    return BngCard(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 14, 12, 6),
            child: Row(
              children: [
                Text(
                  '要备份的文件夹',
                  style: BngType.bodyStrong.copyWith(color: c.text),
                ),
                const Spacer(),
                BngIconButton(
                  Icons.add_rounded,
                  tooltip: '添加文件夹',
                  onPressed: _addFolder,
                ),
              ],
            ),
          ),
          if (folders.isEmpty)
            Padding(
              padding: const EdgeInsets.all(20),
              child: Text(
                store.isAndroid
                    ? '还没有选择文件夹。点右上角 + 用系统文件选择器挑一个文件夹。'
                    : '还没有选择文件夹。点右上角 + 选择本机文件夹。',
                style: BngType.small.copyWith(color: c.muted),
              ),
            )
          else
            for (final f in folders) _folderRow(f),
          const SizedBox(height: 6),
        ],
      ),
    );
  }

  Widget _folderRow(Map<String, dynamic> f) {
    final local = (f['local'] ?? '').toString();
    final remote = (f['remote'] ?? '').toString();
    final dest = (f['dest'] ?? '').toString();
    final encrypt = f['encrypt'];
    final encryptText = encrypt is bool ? (encrypt ? ' · 加密' : ' · 常规') : '';
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 2, 12, 2),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: c.surfaceHigh,
          borderRadius: BorderRadius.circular(BngSpace.radiusMd),
        ),
        child: Row(
          children: [
            Icon(Icons.folder_rounded, size: 20, color: c.folder),
            const SizedBox(width: BngSpace.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    local,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: BngType.small.copyWith(color: c.text),
                  ),
                  Text(
                    '备份到 ${dest.isEmpty ? (store.settings.backupDest.isEmpty ? '/备份' : store.settings.backupDest) : dest}'
                    '${remote.isEmpty ? '' : ' / $remote'}'
                    '$encryptText',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: BngType.tiny.copyWith(color: c.muted),
                  ),
                ],
              ),
            ),
            BngButton(
              '更改',
              filled: false,
              onPressed: () => _editFolderOptions(f),
            ),
            const SizedBox(width: 4),
            BngIconButton(
              Icons.close_rounded,
              tooltip: '移除',
              color: c.danger,
              onPressed: () => _removeFolder(local),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _addFolder() async {
    final local = await showLocalDirPicker(context, store, title: '添加要备份的文件夹');
    if (local == null) return;
    final folders = List<Map<String, dynamic>>.of(store.settings.backupFolders);
    folders.add({'local': local});
    await store.patchBackup({'folders': folders});
  }

  Future<void> _removeFolder(String local) async {
    final folders = List<Map<String, dynamic>>.of(store.settings.backupFolders)
      ..removeWhere((f) => (f['local'] ?? '') == local);
    await store.patchBackup({'folders': folders});
  }

  /// 一个文件夹的「更改」：加密方式与上传路径一次改完。
  Future<void> _editFolderOptions(Map<String, dynamic> f) async {
    final local = (f['local'] ?? '').toString();
    final remote = (f['remote'] ?? '').toString();
    final rawEncrypt = f['encrypt'];
    final result = await _editItemOptions(
      title: '文件夹备份设置',
      name: local,
      subtitle: remote.isEmpty ? '单独设置这个文件夹的加密方式与上传路径' : '网盘子目录 / $remote',
      encrypt: rawEncrypt is bool ? rawEncrypt : null,
      dest: (f['dest'] ?? '').toString(),
    );
    if (result == null) return;
    final folders = [
      for (final item in store.settings.backupFolders)
        Map<String, dynamic>.of(item),
    ];
    for (final item in folders) {
      if ((item['local'] ?? '').toString() != local) continue;
      if (result.encrypt == null) {
        item.remove('encrypt');
      } else {
        item['encrypt'] = result.encrypt;
      }
      if (result.dest.isEmpty) {
        item.remove('dest');
      } else {
        item['dest'] = result.dest;
      }
    }
    await store.patchBackup({'folders': folders});
  }

  Widget _albumsCard() {
    if (!store.isAndroid) {
      return BngCard(
        child: Text(
          '相册备份只在 Android 上可用。桌面版请用文件夹备份。',
          style: BngType.small.copyWith(color: c.muted),
        ),
      );
    }
    if (store.albums.isEmpty) {
      return BngCard(
        child: Row(
          children: [
            Expanded(
              child: Text(
                '还没有读取到相册，或者没有相册访问权限。',
                style: BngType.small.copyWith(color: c.muted),
              ),
            ),
            BngButton('重新读取', filled: false, onPressed: store.loadAlbums),
          ],
        ),
      );
    }
    return BngCard(
      padding: EdgeInsets.zero,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 14, 12, 6),
            child: Row(
              children: [
                Text('相册', style: BngType.bodyStrong.copyWith(color: c.text)),
                const SizedBox(width: 8),
                Text(
                  '已选 ${store.selectedAlbums.length} / ${store.albums.length}',
                  style: BngType.tiny.copyWith(color: c.muted),
                ),
                const Spacer(),
                BngButton(
                  '全选',
                  filled: false,
                  icon: Icons.select_all_rounded,
                  onPressed: () {
                    for (final a in store.albums) {
                      if (!store.selectedAlbums.contains(a.id))
                        store.toggleAlbum(a.id);
                    }
                  },
                ),
                const SizedBox(width: 6),
                BngButton(
                  '全不选',
                  filled: false,
                  icon: Icons.deselect_rounded,
                  onPressed: () {
                    store.selectedAlbums.clear();
                    store.toast('已全部取消');
                  },
                ),
              ],
            ),
          ),
          for (final a in store.albums) _albumRow(a),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 14),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.info_outline_rounded, size: 15, color: c.muted),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    '每个相册都可以单独设置加密方式和上传路径；没设置的沿用「加密备份」和全局备份目录。',
                    style: BngType.tiny.copyWith(color: c.muted),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _albumRow(MediaAlbum album) {
    final selected = store.selectedAlbums.contains(album.id);
    final encryptOn = store.settings.backupEncrypt;
    final encrypted = store.albumEncryptEffective(album.id);
    final encryptOverridden = store.albumEncryptOverridden(album.id);
    final dest = store.albumDest(album.id);
    final parts = <String>['${album.count} 项'];
    if (encryptOn || encryptOverridden) {
      parts.add(encrypted ? '加密备份' : '常规备份');
    }
    if (dest.isNotEmpty) parts.add(dest);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 2, 12, 2),
      child: Material(
        color: selected ? c.accent.withValues(alpha: 0.10) : c.surfaceHigh,
        borderRadius: BorderRadius.circular(BngSpace.radiusMd),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(4, 4, 8, 4),
          child: Row(
            children: [
              Expanded(
                child: InkWell(
                  borderRadius: BorderRadius.circular(BngSpace.radiusSm),
                  onTap: () => store.toggleAlbum(album.id),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
                    child: Row(
                      children: [
                        _albumCover(album),
                        const SizedBox(width: BngSpace.md),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                album.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: BngType.body.copyWith(color: c.text),
                              ),
                              Text(
                                parts.join(' · '),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: BngType.tiny.copyWith(color: c.muted),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              if (encryptOn || encryptOverridden) ...[
                // 锁只切换这个相册的加密方式，不改变选择。
                BngIconButton(
                  encrypted ? Icons.lock_rounded : Icons.lock_open_rounded,
                  tooltip: encrypted ? '此相册加密备份' : '此相册使用常规备份',
                  selected: encrypted,
                  color: encrypted ? c.accent : c.muted,
                  onPressed: () =>
                      store.setAlbumEncrypted(album.id, !encrypted),
                ),
              ],
              const SizedBox(width: 4),
              BngButton(
                '更改',
                filled: false,
                onPressed: () => _editAlbumOptions(album),
              ),
              const SizedBox(width: 4),
              Checkbox(
                value: selected,
                onChanged: (_) => store.toggleAlbum(album.id),
                activeColor: c.accent,
                visualDensity: VisualDensity.compact,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _albumCover(MediaAlbum album) {
    if (album.cover.isEmpty) {
      return SizedBox(
        width: 40,
        height: 40,
        child: Icon(Icons.photo_rounded, size: 32, color: c.muted),
      );
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: Image.network(
        album.cover,
        width: 40,
        height: 40,
        fit: BoxFit.cover,
        errorBuilder: (_, __, ___) =>
            Icon(Icons.photo_rounded, size: 32, color: c.muted),
      ),
    );
  }

  /// 一个相册的「更改」：加密方式与上传路径一次改完。
  Future<void> _editAlbumOptions(MediaAlbum album) async {
    final result = await _editItemOptions(
      title: '相册备份设置',
      name: album.name,
      subtitle: '${album.count} 项 · ${album.path}',
      encrypt: store.albumEncryptOverridden(album.id)
          ? store.albumEncryptMap[album.id]
          : null,
      dest: store.albumDest(album.id),
    );
    if (result == null) return;
    await store.setAlbumOptions(
      album.id,
      encrypt: result.encrypt,
      dest: result.dest,
    );
  }

  /// 居中的「更改」对话框：加密方式（跟随全局/加密/不加密）与上传路径
  /// （跟随全局或单独选网盘目录）。取消返回 null，保存返回用户的选择。
  Future<_BackupItemOptions?> _editItemOptions({
    required String title,
    required String name,
    String subtitle = '',
    required bool? encrypt,
    required String dest,
  }) {
    final globalEncrypt = store.settings.backupEncrypt;
    final globalDest = store.settings.backupDest.isEmpty
        ? '/备份'
        : store.settings.backupDest;
    var chosenEncrypt = encrypt;
    var chosenDest = dest;
    return showDialog<_BackupItemOptions>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setState) {
          final effectiveEncrypt = chosenEncrypt ?? globalEncrypt;
          return Dialog(
            backgroundColor: c.surface,
            insetPadding: const EdgeInsets.symmetric(
              horizontal: 20,
              vertical: 24,
            ),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(BngSpace.radiusLg),
            ),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: SingleChildScrollView(
                child: Padding(
                  padding: const EdgeInsets.all(BngSpace.lg),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Icon(Icons.tune_rounded, size: 20, color: c.accent),
                          const SizedBox(width: BngSpace.sm),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  title,
                                  style: BngType.heading.copyWith(
                                    color: c.text,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: BngType.small.copyWith(color: c.muted),
                                ),
                              ],
                            ),
                          ),
                          BngIconButton(
                            Icons.close_rounded,
                            tooltip: '取消',
                            onPressed: () => Navigator.of(dialogContext).pop(),
                          ),
                        ],
                      ),
                      if (subtitle.isNotEmpty) ...[
                        const SizedBox(height: BngSpace.sm),
                        Text(
                          subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: BngType.tiny.copyWith(color: c.muted),
                        ),
                      ],
                      const SizedBox(height: BngSpace.lg),
                      Text(
                        '加密方式',
                        style: BngType.bodyStrong.copyWith(color: c.text),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        effectiveEncrypt
                            ? '当前：加密备份${chosenEncrypt == null ? '（跟随全局）' : ''}'
                            : '当前：常规备份${chosenEncrypt == null ? '（跟随全局）' : ''}',
                        style: BngType.tiny.copyWith(color: c.muted),
                      ),
                      const SizedBox(height: BngSpace.sm),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: BngSegmented(
                          labels: const ['跟随全局', '加密', '不加密'],
                          index: chosenEncrypt == null
                              ? 0
                              : (chosenEncrypt == true ? 1 : 2),
                          compact: true,
                          onChanged: (i) => setState(() {
                            chosenEncrypt = switch (i) {
                              0 => null,
                              1 => true,
                              _ => false,
                            };
                          }),
                        ),
                      ),
                      if (!globalEncrypt && effectiveEncrypt) ...[
                        const SizedBox(height: BngSpace.sm),
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(
                              Icons.info_outline_rounded,
                              size: 14,
                              color: c.warning,
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                '全局加密未开启；单独加密前，需要先在「加密备份」里设置密码或导入公钥。',
                                style: BngType.tiny.copyWith(color: c.muted),
                              ),
                            ),
                          ],
                        ),
                      ],
                      const SizedBox(height: BngSpace.lg),
                      Text(
                        '上传路径',
                        style: BngType.bodyStrong.copyWith(color: c.text),
                      ),
                      const SizedBox(height: 6),
                      Container(
                        padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                        decoration: BoxDecoration(
                          color: c.surfaceHigh,
                          borderRadius: BorderRadius.circular(
                            BngSpace.radiusMd,
                          ),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              Icons.cloud_rounded,
                              size: 18,
                              color: chosenDest.isEmpty ? c.muted : c.accent,
                            ),
                            const SizedBox(width: BngSpace.sm),
                            Expanded(
                              child: Text(
                                chosenDest.isEmpty
                                    ? '跟随全局：$globalDest'
                                    : chosenDest,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: BngType.small.copyWith(color: c.text),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: BngSpace.sm),
                      Wrap(
                        spacing: BngSpace.sm,
                        runSpacing: BngSpace.sm,
                        alignment: WrapAlignment.end,
                        children: [
                          BngButton(
                            '选择网盘文件夹…',
                            filled: false,
                            icon: Icons.folder_open_rounded,
                            onPressed: () async {
                              final picked = await showNetdiskDirPicker(
                                context,
                                store,
                                initial: chosenDest.isEmpty
                                    ? globalDest
                                    : chosenDest,
                                title: '选择上传路径',
                              );
                              if (picked == null || !context.mounted) return;
                              setState(() => chosenDest = picked);
                            },
                          ),
                          BngButton(
                            '跟随全局',
                            filled: false,
                            onPressed: chosenDest.isEmpty
                                ? null
                                : () => setState(() => chosenDest = ''),
                          ),
                        ],
                      ),
                      const SizedBox(height: BngSpace.xl),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          BngButton(
                            '取消',
                            filled: false,
                            onPressed: () => Navigator.of(dialogContext).pop(),
                          ),
                          const SizedBox(width: BngSpace.sm),
                          BngButton(
                            '保存',
                            onPressed: () => Navigator.of(dialogContext).pop(
                              _BackupItemOptions(
                                encrypt: chosenEncrypt,
                                dest: chosenDest,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Future<void> _backupAlbums() async {
    if (store.selectedAlbums.isEmpty) {
      store.toast('请先选择要备份的相册', 'warning');
      return;
    }
    final encryptMap = store.albumEncryptMap;
    final folders = <Map<String, dynamic>>[];
    for (final album in store.albums) {
      if (!store.selectedAlbums.contains(album.id)) continue;
      if (album.path.trim().isEmpty) {
        store.toast('相册「${album.name}」没有可读的目录，跳过', 'warning');
        continue;
      }
      if (_isTrashPath(album.path)) {
        store.toast('相册「${album.name}」在回收站里，跳过', 'warning');
        continue;
      }
      // 单独设置过就按相册的选择，否则跟随全局「加密备份」。
      final encrypt = encryptMap[album.id] ?? store.settings.backupEncrypt;
      final folder = <String, dynamic>{
        'local': album.path,
        'remote': album.name,
        'encrypt': encrypt,
      };
      final dest = store.albumDest(album.id);
      if (dest.isNotEmpty) folder['dest'] = dest;
      folders.add(folder);
    }
    if (folders.isEmpty) {
      store.toast('选中的相册都没有可备份的目录', 'error');
      return;
    }
    // 相册手动备份同样走前台服务保活；startBackup 会刷新网络状态并启动服务。
    await store.startBackup(folders: folders);
  }

  /// 路径里任何一段像 Android 的回收站（`.trash`、`.trashed-`、`.mediaTrash`）。
  bool _isTrashPath(String path) {
    for (final segment in path.split(RegExp(r'[/\\]'))) {
      final lower = segment.toLowerCase();
      if (lower.startsWith('.trashed-') ||
          lower.startsWith('.trash') ||
          lower.startsWith('.mediatrash')) {
        return true;
      }
    }
    return false;
  }

  Widget _errorCard(BackupStatus backup) {
    return BngCard(
      color: c.danger.withValues(alpha: 0.1),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.error_outline_rounded, size: 18, color: c.danger),
              const SizedBox(width: 8),
              Text(
                '上次备份失败',
                style: BngType.bodyStrong.copyWith(color: c.danger),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(backup.lastError, style: BngType.small.copyWith(color: c.text)),
          if (backup.errors.isNotEmpty) ...[
            const SizedBox(height: 8),
            for (final e in backup.errors.take(6))
              Text('· $e', style: BngType.tiny.copyWith(color: c.muted)),
          ],
        ],
      ),
    );
  }
}

/// 「更改」对话框保存后的选择：加密方式与上传路径。
class _BackupItemOptions {
  const _BackupItemOptions({required this.encrypt, required this.dest});

  /// null 表示跟随全局「加密备份」。
  final bool? encrypt;

  /// 空串表示跟随全局备份目录。
  final String dest;
}
