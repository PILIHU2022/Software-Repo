import 'package:flutter_test/flutter_test.dart';
import 'package:recurring_expense_tracker_flutter/src/core/models.dart';
import 'package:recurring_expense_tracker_flutter/src/widgets/subscription_card.dart';

Expense _expense({
  int id = 1,
  String name = 'Test',
  double price = 12,
  int everyX = 1,
  Recurrence recurrence = Recurrence.monthly,
  DateTime? firstPayment,
  int? endDate,
  bool suspended = false,
  bool oneTime = false,
}) {
  return Expense(
    id: id,
    name: name,
    description: '',
    price: price,
    everyXRecurrence: everyX,
    recurrence: recurrence,
    firstPayment: firstPayment?.millisecondsSinceEpoch,
    currencyCode: 'USD',
    notifyForExpense: true,
    requireManualConfirmation: false,
    endDate: endDate,
    archivedDate: null,
    suspended: suspended,
    serviceId: null,
    isOneTime: oneTime,
  );
}

void main() {
  group('home summary maths', () {
    test('monthly totals normalise weekly and yearly cycles', () {
      final monthly = _expense(price: 12);
      final weekly = _expense(
        price: 12,
        recurrence: Recurrence.weekly,
      );
      final yearly = _expense(
        price: 120,
        recurrence: Recurrence.yearly,
      );

      expect(monthly.rawMonthlyPrice, closeTo(12, 1e-9));
      expect(weekly.rawMonthlyPrice, closeTo(12 * 12 / 52, 1e-9));
      expect(yearly.rawMonthlyPrice, closeTo(10, 1e-9));
      expect(yearly.weeklyPrice, closeTo(10 * 12 / 52, 1e-9));
      expect(yearly.yearlyPrice, closeTo(120, 1e-9));
    });

    test('every-X interval divides the normalised price', () {
      final everyThreeMonths = _expense(price: 30, everyX: 3);
      expect(everyThreeMonths.rawMonthlyPrice, closeTo(10, 1e-9));
    });

    test('renewal progress stays inside the visible bar', () {
      final e = _expense(firstPayment: DateTime(2027, 1, 1));
      final progress = renewalProgress(e, DateTime(2027, 1, 16));
      expect(progress, greaterThan(0));
      expect(progress, lessThanOrEqualTo(1));

      expect(renewalProgress(_expense(suspended: true), DateTime(2027, 1, 16)), 0);
      expect(renewalProgress(_expense(oneTime: true), DateTime(2027, 1, 16)), 0);
    });
  });

  group('payment projection', () {
    test('month-end first payment clamps to February 28', () {
      final e = _expense(firstPayment: DateTime(2027, 1, 31));
      expect(nextPaymentDate(e, DateTime(2027, 2, 1)), DateTime(2027, 2, 28));
    });

    test('an end date stops future projection', () {
      final e = _expense(
        firstPayment: DateTime(2027, 1, 1),
        endDate: DateTime(2027, 3, 1).millisecondsSinceEpoch,
      );
      expect(nextPaymentDate(e, DateTime(2027, 4, 2)), isNull);
    });

    test('a one-time charge is due only on its date', () {
      final e = _expense(firstPayment: DateTime(2027, 1, 1), oneTime: true);
      expect(nextPaymentDate(e, DateTime(2027, 1, 1)), DateTime(2027, 1, 1));
      expect(nextPaymentDate(e, DateTime(2027, 1, 2)), isNull);
    });

    test('a suspended expense has no next charge', () {
      expect(
        nextPaymentDate(
          _expense(firstPayment: DateTime(2027, 1, 1), suspended: true),
          DateTime(2027, 1, 1),
        ),
        isNull,
      );
    });
  });

  group('calendar projection', () {
    test('returns every monthly occurrence in a quarter', () {
      final e = _expense(firstPayment: DateTime(2027, 1, 15));
      final dates = occurrencesBetween(e, DateTime(2027, 1, 1), DateTime(2027, 3, 31));
      expect(dates, [
        DateTime(2027, 1, 15),
        DateTime(2027, 2, 15),
        DateTime(2027, 3, 15),
      ]);
    });

    test('suspended expenses are omitted from the calendar', () {
      final e = _expense(
        firstPayment: DateTime(2027, 1, 15),
        suspended: true,
      );
      expect(
        occurrencesBetween(e, DateTime(2027, 1, 1), DateTime(2027, 3, 31)),
        isEmpty,
      );
    });
  });
}
