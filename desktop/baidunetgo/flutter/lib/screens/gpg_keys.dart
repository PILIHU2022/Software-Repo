/// GPG 签名密钥管理：导入、生成、选择、命名、信任与删除。
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/models.dart';
import '../core/store.dart';
import '../design/tokens.dart';
import '../design/widgets.dart';

class GpgKeysScreen extends StatefulWidget {
  const GpgKeysScreen({super.key, required this.store});

  final AppStore store;

  @override
  State<GpgKeysScreen> createState() => _GpgKeysScreenState();
}

class _GpgKeysScreenState extends State<GpgKeysScreen> {
  AppStore get store => widget.store;

  bool _refreshing = false;
  bool _generating = false;

  @override
  void initState() {
    super.initState();
    unawaited(store.refreshBackup());
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final fallbackSigner = store.backup.signer;
        final keys = store.backup.signers.isEmpty && fallbackSigner != null
            ? <BackupKey>[fallbackSigner]
            : store.backup.signers;
        final selected = _selectedSigner();
        return Stack(
          children: [
            Scaffold(
              backgroundColor: c.background,
              appBar: AppBar(
                backgroundColor: c.background,
                surfaceTintColor: Colors.transparent,
                scrolledUnderElevation: 0,
                title: Text(
                  'GPG 密钥与签名',
                  style: BngType.title.copyWith(color: c.text),
                ),
                actions: [
                  IconButton(
                    tooltip: '刷新密钥列表',
                    onPressed: _refreshing ? null : _refresh,
                    icon: _refreshing
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.refresh_rounded),
                  ),
                  const SizedBox(width: BngSpace.sm),
                ],
              ),
              body: SafeArea(
                top: false,
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 960),
                    child: ListView(
                      padding: const EdgeInsets.fromLTRB(
                        BngSpace.lg,
                        BngSpace.md,
                        BngSpace.lg,
                        BngSpace.xxl,
                      ),
                      children: [
                        _introCard(),
                        const SizedBox(height: BngSpace.lg),
                        _currentSignerCard(selected),
                        const SizedBox(height: BngSpace.sm),
                        BngSectionTitle(
                          '已导入的签名密钥',
                          trailing: BngChip(
                            label: '${keys.length} 把',
                            color: c.muted,
                          ),
                        ),
                        if (keys.isEmpty) _emptyCard() else _keyGrid(keys),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            ToastHost(store: store),
          ],
        );
      },
    );
  }

  Widget _introCard() {
    return BngCard(
      color: c.surfaceHigh,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 56,
                height: 56,
                decoration: BoxDecoration(
                  color: c.accent.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(BngSpace.radiusLg),
                ),
                child: Icon(Icons.key_rounded, color: c.accent, size: 28),
              ),
              const SizedBox(width: BngSpace.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '选择用于给备份签名的私钥',
                      style: BngType.heading.copyWith(color: c.text),
                    ),
                    const SizedBox(height: BngSpace.xs),
                    Text(
                      '私钥只保存在本机应用数据目录。可以导入已有私钥，'
                      '也可以生成一把新密钥；不信任的密钥不会参与签名。',
                      style: BngType.small.copyWith(color: c.muted),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: BngSpace.lg),
          Wrap(
            spacing: BngSpace.sm,
            runSpacing: BngSpace.sm,
            children: [
              BngButton(
                '导入签名私钥',
                icon: Icons.file_upload_rounded,
                onPressed: _importSigner,
              ),
              BngButton(
                '生成签名密钥',
                filled: false,
                icon: Icons.auto_awesome_rounded,
                busy: _generating,
                onPressed: _generating ? null : _generateSigner,
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _currentSignerCard(BackupKey? selected) {
    return BngCard(
      color: selected == null ? null : c.accent.withValues(alpha: 0.08),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: (selected == null ? c.muted : c.success).withValues(
                alpha: 0.14,
              ),
              shape: BoxShape.circle,
            ),
            child: Icon(
              selected == null
                  ? Icons.key_off_rounded
                  : Icons.verified_user_rounded,
              color: selected == null ? c.muted : c.success,
              size: 22,
            ),
          ),
          const SizedBox(width: BngSpace.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('当前签名密钥', style: BngType.tiny.copyWith(color: c.muted)),
                const SizedBox(height: 2),
                Text(
                  selected?.displayName ?? '尚未选择签名密钥',
                  style: BngType.heading.copyWith(color: c.text),
                ),
                const SizedBox(height: 2),
                Text(
                  selected == null
                      ? '从下方选择一把可信、可签名的私钥。'
                      : '密钥自带 User ID：${_keyUserId(selected)}',
                  style: BngType.small.copyWith(color: c.muted),
                ),
                if (selected != null) ...[
                  const SizedBox(height: BngSpace.sm),
                  Text(
                    _formattedFingerprint(selected),
                    style: BngType.mono.copyWith(color: c.text),
                  ),
                ],
              ],
            ),
          ),
          if (selected != null) ...[
            const SizedBox(width: BngSpace.sm),
            BngIconButton(
              Icons.copy_rounded,
              tooltip: '复制完整指纹',
              onPressed: _keyReference(selected).isEmpty
                  ? null
                  : () => _copyFingerprint(selected),
            ),
          ],
        ],
      ),
    );
  }

  Widget _keyGrid(List<BackupKey> keys) {
    return LayoutBuilder(
      builder: (context, constraints) {
        const gap = BngSpace.lg;
        final twoColumns = constraints.maxWidth >= 720;
        final cardWidth = twoColumns
            ? (constraints.maxWidth - gap) / 2
            : constraints.maxWidth;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final key in keys)
              SizedBox(width: cardWidth, child: _keyCard(key)),
          ],
        );
      },
    );
  }

  Widget _keyCard(BackupKey key) {
    final ref = _keyReference(key);
    final isSelected = _isSelected(key);
    final hasCustomLabel = key.label.trim().isNotEmpty;
    final canSelect =
        ref.isNotEmpty && key.trusted && key.canSign && !isSelected;
    final chips = <Widget>[
      if (isSelected)
        BngChip(
          label: '当前签名',
          color: c.accent,
          icon: Icons.check_circle_rounded,
        ),
      if (!key.trusted)
        BngChip(label: '不信任', color: c.danger, icon: Icons.block_rounded),
      if (!key.canSign)
        BngChip(label: '不可签名', color: c.warning, icon: Icons.key_off_rounded),
    ];
    return BngCard(
      key: ValueKey('gpg-key-card-$ref'),
      color: isSelected ? c.accent.withValues(alpha: 0.07) : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: c.accent.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(BngSpace.radiusMd),
                ),
                child: Icon(Icons.vpn_key_rounded, color: c.accent, size: 21),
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
                          hasCustomLabel ? key.label.trim() : key.displayName,
                          style: BngType.heading.copyWith(color: c.text),
                        ),
                        if (hasCustomLabel)
                          BngChip(
                            label: '用户名称',
                            color: c.accent,
                            icon: Icons.label_rounded,
                          ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      hasCustomLabel
                          ? '密钥自带 User ID：${_keyUserId(key)}'
                          : '密钥自带 User ID：${_keyUserId(key)}；'
                                '可设置自定义名称方便区分',
                      style: BngType.tiny.copyWith(color: c.muted),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (chips.isNotEmpty) ...[
            const SizedBox(height: BngSpace.md),
            Wrap(
              spacing: BngSpace.sm,
              runSpacing: BngSpace.xs,
              children: chips,
            ),
          ],
          const SizedBox(height: BngSpace.md),
          Text('完整指纹', style: BngType.tiny.copyWith(color: c.muted)),
          const SizedBox(height: BngSpace.xs),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.fromLTRB(
              BngSpace.md,
              BngSpace.sm,
              BngSpace.xs,
              BngSpace.sm,
            ),
            decoration: BoxDecoration(
              color: c.surfaceHigh,
              borderRadius: BorderRadius.circular(BngSpace.radiusMd),
              border: Border.all(color: c.outline.withValues(alpha: 0.45)),
            ),
            child: Row(
              children: [
                Expanded(
                  child: SelectableText(
                    _formattedFingerprint(key),
                    style: BngType.mono.copyWith(color: c.text),
                  ),
                ),
                BngIconButton(
                  Icons.copy_rounded,
                  tooltip: '复制完整指纹',
                  onPressed: ref.isEmpty ? null : () => _copyFingerprint(key),
                ),
              ],
            ),
          ),
          if (!key.trusted) ...[
            const SizedBox(height: BngSpace.md),
            _notice(
              Icons.block_rounded,
              '不信任的密钥不参与签名；设为当前签名密钥前请先恢复信任。',
              c.danger,
            ),
          ],
          if (!key.canSign) ...[
            const SizedBox(height: BngSpace.md),
            _notice(Icons.key_off_rounded, '这把密钥不具备签名能力，不能用于备份签名。', c.warning),
          ],
          const SizedBox(height: BngSpace.lg),
          Divider(
            height: 1,
            thickness: 1,
            color: c.outline.withValues(alpha: 0.4),
          ),
          const SizedBox(height: BngSpace.md),
          Wrap(
            spacing: BngSpace.sm,
            runSpacing: BngSpace.sm,
            children: [
              Tooltip(
                message: key.trusted
                    ? (key.canSign ? '设为当前签名密钥' : '该密钥不可签名')
                    : '请先恢复信任',
                child: BngButton(
                  isSelected ? '当前签名密钥' : '设为签名密钥',
                  icon: isSelected
                      ? Icons.check_rounded
                      : Icons.radio_button_checked_rounded,
                  filled: !isSelected,
                  onPressed: canSelect
                      ? () => store.selectBackupSigner(ref)
                      : null,
                ),
              ),
              BngButton(
                '设置名称',
                filled: false,
                icon: Icons.edit_rounded,
                onPressed: ref.isEmpty ? null : () => _editLabel(key),
              ),
              BngButton(
                key.trusted ? '不信任' : '恢复信任',
                filled: false,
                danger: key.trusted,
                icon: key.trusted
                    ? Icons.block_rounded
                    : Icons.verified_user_rounded,
                onPressed: ref.isEmpty
                    ? null
                    : () => _setTrusted(key, !key.trusted),
              ),
              BngButton(
                '删除',
                filled: false,
                danger: true,
                icon: Icons.delete_outline_rounded,
                onPressed: ref.isEmpty ? null : () => _deleteKey(key),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _notice(IconData icon, String text, Color color) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(
        horizontal: BngSpace.md,
        vertical: BngSpace.sm,
      ),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.09),
        borderRadius: BorderRadius.circular(BngSpace.radiusMd),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 16, color: color),
          const SizedBox(width: BngSpace.sm),
          Expanded(
            child: Text(text, style: BngType.tiny.copyWith(color: color)),
          ),
        ],
      ),
    );
  }

  Widget _emptyCard() {
    return BngCard(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: BngSpace.xl),
        child: BngEmptyState(
          icon: Icons.key_off_rounded,
          title: '还没有导入 GPG 签名密钥',
          subtitle: '导入已有私钥，或生成一把新的签名密钥。',
          action: Wrap(
            spacing: BngSpace.sm,
            runSpacing: BngSpace.sm,
            alignment: WrapAlignment.center,
            children: [
              BngButton(
                '导入签名私钥',
                icon: Icons.file_upload_rounded,
                onPressed: _importSigner,
              ),
              BngButton(
                '生成签名密钥',
                filled: false,
                icon: Icons.auto_awesome_rounded,
                onPressed: _generating ? null : _generateSigner,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _refresh() async {
    if (_refreshing) return;
    setState(() => _refreshing = true);
    await store.refreshBackup();
    if (!mounted) return;
    setState(() => _refreshing = false);
  }

  Future<void> _importSigner() async {
    final input = await showDialog<_ImportSignerInput>(
      context: context,
      builder: (_) => const _ImportSignerDialog(),
    );
    if (input == null || !mounted) return;
    await store.importBackupKey(
      'signer',
      input.armored,
      passphrase: input.passphrase,
      label: input.label,
    );
  }

  Future<void> _generateSigner() async {
    final input = await showDialog<_GenerateSignerInput>(
      context: context,
      builder: (_) => const _GenerateSignerDialog(),
    );
    if (input == null || !mounted) return;
    setState(() => _generating = true);
    String? publicKey;
    String message = '签名密钥已添加并设为当前签名密钥。';
    try {
      publicKey = await store.generateBackupKey(
        input.name,
        input.email,
        input.passphrase,
        algorithm: input.algorithm,
      );
      if (publicKey == null || !mounted) return;
      final signer = store.backup.signer;
      if (signer != null && input.label.trim().isNotEmpty) {
        await store.labelBackupKey(_keyReference(signer), input.label);
      }
      if (!mounted) return;
      final selected = _selectedSigner();
      if (selected != null) {
        message = '签名密钥已生成并添加，当前使用「${selected.displayName}」。';
      }
    } finally {
      if (mounted) setState(() => _generating = false);
    }
    if (!mounted) return;
    await _showGeneratedKey(publicKey, message);
  }

  Future<void> _editLabel(BackupKey key) async {
    final result = await showDialog<_LabelInput>(
      context: context,
      builder: (_) => _LabelDialog(keyData: key),
    );
    if (result == null || !mounted) return;
    await store.labelBackupKey(_keyReference(key), result.label);
  }

  Future<void> _setTrusted(BackupKey key, bool trusted) async {
    if (!trusted) {
      final confirmed = await showBngConfirm(
        context,
        title: '不再信任这把密钥？',
        message:
            '设为不信任后，它不会用于签名；如果它正在被使用，'
            '会取消当前选中状态，不会自动改用其他密钥。之后可以随时恢复信任。',
        confirm: '设为不信任',
        danger: true,
      );
      if (!confirmed || !mounted) return;
    }
    await store.setBackupKeyTrusted(_keyReference(key), trusted);
  }

  Future<void> _deleteKey(BackupKey key) async {
    final confirmed = await showBngConfirm(
      context,
      title: '删除这把签名密钥？',
      message:
          '只会删除应用内保存的这把签名私钥，不影响已经备份的文件。'
          '之后仍可以用密码重新导入。',
      confirm: '删除',
      danger: true,
    );
    if (!confirmed || !mounted) return;
    await store.removeBackupKey('signer', _keyReference(key));
  }

  Future<void> _copyFingerprint(BackupKey key) async {
    final value = _fingerprintValue(key);
    if (value.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: value));
    if (!mounted) return;
    store.toast('已复制完整指纹', 'done');
  }

  Future<void> _showGeneratedKey(String publicKey, String message) async {
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('签名密钥已生成'),
        content: SizedBox(
          width: 560,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(message, style: BngType.body.copyWith(color: c.text)),
              const SizedBox(height: BngSpace.md),
              Text(
                '公钥（可复制备份，供其他工具验证签名）',
                style: BngType.tiny.copyWith(color: c.muted),
              ),
              const SizedBox(height: BngSpace.sm),
              Container(
                width: double.infinity,
                constraints: const BoxConstraints(maxHeight: 220),
                padding: const EdgeInsets.all(BngSpace.md),
                decoration: BoxDecoration(
                  color: c.surfaceHigh,
                  borderRadius: BorderRadius.circular(BngSpace.radiusMd),
                ),
                child: SingleChildScrollView(
                  child: SelectableText(
                    publicKey,
                    style: BngType.mono.copyWith(color: c.text, fontSize: 11),
                  ),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: publicKey));
              if (!dialogContext.mounted) return;
              Navigator.of(dialogContext).pop();
              store.toast('公钥已复制', 'done');
            },
            child: Text('复制公钥', style: TextStyle(color: c.accent)),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('完成'),
          ),
        ],
      ),
    );
  }

  BackupKey? _selectedSigner() {
    final selected = store.backup.signer;
    if (selected != null) return selected;
    for (final key in store.backup.signers) {
      if (key.selected) return key;
    }
    return null;
  }

  bool _isSelected(BackupKey key) {
    final selected = _selectedSigner();
    if (selected == null) return false;
    final selectedRef = _keyReference(selected);
    return selectedRef.isNotEmpty && selectedRef == _keyReference(key);
  }

  String _keyReference(BackupKey key) {
    final fingerprint = key.fingerprint.trim();
    return fingerprint.isNotEmpty ? fingerprint : key.id.trim();
  }

  String _fingerprintValue(BackupKey key) {
    final fingerprint = key.fingerprint.trim();
    return fingerprint.isNotEmpty ? fingerprint : key.id.trim();
  }

  String _formattedFingerprint(BackupKey key) {
    final raw = _fingerprintValue(key).replaceAll(RegExp(r'\s+'), '');
    if (raw.isEmpty) return '指纹不可用';
    final value = raw.toUpperCase();
    final groups = <String>[];
    for (var i = 0; i < value.length; i += 4) {
      final end = i + 4 < value.length ? i + 4 : value.length;
      groups.add(value.substring(i, end));
    }
    return groups.join(' ');
  }

  String _keyUserId(BackupKey key) {
    final name = key.name.trim();
    final email = key.email.trim();
    if (name.contains('<') && name.endsWith('>')) return name;
    if (name.isNotEmpty && email.isNotEmpty) return '$name <$email>';
    if (name.isNotEmpty) return name;
    if (email.isNotEmpty) return email;
    return '未提供 User ID';
  }
}

class _ImportSignerInput {
  const _ImportSignerInput(this.armored, this.passphrase, this.label);

  final String armored;
  final String passphrase;
  final String label;
}

class _ImportSignerDialog extends StatefulWidget {
  const _ImportSignerDialog();

  @override
  State<_ImportSignerDialog> createState() => _ImportSignerDialogState();
}

class _ImportSignerDialogState extends State<_ImportSignerDialog> {
  final _armored = TextEditingController();
  final _passphrase = TextEditingController();
  final _label = TextEditingController();

  @override
  void dispose() {
    _armored.dispose();
    _passphrase.dispose();
    _label.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final canImport = _armored.text.trim().isNotEmpty;
    return AlertDialog(
      title: const Text('导入签名私钥'),
      content: SizedBox(
        width: 560,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '粘贴 OpenPGP armored 私钥。私钥只保存在本机。',
                style: BngType.small.copyWith(color: c.muted),
              ),
              const SizedBox(height: BngSpace.md),
              SizedBox(
                height: 210,
                child: TextField(
                  key: const ValueKey('gpg-import-armored'),
                  controller: _armored,
                  maxLines: null,
                  expands: true,
                  textAlignVertical: TextAlignVertical.top,
                  onChanged: (_) => setState(() {}),
                  style: BngType.mono.copyWith(color: c.text, fontSize: 11),
                  decoration: _fieldDecoration(
                    '-----BEGIN PGP PRIVATE KEY BLOCK-----',
                  ),
                ),
              ),
              const SizedBox(height: BngSpace.md),
              TextField(
                key: const ValueKey('gpg-import-passphrase'),
                controller: _passphrase,
                obscureText: true,
                autocorrect: false,
                enableSuggestions: false,
                style: BngType.body.copyWith(color: c.text),
                decoration: _fieldDecoration('私钥保护口令，没有就留空'),
              ),
              const SizedBox(height: BngSpace.md),
              TextField(
                key: const ValueKey('gpg-import-label'),
                controller: _label,
                style: BngType.body.copyWith(color: c.text),
                decoration: _fieldDecoration('用户设置名称（可选，例如：主力备份密钥）'),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text('取消', style: TextStyle(color: c.muted)),
        ),
        TextButton(
          onPressed: canImport
              ? () => Navigator.of(context).pop(
                  _ImportSignerInput(
                    _armored.text.trim(),
                    _passphrase.text,
                    _label.text.trim(),
                  ),
                )
              : null,
          child: Text('导入', style: TextStyle(color: c.accent)),
        ),
      ],
    );
  }
}

class _GenerateSignerInput {
  const _GenerateSignerInput(
    this.name,
    this.email,
    this.passphrase,
    this.algorithm,
    this.label,
  );

  final String name;
  final String email;
  final String passphrase;
  final String algorithm;
  final String label;
}

class _GenerateSignerDialog extends StatefulWidget {
  const _GenerateSignerDialog();

  @override
  State<_GenerateSignerDialog> createState() => _GenerateSignerDialogState();
}

class _GenerateSignerDialogState extends State<_GenerateSignerDialog> {
  final _name = TextEditingController();
  final _email = TextEditingController();
  final _passphrase = TextEditingController();
  final _label = TextEditingController();
  String _algorithm = 'pqc';

  @override
  void dispose() {
    _name.dispose();
    _email.dispose();
    _passphrase.dispose();
    _label.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final canGenerate = _name.text.trim().isNotEmpty;
    return AlertDialog(
      title: const Text('生成签名密钥'),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '生成后会作为签名私钥保存到本机，并刷新密钥列表。',
                style: BngType.small.copyWith(color: c.muted),
              ),
              const SizedBox(height: BngSpace.md),
              TextField(
                key: const ValueKey('gpg-generate-name'),
                controller: _name,
                autofocus: true,
                onChanged: (_) => setState(() {}),
                style: BngType.body.copyWith(color: c.text),
                decoration: _fieldDecoration('姓名（必填）'),
              ),
              const SizedBox(height: BngSpace.md),
              TextField(
                key: const ValueKey('gpg-generate-email'),
                controller: _email,
                keyboardType: TextInputType.emailAddress,
                style: BngType.body.copyWith(color: c.text),
                decoration: _fieldDecoration('邮箱（可选）'),
              ),
              const SizedBox(height: BngSpace.md),
              TextField(
                key: const ValueKey('gpg-generate-passphrase'),
                controller: _passphrase,
                obscureText: true,
                autocorrect: false,
                enableSuggestions: false,
                style: BngType.body.copyWith(color: c.text),
                decoration: _fieldDecoration('保护口令（建议设置，可留空）'),
              ),
              const SizedBox(height: BngSpace.md),
              TextField(
                key: const ValueKey('gpg-generate-label'),
                controller: _label,
                style: BngType.body.copyWith(color: c.text),
                decoration: _fieldDecoration('用户设置名称（可选，例如：主力备份密钥）'),
              ),
              const SizedBox(height: BngSpace.lg),
              Text('算法', style: BngType.bodyStrong.copyWith(color: c.text)),
              const SizedBox(height: BngSpace.sm),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: BngSegmented(
                  labels: const ['PQC（默认）', 'RSA 3072', 'Ed25519'],
                  index: switch (_algorithm) {
                    'rsa3072' => 1,
                    'ed25519' => 2,
                    _ => 0,
                  },
                  compact: true,
                  onChanged: (index) => setState(() {
                    _algorithm = switch (index) {
                      1 => 'rsa3072',
                      2 => 'ed25519',
                      _ => 'pqc',
                    };
                  }),
                ),
              ),
              const SizedBox(height: BngSpace.sm),
              Text(
                'PQC 默认使用后量子签名；RSA 3072 与 Ed25519 的兼容性更广。',
                style: BngType.tiny.copyWith(color: c.muted),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text('取消', style: TextStyle(color: c.muted)),
        ),
        TextButton(
          onPressed: canGenerate
              ? () => Navigator.of(context).pop(
                  _GenerateSignerInput(
                    _name.text.trim(),
                    _email.text.trim(),
                    _passphrase.text,
                    _algorithm,
                    _label.text.trim(),
                  ),
                )
              : null,
          child: Text('生成', style: TextStyle(color: c.accent)),
        ),
      ],
    );
  }
}

class _LabelInput {
  const _LabelInput(this.label);

  final String label;
}

class _LabelDialog extends StatefulWidget {
  const _LabelDialog({required this.keyData});

  final BackupKey keyData;

  @override
  State<_LabelDialog> createState() => _LabelDialogState();
}

class _LabelDialogState extends State<_LabelDialog> {
  late final _label = TextEditingController(text: widget.keyData.label);

  @override
  void dispose() {
    _label.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('设置密钥名称'),
      content: SizedBox(
        width: 480,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '这是用户设置名称，不会修改密钥自带的 User ID 姓名。',
              style: BngType.small.copyWith(color: c.muted),
            ),
            const SizedBox(height: BngSpace.md),
            TextField(
              key: const ValueKey('gpg-label-field'),
              controller: _label,
              autofocus: true,
              style: BngType.body.copyWith(color: c.text),
              decoration: _fieldDecoration('留空则恢复使用密钥自带名称'),
              onSubmitted: (value) =>
                  Navigator.of(context).pop(_LabelInput(value.trim())),
            ),
            const SizedBox(height: BngSpace.sm),
            Text(
              '当前密钥自带 User ID：${_keyUserId(widget.keyData)}',
              style: BngType.tiny.copyWith(color: c.muted),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text('取消', style: TextStyle(color: c.muted)),
        ),
        TextButton(
          onPressed: () =>
              Navigator.of(context).pop(_LabelInput(_label.text.trim())),
          child: Text('保存', style: TextStyle(color: c.accent)),
        ),
      ],
    );
  }

  String _keyUserId(BackupKey key) {
    final name = key.name.trim();
    final email = key.email.trim();
    if (name.contains('<') && name.endsWith('>')) return name;
    if (name.isNotEmpty && email.isNotEmpty) return '$name <$email>';
    if (name.isNotEmpty) return name;
    if (email.isNotEmpty) return email;
    return '未提供 User ID';
  }
}

InputDecoration _fieldDecoration(String hint) => InputDecoration(
  hintText: hint,
  hintStyle: BngType.small.copyWith(color: c.muted),
  filled: true,
  fillColor: c.surfaceHigh,
  border: OutlineInputBorder(
    borderRadius: BorderRadius.circular(BngSpace.radiusMd),
    borderSide: BorderSide.none,
  ),
  focusedBorder: OutlineInputBorder(
    borderRadius: BorderRadius.circular(BngSpace.radiusMd),
    borderSide: BorderSide(color: c.accent),
  ),
);
