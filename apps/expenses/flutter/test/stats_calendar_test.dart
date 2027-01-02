import 'package:flutter_test/flutter_test.dart';
import 'package:recurring_expense_tracker_flutter/src/core/models.dart';
import 'package:recurring_expense_tracker_flutter/src/widgets/expense_strings.dart';

Expense _expense({
  required DateTime firstPayment,
  Recurrence recurrence = Recurrence.monthly,
  int interval = 1,
  double price = 12,
  int? endDate,
  bool suspended = false,
}) {
  return Expense(
    id: 1,
    name: 'Test subscription',
    description: '',
    price: price,
    everyXRecurrence: interval,
    recurrence: recurrence,
    firstPayment: firstPayment.millisecondsSinceEpoch,
    currencyCode: 'USD',
    notifyForExpense: true,
    requireManualConfirmation: false,
    endDate: endDate,
    archivedDate: null,
    suspended: suspended,
    serviceId: 'tilla_1',
  );
}

void main() {
  group('month grid', () {
    test('is Monday-first and always has six stable rows', () {
      final days = monthGridDays(DateTime(2027, 1));
      expect(days, hasLength(42));
      expect(days[0], isNull);
      expect(days[1], isNull);
      expect(days[2], isNull);
      expect(days[3], isNull);
      expect(days[4], DateTime(2027, 1, 1));
      expect(days[34], DateTime(2027, 1, 31));
      expect(days[35], isNull);
    });

    test('leap year February contains 29 days', () {
      expect(daysInMonth(DateTime(2028, 2)), 29);
      expect(monthGridDays(DateTime(2028, 2)).whereType<DateTime>().length, 29);
    });
  });

  group('date labels', () {
    test('relative day labels are stable around today', () {
      final now = DateTime(2027, 1, 2, 18, 30);
      expect(relativeDayLabel(now, now, false), 'Today');
      expect(relativeDayLabel(DateTime(2027, 1, 3), now, false), 'Tomorrow');
      expect(relativeDayLabel(DateTime(2027, 1, 5), now, false), 'In 3 days');
      expect(relativeDayLabel(DateTime(2027, 1, 5), now, true), '3 天后');
      expect(relativeDayLabel(DateTime(2026, 12, 31), now, false), '2 days ago');
    });

    test('date patterns zero-pad values', () {
      final date = DateTime(2027, 1, 2);
      expect(formatDatePattern(date, 'yyyy-MM-dd'), '2027-01-02');
      expect(formatDatePattern(date, 'dd/MM/yyyy'), '02/01/2027');
      expect(formatDatePattern(date, 'MM/dd/yyyy'), '01/02/2027');
    });
  });

  group('recurring projections', () {
    test('monthly next payment rolls over at the current date', () {
      final expense = _expense(firstPayment: DateTime(2026, 12, 15));
      final next = nextPaymentDate(expense, DateTime(2027, 1, 10));
      expect(next, DateTime(2027, 1, 15));
    });

    test('weekly interval is multiplied by everyXRecurrence', () {
      final expense = _expense(
        firstPayment: DateTime(2027, 1, 1),
        recurrence: Recurrence.weekly,
        interval: 2,
      );
      final occurrences = occurrencesBetween(
        expense,
        DateTime(2027, 1, 1),
        DateTime(2027, 1, 31),
      );
      expect(
        occurrences,
        <DateTime>[
          DateTime(2027, 1, 1),
          DateTime(2027, 1, 15),
          DateTime(2027, 1, 29),
        ],
      );
    });

    test('suspended expenses have no upcoming charge', () {
      final expense = _expense(
        firstPayment: DateTime(2026, 12, 15),
        suspended: true,
      );
      expect(nextPaymentDate(expense, DateTime(2027, 1, 10)), isNull);
      expect(
        occurrencesBetween(expense, DateTime(2027, 1, 1), DateTime(2027, 1, 31)),
        isEmpty,
      );
    });

    test('one-time expense appears once and then stops', () {
      final expense = _expense(
        firstPayment: DateTime(2027, 1, 9),
        recurrence: Recurrence.monthly,
      ).copyWith(isOneTime: true);
      final occurrences = occurrencesBetween(
        expense,
        DateTime(2027, 1, 1),
        DateTime(2027, 6, 30),
      );
      expect(occurrences, <DateTime>[DateTime(2027, 1, 9)]);
    });
  });
}
