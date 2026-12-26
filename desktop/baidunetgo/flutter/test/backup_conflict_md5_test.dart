/// 备份冲突对话框的 MD5 提示：
///
/// - 云端与本地 MD5 相同（且不是加密备份）的那一行多一条绿色提示；
/// - 至少一条相同时，顶部说明文字补一句「覆盖与跳过结果一样」；
/// - 加密备份的 remoteMd5 是云端 `.gpg` 密文的哈希，不能拿来和本机明文比，
///   所以即使两个字段恰好相等也不提示；
/// - 主按钮现在叫「保存并继续上传」。
import 'package:baidunetgo/core/models.dart';
import 'package:baidunetgo/core/store.dart';
import 'package:baidunetgo/design/shell.dart';
import 'package:baidunetgo/design/tokens.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

AppStore makeStore() {
  final store = AppStore()
    ..booting = false
    ..status = CoreStatus(phase: CorePhase.ready, version: 'test');
  return store;
}

Widget wrap(Widget child, {Size size = const Size(430, 900)}) {
  bngTheme = BngTheme(BngColors.dark(const Color(0xFF5B8DEF)), AppThemeMode.dark);
  return MaterialApp(
    theme: bngTheme.toThemeData(),
    home: MediaQuery(
      data: MediaQueryData(size: size),
      child: Scaffold(body: child),
    ),
  );
}

/// 让布局真的按 430×900 排：只包 MediaQuery 的话测试画面还是默认的 800×600，
/// 手机宽度下的溢出就测不出来。
void usePhoneView(WidgetTester tester) {
  tester.view.physicalSize = const Size(430, 900);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
}

void main() {
  testWidgets('MD5 相同的冲突多一行绿色提示，不同的不提示', (tester) async {
    usePhoneView(tester);
    final store = makeStore()
      ..conflictRequest = const ConflictRequest(1, [
        BackupConflict(
          rel: '照片/IMG_001.jpg',
          localSize: 1234,
          remoteSize: 1234,
          localMd5: 'ab12cd34deadbeefdeadbeefdeadbeef',
          // 后端给的小写，但比较不该区分大小写。
          remoteMd5: 'AB12CD34DEADBEEFDEADBEEFDEADBEEF',
        ),
        BackupConflict(
          rel: '照片/IMG_002.jpg',
          localSize: 12,
          remoteSize: 34,
          localMd5: 'ab12cd34deadbeefdeadbeefdeadbeef',
          remoteMd5: 'ffffffffffffffffffffffffffffffff',
        ),
        // 后端没算 MD5 的那条：不提示。
        BackupConflict(rel: '照片/IMG_003.jpg', localSize: 1, remoteSize: 1),
      ]);
    await tester.pumpWidget(wrap(
      ListenableBuilder(
        listenable: store,
        builder: (context, _) => AppShell(store: store),
      ),
    ));
    await tester.pump();

    // 只有第一条（且带前 8 位哈希）出现提示，第二条、第三条都没有。
    expect(find.textContaining('MD5 相同（ab12cd34'), findsOneWidget);
    expect(find.textContaining('MD5 相同（'), findsOneWidget);
    // 顶部说明补的那句只在有相同项时出现。
    expect(find.textContaining('标着「MD5 相同」的与云端内容完全一致'), findsOneWidget);
    // 按钮改名，旧文案不再有。
    expect(find.text('保存并继续上传'), findsOneWidget);
    expect(find.text('开始上传'), findsNothing);
    // 430dp 宽下不能有 RenderFlex 溢出之类的异常，提示也不能把「覆盖/跳过」
    // 分段挤出屏幕：提示文字整体落在分段左边。
    expect(tester.takeException(), isNull);
    final hintRect = tester.getRect(find.textContaining('MD5 相同（ab12cd34'));
    final skipRect = tester.getRect(find.text('跳过').first);
    expect(hintRect.right, lessThanOrEqualTo(skipRect.left));
    expect(skipRect.right, lessThanOrEqualTo(430));
    store.dispose();
  });

  testWidgets('加密备份即使两个 MD5 相等也不提示', (tester) async {
    usePhoneView(tester);
    final store = makeStore()
      ..conflictRequest = const ConflictRequest(7, [
        BackupConflict(
          rel: '照片/IMG_004.jpg.gpg',
          localSize: 999,
          remoteSize: 999,
          localMd5: 'ab12cd34deadbeefdeadbeefdeadbeef',
          remoteMd5: 'ab12cd34deadbeefdeadbeefdeadbeef',
          encrypted: true,
        ),
      ]);
    await tester.pumpWidget(wrap(
      ListenableBuilder(
        listenable: store,
        builder: (context, _) => AppShell(store: store),
      ),
    ));
    await tester.pump();

    expect(find.textContaining('MD5 相同'), findsNothing);
    expect(find.textContaining('标着「MD5 相同」的与云端内容完全一致'), findsNothing);
    // 对话框本身照常显示，按钮仍是新文案。
    expect(find.text('备份冲突'), findsOneWidget);
    expect(find.text('保存并继续上传'), findsOneWidget);
    expect(tester.takeException(), isNull);
    store.dispose();
  });

  test('sameMd5 的判定忽略大小写、空哈希与加密', () {
    const same = BackupConflict(
      localMd5: 'AbCdEf0123456789',
      remoteMd5: 'abcdef0123456789',
    );
    expect(same.sameMd5, isTrue);
    expect(
      const BackupConflict(localMd5: 'aa', remoteMd5: 'bb').sameMd5,
      isFalse,
    );
    expect(
      const BackupConflict(localMd5: 'aa', remoteMd5: '').sameMd5,
      isFalse,
    );
    expect(const BackupConflict(localMd5: 'aa', remoteMd5: 'aa').sameMd5, isTrue);
    expect(
      const BackupConflict(
        localMd5: 'aa',
        remoteMd5: 'aa',
        encrypted: true,
      ).sameMd5,
      isFalse,
    );
    final fromJson = BackupConflict.fromJson(const {
      'rel': 'a.jpg',
      'localMd5': 'ab12cd34',
      'remoteMd5': 'ab12cd34',
    });
    expect(fromJson.localMd5, 'ab12cd34');
    expect(fromJson.remoteMd5, 'ab12cd34');
    expect(fromJson.encrypted, isFalse);
    expect(fromJson.sameMd5, isTrue);
  });
}
