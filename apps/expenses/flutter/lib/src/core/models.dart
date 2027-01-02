import 'package:flutter/material.dart';

/// Billing cycle type. Values match upstream Room `recurrence` column:
/// 1=Daily, 2=Weekly, 3=Monthly, 4=Yearly.
enum Recurrence {
  daily(1, 'Daily', 'day'),
  weekly(2, 'Weekly', 'week'),
  monthly(3, 'Monthly', 'month'),
  yearly(4, 'Yearly', 'year');

  const Recurrence(this.dbValue, this.label, this.unitLabel);
  final int dbValue;
  final String label;
  final String unitLabel;

  static Recurrence fromDb(int? value) {
    for (final r in Recurrence.values) {
      if (r.dbValue == value) return r;
    }
    return Recurrence.monthly;
  }

  double get monthsFactor {
    switch (this) {
      case Recurrence.daily:
        return 12 / 365;
      case Recurrence.weekly:
        return 12 / 52;
      case Recurrence.monthly:
        return 1;
      case Recurrence.yearly:
        return 1 / 12;
    }
  }
}

@immutable
class TagItem {
  const TagItem({
    required this.id,
    required this.title,
    required this.color,
    this.uuid = '',
    this.modifiedAt = 0,
  });

  final int id;
  final String title;
  final int color;
  final String uuid;
  final int modifiedAt;

  Color get colorValue => Color(color);

  TagItem copyWith({int? id, String? title, int? color}) => TagItem(
        id: id ?? this.id,
        title: title ?? this.title,
        color: color ?? this.color,
        uuid: uuid,
        modifiedAt: modifiedAt,
      );
}

@immutable
class ReminderItem {
  const ReminderItem({
    this.id = 0,
    required this.expenseId,
    required this.daysBeforePayment,
    this.lastNotificationDate,
  });

  final int id;
  final int expenseId;
  final int daysBeforePayment;
  final int? lastNotificationDate;

  ReminderItem copyWith({int? id, int? daysBeforePayment}) => ReminderItem(
        id: id ?? this.id,
        expenseId: expenseId,
        daysBeforePayment: daysBeforePayment ?? this.daysBeforePayment,
        lastNotificationDate: lastNotificationDate,
      );
}

@immutable
class PaymentRecord {
  const PaymentRecord({
    required this.id,
    required this.expenseId,
    required this.paymentDate,
    this.markedAt = 0,
  });

  final int id;
  final int expenseId;
  final int paymentDate;
  final int markedAt;
}

@immutable
class Expense {
  const Expense({
    required this.id,
    required this.name,
    required this.description,
    required this.price,
    required this.everyXRecurrence,
    required this.recurrence,
    required this.firstPayment,
    required this.currencyCode,
    required this.notifyForExpense,
    required this.requireManualConfirmation,
    required this.endDate,
    required this.archivedDate,
    required this.suspended,
    required this.serviceId,
    this.tags = const <TagItem>[],
    this.reminders = const <ReminderItem>[],
    this.uuid = '',
    this.modifiedAt = 0,
    this.paymentMethod = '',
    this.link = '',
    this.isOneTime = false,
    this.paymentTracking = true,
    this.monthlyPrice = 0,
  });

  final int id;
  final String name;
  final String description;
  final double price;
  final int everyXRecurrence;
  final Recurrence recurrence;
  final int? firstPayment; // epoch millis
  final String currencyCode;
  final bool notifyForExpense;
  final bool requireManualConfirmation;
  final int? endDate;
  final int? archivedDate;
  final bool suspended;
  final String? serviceId;
  final List<TagItem> tags;
  final List<ReminderItem> reminders;
  final String uuid;
  final int modifiedAt;
  final String paymentMethod;
  final String link;
  final bool isOneTime;
  final bool paymentTracking;
  final double monthlyPrice;

  bool get isArchived => archivedDate != null;

  double get rawMonthlyPrice {
    if (isOneTime || everyXRecurrence <= 0) return 0;
    return price * recurrence.monthsFactor / everyXRecurrence;
  }

  double get weeklyPrice => rawMonthlyPrice * 12 / 52;
  double get yearlyPrice => rawMonthlyPrice * 12;

  Expense copyWith({
    int? id,
    String? name,
    String? description,
    double? price,
    int? everyXRecurrence,
    Recurrence? recurrence,
    int? firstPayment,
    bool clearFirstPayment = false,
    String? currencyCode,
    bool? notifyForExpense,
    bool? requireManualConfirmation,
    int? endDate,
    bool clearEndDate = false,
    int? archivedDate,
    bool clearArchivedDate = false,
    bool? suspended,
    String? serviceId,
    bool clearServiceId = false,
    List<TagItem>? tags,
    List<ReminderItem>? reminders,
    String? uuid,
    int? modifiedAt,
    String? paymentMethod,
    String? link,
    bool? isOneTime,
    bool? paymentTracking,
    double? monthlyPrice,
  }) {
    return Expense(
      id: id ?? this.id,
      name: name ?? this.name,
      description: description ?? this.description,
      price: price ?? this.price,
      everyXRecurrence: everyXRecurrence ?? this.everyXRecurrence,
      recurrence: recurrence ?? this.recurrence,
      firstPayment: clearFirstPayment ? null : (firstPayment ?? this.firstPayment),
      currencyCode: currencyCode ?? this.currencyCode,
      notifyForExpense: notifyForExpense ?? this.notifyForExpense,
      requireManualConfirmation: requireManualConfirmation ?? this.requireManualConfirmation,
      endDate: clearEndDate ? null : (endDate ?? this.endDate),
      archivedDate: clearArchivedDate ? null : (archivedDate ?? this.archivedDate),
      suspended: suspended ?? this.suspended,
      serviceId: clearServiceId ? null : (serviceId ?? this.serviceId),
      tags: tags ?? this.tags,
      reminders: reminders ?? this.reminders,
      uuid: uuid ?? this.uuid,
      modifiedAt: modifiedAt ?? this.modifiedAt,
      paymentMethod: paymentMethod ?? this.paymentMethod,
      link: link ?? this.link,
      isOneTime: isOneTime ?? this.isOneTime,
      paymentTracking: paymentTracking ?? this.paymentTracking,
      monthlyPrice: monthlyPrice ?? this.monthlyPrice,
    );
  }
}

DateTime _localDay(DateTime value) => DateTime(value.year, value.month, value.day);

DateTime _localDayFromMillis(int millis) {
  final local = DateTime.fromMillisecondsSinceEpoch(millis).toLocal();
  return DateTime(local.year, local.month, local.day);
}

DateTime? nextPaymentDate(Expense expense, [DateTime? now]) {
  if (expense.firstPayment == null || expense.suspended) return null;
  var cursor = _localDayFromMillis(expense.firstPayment!);
  final anchorDay = cursor.day;
  final n = now ?? DateTime.now();
  final today = _localDay(n);
  final end = expense.endDate == null ? null : _localDayFromMillis(expense.endDate!);
  if (expense.isOneTime) {
    if (cursor.isBefore(today)) return null;
    if (end != null && cursor.isAfter(end)) return null;
    return cursor;
  }
  final every = expense.everyXRecurrence < 1 ? 1 : expense.everyXRecurrence;
  var guard = 0;
  while (cursor.isBefore(today) && guard < 20000) {
    cursor = advanceDate(cursor, expense.recurrence, every, anchorDay: anchorDay);
    guard++;
  }
  if (end != null && cursor.isAfter(end)) return null;
  return cursor;
}

DateTime advanceDate(DateTime date, Recurrence r, int step, {int? anchorDay}) {
  switch (r) {
    case Recurrence.daily:
      return DateTime(date.year, date.month, date.day + step);
    case Recurrence.weekly:
      return DateTime(date.year, date.month, date.day + 7 * step);
    case Recurrence.monthly:
      final total = date.month - 1 + step;
      final y = date.year + total ~/ 12;
      final m = total % 12 + 1;
      final lastDay = DateTime(y, m + 1, 0).day;
      final target = anchorDay ?? date.day;
      final d = target > lastDay ? lastDay : target;
      return DateTime(y, m, d);
    case Recurrence.yearly:
      final y = date.year + step;
      final lastDay = DateTime(y, date.month + 1, 0).day;
      final target = anchorDay ?? date.day;
      final d = target > lastDay ? lastDay : target;
      return DateTime(y, date.month, d);
  }
}

List<DateTime> occurrencesBetween(Expense expense, DateTime start, DateTime end) {
  final result = <DateTime>[];
  if (expense.suspended || expense.archivedDate != null || expense.firstPayment == null) return result;
  final s = _localDay(start);
  final e = _localDay(end);
  final endDate = expense.endDate == null ? null : _localDayFromMillis(expense.endDate!);
  var cursor = _localDayFromMillis(expense.firstPayment!);
  if (expense.isOneTime) {
    if (!cursor.isBefore(s) && !cursor.isAfter(e) && (endDate == null || !cursor.isAfter(endDate))) {
      result.add(cursor);
    }
    return result;
  }
  final anchorDay = cursor.day;
  final every = expense.everyXRecurrence < 1 ? 1 : expense.everyXRecurrence;
  var guard = 0;
  while (cursor.isBefore(s) && guard < 20000) {
    cursor = advanceDate(cursor, expense.recurrence, every, anchorDay: anchorDay);
    guard++;
  }
  guard = 0;
  while (!cursor.isAfter(e) && guard < 20000) {
    if (endDate != null && cursor.isAfter(endDate)) break;
    result.add(cursor);
    cursor = advanceDate(cursor, expense.recurrence, every, anchorDay: anchorDay);
    guard++;
  }
  return result;
}
