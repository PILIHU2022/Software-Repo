import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/timezone.dart' as tz;

import '../core/models.dart';

/// Local payment reminder notifications.
class NotificationService {
  NotificationService._();
  static final NotificationService instance = NotificationService._();

  static const _channelId = 'expense_reminders';
  static const _channelName = 'Payment reminders';

  final FlutterLocalNotificationsPlugin _plugin = FlutterLocalNotificationsPlugin();
  bool _initialized = false;

  Future<void> init() async {
    if (_initialized || defaultTargetPlatform != TargetPlatform.android) return;
    try {
      const settings = InitializationSettings(
        android: AndroidInitializationSettings('ic_notification_icon'),
      );
      // flutter_local_notifications 19.x uses positional parameters here;
      // named `settings:` / `id:` parameters only arrived in 20.x.
      await _plugin.initialize(settings);
      const channel = AndroidNotificationChannel(
        _channelId,
        _channelName,
        description: 'Notifications before upcoming subscription payments',
        importance: Importance.high,
      );
      await _plugin
          .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
          ?.createNotificationChannel(channel);
      _initialized = true;
    } catch (e) {
      debugPrint('Notification init failed: $e');
    }
  }

  Future<bool> requestPermission() async {
    if (defaultTargetPlatform != TargetPlatform.android) return false;
    try {
      await init();
      return await _plugin
              .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
              ?.requestNotificationsPermission() ??
          false;
    } catch (_) {
      return false;
    }
  }

  Future<void> scheduleForExpense(Expense expense) async {
    if (defaultTargetPlatform != TargetPlatform.android) return;
    try {
      await init();
      await cancelForExpense(expense.id);
      if (!expense.notifyForExpense || expense.suspended || expense.archivedDate != null) return;
      final next = nextPaymentDate(expense);
      if (next == null) return;
      final days = expense.reminders.isEmpty
          ? const [0]
          : expense.reminders.map((r) => r.daysBeforePayment).toList();
      for (var i = 0; i < days.length && i < 8; i++) {
        final triggerDate = DateTime(next.year, next.month, next.day - days[i], 9, 0);
        if (!triggerDate.isAfter(DateTime.now())) continue;
        await _plugin.zonedSchedule(
          expense.id * 10 + i,
          expense.name,
          '${expense.price.toStringAsFixed(2)} ${expense.currencyCode} · ${days[i]}d',
          tz.TZDateTime.from(triggerDate, tz.local),
          const NotificationDetails(
            android: AndroidNotificationDetails(
              _channelId,
              _channelName,
              icon: 'ic_notification_icon',
              importance: Importance.high,
              priority: Priority.high,
            ),
          ),
          androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
        );
      }
    } catch (e) {
      debugPrint('scheduleForExpense failed: $e');
    }
  }

  Future<void> cancelForExpense(int expenseId) async {
    if (defaultTargetPlatform != TargetPlatform.android) return;
    try {
      for (var i = 0; i < 8; i++) {
        await _plugin.cancel(expenseId * 10 + i);
      }
    } catch (_) {}
  }
}
