import 'package:flutter/foundation.dart';

import '../core/models.dart';

@immutable
class ExpenseDraft {
  const ExpenseDraft({
    this.id,
    required this.name,
    this.description = '',
    required this.price,
    this.everyXRecurrence = 1,
    this.recurrence = Recurrence.monthly,
    this.firstPayment,
    this.currencyCode = 'USD',
    this.notifyForExpense = true,
    this.requireManualConfirmation = false,
    this.endDate,
    this.suspended = false,
    this.serviceId,
    this.tagIds = const <int>[],
    this.reminderDays = const <int>[0],
    this.paymentMethod = '',
    this.link = '',
    this.isOneTime = false,
    this.paymentTracking = true,
  });

  final int? id;
  final String name;
  final String description;
  final double price;
  final int everyXRecurrence;
  final Recurrence recurrence;
  final int? firstPayment;
  final String currencyCode;
  final bool notifyForExpense;
  final bool requireManualConfirmation;
  final int? endDate;
  final bool suspended;
  final String? serviceId;
  final List<int> tagIds;
  final List<int> reminderDays;
  final String paymentMethod;
  final String link;
  final bool isOneTime;
  final bool paymentTracking;
}

abstract class ExpenseRepository extends ChangeNotifier {
  bool get isReady;
  String? get loadError;

  List<Expense> get expenses;
  List<Expense> get archivedExpenses;
  List<Expense> get allExpenses;
  List<TagItem> get tags;
  List<PaymentRecord> get paymentRecords;
  Map<String, Object?> get prefs;

  String get defaultCurrency;

  Future<void> initialize();
  Future<Expense?> getExpense(int id);

  Future<int> saveExpense(ExpenseDraft draft);
  Future<void> archiveExpense(int id);
  Future<void> restoreExpense(int id);
  Future<void> setSuspended(int id, bool suspended);
  Future<void> deleteExpense(int id);
  Future<void> recordPayment(int expenseId, {int? paymentDate});
  Future<void> deletePaymentRecord(int recordId);

  Future<int> saveTag(String title, int color, {int? id});
  Future<void> deleteTag(int id);

  Future<void> updatePrefs(Map<String, Object?> changes);
  double convert(double amount, String fromCurrency);
  String formatMoney(double amount, {String? currencyCode, bool compact = false});

  Future<List<int>> exportBackupZip();
  Future<void> restoreBackupBytes(List<int> bytes);

  double averageExpense(String period);
}
