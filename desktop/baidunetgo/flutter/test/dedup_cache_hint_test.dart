import 'package:baidunetgo/core/models.dart';
import 'package:baidunetgo/core/store.dart';
import 'package:baidunetgo/design/tokens.dart';
import 'package:baidunetgo/screens/dedup.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

BngFile _copy(int i) => BngFile(
  name: '报告 $i.pdf',
  path: '/文档/报告 $i.pdf',
  isDir: false,
  size: 10,
  md5: 'aa',
  mtime: 1765521000 + i,
  fsId: 100 + i,
);

AppStore _store({required bool cached}) {
  final store = AppStore()
    ..booting = false
    ..status = CoreStatus(phase: CorePhase.ready, version: 'test');
  store.dedup = DedupStatus(
    cached: cached,
    scannedAt: '2026-12-12T10:00:00Z',
    files: 2,
    reclaim: 10,
    groups: [
      DedupGroup(
        size: 10,
        md5: 'aa',
        reclaim: 10,
        files: [_copy(0), _copy(1)],
      ),
    ],
  );
  return store;
}

Future<void> _pump(WidgetTester tester, AppStore store) async {
  bngTheme = BngTheme(
    BngColors.dark(const Color(0xFF5B8DEF)),
    AppThemeMode.dark,
  );
  tester.view.physicalSize = const Size(1000, 900);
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

void main() {
  testWidgets('缓存命中时右上角提示当前使用缓存，刷新按钮为手动刷新', (tester) async {
    await _pump(tester, _store(cached: true));

    expect(find.text('当前使用缓存'), findsOneWidget);
    expect(find.text('手动刷新'), findsOneWidget);
    expect(find.text('重新扫描'), findsNothing);
  });

  testWidgets('新扫描的结果不显示缓存提示', (tester) async {
    await _pump(tester, _store(cached: false));

    expect(find.text('当前使用缓存'), findsNothing);
    expect(find.text('重新扫描'), findsOneWidget);
    expect(find.text('手动刷新'), findsNothing);
  });
}
