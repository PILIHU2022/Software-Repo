import 'package:baidunetgo/core/api.dart';
import 'package:baidunetgo/core/models.dart';
import 'package:baidunetgo/core/store.dart';
import 'package:baidunetgo/design/tokens.dart';
import 'package:baidunetgo/screens/files.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

AppStore makeStore() {
  final store = AppStore();
  store.listing = const ListingState(dir: '/', files: [
    BngFile(name: 'a.txt', path: '/a.txt', isDir: false, size: 10),
    BngFile(name: 'b.txt', path: '/b.txt', isDir: false, size: 20),
  ]);
  return store;
}

Widget wrap(AppStore store) {
  bngTheme = BngTheme(BngColors.dark(const Color(0xFF5B8DEF)), AppThemeMode.dark);
  return MaterialApp(
    theme: bngTheme.toThemeData(),
    home: Scaffold(body: FilesScreen(store: store)),
  );
}

Future<void> pressShortcut(
  WidgetTester tester,
  LogicalKeyboardKey key, {
  bool control = true,
  bool shift = false,
  bool alt = false,
}) async {
  final modifiers = <LogicalKeyboardKey>[
    if (control) LogicalKeyboardKey.controlLeft,
    if (shift) LogicalKeyboardKey.shiftLeft,
    if (alt) LogicalKeyboardKey.altLeft,
  ];
  for (final modifier in modifiers) {
    await tester.sendKeyDownEvent(modifier);
  }
  await tester.sendKeyEvent(key);
  for (final modifier in modifiers.reversed) {
    await tester.sendKeyUpEvent(modifier);
  }
  await tester.pump();
}

void main() {
  testWidgets('Ctrl+A 全选当前文件夹', (tester) async {
    final store = makeStore();
    await tester.pumpWidget(wrap(store));
    await tester.pump();
    await pressShortcut(tester, LogicalKeyboardKey.keyA);
    expect(store.selection.length, 2);
    store.dispose();
  });

  testWidgets('Ctrl+C / Ctrl+X 写入应用内文件剪贴板', (tester) async {
    final store = makeStore();
    store.setSelection({'/a.txt', '/b.txt'});
    await tester.pumpWidget(wrap(store));
    await tester.pump();

    await pressShortcut(tester, LogicalKeyboardKey.keyC);
    expect(store.clipboardPaths, ['/a.txt', '/b.txt']);
    expect(store.clipboardCut, isFalse);
    expect(store.toasts.last.text, contains('已复制'));

    await pressShortcut(tester, LogicalKeyboardKey.keyX);
    expect(store.clipboardPaths, ['/a.txt', '/b.txt']);
    expect(store.clipboardCut, isTrue);
    expect(store.toasts.last.text, contains('已剪切'));
    store.dispose();
  });

  testWidgets('Ctrl+Shift+C 把选中路径复制到系统剪贴板', (tester) async {
    String? copied;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied = (call.arguments as Map)['text'] as String?;
      }
      return null;
    });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null);
    });

    final store = makeStore();
    store.setSelection({'/a.txt', '/b.txt'});
    await tester.pumpWidget(wrap(store));
    await tester.pump();
    await pressShortcut(tester, LogicalKeyboardKey.keyC, shift: true);
    await tester.pump();
    expect(copied, '/a.txt\n/b.txt');
    expect(store.clipboardPaths, isEmpty, reason: '不应写入应用内文件剪贴板');
    store.dispose();
  });

  testWidgets('Ctrl+V 粘贴应用内剪贴板，Ctrl+Shift+V 优先打开剪贴板分享', (tester) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async => null);
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null);
    });

    var pasted = 0;
    final store = _RecordingStore(onPaste: () => pasted++);
    store.clipboardPaths = ['/a.txt'];
    store.clipboardCut = false;
    await tester.pumpWidget(wrap(store));
    await tester.pump();

    await pressShortcut(tester, LogicalKeyboardKey.keyV);
    expect(pasted, 1);

    await pressShortcut(tester, LogicalKeyboardKey.keyV, shift: true);
    expect(pasted, 1, reason: 'Ctrl+Shift+V 不能被普通粘贴抢先处理');
    store.dispose();
  });

  testWidgets('Ctrl+F 打开并聚焦搜索框，Esc 关闭后快捷键恢复', (tester) async {
    final store = makeStore();
    await tester.pumpWidget(wrap(store));
    await tester.pump();
    expect(find.byType(TextField), findsNothing);

    await pressShortcut(tester, LogicalKeyboardKey.keyF);
    await tester.pump();
    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.focusNode?.hasFocus, isTrue);

    // Esc 关闭搜索并把焦点还给文件页。
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(find.byType(TextField), findsNothing);
    store.setSelection({'/a.txt'});
    await pressShortcut(tester, LogicalKeyboardKey.keyC);
    expect(store.clipboardPaths, ['/a.txt']);
    store.dispose();
  });

  testWidgets('Ctrl+1 / Ctrl+2 切换列表与网格', (tester) async {
    final store = makeStore();
    await tester.pumpWidget(wrap(store));
    await tester.pump();

    await pressShortcut(tester, LogicalKeyboardKey.digit2);
    expect(store.gridView, isTrue);
    await pressShortcut(tester, LogicalKeyboardKey.digit1);
    expect(store.gridView, isFalse);
    store.dispose();
  });

  testWidgets('Ctrl+Shift+N 打开新建文件夹命名框', (tester) async {
    final store = makeStore();
    await tester.pumpWidget(wrap(store));
    await tester.pump();

    await pressShortcut(tester, LogicalKeyboardKey.keyN, shift: true);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('新建文件夹'), findsWidgets);
    await tester.tap(find.text('取消'));
    await tester.pump(const Duration(milliseconds: 300));
    store.dispose();
  });

  test('剪切到原文件夹保留剪贴板且不移动', () async {
    final api = _PasteApi();
    final store = AppStore(api: api);
    store.clipboardPaths = ['/代码/a.txt'];
    store.clipboardCut = true;
    await store.pasteClipboard('/代码');
    expect(api.moved, isEmpty);
    expect(store.clipboardPaths, ['/代码/a.txt']);
    expect(store.clipboardCut, isTrue);
    expect(store.toasts.last.text, contains('文件已在当前文件夹'));
    store.dispose();
  });

  test('不能把文件夹粘贴到它自己或子文件夹', () async {
    final api = _PasteApi();
    final store = AppStore(api: api);
    store.clipboardPaths = ['/代码'];
    store.clipboardCut = false;
    await store.pasteClipboard('/代码/备份');
    expect(api.copied, isEmpty);
    expect(store.clipboardPaths, ['/代码']);
    expect(store.toasts.last.text, contains('不能把「代码」放进它自己里面'));
    store.dispose();
  });

  test('剪切粘贴成功后清空剪贴板', () async {
    final api = _PasteApi();
    final store = AppStore(api: api);
    store.clipboardPaths = ['/a.txt', '/b.txt'];
    store.clipboardCut = true;
    await store.pasteClipboard('/代码');
    expect(api.moved, ['/a.txt', '/b.txt']);
    expect(store.clipboardPaths, isEmpty);
    expect(store.clipboardCut, isFalse);
    store.dispose();
  });

  test('同一目录复制不询问冲突并保留两者', () async {
    final api = _PasteApi();
    final store = AppStore(api: api);
    var asked = 0;
    store.conflictFn = (names) async {
      asked++;
      return 'skip';
    };
    store.conflictPolicy = 'skip';
    store.clipboardPaths = ['/代码/a.txt'];
    store.clipboardCut = false;
    await store.pasteClipboard('/代码');
    expect(asked, 0);
    expect(api.conflictQueries, isEmpty);
    expect(api.copied, ['/代码/a.txt']);
    expect(api.copyPolicies, ['rename']);
    expect(store.clipboardPaths, ['/代码/a.txt']);
    expect(store.clipboardCut, isFalse);
    store.dispose();
  });

  test('剪切粘贴跳过冲突项时只移除已移动项', () async {
    final api = _PasteApi()..conflictResult = const ['a.txt'];
    final store = AppStore(api: api);
    store.conflictFn = (names) async => 'skip';
    store.clipboardPaths = ['/代码/a.txt', '/代码/b.txt'];
    store.clipboardCut = true;
    await store.pasteClipboard('/目标');
    expect(api.conflictQueries, ['a.txt', 'b.txt']);
    expect(api.moved, ['/代码/b.txt']);
    expect(api.movePolicies, ['rename']);
    expect(store.clipboardPaths, ['/代码/a.txt']);
    expect(store.clipboardCut, isTrue);
    store.dispose();
  });

  test('冲突查询失败时按保留两者继续，不沿用跳过策略', () async {
    final api = _PasteApi()..conflictError = true;
    final store = AppStore(api: api);
    store.conflictPolicy = 'skip';
    store.clipboardPaths = ['/代码/a.txt'];
    store.clipboardCut = true;
    await store.pasteClipboard('/目标');
    expect(store.conflictPolicy, 'rename');
    expect(api.moved, ['/代码/a.txt']);
    expect(api.movePolicies, ['rename']);
    expect(store.clipboardPaths, isEmpty);
    store.dispose();
  });

  test('同目录复制与外部冲突分开处理', () async {
    final api = _PasteApi()..conflictResult = const ['b.txt'];
    final store = AppStore(api: api);
    store.conflictFn = (names) async => 'skip';
    store.clipboardPaths = ['/目标/a.txt', '/其他/b.txt'];
    store.clipboardCut = false;
    await store.pasteClipboard('/目标');
    expect(api.conflictQueries, ['b.txt']);
    expect(api.copied, ['/目标/a.txt', '/其他/b.txt']);
    expect(api.copyPolicies, ['rename', 'skip']);
    store.dispose();
  });

  test('操作繁忙时忽略粘贴', () async {
    final api = _PasteApi();
    final store = AppStore(api: api);
    store.operationBusy = true;
    store.clipboardPaths = ['/a.txt'];
    await store.pasteClipboard('/代码');
    expect(api.conflictQueries, isEmpty);
    expect(api.moved, isEmpty);
    expect(api.copied, isEmpty);
    store.dispose();
  });

  testWidgets('长按显示详细信息与操作', (tester) async {
    final store = makeStore();
    await tester.pumpWidget(wrap(store));
    await tester.pump();
    // 按住 0.5 秒进入框选待命，满 1 秒还没滑就直接弹详情菜单（不用松手）；
    // tester.longPress（500 ms）已经不够了。
    final gesture =
        await tester.startGesture(tester.getCenter(find.text('a.txt')));
    await tester.pump(const Duration(milliseconds: 600));
    // 0.5 秒只是"框选待命"，还没到菜单时间。
    expect(find.text('位置'), findsNothing);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('位置'), findsOneWidget);
    expect(find.text('/a.txt'), findsOneWidget);
    expect(find.text('大小'), findsOneWidget);
    expect(find.text('修改时间'), findsOneWidget);
    expect(find.text('预览'), findsOneWidget);
    expect(find.text('重命名'), findsOneWidget);
    expect(find.text('复制路径'), findsOneWidget);
    expect(find.text('删除'), findsOneWidget);
    // 松手不该重复弹一次。
    await gesture.up();
    await tester.pump();
    expect(find.text('位置'), findsOneWidget);
    store.dispose();
  });

  testWidgets('Ctrl+Z 触发撤销（无历史时给提示）', (tester) async {
    final store = makeStore();
    await tester.pumpWidget(wrap(store));
    await tester.pump();
    await pressShortcut(tester, LogicalKeyboardKey.keyZ);
    expect(store.toasts.any((t) => t.text.contains('撤销')), isTrue);
    store.dispose();
  });

  testWidgets('Esc 取消选择', (tester) async {
    final store = makeStore();
    store.setSelection({'/a.txt'});
    await tester.pumpWidget(wrap(store));
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(store.selection, isEmpty);
    store.dispose();
  });

  testWidgets('Backspace 与 Delete 一样打开删除确认', (tester) async {
    final store = makeStore();
    store.setSelection({'/a.txt'});
    await tester.pumpWidget(wrap(store));
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('移到回收站？'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pump(const Duration(milliseconds: 300));
    store.dispose();
  });

  testWidgets('列表空白处拖拽框选两行', (tester) async {
    final store = makeStore();
    await tester.pumpWidget(wrap(store));
    await tester.pump();
    // 从列表下方空白处往上拖，框住两行。
    final g = await tester.startGesture(const Offset(400, 520));
    await tester.pump(const Duration(milliseconds: 50));
    await g.moveTo(const Offset(400, 20));
    await tester.pump(const Duration(milliseconds: 50));
    await g.up();
    await tester.pump();
    expect(store.selection.length, greaterThanOrEqualTo(2));
    store.dispose();
  });
}

class _RecordingStore extends AppStore {
  _RecordingStore({required this.onPaste});
  final VoidCallback onPaste;

  @override
  Future<void> pasteClipboard(String dir) async {
    onPaste();
  }
}

class _PasteApi extends ApiClient {
  _PasteApi() : super(const CoreEndpoint(1, 'test'));

  final List<String> moved = [];
  final List<String> copied = [];
  final List<String> movePolicies = [];
  final List<String> copyPolicies = [];
  final List<String> conflictQueries = [];
  List<String> conflictResult = const [];
  bool conflictError = false;

  @override
  Future<List<String>> conflicts(String dir, List<String> names) async {
    if (conflictError) throw Exception('offline');
    conflictQueries.addAll(names);
    return conflictResult;
  }

  @override
  Future<void> move(
    List<String> paths,
    String dir, {
    String conflict = 'rename',
  }) async {
    moved.addAll(paths);
    movePolicies.add(conflict);
  }

  @override
  Future<void> copy(
    List<String> paths,
    String dir, {
    String conflict = 'rename',
  }) async {
    copied.addAll(paths);
    copyPolicies.add(conflict);
  }

  @override
  Future<List<BngFile>> list(
    String dir, {
    String by = 'name',
    bool desc = false,
  }) async =>
      const [];
}
