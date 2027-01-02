/// 登录页：粘贴 Cookie 或扫码。
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/store.dart';
import '../design/tokens.dart';
import '../design/widgets.dart';
import 'web_login.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key, required this.store});
  final AppStore store;

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(length: 3, vsync: this);
  final TextEditingController _cookie = TextEditingController();
  String _qrImage = '';
  String _qrState = '';
  bool _qrLoading = false;
  bool _signingIn = false;
  Timer? _poll;
  String _error = '';

  @override
  void dispose() {
    _poll?.cancel();
    _cookie.dispose();
    _tabs.dispose();
    super.dispose();
  }

  Future<void> _startQr() async {
    setState(() {
      _qrLoading = true;
      _error = '';
      _qrState = '';
    });
    final img = await widget.store.startQr();
    if (!mounted) return;
    setState(() {
      _qrLoading = false;
      _qrImage = img ?? '';
      if (img == null) _error = '获取二维码失败，请重试';
    });
    if (img != null) {
      _poll?.cancel();
      _poll = Timer.periodic(const Duration(seconds: 2), (_) => _pollQr());
    }
  }

  Future<void> _pollQr() async {
    final state = await widget.store.pollQr();
    if (!mounted) return;
    setState(() => _qrState = state);
    if (state == 'confirmed') {
      _poll?.cancel();
      _poll = null;
    } else if (state == 'expired') {
      _poll?.cancel();
      _poll = null;
      setState(() => _qrState = 'expired');
    } else if (state.startsWith('error:')) {
      _poll?.cancel();
      _poll = null;
      setState(() => _error = state.substring(6));
    }
  }

  Future<void> _signInCookie() async {
    final text = _cookie.text.trim();
    if (text.isEmpty) {
      setState(() => _error = '请先粘贴 Cookie 或 BDUSS');
      return;
    }
    setState(() {
      _signingIn = true;
      _error = '';
    });
    final ok = await widget.store.signInCookie(text);
    if (!mounted) return;
    setState(() {
      _signingIn = false;
      if (!ok) _error = '登录失败，请检查 Cookie 是否有效';
    });
  }

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text ?? '';
    if (text.isEmpty) return;
    _cookie.text = text;
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final status = widget.store.status;
    final wide = MediaQuery.of(context).size.width >= 900;
    final content = ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 520),
      child: BngCard(
        padding: const EdgeInsets.all(BngSpace.xl),
        radius: BngSpace.radiusXl,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Container(
                  width: 46,
                  height: 46,
                  decoration: BoxDecoration(
                    color: c.accent,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Icon(Icons.cloud_rounded, color: c.onAccent, size: 26),
                ),
                const SizedBox(width: BngSpace.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('登录百度网盘',
                          style: BngType.title.copyWith(color: c.text)),
                      Text(
                        status.fake ? '当前是假网盘演示模式' : '扫码或粘贴浏览器 Cookie',
                        style: BngType.small.copyWith(color: c.muted),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            if (status.error.isNotEmpty) ...[
              const SizedBox(height: BngSpace.md),
              _ErrorBanner(text: status.error),
            ],
            if (_error.isNotEmpty) ...[
              const SizedBox(height: BngSpace.md),
              _ErrorBanner(text: _error),
            ],
            const SizedBox(height: BngSpace.lg),
            TabBar(
              controller: _tabs,
              indicatorColor: Colors.transparent,
              dividerColor: Colors.transparent,
              indicatorSize: TabBarIndicatorSize.tab,
              indicator: BoxDecoration(
                color: c.accent.withValues(alpha: 0.16),
                borderRadius: BorderRadius.circular(BngSpace.radiusPill),
              ),
              labelColor: c.accent,
              unselectedLabelColor: c.muted,
              labelPadding: const EdgeInsets.symmetric(horizontal: 4),
              labelStyle: BngType.small.copyWith(fontWeight: FontWeight.w600),
              unselectedLabelStyle: BngType.small,
              tabs: const [
                Tab(text: '扫码'),
                Tab(text: '手机号'),
                Tab(text: 'Cookie'),
              ],
            ),
            const SizedBox(height: BngSpace.lg),
            SizedBox(
              height: 340,
              child: TabBarView(
                controller: _tabs,
                children: [_qrTab(), _phoneTab(), _cookieTab()],
              ),
            ),
            if (kDebugMode) ...[
              const SizedBox(height: BngSpace.sm),
              Center(
                child: BngButton('用假网盘演示（调试）',
                    filled: false,
                    icon: Icons.science_rounded,
                    onPressed: () => widget.store.signInFake()),
              ),
            ],
            const SizedBox(height: BngSpace.sm),
            Text(
              'Cookie 只保存在本机（session.enc，AES-GCM 加密），不会上传到任何服务器。',
              textAlign: TextAlign.center,
              style: BngType.tiny.copyWith(color: c.muted),
            ),
          ],
        ),
      ),
    );

    return Scaffold(
      backgroundColor: c.background,
      body: SafeArea(
        child: Stack(
          children: [
            if (wide)
              Row(
                children: [
                  Expanded(
                    child: Container(
                      color: c.surface,
                      child: Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.cloud_queue_rounded,
                                size: 110,
                                color: c.accent.withValues(alpha: 0.75)),
                            const SizedBox(height: 24),
                            Text('BaiduNetGo',
                                style: BngType.display.copyWith(color: c.text)),
                            const SizedBox(height: 8),
                            Text('百度网盘客户端 · Flutter 界面',
                                style: BngType.body.copyWith(color: c.muted)),
                          ],
                        ),
                      ),
                    ),
                  ),
                  Expanded(child: Center(child: content)),
                ],
              )
            else
              Center(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(BngSpace.lg),
                  child: content,
                ),
              ),
            ToastHost(store: widget.store),
          ],
        ),
      ),
    );
  }

  Widget _qrTab() {
    if (_qrLoading) return const BngLoading(label: '正在获取二维码…');
    if (_qrImage.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const BngEmptyState(
              icon: Icons.qr_code_2_rounded,
              title: '用百度网盘 App 扫码登录',
              subtitle: '二维码 3 分钟内有效',
            ),
            const SizedBox(height: BngSpace.lg),
            BngButton('获取二维码', icon: Icons.qr_code_rounded, onPressed: _startQr),
          ],
        ),
      );
    }
    final image = Image.memory(base64Decode(_qrImage), width: 220, height: 220);
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(BngSpace.radiusMd),
            ),
            child: image,
          ),
          const SizedBox(height: BngSpace.md),
          Text(
            switch (_qrState) {
              'scanned' => '已扫描，请在手机上确认登录',
              'confirmed' => '已确认，正在登录…',
              'expired' => '二维码已过期，请重新获取',
              _ => '请用百度网盘 App 扫一扫',
            },
            style: BngType.body.copyWith(
              color: _qrState == 'expired' ? c.warning : c.muted,
            ),
          ),
          const SizedBox(height: BngSpace.md),
          BngButton('刷新二维码',
              filled: false, icon: Icons.refresh_rounded, onPressed: _startQr),
        ],
      ),
    );
  }

  Widget _phoneTab() {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const BngEmptyState(
            icon: Icons.phone_iphone_rounded,
            title: '用手机号登录',
            subtitle: '在应用内打开百度官方登录页，\n支持手机号 + 短信验证码或密码，\n登录成功后自动读取并保存 Cookie。',
          ),
          const SizedBox(height: BngSpace.lg),
          BngButton(
            '打开百度登录页',
            icon: Icons.open_in_new_rounded,
            onPressed: () {
              Navigator.of(context).push(MaterialPageRoute<void>(
                builder: (_) => WebLoginPage(store: widget.store),
              ));
            },
          ),
        ],
      ),
    );
  }

  Widget _cookieTab() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          '在浏览器打开 pan.baidu.com 并登录，按 F12 打开开发者工具，'
          '在 Network 里任选一个请求，复制 Cookie 请求头（至少包含 BDUSS 与 STOKEN），粘贴到下面。',
          style: BngType.small.copyWith(color: c.muted),
        ),
        const SizedBox(height: BngSpace.md),
        Expanded(
          child: TextField(
            controller: _cookie,
            maxLines: null,
            expands: true,
            style: BngType.mono.copyWith(color: c.text),
            decoration: InputDecoration(
              hintText: 'BDUSS=…; STOKEN=…;',
              hintStyle: BngType.mono.copyWith(color: c.muted),
              filled: true,
              fillColor: c.surfaceHigh,
              contentPadding: const EdgeInsets.all(BngSpace.md),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(BngSpace.radiusMd),
                borderSide: BorderSide.none,
              ),
            ),
          ),
        ),
        const SizedBox(height: BngSpace.md),
        Row(
          children: [
            BngButton('粘贴', filled: false, icon: Icons.content_paste_rounded,
                onPressed: _paste),
            const Spacer(),
            BngButton('登录',
                icon: Icons.login_rounded,
                busy: _signingIn,
                onPressed: _signInCookie),
          ],
        ),
      ],
    );
  }
}

class _ErrorBanner extends StatelessWidget {
  const _ErrorBanner({required this.text});
  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(
          horizontal: BngSpace.md, vertical: BngSpace.sm),
      decoration: BoxDecoration(
        color: c.danger.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(BngSpace.radiusMd),
      ),
      child: Row(
        children: [
          Icon(Icons.error_outline_rounded, size: 18, color: c.danger),
          const SizedBox(width: BngSpace.sm),
          Expanded(
            child: Text(text, style: BngType.small.copyWith(color: c.danger)),
          ),
        ],
      ),
    );
  }
}
