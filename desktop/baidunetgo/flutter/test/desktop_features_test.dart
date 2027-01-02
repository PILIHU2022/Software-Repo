/// 桌面端迁移功能的回归测试：
/// - 搜索结果类型筛选（对齐 Android `SearchFileType`）；
/// - 在当前目录新建文本文件（临时文件上传 + 同名保护）；
/// - 文件页搜索结果类型条、传输页宽屏概览、设置页自动优化传输卡片。
import 'dart:io';

import 'package:baidunetgo/core/api.dart';
import 'package:baidunetgo/core/models.dart';
import 'package:baidunetgo/core/store.dart';
import 'package:baidunetgo/design/tokens.dart';
import 'package:baidunetgo/screens/files.dart';
import 'package:baidunetgo/screens/settings.dart';
import 'package:baidunetgo/screens/transfers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

BngFile _file(String name, {bool dir = false}) =>
    BngFile(name: name, path: '/$name', isDir: dir);

Widget _wrap(Widget child, {Size size = const Size(1000, 800)}) {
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

class _CreateTextApi extends ApiClient {
  _CreateTextApi() : super(const CoreEndpoint(1, 'test'));

  final List<String> uploadDirs = [];
  final List<String> uploadConflicts = [];
  final List<String> uploadNames = [];
  final List<String> uploadContents = [];
  String? _lastLocal;
  String _lastUploadName = '';
  int _lastSize = 0;

  @override
  Future<TransferState> upload(
    List<String> locals,
    String dir, {
    String conflict = 'rename',
  }) async {
    final local = locals.single;
    _lastLocal = local;
    _lastUploadName = local.split(RegExp(r'[/\\]')).last;
    final file = File(local);
    uploadContents.add(await file.readAsString());
    _lastSize = await file.length();
    uploadDirs.add(dir);
    uploadConflicts.add(conflict);
    uploadNames.add(_lastUploadName);
    return const TransferState();
  }

  @override
  Future<TransferState> transfers() async {
    final local = _lastLocal;
    if (local == null) return const TransferState();
    return TransferState(
      tasks: [
        TransferTask(
          id: 1,
          kind: 'upload',
          state: 'done',
          name: _lastUploadName,
          local: local,
          size: _lastSize,
          done: _lastSize,
        ),
      ],
    );
  }

  @override
  Future<List<BngFile>> list(
    String dir, {
    String by = 'name',
    bool desc = false,
  }) async => [
    BngFile(
      name: _lastUploadName,
      path: '${dir == '/' ? '' : dir}/$_lastUploadName',
      isDir: false,
      size: _lastSize,
    ),
  ];
}

class _TuneApi extends ApiClient {
  _TuneApi() : super(const CoreEndpoint(1, 'test'));

  @override
  Future<dynamic> get(
    String path, {
    Map<String, String>? query,
    Duration timeout = const Duration(seconds: 60),
  }) async {
    if (path != '/api/tune') throw StateError('unexpected GET $path');
    return <String, dynamic>{
      'running': false,
      'stage': '',
      'error': '',
      'auto': true,
      'measured': true,
      'config': <String, dynamic>{
        'threads': 6,
        'parallel': 2,
        'upload': 2,
        'block': 4 << 20,
        'ahead': 2,
        'hosts': const ['fast.example', 'backup.example'],
      },
      'best_host': 'fast.example',
      'speed': 8 * 1024 * 1024,
      'record': <String, dynamic>{
        'result': <String, dynamic>{
          'at': '2027-01-01T10:00:00+08:00',
        },
      },
    };
  }
}

class _SettingsTestStore extends AppStore {
  _SettingsTestStore() {
    status = const CoreStatus(phase: CorePhase.ready, version: 'test');
  }

  final List<Map<String, dynamic>> patches = [];

  @override
  Future<void> patchSettings(Map<String, dynamic> values) async {
    patches.add(values);
    var next = settings;
    values.forEach((key, value) => next = next.withValue(key, value));
    settings = next;
    notifyListeners();
  }
}

void main() {
  test('搜索结果类型按 Android 规则匹配（含 3gp / ape / bz2）', () {
    final folder = _file('相册', dir: true);
    final document = _file('报告.PDF');
    final image = _file('封面.JPG');
    final video = _file('片段.3gp');
    final audio = _file('采样.ape');
    final archive = _file('备份.bz2');
    final plain = _file('README');

    expect(matchesSearchType(folder, 'all'), isTrue);
    expect(matchesSearchType(folder, 'folder'), isTrue);
    expect(matchesSearchType(folder, 'document'), isFalse);
    expect(matchesSearchType(folder, 'image'), isFalse);

    expect(matchesSearchType(document, 'document'), isTrue);
    expect(matchesSearchType(document, 'image'), isFalse);
    expect(matchesSearchType(image, 'image'), isTrue);
    expect(matchesSearchType(image, 'document'), isFalse);
    expect(matchesSearchType(video, 'video'), isTrue);
    expect(matchesSearchType(audio, 'audio'), isTrue);
    expect(matchesSearchType(archive, 'archive'), isTrue);

    for (final type in const [
      'folder',
      'document',
      'image',
      'video',
      'audio',
      'archive',
    ]) {
      expect(matchesSearchType(plain, type), isFalse, reason: type);
    }
  });

  test('filterFilesBySearchType 保留顺序且全部类型原样返回', () {
    final files = [
      _file('目录', dir: true),
      _file('b.pdf'),
      _file('a.jpg'),
      _file('c.jpg'),
    ];
    final all = filterFilesBySearchType(files, 'all');
    expect(all.map((f) => f.name), ['目录', 'b.pdf', 'a.jpg', 'c.jpg']);
    expect(
      filterFilesBySearchType(files, 'image').map((f) => f.name),
      ['a.jpg', 'c.jpg'],
    );
    expect(
      filterFilesBySearchType(files, 'folder').map((f) => f.name),
      ['目录'],
    );
  });

  test('新建文本文件写临时文件、上传到当前目录并拒绝同名覆盖', () async {
    final api = _CreateTextApi();
    final store = AppStore(api: api);
    store.listing = ListingState(
      dir: '/文档',
      files: const [BngFile(name: '已有.txt', path: '/文档/已有.txt', isDir: false)],
    );

    final created = await store.createTextFileInCurrentDir(
      ' 草稿.txt ',
      '第一行\n第二行',
    );
    expect(created, isTrue);
    expect(api.uploadDirs, ['/文档']);
    expect(api.uploadConflicts, ['rename']);
    expect(api.uploadNames, ['草稿.txt']);
    expect(api.uploadContents, ['第一行\n第二行']);
    expect(store.listing.files.single.name, '草稿.txt');
    expect(store.toasts.last.text, '已创建 草稿.txt');

    final duplicate = await store.createTextFileInCurrentDir('草稿.txt', 'x');
    expect(duplicate, isFalse);
    expect(api.uploadNames, ['草稿.txt']);
    expect(store.toasts.last.text, contains('同名文件'));

    final invalid = await store.createTextFileInCurrentDir('a/b.txt', 'x');
    expect(invalid, isFalse);
    expect(store.toasts.last.text, contains('文件名无效'));
    store.dispose();
  });

  testWidgets('宽屏文件页搜索后显示类型筛选并可恢复全部结果', (tester) async {
    tester.view.physicalSize = const Size(1000, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final store = AppStore();
    addTearDown(store.dispose);
    store.listing = ListingState(
      dir: '/',
      files: [_file('方案.pdf'), _file('封面.jpg'), _file('资料', dir: true)],
    );
    await tester.pumpWidget(
      _wrap(
        ListenableBuilder(
          listenable: store,
          builder: (context, _) => FilesScreen(store: store),
        ),
      ),
    );
    await tester.pump();

    await tester.tap(find.byTooltip('搜索'));
    await tester.pump();
    store
      ..searchQuery = '方案'
      ..searchResults = const [
        BngFile(name: '方案.pdf', path: '/方案.pdf', isDir: false, size: 1),
        BngFile(name: '封面.jpg', path: '/封面.jpg', isDir: false, size: 1),
        BngFile(name: '资料', path: '/资料', isDir: true, size: 0),
      ];
    store.notifyListeners();
    await tester.pump();

    expect(find.byKey(const ValueKey('search-type-all')), findsOneWidget);
    expect(find.byKey(const ValueKey('search-type-image')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('search-type-image')));
    await tester.pump();
    expect(find.text('封面.jpg'), findsOneWidget);
    expect(find.text('方案.pdf'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('search-type-audio')));
    await tester.pump();
    expect(find.text('没有符合条件的音频'), findsOneWidget);
    await tester.tap(find.text('显示全部类型'));
    await tester.pump();
    expect(find.text('方案.pdf'), findsOneWidget);
    expect(find.text('封面.jpg'), findsOneWidget);
  });

  testWidgets('宽屏传输页显示桌面概览仪表盘', (tester) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final store = AppStore();
    addTearDown(store.dispose);
    store.transfers = const TransferState(
      down: 1,
      up: 1,
      queued: 2,
      downSpeed: 8 * 1024 * 1024,
      upSpeed: 512 * 1024,
      threads: 8,
      uploadConns: 4,
      parallelDown: 3,
      parallelUp: 1,
    );
    await tester.pumpWidget(
      _wrap(TransfersScreen(store: store), size: const Size(1200, 800)),
    );
    await tester.pump();

    expect(find.text('下行速率'), findsOneWidget);
    expect(find.text('上行速率'), findsOneWidget);
    expect(find.text('队列概览'), findsOneWidget);
    expect(find.text('并发策略'), findsOneWidget);
    expect(find.text('8.0 MB/s'), findsOneWidget);
    expect(find.text('512 KB/s'), findsOneWidget);
    expect(find.text('下载 8 连接 × 3 个'), findsOneWidget);
    expect(find.text('上传 4 连接 × 1 个'), findsOneWidget);
  });

  testWidgets('设置页自动优化卡片读取 /api/tune 并展示生效参数', (tester) async {
    tester.view.physicalSize = const Size(1000, 2200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final api = _TuneApi();
    final store = AppStore(api: api)
      ..status = const CoreStatus(phase: CorePhase.ready, version: 'test');
    addTearDown(store.dispose);
    await tester.pumpWidget(
      _wrap(
        SettingsScreen(store: store),
        size: const Size(1000, 2200),
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(find.text('自动优化传输'), findsOneWidget);
    expect(find.textContaining('最快节点 fast.example'), findsOneWidget);
    expect(find.textContaining('请求块 4.0 MB'), findsOneWidget);
    expect(
      find.text('下载线路：fast.example → backup.example'),
      findsOneWidget,
    );
    expect(find.byType(Switch), findsNothing);
  });

  testWidgets('设置页自动优化开关写入 auto_tune 且不使用系统 Switch', (tester) async {
    tester.view.physicalSize = const Size(1000, 2200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final store = _SettingsTestStore();
    addTearDown(store.dispose);
    await tester.pumpWidget(
      _wrap(
        ListenableBuilder(
          listenable: store,
          builder: (context, _) => SettingsScreen(store: store),
        ),
        size: const Size(1000, 2200),
      ),
    );
    await tester.pump();

    expect(find.text('自动优化传输'), findsOneWidget);
    expect(find.byType(Switch), findsNothing);
    final toggle = find.byKey(const ValueKey('auto-tune-switch'));
    expect(toggle, findsOneWidget);

    await tester.tap(toggle);
    await tester.pump();
    expect(store.patches.last, {'auto_tune': true});
    expect(store.settings.raw['auto_tune'], isTrue);

    await tester.tap(find.byKey(const ValueKey('auto-tune-switch')));
    await tester.pump();
    expect(store.patches.last, {'auto_tune': false});
  });
}
