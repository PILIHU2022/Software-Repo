/// 搜索状态行：本地缓存/建缓存/搜索中/失败、过期提示、刷新索引按钮，
/// 以及"结果太多"的页脚和搜索中的加载提示。
import 'package:baidunetgo/core/models.dart';
import 'package:baidunetgo/core/store.dart';
import 'package:baidunetgo/design/tokens.dart';
import 'package:baidunetgo/design/widgets.dart';
import 'package:baidunetgo/screens/files.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeStore extends AppStore {
  int refreshCalls = 0;

  @override
  Future<void> refreshIndex() async {
    refreshCalls++;
  }
}

Widget wrap(AppStore store) {
  bngTheme = BngTheme(
    BngColors.dark(const Color(0xFF5B8DEF)),
    AppThemeMode.dark,
  );
  return MaterialApp(
    theme: bngTheme.toThemeData(),
    home: Scaffold(body: FilesScreen(store: store)),
  );
}

String statusText(WidgetTester tester) => tester
    .widget<Text>(find.byKey(const ValueKey('search-cache-status')))
    .data!;

void main() {
  testWidgets('缓存命中显示已缓存文件数，并可刷新索引（命中区 >= 40dp）', (tester) async {
    final store = _FakeStore()
      ..listing = const ListingState(dir: '/', files: [])
      ..searchQuery = '照片'
      ..searchSource = 'cache'
      ..indexedFiles = 42;
    await tester.pumpWidget(wrap(store));
    await tester.pump();

    expect(find.text('本地缓存 · 已缓存 42 个文件'), findsOneWidget);
    expect(statusText(tester), '本地缓存 · 已缓存 42 个文件');

    final target = tester.getSize(find.byTooltip('刷新本地索引'));
    expect(target.width, greaterThanOrEqualTo(40));
    expect(target.height, greaterThanOrEqualTo(40));

    await tester.tap(find.byTooltip('刷新本地索引'));
    await tester.pump();
    expect(store.refreshCalls, 1);
    store.dispose();
  });

  testWidgets('缓存可能过期时追加「可能不是最新」', (tester) async {
    final store = _FakeStore()
      ..listing = const ListingState(dir: '/', files: [])
      ..searchQuery = '照片'
      ..searchSource = 'cache'
      ..indexedFiles = 7
      ..searchStale = true;
    await tester.pumpWidget(wrap(store));
    await tester.pump();

    expect(statusText(tester), '本地缓存 · 已缓存 7 个文件 · 可能不是最新');
    store.dispose();
  });

  testWidgets('正在建缓存时显示提示，刷新按钮仍可点（可恢复卡住的索引）', (tester) async {
    final store = _FakeStore()
      ..listing = const ListingState(dir: '/', files: [])
      ..searchQuery = '照片'
      ..searchSource = 'netdisk'
      ..searchIndexing = true;
    await tester.pumpWidget(wrap(store));
    await tester.pump();

    expect(statusText(tester), '正在建立本地目录缓存…');
    expect(find.byTooltip('刷新本地索引'), findsOneWidget);
    final target = tester.getSize(find.byTooltip('刷新本地索引'));
    expect(target.height, greaterThanOrEqualTo(40));

    await tester.tap(find.byTooltip('刷新本地索引'));
    await tester.pump();
    expect(store.refreshCalls, 1, reason: '建索引卡住时要能靠这个按钮重新触发');
    store.dispose();
  });

  testWidgets('搜索失败时状态行显示「搜索失败」', (tester) async {
    final store = _FakeStore()
      ..listing = const ListingState(dir: '/', files: [])
      ..searchQuery = '照片'
      ..searchFailed = true;
    await tester.pumpWidget(wrap(store));
    await tester.pump();

    expect(statusText(tester), '搜索失败');
    // 空结果区也不再说"没有找到"，而是失败提示。
    expect(find.byType(BngEmptyState), findsOneWidget);
    expect(find.text('搜索失败'), findsWidgets);
    store.dispose();
  });

  testWidgets('缓存结果仍在重建索引时同时显示两个状态', (tester) async {
    final store = _FakeStore()
      ..listing = const ListingState(dir: '/', files: [])
      ..searchQuery = '照片'
      ..searchSource = 'cache'
      ..indexedFiles = 7
      ..searchIndexing = true;
    await tester.pumpWidget(wrap(store));
    await tester.pump();

    expect(statusText(tester), '本地缓存 · 已缓存 7 个文件 · 正在建立本地目录缓存…');
    await tester.tap(find.byTooltip('刷新本地索引'));
    await tester.pump();
    expect(store.refreshCalls, 1);
    store.dispose();
  });

  testWidgets('搜索中显示加载提示而不是「没有找到」', (tester) async {
    final store = _FakeStore()
      ..listing = const ListingState(dir: '/', files: [])
      ..searchQuery = '照片'
      ..searching = true;
    await tester.pumpWidget(wrap(store));
    await tester.pump();

    expect(statusText(tester), '正在搜索…');
    expect(find.byType(BngLoading), findsOneWidget);
    expect(find.textContaining('没有找到'), findsNothing);
    store.dispose();
  });

  testWidgets('结果被截断时列表底部显示提示', (tester) async {
    final store = _FakeStore()
      ..listing = const ListingState(dir: '/', files: [])
      ..searchQuery = '照片'
      ..searchMore = true
      ..searchResults = const [
        BngFile(name: 'a.jpg', path: '/a.jpg', isDir: false, size: 10),
      ];
    await tester.pumpWidget(wrap(store));
    await tester.pump();

    expect(find.text('结果太多，只列出了一部分'), findsOneWidget);
    expect(find.text('a.jpg'), findsOneWidget);
    store.dispose();
  });

  testWidgets('没有搜索词时不显示缓存状态行', (tester) async {
    final store = _FakeStore()
      ..listing = const ListingState(dir: '/', files: []);
    await tester.pumpWidget(wrap(store));
    await tester.pump();
    expect(find.byKey(const ValueKey('search-cache-status')), findsNothing);
    store.dispose();
  });
}
