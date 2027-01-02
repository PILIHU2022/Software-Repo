import 'package:baidunetgo/core/api.dart';
import 'package:baidunetgo/core/models.dart';
import 'package:baidunetgo/core/store.dart';
import 'package:baidunetgo/design/tokens.dart';
import 'package:baidunetgo/screens/gpg_keys.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _fingerprintA = '0123456789ABCDEF0123456789ABCDEF01234567';
const _fingerprintB = '89ABCDEF0123456789ABCDEF0123456789ABCDEF';

class _FakeApi extends ApiClient {
  _FakeApi() : super(const CoreEndpoint(1, 'test-token'));

  @override
  Future<BackupStatus> backupStatus() async => const BackupStatus();
}

class _FakeStore extends AppStore {
  _FakeStore(BackupStatus status) : super(api: _FakeApi()) {
    backup = status;
  }

  int refreshes = 0;
  String? selectedRef;
  String? labeledRef;
  String? nextLabel;
  String? trustedRef;
  bool? trustedValue;
  String? removedKind;
  String? removedRef;

  @override
  Future<void> refreshBackup() async {
    refreshes++;
  }

  @override
  Future<void> selectBackupSigner(String fingerprint) async {
    selectedRef = fingerprint;
  }

  @override
  Future<void> labelBackupKey(String fingerprint, String label) async {
    labeledRef = fingerprint;
    nextLabel = label;
  }

  @override
  Future<void> setBackupKeyTrusted(String fingerprint, bool trusted) async {
    trustedRef = fingerprint;
    trustedValue = trusted;
  }

  @override
  Future<void> removeBackupKey(String kind, String id) async {
    removedKind = kind;
    removedRef = id;
  }
}

Widget _wrap(AppStore store) {
  bngTheme = BngTheme(
    BngColors.dark(const Color(0xFF5B8DEF)),
    AppThemeMode.dark,
  );
  return MaterialApp(
    theme: bngTheme.toThemeData(),
    home: GpgKeysScreen(store: store),
  );
}

Future<void> _pumpScreen(
  WidgetTester tester,
  AppStore store, {
  Size size = const Size(1200, 1000),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(_wrap(store));
  await tester.pump();
}

void main() {
  test('BackupKey 解析用户名称、信任与选中字段', () {
    final key = BackupKey.fromJson({
      'id': 'ABCDEF12',
      'name': '张三',
      'email': 'zhang@example.com',
      'fingerprint': _fingerprintA,
      'label': '主力备份密钥',
      'trusted': false,
      'canSign': false,
      'selected': true,
    });

    expect(key.id, 'ABCDEF12');
    expect(key.fingerprint, _fingerprintA);
    expect(key.label, '主力备份密钥');
    expect(key.trusted, isFalse);
    expect(key.canSign, isFalse);
    expect(key.selected, isTrue);
    expect(key.displayName, '主力备份密钥');
  });

  test('BackupKey displayName 按 label/name/email/指纹/短 ID 回退', () {
    const withLabel = BackupKey(
      id: 'ABCDEF12',
      name: '张三',
      email: 'zhang@example.com',
      fingerprint: _fingerprintA,
      label: '  工作密钥  ',
    );
    expect(withLabel.displayName, '工作密钥');

    const withName = BackupKey(
      id: 'ABCDEF12',
      name: '张三',
      email: 'zhang@example.com',
      fingerprint: _fingerprintA,
    );
    expect(withName.label, '');
    expect(withName.trusted, isTrue);
    expect(withName.canSign, isTrue);
    expect(withName.selected, isFalse);
    expect(withName.displayName, '张三 <zhang@example.com>');

    const onlyEmail = BackupKey(email: 'zhang@example.com');
    expect(onlyEmail.displayName, 'zhang@example.com');

    const onlyFingerprint = BackupKey(fingerprint: _fingerprintA);
    expect(
      onlyFingerprint.displayName,
      _fingerprintA.substring(_fingerprintA.length - 8),
    );

    const onlyId = BackupKey(id: 'ABCDEF12');
    expect(onlyId.displayName, 'ABCDEF12');

    const fullUserIdName = BackupKey(
      id: 'ABCDEF12',
      name: '张三 <zhang@example.com>',
      email: 'zhang@example.com',
      fingerprint: _fingerprintA,
    );
    expect(fullUserIdName.displayName, '张三 <zhang@example.com>');
  });

  test('BackupStatus 解析 signers 列表', () {
    final status = BackupStatus.fromJson({
      'signers': [
        {
          'id': 'ABCDEF12',
          'name': '张三',
          'email': 'zhang@example.com',
          'fingerprint': _fingerprintA,
          'label': '主力密钥',
          'trusted': true,
          'canSign': true,
          'selected': true,
        },
        {
          'id': '12345678',
          'name': '李四',
          'fingerprint': _fingerprintB,
          'trusted': false,
          'canSign': false,
          'selected': false,
        },
      ],
      'signer': {
        'id': 'ABCDEF12',
        'name': '张三',
        'fingerprint': _fingerprintA,
        'label': '主力密钥',
        'selected': true,
      },
    });

    expect(status.signers, hasLength(2));
    expect(status.signers.first.displayName, '主力密钥');
    expect(status.signers.last.trusted, isFalse);
    expect(status.signers.last.canSign, isFalse);
    expect(status.signer?.fingerprint, _fingerprintA);
  });

  test('BackupStatus 无 signers 时回退到 signer', () {
    final status = BackupStatus.fromJson({
      'signer': {'id': 'ABCDEF12', 'name': '张三', 'fingerprint': _fingerprintA},
    });

    expect(status.signers, hasLength(1));
    expect(status.signers.single.fingerprint, _fingerprintA);
  });

  testWidgets('空状态引导导入或生成签名密钥', (tester) async {
    final store = _FakeStore(const BackupStatus());
    await _pumpScreen(tester, store);

    expect(find.text('GPG 密钥与签名'), findsOneWidget);
    expect(find.text('还没有导入 GPG 签名密钥'), findsOneWidget);
    expect(find.text('导入签名私钥'), findsWidgets);
    expect(find.text('生成签名密钥'), findsWidgets);
    expect(find.text('尚未选择签名密钥'), findsOneWidget);
    expect(store.refreshes, greaterThanOrEqualTo(1));

    store.dispose();
  });

  testWidgets('密钥卡片展示用户名称、完整指纹和状态操作', (tester) async {
    const selected = BackupKey(
      id: 'ABCDEF12',
      name: '张三',
      email: 'zhang@example.com',
      fingerprint: _fingerprintA,
      label: '主力密钥',
      selected: true,
    );
    const untrusted = BackupKey(
      id: '12345678',
      name: '李四',
      email: 'li@example.com',
      fingerprint: _fingerprintB,
      trusted: false,
      canSign: false,
    );
    final store = _FakeStore(
      const BackupStatus(signers: [selected, untrusted], signer: selected),
    );
    await _pumpScreen(tester, store);

    expect(find.text('主力密钥'), findsWidgets);
    expect(find.text('用户名称'), findsOneWidget);
    expect(find.text('当前签名'), findsOneWidget);
    expect(find.text('密钥自带 User ID：张三 <zhang@example.com>'), findsWidgets);
    expect(
      find.text('0123 4567 89AB CDEF 0123 4567 89AB CDEF 0123 4567'),
      findsWidgets,
    );
    expect(find.text('不信任'), findsWidgets);
    expect(find.text('不可签名'), findsOneWidget);
    expect(find.text('不信任的密钥不参与签名；设为当前签名密钥前请先恢复信任。'), findsOneWidget);
    expect(find.text('恢复信任'), findsOneWidget);

    final selectedCard = find.byKey(
      const ValueKey('gpg-key-card-$_fingerprintA'),
    );
    final untrustedCard = find.byKey(
      const ValueKey('gpg-key-card-$_fingerprintB'),
    );
    expect(selectedCard, findsOneWidget);
    expect(untrustedCard, findsOneWidget);
    final selectedRect = tester.getRect(selectedCard);
    final untrustedRect = tester.getRect(untrustedCard);
    expect(selectedRect.top, closeTo(untrustedRect.top, 1));
    expect(selectedRect.left, lessThan(untrustedRect.left));

    await tester.tap(find.text('设为签名密钥'));
    await tester.pump();
    expect(store.selectedRef, isNull, reason: '不信任或不可签名的密钥不能选择');

    await tester.tap(find.text('恢复信任'));
    await tester.pump();
    expect(store.trustedRef, _fingerprintB);
    expect(store.trustedValue, isTrue);

    store.dispose();
  });

  testWidgets('设置名称可清空以恢复密钥自带名称', (tester) async {
    const key = BackupKey(
      id: 'ABCDEF12',
      name: '张三',
      email: 'zhang@example.com',
      fingerprint: _fingerprintA,
      label: '旧名称',
    );
    final store = _FakeStore(const BackupStatus(signers: [key], signer: key));
    await _pumpScreen(tester, store);

    await tester.tap(find.text('设置名称').first);
    await tester.pumpAndSettle();
    expect(find.text('设置密钥名称'), findsOneWidget);
    final field = tester.widget<TextField>(
      find.byKey(const ValueKey('gpg-label-field')),
    );
    expect(field.controller?.text, '旧名称');

    await tester.enterText(find.byKey(const ValueKey('gpg-label-field')), '');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    expect(store.labeledRef, _fingerprintA);
    expect(store.nextLabel, '');

    store.dispose();
  });

  testWidgets('可信且可签名的密钥可切换为当前签名', (tester) async {
    const key = BackupKey(
      id: 'ABCDEF12',
      name: '张三',
      fingerprint: _fingerprintA,
    );
    final store = _FakeStore(const BackupStatus(signers: [key]));
    await _pumpScreen(tester, store);

    await tester.tap(find.text('设为签名密钥'));
    await tester.pump();

    expect(store.selectedRef, _fingerprintA);

    store.dispose();
  });

  testWidgets('删除确认后传完整指纹给后端', (tester) async {
    const key = BackupKey(
      id: 'ABCDEF12',
      name: '张三',
      fingerprint: _fingerprintA,
    );
    final store = _FakeStore(const BackupStatus(signers: [key], signer: key));
    await _pumpScreen(tester, store);

    await tester.tap(find.text('删除').first);
    await tester.pumpAndSettle();
    expect(find.text('删除这把签名密钥？'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, '删除'));
    await tester.pumpAndSettle();

    expect(store.removedKind, 'signer');
    expect(store.removedRef, _fingerprintA);

    store.dispose();
  });

  testWidgets('密钥自带完整 User ID 时不重复拼接邮箱', (tester) async {
    const key = BackupKey(
      id: 'ABCDEF12',
      name: 'ADB <adb@example.org>',
      email: 'adb@example.org',
      fingerprint: _fingerprintA,
    );
    final store = _FakeStore(const BackupStatus(signers: [key], signer: key));
    await _pumpScreen(tester, store);

    expect(find.text('密钥自带 User ID：ADB <adb@example.org>'), findsWidgets);
    expect(
      find.text('密钥自带 User ID：ADB <adb@example.org> <adb@example.org>'),
      findsNothing,
    );

    store.dispose();
  });
}
