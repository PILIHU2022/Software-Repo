import 'package:baidunetgo/core/api.dart';
import 'package:baidunetgo/core/core_host.dart';
import 'package:baidunetgo/core/models.dart';
import 'package:baidunetgo/core/store.dart';
import 'package:baidunetgo/design/pickers.dart';
import 'package:baidunetgo/design/tokens.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _PickerFakeApi extends ApiClient {
  _PickerFakeApi() : super(const CoreEndpoint(1, 'test-token'));

  static const Map<String, List<BngFile>> netdisk = {
    '/': [
      BngFile(name: 'Photos', path: '/Photos', isDir: true),
      BngFile(name: 'Docs', path: '/Docs', isDir: true),
      BngFile(name: 'readme.txt', path: '/readme.txt', isDir: false, size: 2048),
    ],
    '/Docs': [
      BngFile(name: 'Sub', path: '/Docs/Sub', isDir: true),
      BngFile(name: 'note.md', path: '/Docs/note.md', isDir: false, size: 128),
    ],
    '/Docs/Sub': [],
  };

  static const Map<String, LocalListing> local = {
    '/home/test': LocalListing(
      path: '/home/test',
      parent: '/home',
      dirs: [LocalDir(name: 'projects', path: '/home/test/projects')],
      files: [LocalDir(name: 'hello.txt', path: '/home/test/hello.txt')],
      places: [LocalDir(name: '主目录', path: '/home/test')],
    ),
    '/home/test/projects': LocalListing(
      path: '/home/test/projects',
      parent: '/home/test',
      dirs: [LocalDir(name: 'src', path: '/home/test/projects/src')],
      files: [],
    ),
    '/home': LocalListing(
      path: '/home',
      parent: '',
      dirs: [LocalDir(name: 'test', path: '/home/test')],
      files: [],
    ),
  };

  @override
  Future<List<BngFile>> list(
    String dir, {
    String by = 'name',
    bool desc = false,
  }) async {
    return netdisk[dir] ?? const [];
  }

  @override
  Future<LocalListing> localfs({
    String path = '',
    bool files = false,
  }) async {
    return local[path.isEmpty ? '/home/test' : path] ??
        const LocalListing(path: '/home/test');
  }
}

Future<void> _pumpPicker(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 350));
  await tester.pump();
}

Future<void> _openFromButton(
  WidgetTester tester, {
  required Size size,
  required Future<String?> Function(BuildContext context) open,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  bngTheme = BngTheme(
    BngColors.light(const Color(0xFF5B8DEF)),
    AppThemeMode.light,
  );
  await tester.pumpWidget(
    MaterialApp(
      theme: bngTheme.toThemeData(),
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => open(context),
            child: const Text('open'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await _pumpPicker(tester);
}

void main() {
  tearDown(() {
    PlatformBridge.debugIsAndroidOverride = null;
  });

  testWidgets('网盘目录选择器为大窗口，右上角「使用此文件夹」位置正确', (tester) async {
    final api = _PickerFakeApi();
    final store = AppStore(api: api);
    addTearDown(store.dispose);

    await _openFromButton(
      tester,
      size: const Size(1280, 900),
      open: (context) => showNetdiskDirPicker(context, store),
    );

    expect(find.text('使用此文件夹'), findsOneWidget);
    expect(find.text('选择此文件夹'), findsNothing);
    expect(find.text('readme.txt'), findsOneWidget);
    expect(find.text('Docs'), findsOneWidget);

    final windowSize = tester.getSize(
      find.byKey(const ValueKey('folder-picker-window')),
    );
    expect(windowSize.width, greaterThanOrEqualTo(960));
    expect(windowSize.height, greaterThanOrEqualTo(740));

    final buttonCenter = tester.getCenter(find.text('使用此文件夹'));
    final windowCenter = tester.getCenter(
      find.byKey(const ValueKey('folder-picker-window')),
    );
    final fileTop = tester.getTopLeft(find.text('readme.txt')).dy;
    expect(buttonCenter.dx, greaterThan(windowCenter.dx));
    expect(buttonCenter.dy, lessThan(windowCenter.dy));
    expect(buttonCenter.dy, lessThan(fileTop));

    await tester.tap(find.text('readme.txt'));
    await _pumpPicker(tester);
    expect(find.text('Docs'), findsOneWidget, reason: '点击文件不进入也不改变目录');

    await tester.tap(find.text('Docs'));
    await _pumpPicker(tester);
    expect(find.text('Sub'), findsOneWidget);
    expect(find.text('Photos'), findsNothing);
  });

  testWidgets('确认按钮确实把子目录路径交回调用方', (tester) async {
    final store = AppStore(api: _PickerFakeApi());
    addTearDown(store.dispose);
    String? confirmed;
    tester.view.physicalSize = const Size(1000, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    bngTheme = BngTheme(
      BngColors.light(const Color(0xFF5B8DEF)),
      AppThemeMode.light,
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: bngTheme.toThemeData(),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                confirmed = await showNetdiskDirPicker(context, store);
              },
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await _pumpPicker(tester);
    await tester.tap(find.text('Docs'));
    await _pumpPicker(tester);
    await tester.tap(find.text('使用此文件夹'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(confirmed, '/Docs');
    expect(find.text('使用此文件夹'), findsNothing);
  });

  testWidgets('筛选框按名称过滤当前目录的文件夹与文件', (tester) async {
    final store = AppStore(api: _PickerFakeApi());
    addTearDown(store.dispose);
    await _openFromButton(
      tester,
      size: const Size(1000, 800),
      open: (context) => showNetdiskDirPicker(context, store),
    );

    await tester.enterText(
      find.byKey(const ValueKey('folder-picker-filter')),
      'readme',
    );
    await tester.pump();
    expect(find.text('readme.txt'), findsOneWidget);
    expect(find.text('Docs'), findsNothing);
  });

  testWidgets('本机目录选择器默认直接打开大窗口并返回所选路径', (tester) async {
    PlatformBridge.debugIsAndroidOverride = false;
    final store = AppStore(api: _PickerFakeApi());
    addTearDown(store.dispose);
    String? confirmed;
    tester.view.physicalSize = const Size(1100, 820);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    bngTheme = BngTheme(
      BngColors.light(const Color(0xFF5B8DEF)),
      AppThemeMode.light,
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: bngTheme.toThemeData(),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                confirmed = await showLocalDirPicker(context, store);
              },
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await _pumpPicker(tester);

    expect(find.text('hello.txt'), findsOneWidget);
    expect(find.text('projects'), findsOneWidget);
    expect(find.text('使用此文件夹'), findsOneWidget);

    await tester.tap(find.text('projects'));
    await _pumpPicker(tester);
    expect(find.text('src'), findsOneWidget);

    await tester.tap(find.text('使用此文件夹'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(confirmed, '/home/test/projects');
  });

  testWidgets('窄屏 360×640 下网盘与本机选择器均无布局溢出', (tester) async {
    PlatformBridge.debugIsAndroidOverride = false;
    final store = AppStore(api: _PickerFakeApi());
    addTearDown(store.dispose);
    await _openFromButton(
      tester,
      size: const Size(360, 640),
      open: (context) => showNetdiskDirPicker(context, store),
    );
    expect(tester.takeException(), isNull);
    expect(find.text('使用此文件夹'), findsOneWidget);

    await tester.tap(find.byTooltip('关闭'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));

    await _openFromButton(
      tester,
      size: const Size(360, 640),
      open: (context) => showLocalDirPicker(context, store),
    );
    expect(tester.takeException(), isNull);
    expect(find.text('使用此文件夹'), findsOneWidget);
  });
}
