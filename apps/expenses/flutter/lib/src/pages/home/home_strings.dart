import 'package:flutter/widgets.dart';

bool isZh(BuildContext context) {
  return Localizations.maybeLocaleOf(context)?.languageCode == 'zh';
}

String tr(BuildContext context, String en, String zh) => isZh(context) ? zh : en;

String monthShort(BuildContext context, int month) {
  const en = <String>[
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  if (!isZh(context)) return en[(month - 1) % 12];
  return '${month}月';
}

String formatShortDate(BuildContext context, DateTime date) {
  return '${monthShort(context, date.month)} ${date.day}';
}

String daysLeftLabel(BuildContext context, DateTime date, [DateTime? now]) {
  final n = now ?? DateTime.now();
  final today = DateTime(n.year, n.month, n.day);
  final target = DateTime(date.year, date.month, date.day);
  final days = target.difference(today).inDays;
  if (days <= 0) return tr(context, 'Due today', '今天扣费');
  if (days == 1) return tr(context, 'Tomorrow', '明天扣费');
  if (days <= 30) return tr(context, '$days days left', '还有 $days 天');
  return formatShortDate(context, date);
}

String periodLabel(BuildContext context, String period) {
  switch (period) {
    case 'week':
      return tr(context, 'Week', '周');
    case 'year':
      return tr(context, 'Year', '年');
    default:
      return tr(context, 'Month', '月');
  }
}

String recurrenceSuffix(BuildContext context, RecurrenceView view) {
  switch (view) {
    case RecurrenceView.daily:
      return tr(context, '/day', '/天');
    case RecurrenceView.weekly:
      return tr(context, '/wk', '/周');
    case RecurrenceView.monthly:
      return tr(context, '/mo', '/月');
    case RecurrenceView.yearly:
      return tr(context, '/yr', '/年');
  }
}

enum RecurrenceView { daily, weekly, monthly, yearly }

String recurrenceName(BuildContext context, RecurrenceView view) {
  switch (view) {
    case RecurrenceView.daily:
      return tr(context, 'Daily', '每天');
    case RecurrenceView.weekly:
      return tr(context, 'Weekly', '每周');
    case RecurrenceView.monthly:
      return tr(context, 'Monthly', '每月');
    case RecurrenceView.yearly:
      return tr(context, 'Yearly', '每年');
  }
}
