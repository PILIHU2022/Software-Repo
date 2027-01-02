import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/models.dart';
import '../../data/expense_repository.dart';
import '../../services/notification_service.dart';
import '../../services/widget_bridge.dart';
import '../../state/app_scope.dart';
import '../../theme/app_theme.dart';
import '../../widgets/expense_strings.dart';
import '../../widgets/expressive.dart';

String settingsString(ExpenseRepository repo, String key, String fallback) {
  final value = repo.prefs[key];
  return value is String && value.isNotEmpty ? value : fallback;
}

bool settingsBool(ExpenseRepository repo, String key, {bool fallback = false}) {
  final value = repo.prefs[key];
  return value is bool ? value : fallback;
}

int settingsInt(ExpenseRepository repo, String key, int fallback) {
  final value = repo.prefs[key];
  if (value is int) return value;
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value) ?? fallback;
  return fallback;
}

class SettingsSectionLabel extends StatelessWidget {
  const SettingsSectionLabel({super.key, required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(6, 0, 6, 8),
      child: Text(
        text.toUpperCase(),
        style: TextStyle(
          fontSize: 10.5,
          letterSpacing: 1.0,
          fontWeight: FontWeight.w900,
          color: Theme.of(context).colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }
}

class SettingsGroupCard extends StatelessWidget {
  const SettingsGroupCard({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final rows = <Widget>[];
    for (var index = 0; index < children.length; index++) {
      if (index > 0) {
        rows.add(
          Divider(
            height: 1,
            indent: 68,
            endIndent: 16,
            color: scheme.outlineVariant.withValues(alpha: 0.36),
          ),
        );
      }
      rows.add(children[index]);
    }
    return ExpressiveCard(
      padding: EdgeInsets.zero,
      child: Column(children: rows),
    );
  }
}

class SettingsRow extends StatelessWidget {
  const SettingsRow({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    this.iconColor,
    this.trailing,
    this.onTap,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final Color? iconColor;
  final Widget? trailing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 11, 12, 11),
        child: Row(
          children: [
            Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(
                color: (iconColor ?? scheme.primary).withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Icon(icon, size: 21, color: iconColor ?? scheme.primary),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
                  ),
                  if (subtitle != null && subtitle!.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      subtitle!,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11,
                        height: 1.25,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 8),
            trailing ??
                Icon(
                  Icons.chevron_right_rounded,
                  size: 20,
                  color: scheme.onSurfaceVariant,
                ),
          ],
        ),
      ),
    );
  }
}

class SettingsSubScaffold extends StatelessWidget {
  const SettingsSubScaffold({
    super.key,
    required this.title,
    required this.children,
  });

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 30),
        children: children,
      ),
    );
  }
}

const List<(String, String, String)> _commonCurrencies = <(String, String, String)>[
  ('CNY', 'Chinese Yuan', '¥'),
  ('USD', 'US Dollar', '\$'),
  ('EUR', 'Euro', '€'),
  ('GBP', 'British Pound', '£'),
  ('JPY', 'Japanese Yen', '¥'),
  ('HKD', 'Hong Kong Dollar', 'HK\$'),
  ('TWD', 'New Taiwan Dollar', 'NT\$'),
  ('KRW', 'South Korean Won', '₩'),
  ('AUD', 'Australian Dollar', 'A\$'),
  ('CAD', 'Canadian Dollar', 'C\$'),
  ('SGD', 'Singapore Dollar', 'S\$'),
  ('INR', 'Indian Rupee', '₹'),
  ('CHF', 'Swiss Franc', 'Fr'),
  ('NZD', 'New Zealand Dollar', 'NZ\$'),
  ('SEK', 'Swedish Krona', 'kr'),
  ('NOK', 'Norwegian Krone', 'kr'),
  ('DKK', 'Danish Krone', 'kr'),
  ('PLN', 'Polish Zloty', 'zł'),
  ('BRL', 'Brazilian Real', 'R\$'),
  ('MXN', 'Mexican Peso', 'MX\$'),
  ('RUB', 'Russian Ruble', '₽'),
  ('TRY', 'Turkish Lira', '₺'),
  ('AED', 'UAE Dirham', 'د.إ'),
  ('SAR', 'Saudi Riyal', '﷼'),
];

const List<Color> _tagPalette = <Color>[
  Color(0xFFE85D75),
  Color(0xFFF2994A),
  Color(0xFFF2C94C),
  Color(0xFF2E9E5B),
  Color(0xFF00C9B7),
  Color(0xFF2F80ED),
  Color(0xFF7C5CFF),
  Color(0xFF9B51E0),
  Color(0xFFEB5757),
  Color(0xFF56CCF2),
  Color(0xFF7C8B99),
  Color(0xFF455A64),
];

class AppearanceSettingsPage extends StatelessWidget {
  const AppearanceSettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final repo = AppScope.repo(context);
    final scheme = Theme.of(context).colorScheme;
    final storedDarkMode = settingsString(repo, 'dark_mode', 'system');
    final darkMode = const <String>{'system', 'light', 'dark'}.contains(storedDarkMode)
        ? storedDarkMode
        : 'system';
    final presetId = settingsString(repo, 'theme_preset', 'tilla');
    final dynamicColor = settingsBool(repo, 'dynamic_color');
    final amoled = settingsBool(repo, 'amoled');

    return SettingsSubScaffold(
      title: tr(context, 'Appearance', '外观'),
      children: [
        SettingsSectionLabel(text: tr(context, 'Mode', '模式')),
        SettingsGroupCard(
          children: [
            Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(Icons.brightness_6_outlined, color: scheme.primary, size: 20),
                      const SizedBox(width: 8),
                      Text(
                        tr(context, 'Dark mode', '深色模式'),
                        style: const TextStyle(fontWeight: FontWeight.w800),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  LayoutBuilder(
                    builder: (context, constraints) => SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: ConstrainedBox(
                        constraints: BoxConstraints(minWidth: constraints.maxWidth),
                        child: SegmentedButton<String>(
                          showSelectedIcon: false,
                          segments: <ButtonSegment<String>>[
                            ButtonSegment<String>(
                              value: 'system',
                              icon: const Icon(Icons.brightness_auto_outlined, size: 17),
                              label: Text(tr(context, 'System', '跟随')),
                            ),
                            ButtonSegment<String>(
                              value: 'light',
                              icon: const Icon(Icons.light_mode_outlined, size: 17),
                              label: Text(tr(context, 'Light', '浅色')),
                            ),
                            ButtonSegment<String>(
                              value: 'dark',
                              icon: const Icon(Icons.dark_mode_outlined, size: 17),
                              label: Text(tr(context, 'Dark', '深色')),
                            ),
                          ],
                          selected: <String>{darkMode},
                          onSelectionChanged: (selection) {
                            repo.updatePrefs(<String, Object?>{'dark_mode': selection.first});
                          },
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            SettingsRow(
              icon: Icons.palette_outlined,
              title: tr(context, 'Dynamic color', '动态取色'),
              subtitle: tr(
                context,
                'Use the wallpaper palette on Android 12+',
                '在 Android 12+ 使用壁纸配色',
              ),
              trailing: Switch(
                value: dynamicColor,
                onChanged: (value) => repo.updatePrefs(<String, Object?>{'dynamic_color': value}),
              ),
              onTap: () => repo.updatePrefs(<String, Object?>{'dynamic_color': !dynamicColor}),
            ),
            SettingsRow(
              icon: Icons.contrast_rounded,
              title: tr(context, 'AMOLED black', 'AMOLED 纯黑'),
              subtitle: tr(context, 'Deep black background in dark mode', '深色模式使用纯黑背景'),
              trailing: Switch(
                value: amoled,
                onChanged: (value) => repo.updatePrefs(<String, Object?>{'amoled': value}),
              ),
              onTap: () => repo.updatePrefs(<String, Object?>{'amoled': !amoled}),
            ),
          ],
        ),
        const SizedBox(height: 18),
        SettingsSectionLabel(text: tr(context, 'Color theme', '主题配色')),
        SettingsGroupCard(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 16, 14, 16),
              child: GridView.count(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                crossAxisCount: 4,
                mainAxisSpacing: 16,
                crossAxisSpacing: 8,
                childAspectRatio: 0.78,
                children: [
                  for (final entry in AppPresets.presets.entries)
                    _PresetSwatch(
                      label: entry.value.$1,
                      color: entry.value.$2,
                      selected: entry.key == presetId,
                      onTap: () => repo.updatePrefs(<String, Object?>{
                        'theme_preset': entry.key,
                        'seed_color': entry.value.$2.toARGB32(),
                        'dynamic_color': false,
                      }),
                    ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 18),
        SettingsSectionLabel(text: tr(context, 'Custom seed', '自定义种子色')),
        SettingsGroupCard(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 14, 14, 16),
              child: Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  for (final color in _tagPalette)
                    GestureDetector(
                      onTap: () => repo.updatePrefs(<String, Object?>{
                        'theme_preset': 'custom',
                        'seed_color': color.toARGB32(),
                        'dynamic_color': false,
                      }),
                      child: Container(
                        width: 38,
                        height: 38,
                        decoration: BoxDecoration(
                          color: color,
                          shape: BoxShape.circle,
                          border: Border.all(color: scheme.surface, width: 2),
                          boxShadow: <BoxShadow>[
                            BoxShadow(
                              color: color.withValues(alpha: 0.35),
                              blurRadius: 8,
                              offset: const Offset(0, 3),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        ExpressiveCard(
          child: Row(
            children: [
              Icon(Icons.auto_awesome_rounded, color: scheme.tertiary, size: 20),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  tr(
                    context,
                    'MD3 Expressive uses larger radii, tonal surfaces and spring-like feedback. '
                        'Dynamic color overrides the custom seed.',
                    'MD3 Expressive 使用更大圆角、色调表面和弹性反馈；动态取色会覆盖自定义种子色。',
                  ),
                  style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _PresetSwatch extends StatelessWidget {
  const _PresetSwatch({
    required this.label,
    required this.color,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final Color color;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: GestureDetector(
        onTap: onTap,
        child: Column(
          children: [
            AnimatedContainer(
              duration: animationsDisabled(context) ? Duration.zero : AppMotion.switchDuration,
              width: 50,
              height: 50,
              decoration: BoxDecoration(
                color: color,
                shape: BoxShape.circle,
                border: Border.all(
                  color: selected ? scheme.onSurface : Colors.transparent,
                  width: 2.5,
                ),
                boxShadow: <BoxShadow>[
                  BoxShadow(
                    color: color.withValues(alpha: 0.30),
                    blurRadius: selected ? 12 : 6,
                    offset: const Offset(0, 3),
                  ),
                ],
              ),
              child: selected
                  ? const Icon(Icons.check_rounded, color: Colors.white, size: 22)
                  : null,
            ),
            const SizedBox(height: 7),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: selected ? FontWeight.w900 : FontWeight.w600,
                color: selected ? scheme.onSurface : scheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class MoneySettingsPage extends StatelessWidget {
  const MoneySettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final repo = AppScope.repo(context);
    final scheme = Theme.of(context).colorScheme;
    final currency = repo.defaultCurrency;
    final pattern = settingsString(repo, 'date_format', 'yyyy-MM-dd');
    return SettingsSubScaffold(
      title: tr(context, 'Money & general', '货币与通用'),
      children: [
        SettingsSectionLabel(text: tr(context, 'Currency', '货币')),
        SettingsGroupCard(
          children: [
            SettingsRow(
              icon: Icons.currency_exchange_rounded,
              iconColor: scheme.primary,
              title: tr(context, 'Default currency', '默认货币'),
              subtitle: tr(
                context,
                'All totals are converted to $currency',
                '所有合计将换算为 $currency',
              ),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    currency,
                    style: const TextStyle(fontWeight: FontWeight.w900),
                  ),
                  const SizedBox(width: 4),
                  Icon(Icons.chevron_right_rounded, size: 19, color: scheme.onSurfaceVariant),
                ],
              ),
              onTap: () => _pickCurrency(context, repo, currency),
            ),
          ],
        ),
        const SizedBox(height: 18),
        SettingsSectionLabel(text: tr(context, 'Date display', '日期格式')),
        SettingsGroupCard(
          children: [
            for (final option in <String>['yyyy-MM-dd', 'dd/MM/yyyy', 'MM/dd/yyyy'])
              _ChoiceRow(
                title: option,
                subtitle: switch (option) {
                  'dd/MM/yyyy' => tr(context, 'Day first', '日/月/年'),
                  'MM/dd/yyyy' => tr(context, 'Month first', '月/日/年'),
                  _ => tr(context, 'ISO style', 'ISO 风格'),
                },
                selected: pattern == option,
                onTap: () => repo.updatePrefs(<String, Object?>{'date_format': option}),
              ),
          ],
        ),
        const SizedBox(height: 18),
        SettingsSectionLabel(text: tr(context, 'Language', '语言')),
        SettingsGroupCard(
          children: [
            SettingsRow(
              icon: Icons.translate_rounded,
              iconColor: const Color(0xFF2E9E5B),
              title: tr(context, 'Follow system language', '跟随系统语言'),
              subtitle: tr(
                context,
                'English and Simplified Chinese are included',
                '内置英文与简体中文',
              ),
              trailing: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: scheme.secondaryContainer,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  isChinese(context) ? '中文' : 'EN',
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w900,
                    color: scheme.onSecondaryContainer,
                  ),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        ExpressiveCard(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.info_outline_rounded, size: 18, color: scheme.primary),
              const SizedBox(width: 9),
              Expanded(
                child: Text(
                  tr(
                    context,
                    'Exchange rates are bundled with the app for offline conversion. '
                        'Individual subscriptions keep their original currency.',
                    '汇率随应用内置，可离线换算；每个订阅仍保留自己的原始货币。',
                  ),
                  style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _pickCurrency(
    BuildContext context,
    ExpenseRepository repo,
    String current,
  ) async {
    final chosen = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        icon: const Icon(Icons.currency_exchange_rounded),
        title: Text(tr(context, 'Default currency', '默认货币')),
        contentPadding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
        content: SizedBox(
          width: 360,
          height: 430,
          child: ListView.builder(
            itemCount: _commonCurrencies.length,
            itemBuilder: (context, index) {
              final entry = _commonCurrencies[index];
              final selected = entry.$1 == current;
              return ListTile(
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                selected: selected,
                selectedTileColor: Theme.of(context).colorScheme.secondaryContainer,
                leading: Container(
                  width: 40,
                  height: 40,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    entry.$3,
                    style: const TextStyle(fontWeight: FontWeight.w900),
                  ),
                ),
                title: Text(entry.$1, style: const TextStyle(fontWeight: FontWeight.w800)),
                subtitle: Text(entry.$2),
                trailing: selected ? const Icon(Icons.check_rounded) : null,
                onTap: () => Navigator.pop(dialogContext, entry.$1),
              );
            },
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: Text(tr(context, 'Cancel', '取消')),
          ),
        ],
      ),
    );
    if (chosen != null) {
      await repo.updatePrefs(<String, Object?>{'default_currency': chosen});
    }
  }
}

class _ChoiceRow extends StatelessWidget {
  const _ChoiceRow({
    required this.title,
    required this.subtitle,
    required this.selected,
    required this.onTap,
  });

  final String title;
  final String subtitle;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
        child: Row(
          children: [
            Icon(
              selected ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded,
              color: selected ? scheme.primary : scheme.onSurfaceVariant,
              size: 21,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 1),
                  Text(
                    subtitle,
                    style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class CardsSettingsPage extends StatelessWidget {
  const CardsSettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final repo = AppScope.repo(context);
    final scheme = Theme.of(context).colorScheme;
    final storedGrid = repo.prefs['home_grid_mode'];
    final viewMode = storedGrid is bool && !storedGrid ? 'list' : 'grid';
    final storedHomePeriod = settingsString(repo, 'home_period', 'month');
    final homePeriod = const <String>{'week', 'month', 'year'}.contains(storedHomePeriod)
        ? storedHomePeriod
        : 'month';
    final showProgress = settingsBool(repo, 'show_renewal_progress', fallback: true);
    return SettingsSubScaffold(
      title: tr(context, 'Cards & subscriptions', '卡片与订阅'),
      children: [
        SettingsSectionLabel(text: tr(context, 'Home layout', '首页布局')),
        SettingsGroupCard(
          children: [
            Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    tr(context, 'Default view', '默认视图'),
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    child: SegmentedButton<String>(
                      showSelectedIcon: false,
                      segments: <ButtonSegment<String>>[
                        ButtonSegment<String>(
                          value: 'grid',
                          icon: const Icon(Icons.grid_view_rounded, size: 17),
                          label: Text(tr(context, 'Colour tiles', '彩色磁贴')),
                        ),
                        ButtonSegment<String>(
                          value: 'list',
                          icon: const Icon(Icons.view_agenda_outlined, size: 17),
                          label: Text(tr(context, 'Compact list', '紧凑列表')),
                        ),
                      ],
                      selected: <String>{viewMode},
                      onSelectionChanged: (selection) {
                        repo.updatePrefs(<String, Object?>{
                          'home_grid_mode': selection.first == 'grid',
                        });
                      },
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    tr(context, 'Summary period', '汇总周期'),
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    child: SegmentedButton<String>(
                      showSelectedIcon: false,
                      segments: <ButtonSegment<String>>[
                        ButtonSegment<String>(value: 'week', label: Text(tr(context, 'Week', '周'))),
                        ButtonSegment<String>(value: 'month', label: Text(tr(context, 'Month', '月'))),
                        ButtonSegment<String>(value: 'year', label: Text(tr(context, 'Year', '年'))),
                      ],
                      selected: <String>{homePeriod},
                      onSelectionChanged: (selection) {
                        repo.updatePrefs(<String, Object?>{'home_period': selection.first});
                      },
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 18),
        SettingsSectionLabel(text: tr(context, 'Renewal cards', '续费卡片')),
        SettingsGroupCard(
          children: [
            SettingsRow(
              icon: Icons.waves_rounded,
              iconColor: scheme.primary,
              title: tr(context, 'Show renewal progress', '显示续费进度'),
              subtitle: tr(
                context,
                'Animated wave strip on each subscription tile',
                '在每张订阅磁贴上显示动态波浪进度',
              ),
              trailing: Switch(
                value: showProgress,
                onChanged: (value) => repo.updatePrefs(<String, Object?>{'show_renewal_progress': value}),
              ),
              onTap: () => repo.updatePrefs(<String, Object?>{'show_renewal_progress': !showProgress}),
            ),
            SettingsRow(
              icon: Icons.tag_rounded,
              iconColor: const Color(0xFFE85D75),
              title: tr(context, 'Tile colors follow tags', '磁贴颜色跟随标签'),
              subtitle: tr(
                context,
                'Brand colors are used when no tag is attached',
                '未设置标签时使用品牌色',
              ),
              trailing: Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                decoration: BoxDecoration(
                  color: scheme.secondaryContainer,
                  borderRadius: BorderRadius.circular(9),
                ),
                child: Text(
                  tr(context, 'Auto', '自动'),
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w900,
                    color: scheme.onSecondaryContainer,
                  ),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        ExpressiveCard(
          color: scheme.tertiaryContainer.withValues(alpha: 0.5),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.lightbulb_outline_rounded, color: scheme.tertiary, size: 20),
              const SizedBox(width: 9),
              Expanded(
                child: Text(
                  tr(
                    context,
                    'Colour tiles mirror Tilla: full-bleed brand colours, strong price type, '
                        'and a wave that quietly shows how much of the cycle has passed.',
                    '彩色磁贴借鉴 Tilla：整卡品牌色、醒目的价格字号，以及展示周期进度的柔和波浪。',
                  ),
                  style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class TagsSettingsPage extends StatelessWidget {
  const TagsSettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final repo = AppScope.repo(context);
    final scheme = Theme.of(context).colorScheme;
    final tags = repo.tags;
    return SettingsSubScaffold(
      title: tr(context, 'Tags', '标签'),
      children: [
        FilledButton.icon(
          onPressed: () => _editTag(context, repo),
          icon: const Icon(Icons.add_rounded),
          label: Text(tr(context, 'New tag', '新建标签')),
        ),
        const SizedBox(height: 16),
        if (tags.isEmpty)
          ExpressiveCard(
            child: Row(
              children: [
                IconBadge(
                  icon: Icons.sell_outlined,
                  color: scheme.surfaceContainerHighest,
                  iconColor: scheme.onSurfaceVariant,
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Text(
                    tr(
                      context,
                      'No tags yet. Add a color label such as Streaming, Work or Family.',
                      '还没有标签。可以添加“流媒体”“工作”“家庭”等彩色标签。',
                    ),
                    style: TextStyle(color: scheme.onSurfaceVariant),
                  ),
                ),
              ],
            ),
          )
        else
          SettingsGroupCard(
            children: [
              for (final tag in tags)
                SettingsRow(
                  icon: Icons.circle,
                  iconColor: tag.colorValue,
                  title: tag.title,
                  subtitle: tr(context, 'Tag color', '标签颜色'),
                  onTap: () => _editTag(context, repo, existing: tag),
                  trailing: PopupMenuButton<String>(
                    tooltip: tr(context, 'Tag actions', '标签操作'),
                    onSelected: (value) {
                      if (value == 'edit') {
                        _editTag(context, repo, existing: tag);
                      } else if (value == 'delete') {
                        _deleteTag(context, repo, tag);
                      }
                    },
                    itemBuilder: (context) => <PopupMenuEntry<String>>[
                      PopupMenuItem<String>(
                        value: 'edit',
                        child: Text(tr(context, 'Edit', '编辑')),
                      ),
                      PopupMenuItem<String>(
                        value: 'delete',
                        child: Text(tr(context, 'Delete', '删除')),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        const SizedBox(height: 14),
        Text(
          tr(
            context,
            'Deleting a tag only removes the label; subscriptions and payment history stay intact.',
            '删除标签只会移除分类，不会删除订阅或付款历史。',
          ),
          style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant),
        ),
      ],
    );
  }

  Future<void> _editTag(
    BuildContext context,
    ExpenseRepository repo, {
    TagItem? existing,
  }) async {
    final controller = TextEditingController(text: existing?.title ?? '');
    var selectedColor = existing?.colorValue ?? _tagPalette.first;
    final result = await showDialog<(String, int)>(
      context: context,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              icon: const Icon(Icons.sell_outlined),
              title: Text(
                existing == null
                    ? tr(context, 'New tag', '新建标签')
                    : tr(context, 'Edit tag', '编辑标签'),
              ),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: controller,
                    autofocus: true,
                    textCapitalization: TextCapitalization.sentences,
                    decoration: InputDecoration(
                      labelText: tr(context, 'Name', '名称'),
                      hintText: tr(context, 'e.g. Streaming', '例如：流媒体'),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    children: [
                      for (final color in _tagPalette)
                        GestureDetector(
                          onTap: () => setDialogState(() => selectedColor = color),
                          child: Container(
                            width: 34,
                            height: 34,
                            decoration: BoxDecoration(
                              color: color,
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: selectedColor == color
                                    ? Theme.of(context).colorScheme.onSurface
                                    : Colors.transparent,
                                width: 2.5,
                              ),
                            ),
                            child: selectedColor == color
                                ? const Icon(Icons.check_rounded, color: Colors.white, size: 18)
                                : null,
                          ),
                        ),
                    ],
                  ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext),
                  child: Text(tr(context, 'Cancel', '取消')),
                ),
                FilledButton(
                  onPressed: () {
                    final title = controller.text.trim();
                    if (title.isEmpty) return;
                    Navigator.pop(dialogContext, (title, selectedColor.toARGB32()));
                  },
                  child: Text(tr(context, 'Save', '保存')),
                ),
              ],
            );
          },
        );
      },
    );
    controller.dispose();
    if (result == null) return;
    await repo.saveTag(result.$1, result.$2, id: existing?.id);
  }

  Future<void> _deleteTag(
    BuildContext context,
    ExpenseRepository repo,
    TagItem tag,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        icon: const Icon(Icons.delete_outline_rounded),
        title: Text(tr(context, 'Delete “${tag.title}”?', '删除“${tag.title}”？')),
        content: Text(
          tr(
            context,
            'The tag is removed from every subscription. The subscriptions themselves are kept.',
            '该标签会从所有订阅中移除，订阅本身不会被删除。',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(tr(context, 'Cancel', '取消')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(tr(context, 'Delete', '删除')),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await repo.deleteTag(tag.id);
    }
  }
}

class ArchiveSettingsPage extends StatelessWidget {
  const ArchiveSettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final repo = AppScope.repo(context);
    final scheme = Theme.of(context).colorScheme;
    final archived = repo.archivedExpenses;
    return SettingsSubScaffold(
      title: tr(context, 'Archive', '归档'),
      children: [
        if (archived.isEmpty)
          ExpressiveCard(
            child: Row(
              children: [
                IconBadge(
                  icon: Icons.inventory_2_outlined,
                  color: scheme.surfaceContainerHighest,
                  iconColor: scheme.onSurfaceVariant,
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Text(
                    tr(
                      context,
                      'No archived subscriptions. Archived items keep their history and can be restored.',
                      '暂无归档订阅。归档项目会保留历史，并可随时恢复。',
                    ),
                    style: TextStyle(color: scheme.onSurfaceVariant),
                  ),
                ),
              ],
            ),
          )
        else ...[
          SettingsSectionLabel(
            text: tr(
              context,
              '${archived.length} archived subscriptions',
              '${archived.length} 个已归档订阅',
            ),
          ),
          for (final expense in archived) ...[
            ExpressiveCard(
              padding: const EdgeInsets.fromLTRB(15, 13, 8, 13),
              child: Row(
                children: [
                  Container(
                    width: 46,
                    height: 46,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: (expense.tags.isEmpty ? scheme.primary : expense.tags.first.colorValue)
                          .withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(15),
                    ),
                    child: Icon(
                      Icons.inventory_2_outlined,
                      size: 22,
                      color: expense.tags.isEmpty ? scheme.primary : expense.tags.first.colorValue,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          expense.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w800),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          expense.archivedDate == null
                              ? repo.formatMoney(expense.monthlyPrice, currencyCode: repo.defaultCurrency)
                              : '${repo.formatMoney(expense.monthlyPrice, currencyCode: repo.defaultCurrency)} · '
                                  '${fullDate(DateTime.fromMillisecondsSinceEpoch(expense.archivedDate!), context)}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: tr(context, 'Restore', '恢复'),
                    onPressed: () => _restore(repo, expense.id),
                    icon: const Icon(Icons.unarchive_outlined, size: 20),
                  ),
                  IconButton(
                    tooltip: tr(context, 'Delete permanently', '永久删除'),
                    onPressed: () => _confirmDelete(context, repo, expense),
                    icon: Icon(Icons.delete_outline_rounded, size: 20, color: scheme.error),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
          ],
        ],
        const SizedBox(height: 12),
        Text(
          tr(
            context,
            'Archived subscriptions are excluded from totals and renewal reminders until restored.',
            '归档订阅会从合计与续费提醒中排除，恢复后重新计入。',
          ),
          style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant),
        ),
      ],
    );
  }

  Future<void> _restore(ExpenseRepository repo, int expenseId) async {
    await repo.restoreExpense(expenseId);
    final restored = await repo.getExpense(expenseId);
    if (restored != null) {
      await NotificationService.instance.scheduleForExpense(restored);
    }
  }

  Future<void> _confirmDelete(
    BuildContext context,
    ExpenseRepository repo,
    Expense expense,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        icon: const Icon(Icons.delete_forever_outlined),
        title: Text(tr(context, 'Delete permanently?', '永久删除？')),
        content: Text(
          tr(
            context,
            '“${expense.name}” and its payment history will be removed. This cannot be undone.',
            '“${expense.name}”及其付款历史将被删除，且无法撤销。',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(tr(context, 'Cancel', '取消')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(tr(context, 'Delete', '删除')),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await NotificationService.instance.cancelForExpense(expense.id);
      await repo.deleteExpense(expense.id);
    }
  }
}

class NotificationsSettingsPage extends StatelessWidget {
  const NotificationsSettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final repo = AppScope.repo(context);
    final scheme = Theme.of(context).colorScheme;
    final enabled = settingsBool(repo, 'notifications_enabled', fallback: true);
    final storedReminderDays = settingsInt(repo, 'default_reminder_days', 1);
    final reminderDays = const <int>{0, 1, 3, 7}.contains(storedReminderDays)
        ? storedReminderDays
        : 1;
    return SettingsSubScaffold(
      title: tr(context, 'Notifications', '提醒'),
      children: [
        SettingsSectionLabel(text: tr(context, 'Renewal alerts', '续费提醒')),
        SettingsGroupCard(
          children: [
            SettingsRow(
              icon: Icons.notifications_active_outlined,
              iconColor: const Color(0xFFF2994A),
              title: tr(context, 'Allow notifications', '允许通知'),
              subtitle: tr(
                context,
                'Ask Android for permission and show renewal reminders',
                '请求 Android 通知权限并显示续费提醒',
              ),
              trailing: Switch(
                value: enabled,
                onChanged: (value) => _setNotifications(context, repo, value),
              ),
              onTap: () => _setNotifications(context, repo, !enabled),
            ),
            SettingsRow(
              icon: Icons.schedule_rounded,
              iconColor: scheme.primary,
              title: tr(context, 'Default reminder', '默认提醒时间'),
              subtitle: tr(
                context,
                'Used for new subscriptions and quick reminders',
                '用于新订阅与快速提醒',
              ),
              trailing: Text(
                _reminderLabel(context, reminderDays),
                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12),
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        SettingsGroupCard(
          children: [
            Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    tr(context, 'Remind me before renewal', '续费前提醒'),
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 10),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: SegmentedButton<int>(
                      showSelectedIcon: false,
                      segments: <ButtonSegment<int>>[
                        ButtonSegment<int>(value: 0, label: Text(tr(context, 'Today', '当天'))),
                        ButtonSegment<int>(value: 1, label: Text(tr(context, '1 day', '1 天'))),
                        ButtonSegment<int>(value: 3, label: Text(tr(context, '3 days', '3 天'))),
                        ButtonSegment<int>(value: 7, label: Text(tr(context, '7 days', '7 天'))),
                      ],
                      selected: <int>{reminderDays},
                      onSelectionChanged: (selection) {
                        repo.updatePrefs(<String, Object?>{'default_reminder_days': selection.first});
                      },
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        ExpressiveCard(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.battery_saver_outlined, size: 19, color: scheme.primary),
              const SizedBox(width: 9),
              Expanded(
                child: Text(
                  tr(
                    context,
                    'Reminders are scheduled locally by the Android shell. '
                        'Battery optimisation may delay exact delivery on some devices.',
                    '提醒由 Android 原生层在本机调度；部分设备的电池优化可能延迟精确送达。',
                  ),
                  style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  String _reminderLabel(BuildContext context, int days) {
    if (days == 0) return tr(context, 'On due date', '到期当天');
    return tr(context, '$days day${days == 1 ? '' : 's'} before', '提前 $days 天');
  }

  Future<void> _setNotifications(
    BuildContext context,
    ExpenseRepository repo,
    bool value,
  ) async {
    if (!value) {
      await repo.updatePrefs(<String, Object?>{'notifications_enabled': false});
      return;
    }
    var granted = true;
    try {
      final plugin = FlutterLocalNotificationsPlugin();
      final android = plugin.resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>();
      final permission = await android?.requestNotificationsPermission();
      granted = permission != false;
    } catch (_) {
      granted = true;
    }
    await repo.updatePrefs(<String, Object?>{'notifications_enabled': granted});
    if (!context.mounted) return;
    if (!granted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            tr(
              context,
              'Notification permission was denied. Enable it in Android settings.',
              '通知权限被拒绝，请在 Android 系统设置中开启。',
            ),
          ),
        ),
      );
    }
  }
}

class BackupSettingsPage extends StatefulWidget {
  const BackupSettingsPage({super.key});

  @override
  State<BackupSettingsPage> createState() => _BackupSettingsPageState();
}

class _BackupSettingsPageState extends State<BackupSettingsPage> {
  bool _busy = false;

  @override
  Widget build(BuildContext context) {
    final repo = AppScope.repo(context);
    final scheme = Theme.of(context).colorScheme;
    return SettingsSubScaffold(
      title: tr(context, 'Backup & restore', '备份与恢复'),
      children: [
        Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: <Color>[
                scheme.secondaryContainer,
                Color.alphaBlend(
                  scheme.primary.withValues(alpha: 0.13),
                  scheme.secondaryContainer,
                ),
              ],
            ),
            borderRadius: BorderRadius.circular(30),
          ),
          child: Row(
            children: [
              Icon(Icons.cloud_sync_outlined, color: scheme.onSecondaryContainer, size: 32),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      tr(context, 'Your data, your file', '你的数据，你的文件'),
                      style: TextStyle(
                        color: scheme.onSecondaryContainer,
                        fontWeight: FontWeight.w900,
                        fontSize: 17,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      tr(
                        context,
                        'A portable .rexp ZIP containing a checkpointed, self-contained SQLite database.',
                        '导出前执行 checkpoint，将自包含的 SQLite 主库打包为 .rexp 便携快照。',
                      ),
                      style: TextStyle(
                        fontSize: 11.5,
                        color: scheme.onSecondaryContainer.withValues(alpha: 0.72),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        SettingsSectionLabel(text: tr(context, 'Local backup', '本地备份')),
        SettingsGroupCard(
          children: [
            SettingsRow(
              icon: Icons.file_upload_outlined,
              iconColor: const Color(0xFF2E9E5B),
              title: tr(context, 'Create .rexp backup', '创建 .rexp 备份'),
              subtitle: tr(
                context,
                'Save a compatible snapshot through the system file picker',
                '通过系统文件选择器保存兼容快照',
              ),
              trailing: _busy
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.chevron_right_rounded),
              onTap: _busy ? null : () => _exportBackup(repo),
            ),
            SettingsRow(
              icon: Icons.restore_rounded,
              iconColor: const Color(0xFF2F80ED),
              title: tr(context, 'Restore a backup', '恢复备份'),
              subtitle: tr(
                context,
                'Import .rexp or a raw SQLite database',
                '导入 .rexp 或裸 SQLite 数据库',
              ),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: _busy ? null : () => _restoreBackup(repo),
            ),
          ],
        ),
        const SizedBox(height: 18),
        SettingsSectionLabel(text: tr(context, 'Compatibility', '兼容性')),
        ExpressiveCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.verified_outlined, size: 20, color: scheme.primary),
                  const SizedBox(width: 8),
                  Text(
                    tr(context, 'Works with the official app', '兼容官方应用'),
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                tr(
                  context,
                  'Exports match RecurringExpenseTracker: a ZIP containing a checkpointed, '
                      'self-contained recurring-expenses SQLite database. Imports also accept '
                      'official ZIPs with optional -wal and -shm entries; only the main database '
                      'is written. The Flutter app keeps the same filename and upgrades old schemas.',
                  '导出的 .rexp 与 RecurringExpenseTracker 兼容：ZIP 内为执行 checkpoint 后的自包含 '
                      'recurring-expenses SQLite 主库。导入时也兼容官方含可选 -wal/-shm 的 ZIP，仅取主库'
                      '写入应用；Flutter 版沿用同一文件名，并原地升级旧 schema。',
                ),
                style: TextStyle(fontSize: 11.5, height: 1.45, color: scheme.onSurfaceVariant),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        Text(
          tr(
            context,
            'Restoring replaces all current subscriptions, tags, reminders and payments. '
                'Keep the existing backup if you are unsure.',
            '恢复会覆盖当前所有订阅、标签、提醒与付款记录。如不确定，请保留现有备份。',
          ),
          style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant),
        ),
      ],
    );
  }

  Future<void> _exportBackup(ExpenseRepository repo) async {
    setState(() => _busy = true);
    try {
      final bytes = await repo.exportBackupZip();
      final data = Uint8List.fromList(bytes);
      final path = await FilePicker.platform.saveFile(
        dialogTitle: tr(context, 'Save Expenses backup', '保存 Expenses 备份'),
        fileName: 'recurring-expenses.rexp',
        type: FileType.any,
        bytes: data,
      );
      if (!mounted) return;
      if (path == null) {
        _showMessage(tr(context, 'Backup cancelled.', '已取消备份。'));
        return;
      }
      if (!Platform.isAndroid && !path.startsWith('content://')) {
        final file = File(path);
        if (!await file.exists() || await file.length() != data.length) {
          await file.writeAsBytes(data, flush: true);
        }
      }
      if (!mounted) return;
      _showMessage(tr(context, 'Backup saved.', '备份已保存。'));
    } catch (error) {
      if (!mounted) return;
      _showMessage(tr(context, 'Backup failed: $error', '备份失败：$error'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _restoreBackup(ExpenseRepository repo) async {
    try {
      final result = await FilePicker.platform.pickFiles(
        dialogTitle: tr(context, 'Choose a .rexp backup', '选择 .rexp 备份'),
        type: FileType.any,
        withData: true,
      );
      if (!mounted || result == null || result.files.isEmpty) return;
      final picked = result.files.single;
      Uint8List? data = picked.bytes;
      if ((data == null || data.isEmpty) && picked.path != null) {
        data = await File(picked.path!).readAsBytes();
      }
      if (!mounted) return;
      if (data == null || data.isEmpty) {
        _showMessage(tr(context, 'The selected file is empty.', '所选文件为空。'));
        return;
      }
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          icon: const Icon(Icons.warning_amber_rounded),
          title: Text(tr(context, 'Replace all current data?', '覆盖当前所有数据？')),
          content: Text(
            tr(
              context,
              'This restores the selected snapshot and replaces every subscription, tag, '
                  'reminder and payment on this device. The app should be restarted afterwards.',
              '这会恢复所选快照，并覆盖本机所有订阅、标签、提醒与付款记录。完成后应重启应用。',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: Text(tr(context, 'Cancel', '取消')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: Text(tr(context, 'Restore', '恢复')),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
      setState(() => _busy = true);
      await repo.restoreBackupBytes(data!);
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (dialogContext) => AlertDialog(
          icon: const Icon(Icons.check_circle_outline_rounded),
          title: Text(tr(context, 'Restore complete', '恢复完成')),
          content: Text(
            tr(
              context,
              'Your subscriptions were restored. Close and reopen the app to refresh every screen.',
              '订阅已恢复。请关闭并重新打开应用以刷新所有页面。',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: Text(tr(context, 'Later', '稍后')),
            ),
            FilledButton(
              onPressed: () {
                Navigator.pop(dialogContext);
                WidgetBridge.restartApp();
              },
              child: Text(tr(context, 'Close app', '关闭应用')),
            ),
          ],
        ),
      );
    } catch (error) {
      if (!mounted) return;
      _showMessage(tr(context, 'Restore failed: $error', '恢复失败：$error'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }
}

class DataSettingsPage extends StatelessWidget {
  const DataSettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final repo = AppScope.repo(context);
    final scheme = Theme.of(context).colorScheme;
    return SettingsSubScaffold(
      title: tr(context, 'Data management', '数据管理'),
      children: [
        SettingsSectionLabel(text: tr(context, 'Export', '导出')),
        SettingsGroupCard(
          children: [
            SettingsRow(
              icon: Icons.table_view_outlined,
              iconColor: const Color(0xFF2E9E5B),
              title: tr(context, 'Copy CSV summary', '复制 CSV 摘要'),
              subtitle: tr(
                context,
                'Name, price, cycle, currency and next payment',
                '名称、价格、周期、货币与下次扣费',
              ),
              onTap: () => _copyCsv(context, repo),
            ),
          ],
        ),
        const SizedBox(height: 18),
        SettingsSectionLabel(text: tr(context, 'Danger zone', '危险操作')),
        ExpressiveCard(
          color: scheme.errorContainer.withValues(alpha: 0.55),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.warning_amber_rounded, color: scheme.error, size: 21),
                  const SizedBox(width: 8),
                  Text(
                    tr(context, 'Erase local data', '清除本地数据'),
                    style: TextStyle(
                      fontWeight: FontWeight.w900,
                      color: scheme.onErrorContainer,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                tr(
                  context,
                  'Deletes every subscription, tag and payment record on this device. '
                      'It cannot be undone unless you have a backup.',
                  '删除本机所有订阅、标签与付款记录。除非已有备份，否则无法撤销。',
                ),
                style: TextStyle(
                  fontSize: 11.5,
                  height: 1.4,
                  color: scheme.onErrorContainer.withValues(alpha: 0.8),
                ),
              ),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: FilledButton.tonalIcon(
                  style: FilledButton.styleFrom(
                    backgroundColor: scheme.error,
                    foregroundColor: scheme.onError,
                  ),
                  onPressed: () => _erase(context, repo),
                  icon: const Icon(Icons.delete_forever_outlined),
                  label: Text(tr(context, 'Delete all subscriptions', '删除所有订阅')),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        Text(
          tr(
            context,
            'A .rexp backup is the safest way to start over. Create one from Backup & restore first.',
            '重新开始前，最安全的方式是先到“备份与恢复”创建 .rexp 备份。',
          ),
          style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant),
        ),
      ],
    );
  }

  Future<void> _copyCsv(BuildContext context, ExpenseRepository repo) async {
    final buffer = StringBuffer('name,price,currency,cycle,interval,next_payment\n');
    final now = DateTime.now();
    for (final expense in repo.allExpenses) {
      final name = expense.name.replaceAll('"', '""');
      final next = nextPaymentDate(expense, now);
      buffer.writeln(
        '"$name",${expense.price},${expense.currencyCode},'
        '${expense.recurrence.name},${expense.everyXRecurrence},'
        '${next == null ? '' : formatDatePattern(next, 'yyyy-MM-dd')}',
      );
    }
    await Clipboard.setData(ClipboardData(text: buffer.toString()));
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(tr(context, 'CSV copied to clipboard.', 'CSV 已复制到剪贴板。'))),
    );
  }

  Future<void> _erase(BuildContext context, ExpenseRepository repo) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        icon: const Icon(Icons.delete_forever_outlined),
        title: Text(tr(context, 'Erase everything?', '清除全部数据？')),
        content: Text(
          tr(
            context,
            'Every subscription, tag and payment record will be permanently deleted.',
            '所有订阅、标签与付款记录都将被永久删除。',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(tr(context, 'Cancel', '取消')),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
              foregroundColor: Theme.of(context).colorScheme.onError,
            ),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(tr(context, 'Delete everything', '全部删除')),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    for (final expense in repo.allExpenses.toList()) {
      await NotificationService.instance.cancelForExpense(expense.id);
      await repo.deleteExpense(expense.id);
    }
    for (final tag in repo.tags.toList()) {
      await repo.deleteTag(tag.id);
    }
    await repo.updatePrefs(<String, Object?>{
      'home_sort': 'default',
      'home_filter_tag': null,
    });
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(tr(context, 'All local data was erased.', '本地数据已全部清除。'))),
    );
  }
}

class AboutSettingsPage extends StatelessWidget {
  const AboutSettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SettingsSubScaffold(
      title: tr(context, 'About', '关于'),
      children: [
        Container(
          padding: const EdgeInsets.all(24),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: <Color>[
                scheme.primaryContainer,
                Color.alphaBlend(
                  scheme.tertiary.withValues(alpha: 0.16),
                  scheme.primaryContainer,
                ),
              ],
            ),
            borderRadius: BorderRadius.circular(32),
          ),
          child: Column(
            children: [
              Container(
                width: 74,
                height: 74,
                decoration: BoxDecoration(
                  color: scheme.surface.withValues(alpha: 0.60),
                  borderRadius: BorderRadius.circular(25),
                ),
                child: Icon(Icons.subscriptions_rounded, size: 38, color: scheme.primary),
              ),
              const SizedBox(height: 14),
              Text(
                'Expenses',
                style: TextStyle(
                  color: scheme.onPrimaryContainer,
                  fontSize: 25,
                  fontWeight: FontWeight.w900,
                  letterSpacing: -0.7,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                tr(
                  context,
                  'Flutter edition · MD3 Expressive',
                  'Flutter 版 · MD3 Expressive',
                ),
                style: TextStyle(
                  color: scheme.onPrimaryContainer.withValues(alpha: 0.7),
                  fontSize: 12,
                ),
              ),
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
                decoration: BoxDecoration(
                  color: scheme.surface.withValues(alpha: 0.52),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  '0.22.0',
                  style: TextStyle(
                    color: scheme.onPrimaryContainer,
                    fontSize: 10.5,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        SettingsSectionLabel(text: tr(context, 'Project', '项目')),
        SettingsGroupCard(
          children: [
            SettingsRow(
              icon: Icons.code_rounded,
              iconColor: scheme.primary,
              title: tr(context, 'Source code', '源代码'),
              subtitle: 'DennisBauer/RecurringExpenseTracker',
              onTap: () => _openUrl(
                context,
                'https://github.com/DennisBauer/RecurringExpenseTracker',
              ),
            ),
            SettingsRow(
              icon: Icons.description_outlined,
              iconColor: const Color(0xFF2E9E5B),
              title: tr(context, 'Open-source licenses', '开源许可'),
              subtitle: tr(context, 'GPL-3.0-only and bundled dependencies', 'GPL-3.0-only 与内置依赖'),
              onTap: () => showLicensePage(
                context: context,
                applicationName: 'Expenses',
                applicationVersion: '0.22.0',
                applicationLegalese: 'GPL-3.0-only',
              ),
            ),
            SettingsRow(
              icon: Icons.auto_awesome_outlined,
              iconColor: const Color(0xFF00C9B7),
              title: tr(context, 'Design inspiration', '设计灵感'),
              subtitle: tr(
                context,
                'Tilla by Pavlo Rekun — colour tiles and calm information density',
                'Tilla（Pavlo Rekun）— 彩色磁贴与克制的信息密度',
              ),
            ),
          ],
        ),
        const SizedBox(height: 18),
        SettingsSectionLabel(text: tr(context, 'Privacy', '隐私')),
        ExpressiveCard(
          child: Text(
            tr(
              context,
              'Recurring Expense Tracker is local-first. This build stores data in a SQLite '
                  'database on the device, bundles exchange rates for offline conversion, and '
                  'contains no advertising, analytics or account system.',
              'Recurring Expense Tracker 坚持本地优先。此版本将数据保存在设备上的 SQLite 数据库，'
                  '内置离线汇率，不包含广告、统计分析或账号系统。',
            ),
            style: TextStyle(fontSize: 11.5, height: 1.5, color: scheme.onSurfaceVariant),
          ),
        ),
        const SizedBox(height: 18),
        Center(
          child: Text(
            tr(context, 'Made with care for calm recurring spending.', '用心记录每一笔周期支出。'),
            style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant),
          ),
        ),
      ],
    );
  }

  Future<void> _openUrl(BuildContext context, String url) async {
    try {
      final opened = await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
      if (!opened && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(tr(context, 'No browser available.', '无法打开浏览器。')),
          ),
        );
      }
    } catch (_) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tr(context, 'Could not open the link.', '无法打开链接。'))),
      );
    }
  }
}
