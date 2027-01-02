/// 设置页：账户、传输、外观、更新、备份概览、关于与退出。
library;

import 'dart:async';

import 'package:flutter/material.dart';

import '../core/core_host.dart';
import '../core/models.dart';
import '../core/store.dart';
import '../design/tokens.dart';
import '../design/pickers.dart';
import '../design/widgets.dart';
import 'gpg_keys.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key, required this.store});
  final AppStore store;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  AppStore get store => widget.store;

  Timer? _tuneTimer;
  _TuneInfo? _tune;
  bool _tuneBusy = false;
  String _tuneError = '';

  @override
  void initState() {
    super.initState();
    if (store.hasApi) {
      _tuneBusy = true;
      unawaited(_loadTune(initial: true));
    }
  }

  @override
  void dispose() {
    _tuneTimer?.cancel();
    super.dispose();
  }

  bool get _signedIn => store.hasApi && store.ready;

  bool get _autoTuneOn {
    final raw = store.settings.raw['auto_tune'];
    if (raw == null) return _tune?.auto ?? false;
    return asBool(raw, _tune?.auto ?? false);
  }

  _TuneInfo _parseTune(Object? raw) => _TuneInfo.fromJson(
    raw is Map ? raw.cast<String, dynamic>() : const <String, dynamic>{},
  );

  String _tuneErrorText(Object error) {
    final text = error.toString();
    return text.startsWith('Exception: ')
        ? text.substring('Exception: '.length)
        : text;
  }

  Future<void> _loadTune({bool silent = false, bool initial = false}) async {
    if (!store.hasApi) return;
    if (!silent && !initial) {
      setState(() {
        _tuneBusy = true;
        _tuneError = '';
      });
    }
    try {
      final raw = await store.api.get(
        '/api/tune',
        timeout: const Duration(seconds: 10),
      );
      if (!mounted) return;
      final info = _parseTune(raw);
      setState(() {
        _tune = info;
        _tuneError = '';
        _tuneBusy = false;
      });
      if (info.running) {
        _scheduleTunePoll();
      } else {
        _tuneTimer?.cancel();
        _tuneTimer = null;
      }
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _tuneBusy = false;
        if (!silent) _tuneError = _tuneErrorText(error);
      });
    }
  }

  void _scheduleTunePoll() {
    _tuneTimer?.cancel();
    if (!mounted) return;
    _tuneTimer = Timer(const Duration(seconds: 1), _pollTune);
  }

  Future<void> _pollTune() async {
    _tuneTimer = null;
    if (!mounted || !store.hasApi) return;
    await _loadTune(silent: true);
    if (mounted && (_tune?.running ?? false)) _scheduleTunePoll();
  }

  Future<void> _startTune() async {
    if (!_signedIn || _tuneBusy || (_tune?.running ?? false)) return;
    setState(() {
      _tuneBusy = true;
      _tuneError = '';
    });
    try {
      final raw = await store.api.post(
        '/api/tune/start',
        timeout: const Duration(seconds: 30),
      );
      if (!mounted) return;
      final info = _parseTune(raw);
      setState(() {
        _tune = info;
        _tuneBusy = false;
      });
      if (info.running) {
        _scheduleTunePoll();
      }
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _tuneBusy = false;
        _tuneError = _tuneErrorText(error);
      });
    }
  }

  Future<void> _cancelTune() async {
    if (!store.hasApi || _tuneBusy) return;
    setState(() {
      _tuneBusy = true;
      _tuneError = '';
    });
    try {
      final raw = await store.api.post(
        '/api/tune/cancel',
        timeout: const Duration(seconds: 15),
      );
      if (!mounted) return;
      final info = _parseTune(raw);
      setState(() {
        _tune = info;
        _tuneBusy = false;
      });
      if (info.running) {
        _scheduleTunePoll();
      } else {
        _tuneTimer?.cancel();
        _tuneTimer = null;
      }
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _tuneBusy = false;
        _tuneError = _tuneErrorText(error);
      });
    }
  }

  Future<void> _setAutoTune(bool enabled) async {
    await store.patchSettings({'auto_tune': enabled});
    if (!mounted) return;
    if (store.hasApi) await _loadTune(silent: true);
  }

  @override
  Widget build(BuildContext context) {
    final user = store.status.user;
    final quota = store.status.quota;
    return ListView(
      padding: const EdgeInsets.fromLTRB(
        BngSpace.lg,
        BngSpace.lg,
        BngSpace.lg,
        140,
      ),
      children: [
        Text('设置', style: BngType.display.copyWith(color: c.text)),
        const SizedBox(height: BngSpace.lg),
        _accountCard(user, quota),
        const SizedBox(height: BngSpace.lg),
        _section('传输'),
        BngCard(
          padding: EdgeInsets.zero,
          child: Column(
            children: [
              _numberRow(
                '下载连接数',
                '单个文件同时开几个连接',
                store.settings.threads,
                (v) => store.patchSettings({'threads': v}),
              ),
              Divider(
                height: 1,
                thickness: 1,
                indent: 16,
                endIndent: 16,
                color: c.outline.withValues(alpha: 0.4),
              ),
              _numberRow(
                '同时下载数',
                '一次跑几个下载任务，和上传分开算',
                store.settings.parallelDown,
                (v) => store.patchSettings({'parallel_download': v}),
              ),
              Divider(
                height: 1,
                thickness: 1,
                indent: 16,
                endIndent: 16,
                color: c.outline.withValues(alpha: 0.4),
              ),
              _numberRow(
                '同时上传数',
                '一次跑几个上传任务，下载再多也不占它的名额',
                store.settings.parallelUp,
                (v) => store.patchSettings({'parallel_upload': v}),
              ),
              Divider(
                height: 1,
                thickness: 1,
                indent: 16,
                endIndent: 16,
                color: c.outline.withValues(alpha: 0.4),
              ),
              _numberRow(
                '上传连接数',
                '单个文件同时开几个连接',
                store.settings.upload,
                (v) => store.patchSettings({'upload': v}),
              ),
              Divider(
                height: 1,
                thickness: 1,
                indent: 16,
                endIndent: 16,
                color: c.outline.withValues(alpha: 0.4),
              ),
              BngSettingRow(
                title: '下载位置',
                subtitle: !store.isAndroid
                    ? (store.settings.downloadDir.isEmpty
                          ? '默认：下载目录'
                          : store.settings.downloadDir)
                    : store.settings.downloadTreeUri.isNotEmpty
                    ? '${store.settings.downloadTreeName.isEmpty ? '所选文件夹' : store.settings.downloadTreeName}'
                          '（下载完成后复制）'
                    : (store.settings.downloadDir.isEmpty
                          ? '默认：应用私有目录'
                          : store.settings.downloadDir),
                icon: Icons.download_rounded,
                onTap: () async {
                  if (store.isAndroid) {
                    await _chooseAndroidDownloadLocation(context);
                    return;
                  }
                  final dir = await showLocalDirPicker(
                    context,
                    store,
                    initial: store.settings.downloadDir,
                    title: '下载到哪个文件夹',
                  );
                  if (dir != null) {
                    await store.patchSettings({'download_dir': dir});
                  }
                },
              ),
              Divider(
                height: 1,
                thickness: 1,
                indent: 16,
                endIndent: 16,
                color: c.outline.withValues(alpha: 0.4),
              ),
              _numberRow(
                '下载限速',
                'MB/s，0 表示不限速',
                store.settings.downLimit,
                (v) => store.patchSettings({'down_limit': v}),
              ),
              Divider(
                height: 1,
                thickness: 1,
                indent: 16,
                endIndent: 16,
                color: c.outline.withValues(alpha: 0.4),
              ),
              _numberRow(
                '上传限速',
                'MB/s，0 表示不限速',
                store.settings.upLimit,
                (v) => store.patchSettings({'up_limit': v}),
              ),
            ],
          ),
        ),
        const SizedBox(height: BngSpace.lg),
        // 流量 / 省电检测只有 Android 有（Kotlin 的 ConnectivityManager 与
        // PowerManager），桌面不显示这一组：那边永远当作不计流量、没有省电。
        if (store.isAndroid) ...[
          _section('网络与省电'),
          BngCard(
            padding: EdgeInsets.zero,
            child: Column(
              children: [
                BngSettingRow(
                  title: '当前网络',
                  subtitle: _networkText(),
                  icon: Icons.network_check_rounded,
                ),
                Divider(
                  height: 1,
                  thickness: 1,
                  indent: 16,
                  endIndent: 16,
                  color: c.outline.withValues(alpha: 0.4),
                ),
                _switchRow(
                  '流量下播放最低画质',
                  '移动流量打开视频时从最低画质开始；Wi-Fi 仍是原画',
                  store.settings.lowestOnCellular,
                  (v) => store.patchSettings({'lowest_on_cellular': v}),
                ),
                Divider(
                  height: 1,
                  thickness: 1,
                  indent: 16,
                  endIndent: 16,
                  color: c.outline.withValues(alpha: 0.4),
                ),
                _switchRow(
                  '流量下不自动备份',
                  '只跳过自动备份，手动「立即备份」照常',
                  store.settings.wifiOnly,
                  (v) => store.patchSettings({'wifi_only': v}),
                ),
                Divider(
                  height: 1,
                  thickness: 1,
                  indent: 16,
                  endIndent: 16,
                  color: c.outline.withValues(alpha: 0.4),
                ),
                _switchRow(
                  '省电模式下不自动备份',
                  '省电模式只跳过自动备份，不影响画质',
                  store.settings.noBackupOnPowerSave,
                  (v) => store.patchSettings({'no_backup_on_power_save': v}),
                ),
              ],
            ),
          ),
          const SizedBox(height: BngSpace.lg),
        ],
        _section('外观'),
        BngCard(
          padding: EdgeInsets.zero,
          child: Column(
            children: [
              BngSettingRow(
                title: '主题',
                subtitle: '跟随系统，或固定深色 / 浅色',
                icon: Icons.palette_rounded,
                trailing: _themeChoice(context),
              ),
              Divider(
                height: 1,
                thickness: 1,
                indent: 16,
                endIndent: 16,
                color: c.outline.withValues(alpha: 0.4),
              ),
              BngSettingRow(
                title: '强调色',
                subtitle: store.settings.accentColor.isEmpty
                    ? '默认蓝'
                    : store.settings.accentColor,
                icon: Icons.color_lens_rounded,
                trailing: Wrap(
                  spacing: 8,
                  children: [
                    for (final color in const [
                      Color(0xFF5B8DEF),
                      Color(0xFF7C5CFC),
                      Color(0xFF2AA198),
                      Color(0xFFE8794A),
                      Color(0xFFD946A6),
                    ])
                      GestureDetector(
                        onTap: () => store.patchSettings({
                          'accent_color':
                              '#${color.toARGB32().toRadixString(16).substring(2)}',
                        }),
                        child: Container(
                          width: 22,
                          height: 22,
                          decoration: BoxDecoration(
                            color: color,
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: c.text.withValues(alpha: 0.2),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              Divider(
                height: 1,
                thickness: 1,
                indent: 16,
                endIndent: 16,
                color: c.outline.withValues(alpha: 0.4),
              ),
            ],
          ),
        ),
        const SizedBox(height: BngSpace.lg),
        _section('更新'),
        BngCard(
          padding: EdgeInsets.zero,
          child: Column(
            children: [
              BngSettingRow(
                title: '当前版本',
                subtitle: store.status.version,
                icon: Icons.info_outline_rounded,
              ),
              Divider(
                height: 1,
                thickness: 1,
                indent: 16,
                endIndent: 16,
                color: c.outline.withValues(alpha: 0.4),
              ),
              BngSettingRow(
                title: '更新地址',
                subtitle: store.settings.updateUrl.isEmpty
                    ? '未配置：留空就不会检查更新'
                    : store.settings.updateUrl,
                icon: Icons.rss_feed_rounded,
                trailing: Icon(Icons.edit_rounded, size: 18, color: c.muted),
                onTap: () => _editUpdateUrl(context),
              ),
              if (store.updateInfo != null) ...[
                Divider(
                  height: 1,
                  thickness: 1,
                  indent: 16,
                  endIndent: 16,
                  color: c.outline.withValues(alpha: 0.4),
                ),
                Padding(
                  padding: const EdgeInsets.all(BngSpace.lg),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        store.updateInfo!.newer
                            ? '发现新版本 ${store.updateInfo!.latest}'
                            : '已经是最新版本',
                        style: BngType.bodyStrong.copyWith(
                          color: store.updateInfo!.newer ? c.accent : c.text,
                        ),
                      ),
                      if (store.updateInfo!.notes.isNotEmpty) ...[
                        const SizedBox(height: 6),
                        Text(
                          store.updateInfo!.notes,
                          style: BngType.small.copyWith(color: c.muted),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
              if (store.updateProgress > 0 && store.updateProgress < 1)
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    BngSpace.lg,
                    0,
                    BngSpace.lg,
                    BngSpace.md,
                  ),
                  child: BngProgress(value: store.updateProgress),
                ),
              if (store.updateFile.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    BngSpace.lg,
                    0,
                    BngSpace.lg,
                    BngSpace.md,
                  ),
                  child: Text(
                    '更新包：${store.updateFile}',
                    style: BngType.tiny.copyWith(color: c.muted),
                  ),
                ),
              if (store.isAndroid)
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    BngSpace.lg,
                    0,
                    BngSpace.lg,
                    BngSpace.md,
                  ),
                  child: Text(
                    '「安装更新」把下载好的 APK 交给系统按同一个应用更新覆盖，'
                    '不会卸载，登录状态、设置与传输记录都保留。',
                    style: BngType.tiny.copyWith(color: c.muted),
                  ),
                )
              else
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    BngSpace.lg,
                    0,
                    BngSpace.lg,
                    BngSpace.md,
                  ),
                  child: Text(
                    PlatformBridge.isLinux
                        ? 'Linux 应用内更新会同时替换程序与运行库文件，重启后生效；'
                              '若安装在系统目录没有写权限，会提示手动覆盖。'
                        : 'Windows 更新包为便携 zip：下载后点「更新应用」在文件夹中定位，'
                              '退出应用并解压覆盖到原安装目录即可，登录状态与设置保留。',
                    style: BngType.tiny.copyWith(color: c.muted),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  BngSpace.lg,
                  0,
                  BngSpace.lg,
                  BngSpace.lg,
                ),
                child: Wrap(
                  spacing: BngSpace.sm,
                  runSpacing: BngSpace.sm,
                  children: [
                    BngButton(
                      '检查更新',
                      filled: false,
                      busy: store.updateBusy,
                      onPressed: store.checkUpdates,
                    ),
                    if (store.updateInfo?.newer ?? false)
                      BngButton(
                        '下载更新',
                        icon: Icons.download_rounded,
                        busy: store.updateBusy,
                        onPressed: store.downloadUpdate,
                      ),
                    if (store.isAndroid && store.updateFile.isNotEmpty)
                      BngButton(
                        '安装更新',
                        icon: Icons.system_update_rounded,
                        busy: store.updateBusy,
                        onPressed: () => _installUpdate(context),
                      ),
                    if (!store.isAndroid && store.updateFile.isNotEmpty)
                      BngButton(
                        '更新应用',
                        icon: Icons.system_update_alt_rounded,
                        busy: store.updateBusy,
                        onPressed: store.installDesktopUpdate,
                      ),
                  ],
                ),
              ),
              if (store.updateInstallMessage.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    BngSpace.lg,
                    0,
                    BngSpace.lg,
                    BngSpace.lg,
                  ),
                  child: Text(
                    store.updateInstallMessage,
                    style: BngType.tiny.copyWith(
                      color: switch (store.updateInstallState) {
                        'permission' => c.warning,
                        'failed' || 'error' => c.danger,
                        'installed' => c.success,
                        _ => c.muted,
                      },
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: BngSpace.lg),
        if (!store.isAndroid) ...[
          _section('桌面快捷键'),
          Padding(
            padding: const EdgeInsets.only(left: 6, bottom: BngSpace.sm),
            child: Text(
              'macOS 上可将 Ctrl 换成 ⌘',
              style: BngType.tiny.copyWith(color: c.muted),
            ),
          ),
          BngCard(
            padding: EdgeInsets.zero,
            child: Column(
              children: [
                _shortcutRow('剪切 / 复制 / 粘贴', 'Ctrl+C · Ctrl+X · Ctrl+V'),
                Divider(
                  height: 1,
                  thickness: 1,
                  indent: 16,
                  endIndent: 16,
                  color: c.outline.withValues(alpha: 0.4),
                ),
                _shortcutRow('复制路径 / 打开剪贴板分享', 'Ctrl+Shift+C · Ctrl+Shift+V'),
                Divider(
                  height: 1,
                  thickness: 1,
                  indent: 16,
                  endIndent: 16,
                  color: c.outline.withValues(alpha: 0.4),
                ),
                _shortcutRow(
                  '全选 / 新建文件夹 / 刷新',
                  'Ctrl+A · Ctrl+Shift+N · F5 / Ctrl+R',
                ),
                Divider(
                  height: 1,
                  thickness: 1,
                  indent: 16,
                  endIndent: 16,
                  color: c.outline.withValues(alpha: 0.4),
                ),
                _shortcutRow(
                  '下载 / 详情 / 视图',
                  'Ctrl+D · Ctrl+I · Ctrl+1 / Ctrl+2',
                ),
                Divider(
                  height: 1,
                  thickness: 1,
                  indent: 16,
                  endIndent: 16,
                  color: c.outline.withValues(alpha: 0.4),
                ),
                _shortcutRow('重命名 / 删除 / 打开', 'F2 · Delete/Backspace · Enter'),
                Divider(
                  height: 1,
                  thickness: 1,
                  indent: 16,
                  endIndent: 16,
                  color: c.outline.withValues(alpha: 0.4),
                ),
                _shortcutRow(
                  '搜索 / 返回上级 / 取消选择',
                  'Ctrl+F · Alt+↑ / Ctrl+↑ · Esc',
                ),
              ],
            ),
          ),
          const SizedBox(height: BngSpace.lg),
        ],
        _section('备份'),
        BngCard(
          padding: EdgeInsets.zero,
          child: Column(
            children: [
              BngSettingRow(
                title: '备份设置',
                subtitle:
                    '${store.backup.entries} 个文件已备份 · 上次 ${store.backup.lastRun.isEmpty ? '从未' : store.backup.lastRun}',
                icon: Icons.cloud_upload_rounded,
                trailing: Icon(Icons.chevron_right_rounded, color: c.muted),
                onTap: () => store.selectTab(2),
              ),
              Divider(
                height: 1,
                thickness: 1,
                indent: 16,
                endIndent: 16,
                color: c.outline.withValues(alpha: 0.4),
              ),
              BngSettingRow(
                title: 'GPG 密钥与签名',
                subtitle: _gpgSummary(),
                icon: Icons.key_rounded,
                trailing: Icon(Icons.chevron_right_rounded, color: c.muted),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => GpgKeysScreen(store: store),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: BngSpace.lg),
        _section('关于'),
        BngCard(
          padding: EdgeInsets.zero,
          child: Column(
            children: [
              const BngSettingRow(
                title: 'BaiduNetGo',
                subtitle: 'Flutter 界面 + Go 无头核心 · 社区修复版',
                icon: Icons.cloud_rounded,
              ),
              Divider(
                height: 1,
                thickness: 1,
                indent: 16,
                endIndent: 16,
                color: c.outline.withValues(alpha: 0.4),
              ),
              BngSettingRow(
                title: '开源许可',
                subtitle: 'GPL-3.0-only · 与上游作者无关',
                icon: Icons.description_rounded,
                onTap: () => showDialog<void>(
                  context: context,
                  builder: (context) => AlertDialog(
                    title: const Text('开源许可'),
                    content: const Text(
                      'BaiduNetGo 社区修复版，GPL-3.0-only。\n'
                      '网盘协议来自 BaiduPCS-Go（Apache-2.0）。\n'
                      '本项目与上游作者无关，也未获其背书。',
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.of(context).pop(),
                        child: const Text('好的'),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: BngSpace.lg),
        _section('自动优化传输'),
        _AutoTuneCard(
          tune: _tune,
          signedIn: _signedIn,
          autoOn: _autoTuneOn,
          busy: _tuneBusy,
          clientError: _tuneError,
          onAutoChanged: _setAutoTune,
          onStart: _startTune,
          onCancel: _cancelTune,
        ),
        const SizedBox(height: BngSpace.lg),
        Center(
          child: BngButton(
            '退出登录',
            filled: false,
            danger: true,
            icon: Icons.logout_rounded,
            onPressed: () async {
              final ok = await showBngConfirm(
                context,
                title: '退出登录？',
                message: '会话会从本机删除，网盘上的文件不受影响。',
                confirm: '退出',
                danger: true,
              );
              if (ok) await store.signOut();
            },
          ),
        ),
      ],
    );
  }

  /// 编辑更新 feed 地址。构建时已内置默认 feed；这里留空使用内置地址，
  /// 填写的地址会覆盖它。Android 与桌面都靠它发现新版本（格式见 docs/UPDATES.md）。
  Future<void> _editUpdateUrl(BuildContext context) async {
    final controller = TextEditingController(text: store.settings.updateUrl);
    final value = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('更新地址'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: controller,
              autofocus: true,
              keyboardType: TextInputType.url,
              decoration: const InputDecoration(
                hintText: 'https://example.com/baidunetgo.json',
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'JSON feed：version / notes / url（url 可以按 android-arm64 之类的'
              '平台键给地址）。留空使用内置更新地址；没有内置地址时不检查更新。',
              style: BngType.tiny.copyWith(color: c.muted),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text('取消', style: TextStyle(color: c.muted)),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(controller.text.trim()),
            child: Text('保存', style: TextStyle(color: c.accent)),
          ),
        ],
      ),
    );
    controller.dispose();
    if (value == null) return;
    await store.patchSettings({'update_url': value});
  }

  Widget _section(String text) => Padding(
    padding: const EdgeInsets.only(left: 6, bottom: BngSpace.sm),
    child: Text(
      text,
      style: BngType.bodyStrong.copyWith(color: c.muted, fontSize: 13),
    ),
  );

  String _gpgSummary() {
    final backup = store.backup;
    final keys = backup.signers;
    if (keys.isEmpty) {
      final signer = backup.signer;
      return signer == null
          ? '尚未导入签名密钥'
          : '已导入 1 把密钥 · 当前签名：${signer.displayName}';
    }
    BackupKey? selected = backup.signer;
    if (selected == null) {
      for (final key in keys) {
        if (key.selected) {
          selected = key;
          break;
        }
      }
    }
    final count = '已导入 ${keys.length} 把密钥';
    return selected == null
        ? '$count · 尚未选择签名密钥'
        : '$count · 当前签名：${selected.displayName}';
  }

  Widget _shortcutRow(String title, String keys) => Padding(
    padding: const EdgeInsets.symmetric(
      horizontal: BngSpace.lg,
      vertical: BngSpace.md,
    ),
    child: Row(
      children: [
        Expanded(
          child: Text(title, style: BngType.body.copyWith(color: c.text)),
        ),
        const SizedBox(width: BngSpace.sm),
        Flexible(
          child: Text(
            keys,
            textAlign: TextAlign.end,
            style: BngType.small.copyWith(color: c.muted),
          ),
        ),
      ],
    ),
  );

  /// 「当前网络」这一行：Wi-Fi / 移动流量 / 无网络；连着的时候再写清省电
  /// 模式开没开。值来自 [AppStore.network]，10 秒一次的轮询会刷新它。
  String _networkText() {
    final net = store.network;
    if (!net.connected) return '无网络';
    final base = net.wifi ? 'Wi-Fi' : (net.metered ? '移动流量' : '其他网络');
    return '$base · 省电模式${net.powerSave ? '开启' : '关闭'}';
  }

  /// 开关行：和备份页的「自动备份」一行同样的写法。
  Widget _switchRow(
    String title,
    String subtitle,
    bool value,
    ValueChanged<bool> onChanged,
  ) => BngSettingRow(
    title: title,
    subtitle: subtitle,
    trailing: Switch(
      value: value,
      activeThumbColor: c.accent,
      onChanged: onChanged,
    ),
  );

  Widget _accountCard(UserInfo? user, Quota? quota) {
    return BngCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 52,
                height: 52,
                decoration: BoxDecoration(
                  color: c.accent.withValues(alpha: 0.16),
                  shape: BoxShape.circle,
                ),
                child: user?.avatarUrl.isNotEmpty ?? false
                    ? ClipOval(
                        child: Image.network(
                          user!.avatarUrl,
                          fit: BoxFit.cover,
                          errorBuilder: (_, __, ___) => Icon(
                            Icons.person_rounded,
                            color: c.accent,
                            size: 28,
                          ),
                        ),
                      )
                    : Icon(Icons.person_rounded, color: c.accent, size: 28),
              ),
              const SizedBox(width: BngSpace.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(
                          user?.name ?? '未登录',
                          style: BngType.heading.copyWith(color: c.text),
                        ),
                        if ((user?.vipLabel ?? '').isNotEmpty) ...[
                          const SizedBox(width: 8),
                          BngChip(label: user!.vipLabel, color: c.warning),
                        ],
                      ],
                    ),
                    if ((user?.vipUntil ?? '').isNotEmpty)
                      Text(
                        '会员到期 ${user!.vipUntil.substring(0, 10)}',
                        style: BngType.tiny.copyWith(color: c.muted),
                      ),
                  ],
                ),
              ),
              if (store.status.fake)
                const BngChip(label: '假网盘演示', color: Color(0xFF7C5CFC)),
            ],
          ),
          if (quota != null) ...[
            const SizedBox(height: BngSpace.lg),
            Row(
              children: [
                Text('空间', style: BngType.small.copyWith(color: c.muted)),
                const Spacer(),
                Text(
                  '${store.formatSize(quota.used)} / ${store.formatSize(quota.total)}',
                  style: BngType.small.copyWith(color: c.text),
                ),
              ],
            ),
            const SizedBox(height: 8),
            BngProgress(
              value: quota.fraction,
              height: 8,
              color: quota.fraction > 0.9 ? c.danger : c.accent,
            ),
          ],
        ],
      ),
    );
  }

  Widget _numberRow(
    String title,
    String subtitle,
    int value,
    ValueChanged<int> onChange,
  ) {
    return BngSettingRow(
      title: title,
      subtitle: subtitle,
      trailing: PopupMenuButton<int>(
        color: c.surfaceHigh,
        initialValue: value <= 0 ? null : value,
        onSelected: onChange,
        itemBuilder: (context) => [
          for (final n in const [1, 2, 3, 4, 6, 8, 12, 16, 24, 32])
            PopupMenuItem(value: n, child: Text('$n')),
          if (title.contains('限速'))
            const PopupMenuItem(value: 0, child: Text('不限速')),
        ],
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              value <= 0 ? (title.contains('限速') ? '不限速' : '默认') : '$value',
              style: BngType.small.copyWith(color: c.accent),
            ),
            Icon(Icons.expand_more_rounded, size: 18, color: c.muted),
          ],
        ),
      ),
    );
  }

  Widget _themeChoice(BuildContext context) {
    final mode = store.themeName;
    return BngSegmented(
      labels: const ['系统', '深色', '浅色'],
      compact: true,
      index: mode == 'light' ? 2 : (mode == 'system' ? 0 : 1),
      onChanged: (i) => store.patchSettings({
        'theme': const ['system', 'dark', 'light'][i],
      }),
    );
  }

  /// Android 下载位置：应用私有目录、应用外部目录，或系统文件夹（SAF）。
  ///
  /// Go 核心写不了 `content://`，所以选系统文件夹时仍先下载到应用目录，
  /// 每个文件完成后由 Kotlin 侧复制过去并删掉原件。
  Future<void> _chooseAndroidDownloadLocation(BuildContext context) async {
    final dirs = await PlatformBridge.appDirs();
    if (!context.mounted) return;
    final privateDir = dirs.files.isEmpty ? '' : '${dirs.files}/downloads';
    final externalDir = dirs.downloads.isNotEmpty ? dirs.downloads : privateDir;
    final current = store.settings.downloadDir;
    final treeUri = store.settings.downloadTreeUri;
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: c.surfaceHigh,
      showDragHandle: true,
      builder: (sheet) {
        Widget option({
          required IconData icon,
          required String title,
          String? subtitle,
          required bool selected,
          required VoidCallback onTap,
        }) => ListTile(
          leading: Icon(icon, color: selected ? c.accent : c.muted),
          title: Text(title, style: BngType.body.copyWith(color: c.text)),
          subtitle: subtitle == null
              ? null
              : Text(
                  subtitle,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: BngType.tiny.copyWith(color: c.muted),
                ),
          trailing: selected
              ? Icon(Icons.check_circle_rounded, color: c.accent, size: 20)
              : null,
          onTap: onTap,
        );
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: Text(
                  '下载位置',
                  style: BngType.bodyStrong.copyWith(color: c.text),
                ),
              ),
              option(
                icon: Icons.lock_outline_rounded,
                title: '应用私有目录',
                subtitle: privateDir,
                selected: treeUri.isEmpty && current == privateDir,
                onTap: () {
                  Navigator.of(sheet).pop();
                  store.setAndroidDownloadDir(external: false);
                },
              ),
              option(
                icon: Icons.folder_rounded,
                title: '应用外部目录',
                subtitle: '$externalDir\n文件管理器可见，卸载应用时删除',
                selected: treeUri.isEmpty && current == externalDir,
                onTap: () {
                  Navigator.of(sheet).pop();
                  store.setAndroidDownloadDir(external: true);
                },
              ),
              option(
                icon: Icons.folder_open_rounded,
                title: '选择系统文件夹…',
                subtitle: treeUri.isEmpty
                    ? '下载完成后自动复制到所选文件夹'
                    : '当前：${store.settings.downloadTreeName.isEmpty ? '所选文件夹' : store.settings.downloadTreeName}',
                selected: treeUri.isNotEmpty,
                onTap: () async {
                  Navigator.of(sheet).pop();
                  await store.chooseAndroidDownloadTree();
                },
              ),
              if (treeUri.isNotEmpty)
                option(
                  icon: Icons.close_rounded,
                  title: '不再复制到系统文件夹',
                  subtitle: '改回应用私有目录；已下载的文件不移动',
                  selected: false,
                  onTap: () {
                    Navigator.of(sheet).pop();
                    store.setAndroidDownloadDir(external: false);
                  },
                ),
              const SizedBox(height: 8),
            ],
          ),
        );
      },
    );
  }

  /// Android 的「安装更新」：交给系统安装器；未授权时给出去设置的入口。
  Future<void> _installUpdate(BuildContext context) async {
    await store.installUpdate();
    if (!context.mounted) return;
    if (store.updateInstallState != 'permission') return;
    final goSettings = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('需要允许安装未知应用'),
        content: Text(store.updateInstallMessage),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('稍后'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('去设置'),
          ),
        ],
      ),
    );
    if (goSettings == true) {
      await PlatformBridge.openInstallPermission();
    }
  }
}

class _TuneConfigInfo {
  final int threads;
  final int parallel;
  final int upload;
  final int block;
  final int ahead;
  final List<String> hosts;

  const _TuneConfigInfo({
    this.threads = 0,
    this.parallel = 0,
    this.upload = 0,
    this.block = 0,
    this.ahead = 0,
    this.hosts = const [],
  });

  factory _TuneConfigInfo.fromJson(Map<String, dynamic> j) {
    final rawHosts = j['hosts'];
    return _TuneConfigInfo(
      threads: asInt(j['threads']),
      parallel: asInt(j['parallel']),
      upload: asInt(j['upload']),
      block: asInt(j['block']),
      ahead: asInt(j['ahead']),
      hosts: rawHosts is List
          ? rawHosts
                .map((e) => e.toString())
                .where((e) => e.isNotEmpty)
                .toList(growable: false)
          : const <String>[],
    );
  }
}

class _TuneInfo {
  final bool running;
  final String stage;
  final String error;
  final bool auto;
  final bool measured;
  final _TuneConfigInfo config;
  final String bestHost;
  final double speed;
  final String measuredAt;

  const _TuneInfo({
    this.running = false,
    this.stage = '',
    this.error = '',
    this.auto = false,
    this.measured = false,
    this.config = const _TuneConfigInfo(),
    this.bestHost = '',
    this.speed = 0,
    this.measuredAt = '',
  });

  factory _TuneInfo.fromJson(Map<String, dynamic> j) {
    final rawConfig = j['config'];
    final config = rawConfig is Map
        ? _TuneConfigInfo.fromJson(rawConfig.cast<String, dynamic>())
        : const _TuneConfigInfo();
    var at = asString(j['finished_at']);
    final record = j['record'];
    if (record is Map) {
      final result = record['result'];
      if (result is Map) {
        final measuredAt = asString(result['at']);
        if (measuredAt.isNotEmpty) at = measuredAt;
      }
    }
    return _TuneInfo(
      running: asBool(j['running']),
      stage: asString(j['stage']),
      error: asString(j['error']),
      auto: asBool(j['auto']),
      measured: asBool(j['measured']),
      config: config,
      bestHost: asString(j['best_host']),
      speed: asDouble(j['speed']),
      measuredAt: at,
    );
  }
}

String _formatTuneTime(String value) {
  if (value.trim().isEmpty) return '';
  final time = DateTime.tryParse(value)?.toLocal();
  if (time == null) return value;
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(time.month)}-${two(time.day)} '
      '${two(time.hour)}:${two(time.minute)}';
}

class _AutoTuneCard extends StatelessWidget {
  const _AutoTuneCard({
    required this.tune,
    required this.signedIn,
    required this.autoOn,
    required this.busy,
    required this.clientError,
    required this.onAutoChanged,
    required this.onStart,
    required this.onCancel,
  });

  final _TuneInfo? tune;
  final bool signedIn;
  final bool autoOn;
  final bool busy;
  final String clientError;
  final ValueChanged<bool> onAutoChanged;
  final VoidCallback onStart;
  final VoidCallback onCancel;

  String _summary() {
    if (!signedIn) {
      return '登录后可测速；测速结果会自动应用到下载、上传、预览和流式播放';
    }
    final current = tune;
    if (current?.running ?? false) {
      final stage = current?.stage.trim() ?? '';
      return '正在测速：${stage.isEmpty ? '准备中' : stage}';
    }
    if (clientError.isNotEmpty) return '测速失败：$clientError';
    if (current == null) {
      return '尚未测速；测速会选出最快下载线路并自动应用';
    }
    final backendError = current.error.trim();
    if (backendError.isNotEmpty) return '上次测速失败：$backendError';
    if (current.measured) {
      final speed = formatSpeedText(current.speed);
      final at = _formatTuneTime(current.measuredAt);
      final host = current.bestHost.trim();
      if (host.isNotEmpty) {
        return at.isEmpty
            ? '最快节点 $host · 约 $speed'
            : '最快节点 $host · 约 $speed · $at';
      }
      return at.isEmpty ? '上次测速约 $speed' : '上次测速约 $speed · $at';
    }
    return '尚未测速；测速会选出最快下载线路并自动应用';
  }

  @override
  Widget build(BuildContext context) {
    final current = tune;
    final running = current?.running ?? false;
    final measured = current?.measured ?? false;
    final config = current?.config;
    final backendError = current?.error.trim() ?? '';
    final summary = _summary();
    final failed =
        signedIn &&
        !running &&
        (clientError.isNotEmpty || backendError.isNotEmpty);
    final summaryColor = failed ? c.danger : (signedIn ? c.text : c.muted);
    final configText = config != null && config.threads > 0
        ? '当前生效：每个文件 ${config.threads} 个连接 · '
              '同时 ${config.parallel} 个文件 · '
              '上传 ${config.upload} 连接 · '
              '请求块 ${formatBytesText(config.block)} · '
              '预读 ${config.ahead}'
        : null;
    final canStart = signedIn && !running && !busy;
    return BngCard(
      padding: const EdgeInsets.all(BngSpace.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '自动模式',
                      style: BngType.bodyStrong.copyWith(color: c.text),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '测速后按实测结果自动选择下载线路、每个文件的连接数和预读；'
                      '关闭时使用下方手动连接数',
                      style: BngType.tiny.copyWith(color: c.muted),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: BngSpace.md),
              _BngSwitch(
                key: const ValueKey('auto-tune-switch'),
                value: autoOn,
                onChanged: onAutoChanged,
              ),
            ],
          ),
          const SizedBox(height: BngSpace.md),
          if (running)
            Row(
              children: [
                const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    summary,
                    style: BngType.small.copyWith(color: c.text),
                  ),
                ),
              ],
            )
          else
            Text(summary, style: BngType.small.copyWith(color: summaryColor)),
          if (configText != null) ...[
            const SizedBox(height: BngSpace.sm),
            Text(configText, style: BngType.tiny.copyWith(color: c.muted)),
          ],
          if (config != null && config.hosts.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              '下载线路：${config.hosts.join(' → ')}',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: BngType.tiny.copyWith(color: c.muted),
            ),
          ],
          if (current != null) ...[
            const SizedBox(height: 4),
            Text(
              autoOn ? '自动优化已开启，连接数来自最近一次测速' : '手动连接数生效；测速仍会采用实测的线路、块大小与预读',
              style: BngType.tiny.copyWith(color: c.muted),
            ),
          ],
          const SizedBox(height: BngSpace.md),
          Wrap(
            spacing: BngSpace.sm,
            runSpacing: BngSpace.sm,
            children: [
              BngButton(
                running ? '测速中…' : (measured ? '重新测速' : '开始测速'),
                icon: running ? null : Icons.speed_rounded,
                busy: busy,
                onPressed: canStart ? onStart : null,
              ),
              if (running)
                BngButton(
                  '取消测速',
                  filled: false,
                  danger: true,
                  icon: Icons.stop_rounded,
                  onPressed: busy ? null : onCancel,
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _BngSwitch extends StatelessWidget {
  const _BngSwitch({
    super.key,
    required this.value,
    required this.onChanged,
    this.label = '自动优化传输开关',
  });

  final bool value;
  final ValueChanged<bool> onChanged;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      toggled: value,
      label: label,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => onChanged(!value),
        child: AnimatedContainer(
          duration: BngMotion.fade,
          curve: BngMotion.curve,
          width: 46,
          height: 28,
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(
            color: value ? c.accent : c.surfaceHigher,
            borderRadius: BorderRadius.circular(BngSpace.radiusPill),
            border: Border.all(color: value ? c.accent : c.outline),
          ),
          child: AnimatedAlign(
            duration: BngMotion.panel,
            curve: BngMotion.curveDecelerate,
            alignment: value ? Alignment.centerRight : Alignment.centerLeft,
            child: AnimatedContainer(
              duration: BngMotion.fade,
              curve: BngMotion.curve,
              width: 20,
              height: 20,
              decoration: BoxDecoration(
                color: value ? c.onAccent : c.muted,
                shape: BoxShape.circle,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
