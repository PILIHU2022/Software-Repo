import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

/// One currency row from the bundled `currencies.json`.
class CurrencyInfo {
  const CurrencyInfo({
    required this.code,
    required this.name,
    required this.symbol,
    required this.symbolNative,
    required this.decimalDigits,
  });

  final String code;
  final String name;
  final String symbol;
  final String symbolNative;
  final int decimalDigits;
}

/// Offline currency metadata and USD-based exchange rates bundled with the app.
///
/// `exchange_rates.json` stores units of a currency per one USD, so a
/// conversion is `amount / rate[from] * rate[to]`.
class CurrencyService {
  CurrencyService._({
    required this.currencies,
    required this.rates,
    required this.lastUpdated,
  });

  final Map<String, CurrencyInfo> currencies;
  final Map<String, double> rates;
  final String lastUpdated;

  static CurrencyService? _instance;

  static CurrencyService get instance {
    final current = _instance;
    if (current == null) {
      throw StateError('CurrencyService.load() must complete before use');
    }
    return current;
  }

  static Future<CurrencyService> load({AssetBundle? bundle}) async {
    final current = _instance;
    if (current != null) return current;
    final assets = bundle ?? rootBundle;
    final currenciesText = await assets.loadString('assets/data/currencies.json');
    final ratesText = await assets.loadString('assets/data/exchange_rates.json');
    final service = fromJsonText(currenciesText, ratesText);
    _instance = service;
    return service;
  }

  /// Visible for tests and for importing a downloaded rate bundle later.
  static CurrencyService fromJsonText(String currenciesText, String ratesText) {
    final currenciesRaw = jsonDecode(currenciesText);
    final ratesRaw = jsonDecode(ratesText);
    final currencies = <String, CurrencyInfo>{};
    if (currenciesRaw is Map) {
      final data = currenciesRaw['data'];
      if (data is Map) {
        data.forEach((key, value) {
          if (value is Map) {
            final code = (value['code'] as String?) ?? key.toString();
            currencies[code] = CurrencyInfo(
              code: code,
              name: (value['name'] as String?) ?? code,
              symbol: (value['symbol'] as String?) ?? code,
              symbolNative: (value['symbol_native'] as String?) ?? '',
              decimalDigits: (value['decimal_digits'] as num?)?.toInt() ?? 2,
            );
          }
        });
      }
    }

    final rates = <String, double>{};
    var updated = '';
    if (ratesRaw is Map) {
      final data = ratesRaw['data'];
      if (data is Map) {
        data.forEach((key, value) {
          if (value is Map && value['value'] is num) {
            rates[key.toString()] = (value['value'] as num).toDouble();
          } else if (value is num) {
            rates[key.toString()] = value.toDouble();
          }
        });
      }
      final meta = ratesRaw['meta'];
      if (meta is Map) updated = (meta['last_updated_at'] as String?) ?? '';
    }
    rates.putIfAbsent('USD', () => 1.0);
    return CurrencyService._(currencies: currencies, rates: rates, lastUpdated: updated);
  }

  static String suggestedDefaultCurrency() {
    try {
      final locale = Platform.localeName.toLowerCase();
      if (locale.startsWith('zh')) return 'CNY';
      if (locale.startsWith('ja')) return 'JPY';
      if (locale.startsWith('ko')) return 'KRW';
      if (locale.startsWith('de') || locale.startsWith('fr') || locale.startsWith('es') ||
          locale.startsWith('it') || locale.startsWith('nl') || locale.startsWith('pt')) {
        return 'EUR';
      }
      if (locale.startsWith('en_gb')) return 'GBP';
    } catch (_) {
      // Platform.localeName is unavailable on a few embedders; USD is a safe default.
    }
    return 'USD';
  }

  double convert(double amount, String from, String to) {
    if (from == to || amount == 0) return amount;
    final fromRate = rates[from.toUpperCase()];
    final toRate = rates[to.toUpperCase()];
    if (fromRate == null || toRate == null || fromRate == 0) return amount;
    return amount / fromRate * toRate;
  }

  CurrencyInfo? info(String code) => currencies[code.toUpperCase()];

  String symbol(String code) {
    final upper = code.toUpperCase();
    final currency = currencies[upper];
    if (currency != null && currency.symbolNative.trim().isNotEmpty) {
      return currency.symbolNative;
    }
    if (currency != null && currency.symbol.trim().isNotEmpty) return currency.symbol;
    return _fallbackSymbols[upper] ?? upper;
  }

  int decimalDigits(String code) => currencies[code.toUpperCase()]?.decimalDigits ?? 2;

  String format(
    double amount, {
    required String currencyCode,
    bool compact = false,
  }) {
    final code = currencyCode.toUpperCase();
    final digits = decimalDigits(code);
    if (compact && amount.abs() >= 10000) {
      return NumberFormat.compactCurrency(
        locale: 'en_US',
        name: code,
        symbol: symbol(code),
        decimalDigits: 1,
      ).format(amount);
    }
    return NumberFormat.currency(
      locale: 'en_US',
      name: code,
      symbol: symbol(code),
      decimalDigits: digits,
    ).format(amount);
  }

  static const _fallbackSymbols = <String, String>{
    'USD': r'$',
    'EUR': '€',
    'GBP': '£',
    'CNY': '¥',
    'JPY': '¥',
    'KRW': '₩',
    'INR': '₹',
    'RUB': '₽',
    'BRL': r'R$',
    'CAD': r'C$',
    'AUD': r'A$',
  };
}
