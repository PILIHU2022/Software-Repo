import 'package:flutter/material.dart';

import '../../state/app_scope.dart';
import '../../theme/app_theme.dart';
import '../../widgets/expense_strings.dart';
import '../../widgets/expressive.dart';
import 'settings_sections.dart';

class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final repo = AppScope.repo(context);
    final scheme = Theme.of(context).colorScheme;
    final presetId = settingsString(repo, 'theme_preset', 'tilla');
    final preset = AppPresets.presets[presetId] ?? AppPresets.presets['tilla']!;
    final presetLabel = presetId == 'custom'
        ? tr(context, 'Custom theme', '自定义主题')
        : preset.$1;
    final darkMode = settingsString(repo, 'dark_mode', 'system');
    final darkLabel = switch (darkMode) {
      'light' => tr(context, 'Light', '浅色'),
      'dark' => tr(context, 'Dark', '深色'),
      _ => tr(context, 'Follow system', '跟随系统'),
    };

    return Scaffold(
      appBar: AppBar(title: Text(tr(context, 'Settings', '设置'))),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 30),
        children: [
          Container(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 18),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: <Color>[
                  scheme.primaryContainer,
                  Color.alphaBlend(
                    scheme.tertiary.withValues(alpha: 0.18),
                    scheme.primaryContainer,
                  ),
                ],
              ),
              borderRadius: BorderRadius.circular(30),
            ),
            child: Row(
              children: [
                Container(
                  width: 58,
                  height: 58,
                  decoration: BoxDecoration(
                    color: scheme.surface.withValues(alpha: 0.58),
                    borderRadius: BorderRadius.circular(19),
                  ),
                  child: Icon(Icons.subscriptions_rounded, color: scheme.primary, size: 30),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Expenses',
                        style: TextStyle(
                          color: scheme.onPrimaryContainer,
                          fontSize: 22,
                          fontWeight: FontWeight.w900,
                          letterSpacing: -0.5,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        tr(
                          context,
                          'Tilla-inspired · MD3 Expressive · Local-first',
                          'Tilla 风格 · MD3 Expressive · 本地优先',
                        ),
                        style: TextStyle(
                          color: scheme.onPrimaryContainer.withValues(alpha: 0.7),
                          fontSize: 11.5,
                        ),
                      ),
                    ],
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                  decoration: BoxDecoration(
                    color: scheme.surface.withValues(alpha: 0.52),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    '0.22',
                    style: TextStyle(
                      color: scheme.onPrimaryContainer,
                      fontWeight: FontWeight.w900,
                      fontSize: 11,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),
          SettingsSectionLabel(text: tr(context, 'Personalize', '个性化')),
          SettingsGroupCard(
            children: [
              SettingsRow(
                icon: Icons.palette_outlined,
                iconColor: scheme.primary,
                title: tr(context, 'Appearance', '外观'),
                subtitle: '$presetLabel · $darkLabel',
                onTap: () => _push(context, const AppearanceSettingsPage()),
              ),
              SettingsRow(
                icon: Icons.payments_outlined,
                iconColor: scheme.tertiary,
                title: tr(context, 'Money & general', '货币与通用'),
                subtitle: tr(
                  context,
                  'Default currency, date format, language',
                  '默认货币、日期格式、语言',
                ),
                onTap: () => _push(context, const MoneySettingsPage()),
              ),
              SettingsRow(
                icon: Icons.dashboard_customize_outlined,
                iconColor: scheme.secondary,
                title: tr(context, 'Cards & subscriptions', '卡片与订阅'),
                subtitle: tr(
                  context,
                  'Layout, default period, renewal progress',
                  '布局、默认周期、续费进度',
                ),
                onTap: () => _push(context, const CardsSettingsPage()),
              ),
              SettingsRow(
                icon: Icons.sell_outlined,
                iconColor: const Color(0xFFE85D75),
                title: tr(context, 'Tags', '标签'),
                subtitle: tr(context, 'Organize and color your subscriptions', '用颜色标签整理订阅'),
                onTap: () => _push(context, const TagsSettingsPage()),
              ),
            ],
          ),
          const SizedBox(height: 18),
          SettingsSectionLabel(text: tr(context, 'Data & alerts', '数据与提醒')),
          SettingsGroupCard(
            children: [
              SettingsRow(
                icon: Icons.notifications_active_outlined,
                iconColor: const Color(0xFFF2994A),
                title: tr(context, 'Notifications', '提醒'),
                subtitle: tr(context, 'Renewal reminders and permissions', '续费提醒与通知权限'),
                onTap: () => _push(context, const NotificationsSettingsPage()),
              ),
              SettingsRow(
                icon: Icons.inventory_2_outlined,
                iconColor: const Color(0xFF2E9E5B),
                title: tr(context, 'Archive', '归档'),
                subtitle: tr(
                  context,
                  '${repo.archivedExpenses.length} archived subscriptions',
                  '${repo.archivedExpenses.length} 个已归档订阅',
                ),
                onTap: () => _push(context, const ArchiveSettingsPage()),
              ),
              SettingsRow(
                icon: Icons.cloud_sync_outlined,
                iconColor: const Color(0xFF2F80ED),
                title: tr(context, 'Backup & restore', '备份与恢复'),
                subtitle: tr(context, 'Compatible .rexp backups', '兼容 .rexp 备份'),
                onTap: () => _push(context, const BackupSettingsPage()),
              ),
              SettingsRow(
                icon: Icons.storage_outlined,
                iconColor: const Color(0xFF7C5CFF),
                title: tr(context, 'Data management', '数据管理'),
                subtitle: tr(context, 'Export CSV or erase local data', '导出 CSV 或清除本地数据'),
                onTap: () => _push(context, const DataSettingsPage()),
              ),
            ],
          ),
          const SizedBox(height: 18),
          SettingsSectionLabel(text: tr(context, 'About', '关于')),
          SettingsGroupCard(
            children: [
              SettingsRow(
                icon: Icons.info_outline_rounded,
                iconColor: scheme.onSurfaceVariant,
                title: tr(context, 'About Expenses', '关于 Expenses'),
                subtitle: tr(context, 'Credits, licenses and source code', '致谢、许可与源码'),
                onTap: () => _push(context, const AboutSettingsPage()),
              ),
            ],
          ),
          const SizedBox(height: 18),
          ExpressiveCard(
            color: scheme.surfaceContainerLow,
            child: Row(
              children: [
                Icon(Icons.lock_outline_rounded, size: 18, color: scheme.primary),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    tr(
                      context,
                      'Everything stays on this device. No ads, no analytics, no account.',
                      '所有数据只保存在本机。无广告、无分析、无需账号。',
                    ),
                    style: TextStyle(
                      fontSize: 11.5,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  void _push(BuildContext context, Widget page) {
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));
  }
}
