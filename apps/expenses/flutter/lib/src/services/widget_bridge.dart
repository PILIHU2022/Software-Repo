import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Bridge to native Android widget updates and post-restore app restart.
class WidgetBridge {
  static const MethodChannel _channel = MethodChannel('expenses_native');

  static Future<void> update({
    required String title,
    required String subtitle,
    String accent = '#00C9B7',
  }) async {
    if (defaultTargetPlatform != TargetPlatform.android) return;
    try {
      await _channel.invokeMethod<bool>('setWidgetData', {
        'title': title,
        'subtitle': subtitle,
        'accent': accent,
      });
    } catch (e) {
      debugPrint('WidgetBridge.update failed: $e');
    }
  }

  static Future<void> restartApp() async {
    if (defaultTargetPlatform != TargetPlatform.android) return;
    try {
      await _channel.invokeMethod<bool>('restartApp');
    } catch (e) {
      debugPrint('WidgetBridge.restartApp failed: $e');
    }
  }

  static Future<Color?> getDynamicSeedColor() async {
    if (defaultTargetPlatform != TargetPlatform.android) return null;
    try {
      final value = await _channel.invokeMethod<int>('getDynamicSeedColor');
      return value != null ? Color(value) : null;
    } catch (e) {
      debugPrint('WidgetBridge.getDynamicSeedColor failed: $e');
      return null;
    }
  }
}
