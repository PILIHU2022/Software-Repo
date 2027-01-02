import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:recurring_expense_tracker_flutter/src/core/models.dart';
import 'package:recurring_expense_tracker_flutter/src/data/backup_codec.dart';
import 'package:recurring_expense_tracker_flutter/src/data/currency_service.dart';
import 'package:recurring_expense_tracker_flutter/src/services/service_catalog.dart';

void main() {
  group('recurrence and payment projection', () {
    test('monthly price uses the upstream period factors', () {
      const monthly = Expense(
        id: 1,
        name: 'Monthly',
        description: '',
        price: 12,
        everyXRecurrence: 1,
        recurrence: Recurrence.monthly,
        firstPayment: null,
        currencyCode: 'USD',
        notifyForExpense: true,
        requireManualConfirmation: false,
        endDate: null,
        archivedDate: null,
        suspended: false,
        serviceId: null,
      );
      const yearly = Expense(
        id: 2,
        name: 'Yearly',
        description: '',
        price: 120,
        everyXRecurrence: 1,
        recurrence: Recurrence.yearly,
        firstPayment: null,
        currencyCode: 'USD',
        notifyForExpense: true,
        requireManualConfirmation: false,
        endDate: null,
        archivedDate: null,
        suspended: false,
        serviceId: null,
      );
      expect(monthly.rawMonthlyPrice, closeTo(12, 1e-9));
      expect(yearly.rawMonthlyPrice, closeTo(10, 1e-9));
      expect(yearly.weeklyPrice, closeTo(10 * 12 / 52, 1e-9));
      expect(yearly.yearlyPrice, closeTo(120, 1e-9));
    });

    test('month-end dates clamp to the last day of a shorter month', () {
      final first = DateTime(2027, 1, 31);
      final next = nextPaymentDate(
        Expense(
          id: 1,
          name: 'Rent',
          description: '',
          price: 100,
          everyXRecurrence: 1,
          recurrence: Recurrence.monthly,
          firstPayment: first.millisecondsSinceEpoch,
          currencyCode: 'USD',
          notifyForExpense: true,
          requireManualConfirmation: false,
          endDate: null,
          archivedDate: null,
          suspended: false,
          serviceId: null,
        ),
        DateTime(2027, 2, 1),
      );
      expect(next, DateTime(2027, 2, 28));
    });

    test('a future one-time payment keeps its due date', () {
      final due = DateTime(2027, 6, 20);
      final expense = Expense(
        id: 1,
        name: 'Domain',
        description: '',
        price: 12,
        everyXRecurrence: 1,
        recurrence: Recurrence.yearly,
        firstPayment: due.millisecondsSinceEpoch,
        currencyCode: 'USD',
        notifyForExpense: true,
        requireManualConfirmation: false,
        endDate: DateTime(2027, 6, 20, 12).millisecondsSinceEpoch,
        archivedDate: null,
        suspended: false,
        serviceId: null,
        isOneTime: true,
      );
      expect(nextPaymentDate(expense, DateTime(2027, 6, 1)), due);
      expect(nextPaymentDate(expense, DateTime(2027, 6, 21)), isNull);
    });

    test('a past one-time payment is not projected into a later range', () {
      final due = DateTime(2027, 1, 15);
      final expense = Expense(
        id: 1,
        name: 'Setup fee',
        description: '',
        price: 20,
        everyXRecurrence: 1,
        recurrence: Recurrence.monthly,
        firstPayment: due.millisecondsSinceEpoch,
        currencyCode: 'USD',
        notifyForExpense: true,
        requireManualConfirmation: false,
        endDate: null,
        archivedDate: null,
        suspended: false,
        serviceId: null,
        isOneTime: true,
      );
      expect(
        occurrencesBetween(
          expense,
          DateTime(2027, 1, 1),
          DateTime(2027, 1, 31),
        ),
        [due],
      );
      expect(
        occurrencesBetween(expense, DateTime(2027, 2, 1), DateTime(2027, 3, 1)),
        isEmpty,
      );
    });

    test('endDate is compared by calendar day, not its time of day', () {
      final expense = Expense(
        id: 1,
        name: 'Gym',
        description: '',
        price: 30,
        everyXRecurrence: 1,
        recurrence: Recurrence.monthly,
        firstPayment: DateTime(2027, 2, 1).millisecondsSinceEpoch,
        currencyCode: 'USD',
        notifyForExpense: true,
        requireManualConfirmation: false,
        endDate: DateTime(2027, 3, 1, 12).millisecondsSinceEpoch,
        archivedDate: null,
        suspended: false,
        serviceId: null,
      );
      expect(
        nextPaymentDate(expense, DateTime(2027, 3, 1)),
        DateTime(2027, 3, 1),
      );
      expect(nextPaymentDate(expense, DateTime(2027, 3, 2)), isNull);
      expect(
        occurrencesBetween(expense, DateTime(2027, 2, 1), DateTime(2027, 4, 1)),
        [DateTime(2027, 2, 1), DateTime(2027, 3, 1)],
      );
    });

    test('occurrences exclude a suspended expense', () {
      final expense = Expense(
        id: 1,
        name: 'Paused',
        description: '',
        price: 10,
        everyXRecurrence: 1,
        recurrence: Recurrence.monthly,
        firstPayment: DateTime(2027, 1, 1).millisecondsSinceEpoch,
        currencyCode: 'USD',
        notifyForExpense: true,
        requireManualConfirmation: false,
        endDate: null,
        archivedDate: null,
        suspended: true,
        serviceId: null,
      );
      expect(
        occurrencesBetween(
          expense,
          DateTime(2027, 1, 1),
          DateTime(2027, 12, 31),
        ),
        isEmpty,
      );
    });
  });

  group('currency service', () {
    final service = CurrencyService.fromJsonText(
      jsonEncode({
        'data': {
          'USD': {
            'code': 'USD',
            'name': 'US Dollar',
            'symbol': r'$',
            'decimal_digits': 2,
          },
          'CNY': {
            'code': 'CNY',
            'name': 'Yuan',
            'symbol': '¥',
            'decimal_digits': 2,
          },
          'JPY': {
            'code': 'JPY',
            'name': 'Yen',
            'symbol': '¥',
            'decimal_digits': 0,
          },
        },
      }),
      jsonEncode({
        'meta': {'last_updated_at': '2027-01-01T00:00:00Z'},
        'data': {
          'USD': {'code': 'USD', 'value': 1.0},
          'CNY': {'code': 'CNY', 'value': 7.0},
          'JPY': {'code': 'JPY', 'value': 150.0},
        },
      }),
    );

    test('converts through the USD-based rates', () {
      expect(service.convert(10, 'USD', 'CNY'), closeTo(70, 1e-9));
      expect(service.convert(70, 'CNY', 'USD'), closeTo(10, 1e-9));
      expect(service.convert(12, 'CNY', 'USD'), closeTo(12 / 7, 1e-9));
      expect(service.convert(7, 'USD', 'USD'), 7);
    });

    test('keeps unknown currency values visible instead of dropping them', () {
      expect(service.convert(12.5, 'UNKNOWN', 'USD'), 12.5);
    });

    test('formats the localised symbol and decimal digits', () {
      expect(service.format(12.5, currencyCode: 'USD'), contains(r'$'));
      expect(service.format(12.5, currencyCode: 'JPY'), contains('¥'));
      expect(service.decimalDigits('JPY'), 0);
    });
  });

  group('backup codec', () {
    Uint8List sqliteBytes(String suffix) {
      final header = utf8.encode('SQLite format 3\u0000');
      return Uint8List.fromList([...header, ...utf8.encode(suffix)]);
    }

    test('round-trips the database and WAL sidecars as a ZIP', () {
      final main = sqliteBytes('MAIN');
      final wal = Uint8List.fromList([1, 2, 3, 4]);
      final encoded = BackupCodec.encode(main: main, wal: wal);
      final decoded = BackupCodec.decode(encoded);
      expect(decoded.main, main);
      expect(decoded.wal, wal);
      expect(decoded.shm, isNull);
    });

    test('accepts a bare SQLite database', () {
      final main = sqliteBytes('BARE');
      final decoded = BackupCodec.decode(main);
      expect(decoded.main, main);
    });

    test('rejects non-backup bytes', () {
      expect(
        () => BackupCodec.decode(utf8.encode('not a backup')),
        throwsFormatException,
      );
    });

    test('rejects ZIP entries that try to escape the database directory', () {
      final evil = sqliteBytes('EVIL');
      final archive = Archive();
      archive.addFile(ArchiveFile('../recurring-expenses', evil.length, evil));
      final encoded = ZipEncoder().encodeBytes(archive);
      expect(() => BackupCodec.decode(encoded), throwsFormatException);
    });
  });

  group('service catalogue', () {
    test('parses Tilla colours and assets', () {
      final item = ServiceItem.fromJson({
        'tillaId': 17,
        'name': 'Netflix',
        'color': '#E50914',
        'categoryId': 10,
        'regionId': 0,
        'iconAsset': 'assets/services/icons/tilla_17.png',
      });
      expect(item.id, 'tilla_17');
      expect(item.brandColor.toARGB32(), 0xFFE50914);
      expect(item.iconAsset, endsWith('tilla_17.png'));
      expect(normalizeServiceHex('ffffff'), '#ffffff');
    });

    test('resolves legacy patchwork service ids to the Tilla catalogue', () {
      expect(ServiceCatalog.resolve('netflix')?.id, 'tilla_17');
      expect(ServiceCatalog.resolve('spotify')?.id, 'tilla_8');
      expect(ServiceCatalog.resolve('generic_rent')?.name, 'Rent');
    });

    test('unknown ids become letter-badge entries instead of crashing', () {
      final item = ServiceCatalog.resolve('my_local_brand');
      expect(item, isNotNull);
      expect(item!.name, 'My Local Brand');
      expect(item.iconAsset, isEmpty);
    });

    test('parses WorldVectorLogo vendor records', () {
      final item = ServiceItem.fromJson({
        'id': 'wvl_alipay',
        'key': 'alipay',
        'nameEn': 'Alipay',
        'nameZh': '支付宝',
        'categoryId': 7,
        'color': '#1677FF',
        'aliases': ['支付宝', 'alipay', 'zhifubao'],
        'iconAsset': 'assets/services/vendor/alipay.svg',
      });
      expect(item.id, 'wvl_alipay');
      expect(item.tillaId, isNull);
      expect(item.isVendor, isTrue);
      expect(item.name, 'Alipay');
      expect(item.nameZh, '支付宝');
      expect(item.aliases, containsAll(['支付宝', 'alipay']));
      expect(item.iconAsset, 'assets/services/vendor/alipay.svg');
    });

    test('suggests vendor icons from Chinese and English names', () {
      const expectedChinese = <String, String>{
        '支付宝': 'wvl_alipay',
        '微信': 'wvl_wechat',
        '哔哩哔哩': 'tilla_153',
        '网易云音乐': 'tilla_209',
        '小米': 'wvl_xiaomi',
        '华为': 'wvl_huawei',
        '百度网盘': 'tilla_152',
      };
      for (final entry in expectedChinese.entries) {
        expect(
          ServiceCatalog.suggestForName(entry.key)?.id,
          entry.value,
          reason: entry.key,
        );
      }

      const expectedEnglish = <String, String>{
        'alipay': 'wvl_alipay',
        'bilibili': 'tilla_153',
        'Xiaomi': 'wvl_xiaomi',
      };
      for (final entry in expectedEnglish.entries) {
        expect(
          ServiceCatalog.suggestForName(entry.key)?.id,
          entry.value,
          reason: entry.key,
        );
      }
      expect(
        ServiceCatalog.suggestForName('WeChat')?.id,
        startsWith('wvl_wechat'),
      );
    });

    test('keeps short aliases behind word boundaries', () {
      expect(ServiceCatalog.suggestForName('Samsung')?.id, 'wvl_samsung');
      expect(ServiceCatalog.suggestForName('family share'), isNull);
      expect(ServiceCatalog.suggestForName('microsoft')?.id, 'wvl_microsoft');
    });

    test('prefers canonical Tilla brands when both catalogues match', () {
      expect(ServiceCatalog.suggestForName('ChatGPT')?.id, 'tilla_213');
      expect(ServiceCatalog.suggestForName('Claude')?.id, 'tilla_321');
      expect(ServiceCatalog.suggestForName('GitHub')?.id, 'tilla_53');
      expect(ServiceCatalog.suggestForName('QQ音乐')?.id, 'tilla_157');
      expect(ServiceCatalog.suggestForName('京东')?.id, 'tilla_212');
    });

    test('searches names, Chinese names, aliases and categories', () {
      final source = <ServiceItem>[
        ServiceItem.fromJson({
          'tillaId': 153,
          'name': '哔哩哔哩',
          'categoryId': 10,
          'color': '#FB7299',
          'aliases': ['b站', 'bilibili'],
          'iconAsset': 'assets/services/icons/tilla_153.png',
        }),
        ServiceItem.fromJson({
          'id': 'wvl_alipay',
          'nameEn': 'Alipay',
          'nameZh': '支付宝',
          'categoryId': 7,
          'color': '#1677FF',
          'aliases': ['支付宝', 'alipay'],
          'iconAsset': 'assets/services/vendor/alipay.svg',
        }),
      ];
      expect(ServiceCatalog.searchIn(source, '支付宝').single.id, 'wvl_alipay');
      expect(ServiceCatalog.searchIn(source, 'alipay').single.id, 'wvl_alipay');
      expect(ServiceCatalog.searchIn(source, 'b站').single.id, 'tilla_153');
      expect(
        ServiceCatalog.searchIn(source, '', categoryId: 10).single.id,
        'tilla_153',
      );
      expect(
        ServiceCatalog.searchIn(source, 'finance').single.id,
        'wvl_alipay',
      );
      expect(
        ServiceCatalog.search('支付宝').map((item) => item.id),
        contains('wvl_alipay'),
      );
      expect(
        ServiceCatalog.search('b站').map((item) => item.id),
        contains('tilla_153'),
      );
    });
  });
}
