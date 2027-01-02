import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

import '../core/models.dart';
import 'backup_codec.dart';
import 'currency_service.dart';
import 'expense_repository.dart';

/// SQLite implementation that upgrades both the official Room v13 database and
/// the patchwork v14 database in place, without dropping user data.
///
/// The filename and directory are deliberately identical to the Kotlin app:
/// `/data/data/de.dbauer.expensetracker/databases/recurring-expenses`.
class SqfliteExpenseRepository extends ExpenseRepository {
  SqfliteExpenseRepository();

  static const targetVersion = 15;
  static const _prefPrefix = 'expense_flutter_';

  Database? _db;
  SharedPreferences? _sharedPrefs;
  CurrencyService? _currency;
  bool _isReady = false;
  String? _loadError;

  List<Expense> _allExpenses = const <Expense>[];
  List<TagItem> _tags = const <TagItem>[];
  List<PaymentRecord> _paymentRecords = const <PaymentRecord>[];
  Map<String, Object?> _prefs = <String, Object?>{};
  String _defaultCurrency = 'USD';

  Future<void> _writeQueue = Future<void>.value();

  @override
  bool get isReady => _isReady;

  @override
  String? get loadError => _loadError;

  @override
  List<Expense> get expenses => _allExpenses.where((e) => !e.isArchived).toList(growable: false);

  @override
  List<Expense> get archivedExpenses =>
      _allExpenses.where((e) => e.isArchived).toList(growable: false);

  @override
  List<Expense> get allExpenses => List<Expense>.unmodifiable(_allExpenses);

  @override
  List<TagItem> get tags => List<TagItem>.unmodifiable(_tags);

  @override
  List<PaymentRecord> get paymentRecords => List<PaymentRecord>.unmodifiable(_paymentRecords);

  @override
  Map<String, Object?> get prefs => Map<String, Object?>.unmodifiable(_prefs);

  @override
  String get defaultCurrency => _defaultCurrency;

  @override
  Future<void> initialize() async {
    if (_isReady) return;
    try {
      _currency = await CurrencyService.load();
      _sharedPrefs = await SharedPreferences.getInstance();
      _readPreferences();
      _db = await _openDatabase();
      await _reload();
      _loadError = null;
      _isReady = true;
    } catch (error, stackTrace) {
      _loadError = error.toString();
      _isReady = false;
      debugPrint('Expense database initialization failed: $error\n$stackTrace');
    }
    notifyListeners();
  }

  Future<Database> _openDatabase() async {
    final directory = await getDatabasesPath();
    await Directory(directory).create(recursive: true);
    final path = p.join(directory, BackupCodec.databaseName);
    return openDatabase(
      path,
      version: targetVersion,
      onCreate: (db, version) async {
        await _ensureSchema(db);
      },
      onUpgrade: (db, oldVersion, newVersion) async {
        await _ensureSchema(db);
      },
      onDowngrade: (db, oldVersion, newVersion) async {
        await _ensureSchema(db);
      },
      onOpen: _ensureSchema,
      onConfigure: (db) async {
        await db.execute('PRAGMA foreign_keys=ON');
      },
    );
  }

  Future<void> _createBaseSchema(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS recurring_expenses (
        id INTEGER PRIMARY KEY AUTOINCREMENT NOT NULL,
        name TEXT,
        description TEXT,
        price REAL,
        everyXRecurrence INTEGER,
        recurrence INTEGER,
        firstPayment INTEGER,
        currencyCode TEXT NOT NULL DEFAULT '',
        notifyForExpense INTEGER NOT NULL DEFAULT 1,
        requireManualConfirmation INTEGER NOT NULL DEFAULT 0,
        endDate INTEGER,
        archivedDate INTEGER,
        uuid TEXT NOT NULL DEFAULT '',
        modifiedAt INTEGER NOT NULL DEFAULT 0,
        suspended INTEGER NOT NULL DEFAULT 0,
        serviceId TEXT,
        paymentMethod TEXT NOT NULL DEFAULT '',
        link TEXT NOT NULL DEFAULT '',
        isOneTime INTEGER NOT NULL DEFAULT 0,
        paymentTracking INTEGER NOT NULL DEFAULT 1
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS tags (
        id INTEGER PRIMARY KEY AUTOINCREMENT NOT NULL,
        title TEXT NOT NULL,
        color INTEGER NOT NULL,
        uuid TEXT NOT NULL DEFAULT '',
        modifiedAt INTEGER NOT NULL DEFAULT 0
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS ExpenseTagCrossRef (
        expenseId INTEGER NOT NULL,
        tagId INTEGER NOT NULL,
        PRIMARY KEY(expenseId, tagId)
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS reminders (
        id INTEGER PRIMARY KEY AUTOINCREMENT NOT NULL,
        expenseId INTEGER NOT NULL,
        daysBeforePayment INTEGER NOT NULL,
        lastNotificationDate INTEGER
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS payment_records (
        id INTEGER PRIMARY KEY AUTOINCREMENT NOT NULL,
        expenseId INTEGER NOT NULL,
        paymentDate INTEGER NOT NULL,
        markedAt INTEGER NOT NULL DEFAULT 0
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS sync_deletions (
        kind TEXT NOT NULL,
        entryKey TEXT NOT NULL,
        deletedAt INTEGER NOT NULL,
        PRIMARY KEY(kind, entryKey)
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS sync_safety_copies (
        id INTEGER PRIMARY KEY AUTOINCREMENT NOT NULL,
        createdAt INTEGER NOT NULL,
        content TEXT NOT NULL,
        reason TEXT NOT NULL,
        expenseCount INTEGER NOT NULL
      )
    ''');
  }

  Future<Set<String>> _columns(Database db, String table) async {
    final rows = await db.rawQuery('PRAGMA table_info(`$table`)');
    return rows.map((row) => row['name']?.toString() ?? '').where((name) => name.isNotEmpty).toSet();
  }

  Future<void> _ensureSchema(Database db) async {
    await _createBaseSchema(db);

    final expenseColumns = await _columns(db, 'recurring_expenses');
    if (expenseColumns.isNotEmpty) {
      await _addColumn(db, 'recurring_expenses', expenseColumns, 'name', 'TEXT');
      await _addColumn(db, 'recurring_expenses', expenseColumns, 'description', 'TEXT');
      await _addColumn(db, 'recurring_expenses', expenseColumns, 'price', 'REAL');
      await _addColumn(db, 'recurring_expenses', expenseColumns, 'everyXRecurrence', 'INTEGER');
      await _addColumn(db, 'recurring_expenses', expenseColumns, 'recurrence', 'INTEGER');
      await _addColumn(db, 'recurring_expenses', expenseColumns, 'firstPayment', 'INTEGER');
      await _addColumn(
        db,
        'recurring_expenses',
        expenseColumns,
        'currencyCode',
        "TEXT NOT NULL DEFAULT ''",
      );
      await _addColumn(
        db,
        'recurring_expenses',
        expenseColumns,
        'notifyForExpense',
        'INTEGER NOT NULL DEFAULT 1',
      );
      await _addColumn(
        db,
        'recurring_expenses',
        expenseColumns,
        'requireManualConfirmation',
        'INTEGER NOT NULL DEFAULT 0',
      );
      await _addColumn(db, 'recurring_expenses', expenseColumns, 'endDate', 'INTEGER');
      await _addColumn(db, 'recurring_expenses', expenseColumns, 'archivedDate', 'INTEGER');
      await _addColumn(
        db,
        'recurring_expenses',
        expenseColumns,
        'uuid',
        "TEXT NOT NULL DEFAULT ''",
      );
      await _addColumn(
        db,
        'recurring_expenses',
        expenseColumns,
        'modifiedAt',
        'INTEGER NOT NULL DEFAULT 0',
      );
      await _addColumn(
        db,
        'recurring_expenses',
        expenseColumns,
        'suspended',
        'INTEGER NOT NULL DEFAULT 0',
      );
      await _addColumn(db, 'recurring_expenses', expenseColumns, 'serviceId', 'TEXT');
      await _addColumn(
        db,
        'recurring_expenses',
        expenseColumns,
        'paymentMethod',
        "TEXT NOT NULL DEFAULT ''",
      );
      await _addColumn(db, 'recurring_expenses', expenseColumns, 'link', "TEXT NOT NULL DEFAULT ''");
      await _addColumn(
        db,
        'recurring_expenses',
        expenseColumns,
        'isOneTime',
        'INTEGER NOT NULL DEFAULT 0',
      );
      await _addColumn(
        db,
        'recurring_expenses',
        expenseColumns,
        'paymentTracking',
        'INTEGER NOT NULL DEFAULT 1',
      );
    }

    final tagColumns = await _columns(db, 'tags');
    if (tagColumns.isNotEmpty) {
      await _addColumn(db, 'tags', tagColumns, 'uuid', "TEXT NOT NULL DEFAULT ''");
      await _addColumn(db, 'tags', tagColumns, 'modifiedAt', 'INTEGER NOT NULL DEFAULT 0');
    }

    final paymentColumns = await _columns(db, 'payment_records');
    if (paymentColumns.isNotEmpty) {
      await _addColumn(
        db,
        'payment_records',
        paymentColumns,
        'markedAt',
        'INTEGER NOT NULL DEFAULT 0',
      );
    }

    final now = DateTime.now().millisecondsSinceEpoch;
    await db.execute(
      "UPDATE recurring_expenses SET uuid = lower(hex(randomblob(16))) "
      "WHERE uuid IS NULL OR uuid = ''",
    );
    // Patchwork builds could write duplicate UUIDs before the unique index
    // existed. Keep the lowest id per UUID and regenerate the rest so the
    // CREATE UNIQUE INDEX below cannot fail on legacy data.
    await db.execute(
      'UPDATE recurring_expenses SET uuid = lower(hex(randomblob(16))) '
      'WHERE id NOT IN (SELECT MIN(id) FROM recurring_expenses GROUP BY uuid)',
    );
    await db.execute(
      'UPDATE recurring_expenses SET modifiedAt = ? WHERE modifiedAt IS NULL OR modifiedAt = 0',
      [now],
    );
    await db.execute(
      "UPDATE tags SET uuid = lower(hex(randomblob(16))) WHERE uuid IS NULL OR uuid = ''",
    );
    await db.execute(
      'UPDATE tags SET uuid = lower(hex(randomblob(16))) '
      'WHERE id NOT IN (SELECT MIN(id) FROM tags GROUP BY uuid)',
    );
    await db.execute(
      'UPDATE tags SET modifiedAt = ? WHERE modifiedAt IS NULL OR modifiedAt = 0',
      [now],
    );
    await db.execute(
      'UPDATE payment_records SET markedAt = 0 WHERE markedAt IS NULL',
    );

    await _createIndex(
      db,
      'CREATE UNIQUE INDEX IF NOT EXISTS index_recurring_expenses_uuid '
      'ON recurring_expenses(uuid)',
    );
    await _createIndex(
      db,
      'CREATE UNIQUE INDEX IF NOT EXISTS index_tags_uuid ON tags(uuid)',
    );
    await _createIndex(
      db,
      'CREATE INDEX IF NOT EXISTS index_ExpenseTagCrossRef_tagId '
      'ON ExpenseTagCrossRef(tagId)',
    );
    await _createIndex(
      db,
      'CREATE INDEX IF NOT EXISTS index_ExpenseTagCrossRef_expenseId '
      'ON ExpenseTagCrossRef(expenseId)',
    );
    await _createIndex(
      db,
      'CREATE INDEX IF NOT EXISTS index_reminders_expenseId ON reminders(expenseId)',
    );
    await _createIndex(
      db,
      'CREATE INDEX IF NOT EXISTS index_payment_records_expenseId '
      'ON payment_records(expenseId)',
    );
  }

  Future<void> _createIndex(Database db, String statement) async {
    try {
      await db.execute(statement);
    } catch (error) {
      debugPrint('Non-fatal index creation failure: $error');
    }
  }

  Future<void> _addColumn(
    Database db,
    String table,
    Set<String> columns,
    String column,
    String definition,
  ) async {
    if (columns.contains(column)) return;
    await db.execute('ALTER TABLE `$table` ADD COLUMN `$column` $definition');
    columns.add(column);
  }

  @override
  Future<Expense?> getExpense(int id) async {
    for (final expense in _allExpenses) {
      if (expense.id == id) return expense;
    }
    return null;
  }

  Future<void> _reload() async {
    final db = _db;
    if (db == null) return;
    final expenseRows = await db.query('recurring_expenses', orderBy: 'name COLLATE NOCASE');
    final tagRows = await db.query('tags', orderBy: 'title COLLATE NOCASE');
    final crossRows = await db.query('ExpenseTagCrossRef');
    final reminderRows = await db.query('reminders', orderBy: 'daysBeforePayment ASC');
    final paymentRows = await db.query('payment_records', orderBy: 'paymentDate DESC');

    final tagById = <int, TagItem>{
      for (final row in tagRows) _int(row['id']): _tagFromRow(row),
    };
    final tagsByExpense = <int, List<TagItem>>{};
    for (final row in crossRows) {
      final expenseId = _int(row['expenseId']);
      final tag = tagById[_int(row['tagId'])];
      if (tag != null) tagsByExpense.putIfAbsent(expenseId, () => <TagItem>[]).add(tag);
    }
    final remindersByExpense = <int, List<ReminderItem>>{};
    for (final row in reminderRows) {
      final reminder = _reminderFromRow(row);
      remindersByExpense
          .putIfAbsent(reminder.expenseId, () => <ReminderItem>[])
          .add(reminder);
    }

    _tags = tagRows.map(_tagFromRow).toList(growable: false);
    _paymentRecords = paymentRows.map(_paymentFromRow).toList(growable: false);

    final loaded = <Expense>[];
    for (final row in expenseRows) {
      final raw = _expenseFromRow(
        row,
        tags: tagsByExpense[_int(row['id'])] ?? const <TagItem>[],
        reminders: remindersByExpense[_int(row['id'])] ?? const <ReminderItem>[],
      );
      final converted = _safeConvert(raw.rawMonthlyPrice, raw.currencyCode);
      loaded.add(raw.copyWith(monthlyPrice: converted));
    }
    loaded.sort((a, b) {
      final aNext = nextPaymentDate(a);
      final bNext = nextPaymentDate(b);
      if (aNext == null && bNext == null) {
        return a.name.toLowerCase().compareTo(b.name.toLowerCase());
      }
      if (aNext == null) return 1;
      if (bNext == null) return -1;
      final byDate = aNext.compareTo(bNext);
      if (byDate != 0) return byDate;
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
    _allExpenses = List<Expense>.unmodifiable(loaded);
  }

  Expense _expenseFromRow(
    Map<String, Object?> row, {
    required List<TagItem> tags,
    required List<ReminderItem> reminders,
  }) {
    return Expense(
      id: _int(row['id']),
      name: _string(row['name']),
      description: _string(row['description']),
      price: _double(row['price']),
      everyXRecurrence: _int(row['everyXRecurrence'], fallback: 1),
      recurrence: Recurrence.fromDb(_nullableInt(row['recurrence'])),
      firstPayment: _nullableInt(row['firstPayment']),
      currencyCode: _string(row['currencyCode']).isEmpty ? _defaultCurrency : _string(row['currencyCode']),
      notifyForExpense: _bool(row['notifyForExpense'], fallback: true),
      requireManualConfirmation: _bool(row['requireManualConfirmation']),
      endDate: _nullableInt(row['endDate']),
      archivedDate: _nullableInt(row['archivedDate']),
      suspended: _bool(row['suspended']),
      serviceId: _nullableString(row['serviceId']),
      tags: List<TagItem>.unmodifiable(tags),
      reminders: List<ReminderItem>.unmodifiable(reminders),
      uuid: _string(row['uuid']),
      modifiedAt: _int(row['modifiedAt']),
      paymentMethod: _string(row['paymentMethod']),
      link: _string(row['link']),
      isOneTime: _bool(row['isOneTime']),
      paymentTracking: _bool(row['paymentTracking'], fallback: true),
    );
  }

  TagItem _tagFromRow(Map<String, Object?> row) {
    return TagItem(
      id: _int(row['id']),
      title: _string(row['title']),
      color: _int(row['color'], fallback: 0xFF6750A4),
      uuid: _string(row['uuid']),
      modifiedAt: _int(row['modifiedAt']),
    );
  }

  ReminderItem _reminderFromRow(Map<String, Object?> row) {
    return ReminderItem(
      id: _int(row['id']),
      expenseId: _int(row['expenseId']),
      daysBeforePayment: _int(row['daysBeforePayment']),
      lastNotificationDate: _nullableInt(row['lastNotificationDate']),
    );
  }

  PaymentRecord _paymentFromRow(Map<String, Object?> row) {
    return PaymentRecord(
      id: _int(row['id']),
      expenseId: _int(row['expenseId']),
      paymentDate: _int(row['paymentDate']),
      markedAt: _int(row['markedAt']),
    );
  }

  @override
  Future<int> saveExpense(ExpenseDraft draft) {
    return _serialized(() async {
      final db = _requireDb();
      final now = DateTime.now().millisecondsSinceEpoch;
      late int expenseId;
      await db.transaction((txn) async {
        final values = <String, Object?>{
          'name': draft.name.trim(),
          'description': draft.description.trim(),
          'price': draft.price,
          'everyXRecurrence': draft.everyXRecurrence < 1 ? 1 : draft.everyXRecurrence,
          'recurrence': draft.recurrence.dbValue,
          'firstPayment': draft.firstPayment,
          'currencyCode': draft.currencyCode.toUpperCase(),
          'notifyForExpense': draft.notifyForExpense ? 1 : 0,
          'requireManualConfirmation': draft.requireManualConfirmation ? 1 : 0,
          'endDate': draft.endDate,
          'suspended': draft.suspended ? 1 : 0,
          'serviceId': draft.serviceId,
          'paymentMethod': draft.paymentMethod.trim(),
          'link': draft.link.trim(),
          'isOneTime': draft.isOneTime ? 1 : 0,
          'paymentTracking': draft.paymentTracking ? 1 : 0,
          'modifiedAt': now,
        };
        if (draft.id != null && draft.id! > 0) {
          expenseId = draft.id!;
          values['uuid'] = await _readUuid(txn, expenseId) ?? _newUuid();
          await txn.update(
            'recurring_expenses',
            values,
            where: 'id = ?',
            whereArgs: [expenseId],
          );
        } else {
          values['uuid'] = _newUuid();
          expenseId = await txn.insert('recurring_expenses', values);
        }

        await txn.delete('ExpenseTagCrossRef', where: 'expenseId = ?', whereArgs: [expenseId]);
        if (draft.tagIds.isNotEmpty) {
          final available = await txn.query('tags', columns: ['id']);
          final validIds = available.map((row) => _int(row['id'])).toSet();
          for (final tagId in draft.tagIds.toSet()) {
            if (!validIds.contains(tagId)) continue;
            await txn.insert(
              'ExpenseTagCrossRef',
              {'expenseId': expenseId, 'tagId': tagId},
              conflictAlgorithm: ConflictAlgorithm.ignore,
            );
          }
        }

        final oldRows = await txn.query(
          'reminders',
          columns: ['daysBeforePayment', 'lastNotificationDate'],
          where: 'expenseId = ?',
          whereArgs: [expenseId],
        );
        final oldNotification = <int, int?>{
          for (final row in oldRows)
            _int(row['daysBeforePayment']): _nullableInt(row['lastNotificationDate']),
        };
        await txn.delete('reminders', where: 'expenseId = ?', whereArgs: [expenseId]);
        if (draft.notifyForExpense) {
          final days = draft.reminderDays.where((day) => day >= 0).toSet().toList()..sort();
          for (final day in days) {
            await txn.insert('reminders', {
              'expenseId': expenseId,
              'daysBeforePayment': day,
              'lastNotificationDate': oldNotification[day],
            });
          }
        }
      });
      await _reload();
      notifyListeners();
      return expenseId;
    });
  }

  Future<String?> _readUuid(Transaction txn, int id) async {
    final rows = await txn.query(
      'recurring_expenses',
      columns: ['uuid'],
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    return rows.isEmpty ? null : _nullableString(rows.first['uuid']);
  }

  @override
  Future<void> archiveExpense(int id) {
    return _mutate((txn) async {
      await txn.update(
        'recurring_expenses',
        {'archivedDate': DateTime.now().millisecondsSinceEpoch,
          'modifiedAt': DateTime.now().millisecondsSinceEpoch},
        where: 'id = ?',
        whereArgs: [id],
      );
    });
  }

  @override
  Future<void> restoreExpense(int id) {
    return _mutate((txn) async {
      await txn.update(
        'recurring_expenses',
        {'archivedDate': null,
          'modifiedAt': DateTime.now().millisecondsSinceEpoch},
        where: 'id = ?',
        whereArgs: [id],
      );
    });
  }

  @override
  Future<void> setSuspended(int id, bool suspended) {
    return _mutate((txn) async {
      await txn.update(
        'recurring_expenses',
        {'suspended': suspended ? 1 : 0,
          'modifiedAt': DateTime.now().millisecondsSinceEpoch},
        where: 'id = ?',
        whereArgs: [id],
      );
    });
  }

  @override
  Future<void> deleteExpense(int id) {
    return _mutate((txn) async {
      final rows = await txn.query(
        'recurring_expenses',
        columns: ['uuid'],
        where: 'id = ?',
        whereArgs: [id],
        limit: 1,
      );
      final entryKey = rows.isEmpty ? '$id' : (_nullableString(rows.first['uuid']) ?? '$id');
      await txn.delete('ExpenseTagCrossRef', where: 'expenseId = ?', whereArgs: [id]);
      await txn.delete('reminders', where: 'expenseId = ?', whereArgs: [id]);
      await txn.delete('payment_records', where: 'expenseId = ?', whereArgs: [id]);
      await txn.delete('recurring_expenses', where: 'id = ?', whereArgs: [id]);
      await _recordDeletion(txn, 'expense', entryKey);
    });
  }

  @override
  Future<void> recordPayment(int expenseId, {int? paymentDate}) {
    return _mutate((txn) async {
      final millis = paymentDate ?? DateTime.now().millisecondsSinceEpoch;
      final local = DateTime.fromMillisecondsSinceEpoch(millis).toLocal();
      final day = DateTime(local.year, local.month, local.day);
      final start = day.millisecondsSinceEpoch;
      final end = advanceDate(day, Recurrence.daily, 1).millisecondsSinceEpoch;
      final existing = await txn.query(
        'payment_records',
        columns: ['id'],
        where: 'expenseId = ? AND paymentDate >= ? AND paymentDate < ?',
        whereArgs: [expenseId, start, end],
        limit: 1,
      );
      if (existing.isNotEmpty) return;
      await txn.insert('payment_records', {
        'expenseId': expenseId,
        'paymentDate': start,
        'markedAt': DateTime.now().millisecondsSinceEpoch,
      });
    });
  }

  @override
  Future<void> deletePaymentRecord(int recordId) {
    return _mutate((txn) async {
      await txn.delete('payment_records', where: 'id = ?', whereArgs: [recordId]);
    });
  }

  @override
  Future<int> saveTag(String title, int color, {int? id}) {
    return _serialized(() async {
      final db = _requireDb();
      final now = DateTime.now().millisecondsSinceEpoch;
      late int tagId;
      await db.transaction((txn) async {
        if (id != null && id > 0) {
          tagId = id;
          final rows = await txn.query(
            'tags',
            columns: ['uuid'],
            where: 'id = ?',
            whereArgs: [tagId],
            limit: 1,
          );
          final uuid = rows.isEmpty ? _newUuid() : (_nullableString(rows.first['uuid']) ?? _newUuid());
          await txn.update(
            'tags',
            {
              'title': title.trim(),
              'color': color,
              'uuid': uuid,
              'modifiedAt': now,
            },
            where: 'id = ?',
            whereArgs: [tagId],
          );
        } else {
          tagId = await txn.insert('tags', {
            'title': title.trim(),
            'color': color,
            'uuid': _newUuid(),
            'modifiedAt': now,
          });
        }
      });
      await _reload();
      notifyListeners();
      return tagId;
    });
  }

  @override
  Future<void> deleteTag(int id) {
    return _mutate((txn) async {
      final rows = await txn.query(
        'tags',
        columns: ['uuid'],
        where: 'id = ?',
        whereArgs: [id],
        limit: 1,
      );
      final entryKey = rows.isEmpty ? '$id' : (_nullableString(rows.first['uuid']) ?? '$id');
      await txn.delete('ExpenseTagCrossRef', where: 'tagId = ?', whereArgs: [id]);
      await txn.delete('tags', where: 'id = ?', whereArgs: [id]);
      await _recordDeletion(txn, 'tag', entryKey);
    });
  }

  @override
  Future<void> updatePrefs(Map<String, Object?> changes) async {
    final prefs = _sharedPrefs;
    if (prefs == null) return;
    for (final entry in changes.entries) {
      final key = '$_prefPrefix${entry.key}';
      final value = entry.value;
      if (value == null) {
        await prefs.remove(key);
      } else if (value is bool) {
        await prefs.setBool(key, value);
      } else if (value is int) {
        await prefs.setInt(key, value);
      } else if (value is double) {
        await prefs.setDouble(key, value);
      } else if (value is String) {
        await prefs.setString(key, value);
      } else if (value is List<String>) {
        await prefs.setStringList(key, value);
      } else if (value is List) {
        await prefs.setStringList(key, value.map((item) => item.toString()).toList());
      } else {
        await prefs.setString(key, value.toString());
      }
    }
    _readPreferences();
    await _reload();
    notifyListeners();
  }

  void _readPreferences() {
    final prefs = _sharedPrefs;
    if (prefs == null) return;
    final parsed = <String, Object?>{};
    for (final key in prefs.getKeys()) {
      if (key.startsWith(_prefPrefix)) {
        parsed[key.substring(_prefPrefix.length)] = prefs.get(key);
      }
    }
    _prefs = parsed;
    final stored = _prefs['default_currency'];
    _defaultCurrency =
        (stored is String && stored.trim().isNotEmpty)
            ? stored.toUpperCase()
            : CurrencyService.suggestedDefaultCurrency();
    if (!CurrencyService.instance.rates.containsKey(_defaultCurrency)) {
      _defaultCurrency = 'USD';
    }
  }

  @override
  double convert(double amount, String fromCurrency) {
    final currency = _currency;
    if (currency == null) return amount;
    return currency.convert(amount, fromCurrency, _defaultCurrency);
  }

  double _safeConvert(double amount, String fromCurrency) {
    try {
      return convert(amount, fromCurrency);
    } catch (_) {
      return amount;
    }
  }

  @override
  String formatMoney(double amount, {String? currencyCode, bool compact = false}) {
    final currency = _currency;
    if (currency == null) return amount.toStringAsFixed(2);
    return currency.format(
      amount,
      currencyCode: currencyCode ?? _defaultCurrency,
      compact: compact,
    );
  }

  @override
  double averageExpense(String period) {
    final monthly = expenses
        .where((expense) => !expense.suspended && expense.monthlyPrice > 0)
        .fold<double>(0, (sum, expense) => sum + expense.monthlyPrice);
    switch (period.toLowerCase()) {
      case 'weekly':
      case 'week':
        return monthly * 12 / 52;
      case 'yearly':
      case 'year':
        return monthly * 12;
      default:
        return monthly;
    }
  }

  @override
  Future<List<int>> exportBackupZip() async {
    return _serialized(() async {
      final db = _requireDb();
      // Merge WAL content into the main database so the exported file is
      // self-contained. We deliberately do not ship -wal/-shm sidecars.
      await db.rawQuery('PRAGMA wal_checkpoint(FULL)');
      final directory = await getDatabasesPath();
      final mainFile = File(p.join(directory, BackupCodec.databaseName));
      if (!await mainFile.exists()) {
        throw StateError('Database file is missing');
      }
      final main = Uint8List.fromList(await mainFile.readAsBytes());
      return BackupCodec.encode(main: main);
    });
  }

  @override
  Future<void> restoreBackupBytes(List<int> bytes) {
    return _serialized(() async {
      final payload = BackupCodec.decode(bytes);
      final directory = await getDatabasesPath();
      final target = File(p.join(directory, BackupCodec.databaseName));
      final rollback = File('${target.path}.restore-bak');
      final hadExisting = await target.exists();
      if (hadExisting) {
        // Make the rollback copy self-contained before closing the database.
        await _db?.rawQuery('PRAGMA wal_checkpoint(FULL)');
        await target.copy(rollback.path);
      }

      await _db?.close();
      _db = null;
      await _deleteSidecars(directory);
      try {
        await target.writeAsBytes(payload.main, flush: true);
        // Ignore any -wal/-shm entries from the archive: the main database
        // written above must be self-contained, and leftover sidecars from the
        // previous database would be inconsistent with it.
        _db = await _openDatabase();
        await _reload();
        if (await rollback.exists()) await rollback.delete();
        notifyListeners();
      } catch (error) {
        await _db?.close();
        _db = null;
        await _deleteSidecars(directory);
        if (hadExisting && await rollback.exists()) {
          await rollback.copy(target.path);
          await rollback.delete();
        } else if (!hadExisting && await target.exists()) {
          await target.delete();
        }
        _db = await _openDatabase();
        await _reload();
        notifyListeners();
        rethrow;
      }
    });
  }

  Future<void> _deleteSidecars(String directory) async {
    for (final suffix in const ['-wal', '-shm', '-journal']) {
      final file = File(p.join(directory, '${BackupCodec.databaseName}$suffix'));
      if (await file.exists()) await file.delete();
    }
  }

  Future<void> _recordDeletion(Transaction txn, String kind, String entryKey) async {
    await txn.insert(
      'sync_deletions',
      {
        'kind': kind,
        'entryKey': entryKey,
        'deletedAt': DateTime.now().millisecondsSinceEpoch,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> _mutate(Future<void> Function(Transaction txn) action) {
    return _serialized(() async {
      final db = _requireDb();
      await db.transaction((txn) => action(txn));
      await _reload();
      notifyListeners();
    });
  }

  Future<T> _serialized<T>(Future<T> Function() action) {
    final result = _writeQueue.then((_) => action());
    _writeQueue = result.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return result;
  }

  Database _requireDb() {
    final db = _db;
    if (db == null) throw StateError('ExpenseRepository is not initialized');
    return db;
  }

  static String _newUuid() {
    final random = Random.secure();
    final buffer = StringBuffer();
    for (var i = 0; i < 32; i++) {
      buffer.write(random.nextInt(16).toRadixString(16));
    }
    return buffer.toString();
  }

  static String _string(Object? value) => value?.toString() ?? '';

  static String? _nullableString(Object? value) {
    final text = value?.toString();
    return text == null || text.isEmpty ? null : text;
  }

  static int _int(Object? value, {int fallback = 0}) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse(value?.toString() ?? '') ?? fallback;
  }

  static int? _nullableInt(Object? value) {
    if (value == null) return null;
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse(value.toString());
  }

  static double _double(Object? value, {double fallback = 0}) {
    if (value is double) return value;
    if (value is num) return value.toDouble();
    return double.tryParse(value?.toString() ?? '') ?? fallback;
  }

  static bool _bool(Object? value, {bool fallback = false}) {
    if (value is bool) return value;
    if (value is num) return value != 0;
    final text = value?.toString().toLowerCase();
    if (text == 'true' || text == '1') return true;
    if (text == 'false' || text == '0') return false;
    return fallback;
  }

  @override
  void dispose() {
    _db?.close();
    _db = null;
    super.dispose();
  }
}

ExpenseRepository createExpenseRepository() => SqfliteExpenseRepository();
