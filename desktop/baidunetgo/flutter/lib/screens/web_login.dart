/// 手机号登录：内嵌百度官方登录页，登录成功后自动读取 Cookie。
///
/// 百度账号的登录流程（短信验证码、滑块、设备验证）由官方页面自己处理，
/// 这里只负责在登录完成后从 WebView 的 Cookie 里取出 BDUSS 与 STOKEN 并
/// 保存会话，因此不需要在客户端复刻 passport 的登录协议。
library;

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/store.dart';
import '../design/tokens.dart';
import '../design/widgets.dart';

class WebLoginPage extends StatefulWidget {
  const WebLoginPage({super.key, required this.store});
  final AppStore store;

  @override
  State<WebLoginPage> createState() => _WebLoginPageState();
}

class _WebLoginPageState extends State<WebLoginPage> {
  static const MethodChannel _channel =
      MethodChannel('com.pengstem.baidunetgo/webview');

  String _url = '';
  bool _finishing = false;
  String _error = '';

  @override
  void initState() {
    super.initState();
    _channel.setMethodCallHandler(_onCall);
  }

  @override
  void dispose() {
    _channel.setMethodCallHandler(null);
    super.dispose();
  }

  Future<void> _onCall(MethodCall call) async {
    switch (call.method) {
      case 'url':
        if (mounted) setState(() => _url = (call.arguments as String?) ?? '');
      case 'loggedIn':
        final cookie = (call.arguments as String?) ?? '';
        if (cookie.isNotEmpty) {
          await _finish(cookie);
        }
    }
  }

  Future<void> _finish(String cookie) async {
    if (_finishing) return;
    _finishing = true;
    debugPrint('web login: got cookie, signing in');
    final ok = await widget.store.signInCookie(cookie);
    if (!mounted) return;
    if (ok) {
      Navigator.of(context).pop();
    } else {
      setState(() {
        _finishing = false;
        _error = '读取到 Cookie 但登录失败，请重新登录或改用扫码登录';
      });
    }
  }

  Future<void> _manualPick() async {
    try {
      final cookie = await _channel.invokeMethod<String>('cookies') ?? '';
      if (cookie.isEmpty) {
        setState(() => _error = '网页里还没有登录，先在上面完成登录');
        return;
      }
      if (!cookie.contains('BDUSS=')) {
        setState(() => _error = '还没拿到 BDUSS，请确认已登录百度网盘');
        return;
      }
      await _finish(cookie);
    } catch (e) {
      setState(() => _error = '读取 Cookie 失败：$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: c.background,
      appBar: AppBar(
        backgroundColor: c.surface,
        surfaceTintColor: Colors.transparent,
        foregroundColor: c.text,
        title: const Text('手机号登录', style: TextStyle(fontSize: 18)),
        actions: [
          IconButton(
            tooltip: '后退',
            icon: const Icon(Icons.arrow_back_rounded),
            onPressed: () async {
              try {
                await _channel.invokeMethod('back');
              } catch (_) {}
            },
          ),
          IconButton(
            tooltip: '刷新',
            icon: const Icon(Icons.refresh_rounded),
            onPressed: () async {
              try {
                await _channel.invokeMethod('reload');
              } catch (_) {}
            },
          ),
          IconButton(
            tooltip: '已登录，读取 Cookie',
            icon: const Icon(Icons.save_alt_rounded),
            onPressed: _manualPick,
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: Stack(
              children: [
                if (Platform.isAndroid)
                  const AndroidView(
                    viewType: 'bng/webview',
                    creationParamsCodec: StandardMessageCodec(),
                    creationParams: <String, Object>{},
                  )
                else
                  Center(
                    child: BngEmptyState(
                      icon: Icons.phone_android_rounded,
                      title: '手机号登录只在 Android 上可用',
                      subtitle: '桌面版请用扫码登录或 Cookie 登录',
                    ),
                  ),
                if (_finishing)
                  Container(
                    color: Colors.black.withValues(alpha: 0.45),
                    alignment: Alignment.center,
                    child: const BngLoading(label: '正在登录…'),
                  ),
              ],
            ),
          ),
          Container(
            width: double.infinity,
            color: c.surface,
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (_error.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Text(_error,
                        style: BngType.small.copyWith(color: c.danger)),
                  ),
                Text(
                  _url.isEmpty ? '正在打开百度登录页…' : _url,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: BngType.tiny.copyWith(color: c.muted),
                ),
                const SizedBox(height: 2),
                Text(
                  '用手机号 + 短信验证码或密码登录；登录成功后会自动保存会话 Cookie。',
                  style: BngType.tiny.copyWith(color: c.muted),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
