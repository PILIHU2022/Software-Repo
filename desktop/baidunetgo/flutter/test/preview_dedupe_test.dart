/// 同一文件连点两次只能打开一个预览：第一次请求还没回来时第二次直接返回；
/// 窗口关掉后（finally 清理）还能再次打开。
import 'dart:async';

import 'package:baidunetgo/core/api.dart';
import 'package:baidunetgo/core/core_host.dart';
import 'package:baidunetgo/core/models.dart';
import 'package:baidunetgo/core/store.dart';
import 'package:baidunetgo/design/tokens.dart';
import 'package:baidunetgo/screens/files.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeStore extends AppStore {
  final List<String> calls = [];
  final List<Completer<PreviewInfo?>> pending = [];

  @override
  Future<PreviewInfo?> preview(String path) {
    calls.add(path);
    final completer = Completer<PreviewInfo?>();
    pending.add(completer);
    return completer.future;
  }
}

class _ThrowingStore extends AppStore {
  int calls = 0;

  @override
  Future<PreviewInfo?> preview(String path) async {
    calls++;
    throw TimeoutException('后端超时');
  }
}

class _ProgressApi extends ApiClient {
  _ProgressApi() : super(const CoreEndpoint(1, 'test-token'));

  int progressCalls = 0;

  @override
  Future<PreviewProgress> previewProgress(String path) async {
    progressCalls++;
    return PreviewProgress(
      path: path,
      phase: 'fetching',
      done: 1000,
      total: 4000,
      speed: 1024,
      percent: 25,
    );
  }
}

class _ProgressStore extends AppStore {
  final apiFake = _ProgressApi();
  final previewCompleter = Completer<PreviewInfo?>();

  @override
  bool get hasApi => true;

  @override
  ApiClient get api => apiFake;

  @override
  Future<void> refreshUndo() async {}

  @override
  Future<PreviewInfo?> preview(String path) => previewCompleter.future;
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

void main() {
  setUp(() => PlatformBridge.debugIsAndroidOverride = true);
  tearDown(() => PlatformBridge.debugIsAndroidOverride = null);

  testWidgets('快速连点同一文件只发起一次预览，关闭后可再次打开', (tester) async {
    final store = _FakeStore()
      ..listing = const ListingState(
        dir: '/',
        files: [BngFile(name: 'a.txt', path: '/a.txt', isDir: false, size: 10)],
      );
    await tester.pumpWidget(wrap(store));
    await tester.pump();

    // 第一次点击让请求挂起，第二次点击必须被守卫挡住。
    await tester.tap(find.text('a.txt'));
    await tester.pump();
    await tester.tap(find.text('a.txt'));
    await tester.pump();
    expect(store.calls, ['/a.txt']);

    // 请求回来：只出现一个预览对话框。
    store.pending.single.complete(
      const PreviewInfo(kind: 'text', text: '预览内容'),
    );
    await tester.pumpAndSettle();
    expect(find.text('预览内容'), findsOneWidget);
    expect(find.byType(Dialog), findsOneWidget);

    // 关闭后守卫释放，可以再次预览。
    await tester.tap(find.byIcon(Icons.close_rounded));
    await tester.pumpAndSettle();
    expect(find.text('预览内容'), findsNothing);

    await tester.tap(find.text('a.txt'));
    await tester.pump();
    expect(store.calls, ['/a.txt', '/a.txt']);
    store.pending.last.complete(const PreviewInfo(kind: 'text', text: '第二次预览'));
    await tester.pumpAndSettle();
    expect(find.text('第二次预览'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.close_rounded));
    await tester.pumpAndSettle();
    store.dispose();
  });

  testWidgets('预览请求失败（返回 null）后仍可再次打开', (tester) async {
    final store = _FakeStore()
      ..listing = const ListingState(
        dir: '/',
        files: [BngFile(name: 'a.txt', path: '/a.txt', isDir: false, size: 10)],
      );
    await tester.pumpWidget(wrap(store));
    await tester.pump();

    await tester.tap(find.text('a.txt'));
    await tester.pump();
    store.pending.single.complete(null);
    await tester.pump();

    await tester.tap(find.text('a.txt'));
    await tester.pump();
    expect(store.calls.length, 2);
    store.pending.last.complete(null);
    await tester.pump();
    store.dispose();
  });

  testWidgets('打开预览期间在列表顶部显示获取进度横幅，返回后停止轮询', (tester) async {
    final store = _ProgressStore()
      ..listing = const ListingState(
        dir: '/',
        files: [BngFile(name: 'a.txt', path: '/a.txt', isDir: false, size: 10)],
      );
    await tester.pumpWidget(wrap(store));
    await tester.pump();

    await tester.tap(find.text('a.txt'));
    await tester.pump();
    // 请求还没回来：横幅立刻出现，随后显示后端进度。
    expect(find.text('正在打开预览'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump();
    expect(find.text('25%'), findsOneWidget);
    expect(find.text('已缓存 1000 B / 3.9 KB'), findsOneWidget);
    expect(find.text('下载速度 1.0 KB/s'), findsOneWidget);
    expect(store.apiFake.progressCalls, greaterThanOrEqualTo(1));

    store.previewCompleter.complete(
      const PreviewInfo(kind: 'text', text: '预览内容'),
    );
    await tester.pumpAndSettle();
    expect(find.text('正在打开预览'), findsNothing);
    expect(find.text('预览内容'), findsOneWidget);

    // 窗口出现后轮询已经停了。
    final calls = store.apiFake.progressCalls;
    await tester.pump(const Duration(seconds: 1));
    expect(store.apiFake.progressCalls, calls);

    await tester.tap(find.byIcon(Icons.close_rounded));
    await tester.pumpAndSettle();
    store.dispose();
  });

  testWidgets('预览请求抛非 ApiException（超时）时提示并释放守卫', (tester) async {
    final store = _ThrowingStore()
      ..listing = const ListingState(
        dir: '/',
        files: [BngFile(name: 'a.txt', path: '/a.txt', isDir: false, size: 10)],
      );
    await tester.pumpWidget(wrap(store));
    await tester.pump();

    await tester.tap(find.text('a.txt'));
    await tester.pump();
    expect(store.calls, 1);
    expect(
      store.toasts.any((t) => t.text.contains('预览失败')),
      isTrue,
      reason: '超时等非 ApiException 也要提示用户',
    );

    // 守卫已经释放：再点一次能重新发起请求。
    await tester.tap(find.text('a.txt'));
    await tester.pump();
    expect(store.calls, 2);
    store.dispose();
  });
}
