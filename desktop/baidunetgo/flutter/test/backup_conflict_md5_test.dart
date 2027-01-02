/// 备份冲突对话框的 MD5 / 时间 / 换行：
///
/// - 两边完整 MD5 分行展示（本机 / 云端各一行，等宽字体），不再只显示前 8 位；
/// - 云端与本地 MD5 相同（且不是加密备份）的那一行有绿色「MD5 相同」徽标，顶部
///   说明为什么内容一致却仍列为冲突、可直接跳过；
/// - 加密备份的 remoteMd5 是云端 `.gpg` 密文的哈希，不能拿来和本机明文比，
///   所以即使两个字段恰好相等也不提示，改用一行小字说明密文不可比；
/// - 云端没给 MD5 时也写清楚无法判断；
/// - 大小 / 修改 / 创建时间分行显示，路径允许换行，按钮用 Wrap 在窄屏换行。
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
  bngTheme = BngTheme(
    BngColors.dark(const Color(0xFF5B8DEF)),
    AppThemeMode.dark,
  );
  return MaterialApp(
    theme: bngTheme.toThemeData(),
    home: MediaQuery(
      data: MediaQueryData(size: size),
      child: Scaffold(body: child),
    ),
  );
}

/// 让布局真的按 [size] 排：只包 MediaQuery 的话测试画面还是默认的 800×600，
/// 窄屏下的溢出就测不出来。
void useView(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
}

Future<void> pumpShell(WidgetTester tester, AppStore store) async {
  await tester.pumpWidget(
    wrap(
      ListenableBuilder(
        listenable: store,
        builder: (context, _) => AppShell(store: store),
      ),
    ),
  );
  await tester.pump();
}

/// 与 shell.dart 的 _conflictTimeText 同口径：RFC3339 → 本机 YYYY-MM-DD HH:MM。
String fmtTime(String iso) {
  final t = DateTime.parse(iso).toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${t.year}-${two(t.month)}-${two(t.day)} ${two(t.hour)}:${two(t.minute)}';
}

const localMod = '2026-01-01T10:00:00+08:00';
const remoteMod = '2026-01-02T11:30:00+08:00';
const localCreated = '2025-12-31T09:00:00+08:00';
const remoteCreated = '2025-12-30T08:00:00+08:00';
const localMd5 = 'ab12cd34deadbeefdeadbeefdeadbeef';
const remoteSameMd5 = 'AB12CD34DEADBEEFDEADBEEFDEADBEEF';
const remoteOtherMd5 = 'ffffffffffffffffffffffffffffffff';

void main() {
  testWidgets('MD5 相同的冲突显示完整校验和与相同原因，不同 / 缺失也区分清楚', (tester) async {
    useView(tester, const Size(430, 900));
    final store = makeStore()
      ..conflictRequest = const ConflictRequest(1, [
        BackupConflict(
          rel: '照片/IMG_001.jpg',
          localSize: 1234,
          remoteSize: 1234,
          localMod: localMod,
          remoteMod: remoteMod,
          localCreated: localCreated,
          remoteCreated: remoteCreated,
          localMd5: localMd5,
          // 后端给的小写，但比较不该区分大小写。
          remoteMd5: remoteSameMd5,
        ),
        BackupConflict(
          rel: '照片/IMG_002.jpg',
          localSize: 12,
          remoteSize: 34,
          localMd5: localMd5,
          remoteMd5: remoteOtherMd5,
        ),
        // 后端没算 MD5 的那条。
        BackupConflict(rel: '照片/IMG_003.jpg', localSize: 1, remoteSize: 1),
      ]);
    await pumpShell(tester, store);

    // 第一条有徽标；只有它和顶部说明出现「MD5 相同」的判定。
    expect(find.text('MD5 相同'), findsOneWidget);
    expect(find.textContaining('标着「MD5 相同」的与云端内容完全一致'), findsOneWidget);
    expect(
      find.textContaining('内容 MD5 相同：云端副本非本应用记录或元数据不同，可直接跳过'),
      findsOneWidget,
    );
    // 完整 MD5：本机两行（前两条共用），云端三条各不相同（第三条为空）。
    expect(find.text('本机 MD5：$localMd5'), findsNWidgets(2));
    expect(find.text('云端 MD5：$remoteSameMd5'), findsOneWidget);
    expect(find.text('云端 MD5：$remoteOtherMd5'), findsOneWidget);
    expect(find.text('云端 MD5：—'), findsOneWidget);
    expect(find.text('本机 MD5：—'), findsOneWidget);
    // 旧版只显示 8 位前缀的提示不再出现。
    expect(find.textContaining('MD5 相同（ab12cd34'), findsNothing);

    // 大小 / 修改 / 创建时间分行显示，且转成本机时间。
    final localSize = store.formatSize(1234);
    expect(
      find.text(
        '本机 $localSize · 修改 ${fmtTime(localMod)} · 创建 ${fmtTime(localCreated)}',
      ),
      findsOneWidget,
    );
    expect(
      find.text(
        '云端 $localSize · 修改 ${fmtTime(remoteMod)} · 创建 ${fmtTime(remoteCreated)}',
      ),
      findsOneWidget,
    );
    // 缺少 MD5 的那条明确说明无法比较；没给时间的显示 —。
    expect(find.text('云端没有提供 MD5，无法判断两份内容是否一致。'), findsOneWidget);
    expect(find.textContaining('本机 1 B · 修改 —'), findsOneWidget);

    // 按钮改名，旧文案不再有。
    expect(find.text('保存并继续上传'), findsOneWidget);
    expect(find.text('开始上传'), findsNothing);

    expect(tester.takeException(), isNull);
    // 430dp 宽下按钮 / 覆盖 / 跳过都完整落在屏幕内。
    for (final label in const ['取消（停止备份）', '保存并继续上传', '覆盖', '跳过']) {
      final finder = find.text(label);
      expect(finder, findsWidgets, reason: label);
      for (var i = 0; i < finder.evaluate().length; i++) {
        final rect = tester.getRect(finder.at(i));
        expect(rect.left, greaterThanOrEqualTo(0), reason: '$label[$i]');
        expect(rect.right, lessThanOrEqualTo(430), reason: '$label[$i]');
      }
    }
    store.dispose();
  });

  testWidgets('加密备份即使两个 MD5 相等也不提示相同，但说明密文不可比', (tester) async {
    useView(tester, const Size(430, 900));
    final store = makeStore()
      ..conflictRequest = const ConflictRequest(7, [
        BackupConflict(
          rel: '照片/IMG_004.jpg.gpg',
          localSize: 999,
          remoteSize: 999,
          localMod: localMod,
          remoteMod: remoteMod,
          localMd5: localMd5,
          remoteMd5: localMd5,
          encrypted: true,
        ),
      ]);
    await pumpShell(tester, store);

    expect(find.textContaining('MD5 相同'), findsNothing);
    expect(find.textContaining('标着「MD5 相同」的与云端内容完全一致'), findsNothing);
    // 两边完整 MD5 仍分行展示，方便对照（只是密文与本机明文不该相等）。
    expect(find.text('本机 MD5：$localMd5'), findsOneWidget);
    expect(find.text('云端 MD5：$localMd5'), findsOneWidget);
    expect(find.textContaining('加密备份：云端是 OpenPGP（.gpg）密文'), findsOneWidget);
    // 对话框本身照常显示，按钮仍是新文案。
    expect(find.text('备份冲突'), findsOneWidget);
    expect(find.text('保存并继续上传'), findsOneWidget);
    expect(tester.takeException(), isNull);
    store.dispose();
  });

  testWidgets('320dp 窄屏：长路径、完整 MD5、时间与按钮换行后不溢出', (tester) async {
    useView(tester, const Size(320, 720));
    const longRel =
        '相册/2026/旅行/这是一个非常非常长的文件夹名字用来测试窄屏换行/IMG_20260101_123456.heic';
    final store = makeStore()
      ..conflictRequest = const ConflictRequest(42, [
        BackupConflict(
          rel: longRel,
          localSize: 123456789,
          remoteSize: 987654321,
          localMod: localMod,
          remoteMod: remoteMod,
          localCreated: localCreated,
          remoteCreated: remoteCreated,
          localMd5: localMd5,
          remoteMd5: remoteSameMd5,
        ),
        BackupConflict(
          rel: '相册/2026/另一个非常长的文件名字用来测试窄屏换行以及多个行动按钮/VID_20260102_000000.mp4',
          localSize: 42,
          remoteSize: 84,
          localMod: '2026-01-03T01:02:00+08:00',
          remoteMod: '2026-01-04T03:04:00+08:00',
          localMd5: '11111111111111111111111111111111',
          remoteMd5: '22222222222222222222222222222222',
        ),
      ]);
    await pumpShell(tester, store);

    expect(tester.takeException(), isNull);
    expect(find.text('备份冲突'), findsOneWidget);
    expect(find.text('保存并继续上传'), findsOneWidget);
    expect(find.text('取消（停止备份）'), findsOneWidget);
    expect(find.text('MD5 相同'), findsOneWidget);
    expect(find.text('本机 MD5：$localMd5'), findsOneWidget);
    expect(find.text('云端 MD5：$remoteSameMd5'), findsOneWidget);
    expect(find.textContaining('IMG_20260101_123456.heic'), findsOneWidget);
    expect(find.textContaining('修改 ${fmtTime(localMod)}'), findsOneWidget);

    // 底部按钮与每行的覆盖 / 跳过都完整落在 320dp 屏幕内（不够宽时由 Wrap 换行）。
    for (final label in const ['取消（停止备份）', '保存并继续上传', '覆盖', '跳过']) {
      final finder = find.text(label);
      expect(finder, findsWidgets, reason: label);
      for (var i = 0; i < finder.evaluate().length; i++) {
        final rect = tester.getRect(finder.at(i));
        expect(rect.left, greaterThanOrEqualTo(0), reason: '$label[$i]');
        expect(rect.right, lessThanOrEqualTo(320), reason: '$label[$i]');
      }
    }
    store.dispose();
  });

  test('sameMd5 的判定忽略大小写、首尾空白、空哈希与加密', () {
    const same = BackupConflict(
      localMd5: 'AbCdEf0123456789',
      remoteMd5: 'abcdef0123456789',
    );
    expect(same.sameMd5, isTrue);
    expect(
      const BackupConflict(
        localMd5: ' ab12cd34 ',
        remoteMd5: 'AB12CD34',
      ).sameMd5,
      isTrue,
    );
    expect(
      const BackupConflict(localMd5: 'aa', remoteMd5: 'bb').sameMd5,
      isFalse,
    );
    expect(
      const BackupConflict(localMd5: 'aa', remoteMd5: '').sameMd5,
      isFalse,
    );
    expect(
      const BackupConflict(localMd5: 'aa', remoteMd5: '   ').sameMd5,
      isFalse,
    );
    expect(
      const BackupConflict(localMd5: 'aa', remoteMd5: 'aa').sameMd5,
      isTrue,
    );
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
      'localMod': localMod,
      'remoteMod': remoteMod,
      'localCreated': localCreated,
      'remoteCreated': remoteCreated,
      'localMd5': 'ab12cd34',
      'remoteMd5': 'ab12cd34',
    });
    expect(fromJson.localMd5, 'ab12cd34');
    expect(fromJson.remoteMd5, 'ab12cd34');
    expect(fromJson.localMod, localMod);
    expect(fromJson.remoteMod, remoteMod);
    expect(fromJson.localCreated, localCreated);
    expect(fromJson.remoteCreated, remoteCreated);
    expect(fromJson.encrypted, isFalse);
    expect(fromJson.sameMd5, isTrue);
  });
}
