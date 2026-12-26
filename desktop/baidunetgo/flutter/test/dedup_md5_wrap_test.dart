/// 查重页一组表头里的 MD5 在手机上不能挤歪、截断：
///
/// 用户反馈「手机端查重页面存在 MD5 展示错位」。旧实现把折叠箭头、「N 份相同内容
/// · 大小」、可省 chip 和 32 位 MD5 硬排在一个 Row 里（末尾再放 Spacer），430 dp
/// 的手机宽度根本放不下：Row 横向溢出（debug 下画黄条），MD5 被推出右边缘，只有
/// 前几位露在外面。现在表头第一行只留箭头 + 标题（可换行、最多两行，超出省略）+
/// 可省 chip，MD5 单独占一行，左边与标题对齐，等宽小字灰显，按字符换行显示完整，
/// 不再被裁掉。这里在 430、360 和桌面宽度下直接 pump 查重页，断言布局不溢出、
/// 32 位 MD5 完整可找到，并且 y 坐标在标题下面。
import 'package:baidunetgo/core/models.dart';
import 'package:baidunetgo/core/store.dart';
import 'package:baidunetgo/design/tokens.dart';
import 'package:baidunetgo/screens/dedup.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 一组三份同样的文件，32 位 MD5 用满（真实网盘的 MD5 就是这个长度）。
const String md5 = '0123456789abcdef0123456789abcdef';
const int size = 11400000;
const int reclaim = 22800000;

BngFile copyAt(int i) => BngFile(
  name: '报告 $i.pdf',
  path: '/文档/报告 $i.pdf',
  isDir: false,
  size: size,
  md5: md5,
  mtime: 1765521000,
  fsId: 100 + i,
);

/// 一份查重结果。`refreshDedup()` 在没有核心 API（测试里就是没有）时直接返回，
/// 所以界面会一直显示这里塞进去的组。
AppStore makeStore({
  int bytes = size,
  int freed = reclaim,
  int count = 3,
  String hash = md5,
  bool collapsed = false,
}) {
  final store = AppStore()
    ..booting = false
    ..status = CoreStatus(phase: CorePhase.ready, version: 'test');
  store.dedup = DedupStatus(
    scannedAt: '2026-12-12T10:00:00Z',
    files: count,
    reclaim: freed,
    groups: [
      DedupGroup(
        size: bytes,
        md5: hash,
        reclaim: freed,
        files: [for (var i = 0; i < count; i++) copyAt(i)],
      ),
    ],
  );
  // 折叠起来的组只画表头，副本行不建，所以「12345 份」这种长计数也能在测试里
  // 用满，而不用真的铺出上万行。
  if (collapsed) store.collapsedGroups.add('$bytes:$hash');
  return store;
}

/// 在 [size] 逻辑像素（dpr = 1，几何直接按 dp 算）下 pump 查重页。
Future<void> pumpAt(WidgetTester tester, AppStore store, Size size) async {
  bngTheme = BngTheme(
    BngColors.dark(const Color(0xFF5B8DEF)),
    AppThemeMode.dark,
  );
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: bngTheme.toThemeData(),
      home: Scaffold(body: DedupScreen(store: store)),
    ),
  );
  await tester.pump();
}

final Finder heading = find.textContaining('份相同内容');

/// 断言 MD5 落在标题下方、整串都在屏幕内，且不靠省略号截断。
void expectMd5BelowHeading(WidgetTester tester, Size size) {
  final md5Finder = find.text(md5);
  expect(md5Finder, findsOneWidget);
  expect(heading, findsOneWidget);

  final md5Top = tester.getTopLeft(md5Finder);
  final headingTop = tester.getTopLeft(heading);
  expect(md5Top.dy, greaterThan(headingTop.dy));

  // 整行都在屏幕宽度内（旧实现里它被推出右边缘）。
  final rect = tester.getRect(md5Finder);
  expect(rect.left, greaterThanOrEqualTo(0));
  expect(rect.right, lessThanOrEqualTo(size.width));

  // 完整显示而不是省略号：文本的 maxLines / overflow 都不裁剪，手机宽度下
  // 32 位等宽 MD5 最多折成两行。
  final text = tester.widget<Text>(md5Finder);
  expect(text.overflow, isNot(TextOverflow.ellipsis));
  expect(text.maxLines, isNull);
  final line = (text.style?.fontSize ?? 12) * (text.style?.height ?? 1.4);
  expect(rect.height, lessThanOrEqualTo(line * 2 + 2));
}

void main() {
  testWidgets('手机宽度 430：组表头的 MD5 换到标题下面且不溢出', (tester) async {
    final store = makeStore();
    addTearDown(store.dispose);
    await pumpAt(tester, store, const Size(430, 900));
    expect(tester.takeException(), isNull);
    expectMd5BelowHeading(tester, const Size(430, 900));
  });

  testWidgets('窄屏 360：组表头的 MD5 仍然完整、不溢出', (tester) async {
    final store = makeStore();
    addTearDown(store.dispose);
    await pumpAt(tester, store, const Size(360, 800));
    expect(tester.takeException(), isNull);
    expectMd5BelowHeading(tester, const Size(360, 800));
  });

  testWidgets('超长计数 / 容量（12345 份 · 1.2 TB）在手机上也不溢出', (tester) async {
    // 1.2 TB：size 和可省都给满，标题和 chip 都变长。
    const big = 1200000000000;
    final store =
        makeStore(bytes: big, freed: big * 2, count: 12345, collapsed: true);
    addTearDown(store.dispose);
    await pumpAt(tester, store, const Size(360, 800));
    expect(tester.takeException(), isNull);
    expect(heading, findsOneWidget);
    expectMd5BelowHeading(tester, const Size(360, 800));
  });

  testWidgets('桌面宽度 1200：页面照旧排版，不溢出', (tester) async {
    final store = makeStore();
    addTearDown(store.dispose);
    await pumpAt(tester, store, const Size(1200, 900));
    expect(tester.takeException(), isNull);
    expectMd5BelowHeading(tester, const Size(1200, 900));
  });
}
