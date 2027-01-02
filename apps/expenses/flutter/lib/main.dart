import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'src/data/expense_repository.dart';
import 'src/pages/calendar/calendar_page.dart';
import 'src/pages/editor/expense_editor_page.dart';
import 'src/pages/home/home_page.dart';
import 'src/pages/settings/settings_page.dart';
import 'src/pages/stats/stats_page.dart';
import 'src/services/notification_service.dart';
import 'src/services/widget_bridge.dart';
import 'src/state/app_scope.dart';
import 'src/theme/app_theme.dart';
import 'src/widgets/expressive.dart';

/// Implemented in `src/data/sqflite_expense_repository.dart`.
/// Keep a factory seam so widget tests can inject an in-memory repository.
import 'src/data/sqflite_expense_repository.dart' as impl;

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const ExpenseTrackerApp());
}

class ExpenseTrackerApp extends StatefulWidget {
  const ExpenseTrackerApp({super.key, this.repository, this.skipInitialLoad = false});

  final ExpenseRepository? repository;
  final bool skipInitialLoad;

  @override
  State<ExpenseTrackerApp> createState() => _ExpenseTrackerAppState();
}

class _ExpenseTrackerAppState extends State<ExpenseTrackerApp> {
  late final ExpenseRepository _repo = widget.repository ?? impl.createExpenseRepository();
  bool _ready = false;
  Color? _systemSeed;

  @override
  void initState() {
    super.initState();
    _bootstrap();
  }

  Future<void> _bootstrap() async {
    if (!widget.skipInitialLoad) {
      await _repo.initialize();
      await NotificationService.instance.init();
      _updateWidgetSummary();
    }
    _repo.addListener(_onRepoChanged);
    if (_themeConfig.dynamicColor) {
      final seed = await WidgetBridge.getDynamicSeedColor();
      if (mounted && seed != null) setState(() => _systemSeed = seed);
    }
    if (mounted) setState(() => _ready = true);
  }

  void _onRepoChanged() {
    if (_themeConfig.dynamicColor && _systemSeed == null) {
      WidgetBridge.getDynamicSeedColor().then((seed) {
        if (mounted && seed != null) setState(() => _systemSeed = seed);
      });
    }
    if (mounted) {
      setState(() {});
      _updateWidgetSummary();
    }
  }

  void _updateWidgetSummary() {
    final active = _repo.expenses.where((e) => !e.isArchived).toList();
    final monthly = active.fold<double>(0, (sum, e) => sum + e.monthlyPrice);
    final currency = _repo.defaultCurrency;
    WidgetBridge.update(
      title: '${_repo.formatMoney(monthly, currencyCode: currency)} / month',
      subtitle: active.isEmpty
          ? 'No subscriptions yet'
          : '${active.length} active subscriptions',
    );
  }

  AppThemeConfig get _themeConfig {
    final prefs = _repo.prefs;
    final preset = (prefs['theme_preset'] as String?) ?? 'tilla';
    final customSeed = prefs['seed_color'];
    final configDynamic = prefs['dynamic_color'] == true;
    final seed = customSeed is int
        ? Color(customSeed)
        : (configDynamic ? (_systemSeed ?? AppPresets.seedFor(preset)) : AppPresets.seedFor(preset));
    final fontScale = prefs['font_scale'];
    return AppThemeConfig(
      seedColor: seed,
      presetId: preset,
      darkMode: (prefs['dark_mode'] as String?) ?? 'system',
      dynamicColor: prefs['dynamic_color'] == true,
      amoled: prefs['amoled'] == true,
      fontScale: fontScale is num ? fontScale.toDouble() : 1.0,
    );
  }

  @override
  void dispose() {
    _repo.removeListener(_onRepoChanged);
    if (widget.repository == null) _repo.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final config = _themeConfig;
    final themeMode = switch (config.darkMode) {
      'light' => ThemeMode.light,
      'dark' => ThemeMode.dark,
      _ => ThemeMode.system,
    };

    return AppScope(
      repository: _repo,
      themeConfig: config,
      child: MaterialApp(
        title: 'Expenses',
        debugShowCheckedModeBanner: false,
        themeMode: themeMode,
        theme: buildAppTheme(config, Brightness.light),
        darkTheme: buildAppTheme(config, Brightness.dark),
        localizationsDelegates: const [
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: const [
          Locale('en'),
          Locale('zh'),
        ],
        builder: (context, child) {
          final mq = MediaQuery.of(context);
          return MediaQuery(
            data: mq.copyWith(
              textScaler: mq.textScaler.clamp(minScaleFactor: 0.85, maxScaleFactor: 1.35),
            ),
            child: child ?? const SizedBox.shrink(),
          );
        },
        home: _ready
            ? const AppShell()
            : const Scaffold(
                body: Center(child: CircularProgressIndicator()),
              ),
      ),
    );
  }
}

/// Root 4-tab shell: Subscriptions · Calendar · Stats · Settings, plus an
/// expressive docked/centered Add button. Archive lives inside Settings/Home menu.
class AppShell extends StatefulWidget {
  const AppShell({super.key});

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  int _index = 0;

  void _goTo(int value) {
    if (_index == value) return;
    HapticFeedback.selectionClick();
    setState(() => _index = value);
  }

  Future<void> _openEditor() async {
    final repo = AppScope.repo(context);
    final savedId = await Navigator.of(context).push<int>(
      PageRouteBuilder(
        transitionDuration: AppMotion.emphasisDuration,
        reverseTransitionDuration: const Duration(milliseconds: 280),
        pageBuilder: (_, animation, secondary) => FadeTransition(
          opacity: CurvedAnimation(parent: animation, curve: AppMotion.curve),
          child: const ExpenseEditorPage(),
        ),
      ),
    );
    if (savedId != null) {
      final items = repo.allExpenses;
      for (final e in items) {
        if (e.id == savedId) await NotificationService.instance.scheduleForExpense(e);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isZh = Localizations.localeOf(context).languageCode == 'zh';
    final pages = [
      HomePage(
        showFloatingActionButton: false,
        onOpenCalendar: () => _goTo(1),
        onOpenStats: () => _goTo(2),
        onOpenSettings: () => _goTo(3),
      ),
      const CalendarPage(),
      const StatsPage(),
      const SettingsPage(),
    ];

    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: IndexedStack(index: _index, children: pages),
      ),
      floatingActionButton: _index == 0
          ? FloatingActionButton.extended(
              onPressed: _openEditor,
              icon: const Icon(Icons.add_rounded),
              label: Text(isZh ? '记一笔订阅' : 'Add subscription'),
            )
          : null,
      floatingActionButtonLocation: FloatingActionButtonLocation.endFloat,
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: _goTo,
        destinations: [
          NavigationDestination(
            icon: const Icon(Icons.credit_card_outlined),
            selectedIcon: const Icon(Icons.credit_card_rounded),
            label: isZh ? '订阅' : 'Subscriptions',
          ),
          NavigationDestination(
            icon: const Icon(Icons.calendar_month_outlined),
            selectedIcon: const Icon(Icons.calendar_month_rounded),
            label: isZh ? '日历' : 'Calendar',
          ),
          NavigationDestination(
            icon: const Icon(Icons.insights_outlined),
            selectedIcon: const Icon(Icons.insights_rounded),
            label: isZh ? '分析' : 'Analytics',
          ),
          NavigationDestination(
            icon: const Icon(Icons.tune_outlined),
            selectedIcon: const Icon(Icons.tune_rounded),
            label: isZh ? '设置' : 'Settings',
          ),
        ],
      ),
    );
  }
}

