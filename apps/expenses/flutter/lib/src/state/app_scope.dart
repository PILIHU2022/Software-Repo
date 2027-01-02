import 'package:flutter/widgets.dart';

import '../data/expense_repository.dart';

@immutable
class AppThemeConfig {
  const AppThemeConfig({
    this.seedColor = const Color(0xFF00C9B7),
    this.presetId = 'tilla',
    this.darkMode = 'system',
    this.dynamicColor = false,
    this.amoled = false,
    this.fontScale = 1.0,
  });

  final Color seedColor;
  final String presetId;
  final String darkMode;
  final bool dynamicColor;
  final bool amoled;
  final double fontScale;
}

class AppScope extends InheritedNotifier<ExpenseRepository> {
  const AppScope({
    super.key,
    required this.repository,
    required this.themeConfig,
    required super.child,
  }) : super(notifier: repository);

  final ExpenseRepository repository;
  final AppThemeConfig themeConfig;

  static AppScope of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<AppScope>();
    assert(scope != null, 'AppScope missing above widget');
    return scope!;
  }

  static ExpenseRepository repo(BuildContext context) => of(context).repository;
}
