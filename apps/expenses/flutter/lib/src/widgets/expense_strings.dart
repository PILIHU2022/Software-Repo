import 'package:flutter/widgets.dart';

bool isChinese(BuildContext context) =>
    Localizations.localeOf(context).languageCode.toLowerCase().startsWith('zh');

/// Tiny translation helper for the three pages in this module.
String tr(BuildContext context, String en, String zh) => isChinese(context) ? zh : en;

const List<String> _monthsEn = <String>[
  'January',
  'February',
  'March',
  'April',
  'May',
  'June',
  'July',
  'August',
  'September',
  'October',
  'November',
  'December',
];

const List<String> _monthsShortEn = <String>[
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

String monthTitle(DateTime month, BuildContext context) {
  if (isChinese(context)) return '${month.year}年${month.month}月';
  return '${_monthsEn[month.month - 1]} ${month.year}';
}

String monthShort(DateTime month, BuildContext context) {
  if (isChinese(context)) return '${month.month}月';
  return _monthsShortEn[month.month - 1];
}

String weekdayShort(int weekday, BuildContext context) {
  if (isChinese(context)) {
    const names = <String>['一', '二', '三', '四', '五', '六', '日'];
    return names[(weekday - 1).clamp(0, 6).toInt()];
  }
  const names = <String>['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  return names[(weekday - 1).clamp(0, 6).toInt()];
}

DateTime dateOnly(DateTime value) => DateTime(value.year, value.month, value.day);

bool sameDay(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;

int daysInMonth(DateTime month) => DateTime(month.year, month.month + 1, 0).day;

int mondayBasedOffset(DateTime firstDayOfMonth) => firstDayOfMonth.weekday - 1;

/// A stable six-row Monday-first month matrix. Empty leading/trailing cells are null.
List<DateTime?> monthGridDays(DateTime month) {
  final first = DateTime(month.year, month.month, 1);
  final offset = mondayBasedOffset(first);
  final count = daysInMonth(month);
  return List<DateTime?>.generate(42, (index) {
    final day = index - offset + 1;
    if (day < 1 || day > count) return null;
    return DateTime(month.year, month.month, day);
  });
}

String fullDate(DateTime date, BuildContext context) {
  if (isChinese(context)) {
    return '${date.year}年${date.month}月${date.day}日';
  }
  return '${_monthsEn[date.month - 1]} ${date.day}, ${date.year}';
}

String shortDate(DateTime date, BuildContext context, {bool withYear = false}) {
  if (isChinese(context)) {
    return withYear
        ? '${date.year}年${date.month}月${date.day}日'
        : '${date.month}月${date.day}日';
  }
  final base = '${_monthsShortEn[date.month - 1]} ${date.day}';
  return withYear ? '$base, ${date.year}' : base;
}

String formatDatePattern(DateTime date, String pattern) {
  final y = date.year.toString().padLeft(4, '0');
  final m = date.month.toString().padLeft(2, '0');
  final d = date.day.toString().padLeft(2, '0');
  switch (pattern) {
    case 'dd/MM/yyyy':
      return '$d/$m/$y';
    case 'MM/dd/yyyy':
      return '$m/$d/$y';
    case 'yyyy-MM-dd':
    default:
      return '$y-$m-$d';
  }
}

String preferredDate(
  DateTime date,
  BuildContext context,
  Map<String, Object?> prefs,
) {
  final pattern = prefs['date_format'];
  return pattern is String && pattern.isNotEmpty
      ? formatDatePattern(date, pattern)
      : fullDate(date, context);
}

String relativeDayLabel(DateTime target, DateTime now, bool zh) {
  final difference = dateOnly(target).difference(dateOnly(now)).inDays;
  if (difference == 0) return zh ? '今天' : 'Today';
  if (difference == 1) return zh ? '明天' : 'Tomorrow';
  if (difference == -1) return zh ? '昨天' : 'Yesterday';
  if (difference > 1 && difference <= 7) {
    return zh ? '$difference 天后' : 'In $difference days';
  }
  if (difference < -1 && difference >= -7) {
    final days = difference.abs();
    return zh ? '$days 天前' : '$days days ago';
  }
  return zh
      ? '${target.month}月${target.day}日'
      : '${_monthsShortEn[target.month - 1]} ${target.day}';
}

String relativeDay(DateTime target, BuildContext context) =>
    relativeDayLabel(target, DateTime.now(), isChinese(context));

String periodLabel(String period, BuildContext context) {
  switch (period) {
    case 'week':
    case 'weekly':
      return tr(context, 'Week', '周');
    case 'year':
    case 'yearly':
      return tr(context, 'Year', '年');
    case 'month':
    case 'monthly':
    default:
      return tr(context, 'Month', '月');
  }
}

String recurrenceLabel(int recurrence, BuildContext context) {
  switch (recurrence) {
    case 1:
      return tr(context, 'Daily', '每天');
    case 2:
      return tr(context, 'Weekly', '每周');
    case 4:
      return tr(context, 'Yearly', '每年');
    case 3:
    default:
      return tr(context, 'Monthly', '每月');
  }
}
