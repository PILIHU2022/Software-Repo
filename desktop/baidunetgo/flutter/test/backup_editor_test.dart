/// 备份页的「更改」入口与对话框：文件夹/相册的加密方式与上传路径。
import 'package:baidunetgo/core/api.dart';
import 'package:baidunetgo/core/core_host.dart';
import 'package:baidunetgo/core/models.dart';
import 'package:baidunetgo/core/store.dart';
import 'package:baidunetgo/design/tokens.dart';
import 'package:baidunetgo/screens/backup.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 记住保存结果与上一次备份参数的假客户端。
class _FakeApi extends ApiClient {
  _FakeApi() : super(const CoreEndpoint(1, 'test-token'));

  AppSettings saved = const AppSettings({});
  List<Map<String, dynamic>>? lastRun;

  @override
  Future<AppSettings> saveSettings(AppSettings s) async {
    saved = s;
    return s;
  }

  @override
  Future<BackupStatus> backupStatus() async => const BackupStatus();

  @override
  Future<BackupStatus> runBackup({List<Map<String, dynamic>>? folders}) async {
    lastRun = folders;
    return const BackupStatus();
  }
}

/// 不启动核心、不读真实相册的 store。
class _FakeStore extends AppStore {
  _FakeStore(this.fake, {this.android = false, AppSettings? initial})
    : super(api: fake) {
    if (initial != null) settings = initial;
  }

  final _FakeApi fake;
  final bool android;

  @override
  bool get isAndroid => android;

  @override
  Future<void> refreshBackup() async {}

  @override
  Future<void> loadAlbums() async {}
}

Widget wrap(AppStore store) {
  bngTheme = BngTheme(
    BngColors.dark(const Color(0xFF5B8DEF)),
    AppThemeMode.dark,
  );
  return MaterialApp(
    theme: bngTheme.toThemeData(),
    home: Scaffold(
      body: ListenableBuilder(
        listenable: store,
        builder: (_, __) => BackupScreen(store: store),
      ),
    ),
  );
}

/// 备份页很长，测试窗口放大到能同时看到文件夹/相册行，免得点击落在
/// 视口外被忽略。
Future<void> pumpBackup(WidgetTester tester, AppStore store) async {
  tester.view.physicalSize = const Size(1000, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(wrap(store));
  await tester.pump();
}

void main() {
  testWidgets('文件夹卡片标题不再有导入签名私钥，每行有更改', (tester) async {
    final store = _FakeStore(
      _FakeApi(),
      android: true,
      initial: const AppSettings({
        'backup': {
          'dest': '/备份',
          'encrypt': false,
          'folders': [
            {'local': '/照片'},
          ],
        },
      }),
    );
    await pumpBackup(tester, store);

    expect(find.byTooltip('导入签名私钥'), findsNothing);
    expect(find.byIcon(Icons.photo_library_rounded), findsNothing);
    expect(find.byTooltip('添加文件夹'), findsOneWidget);
    expect(find.byIcon(Icons.edit_rounded), findsNothing);
    expect(find.text('更改'), findsOneWidget);
    expect(find.text('备份到 /备份'), findsOneWidget);

    store.dispose();
  });

  testWidgets('开加密备份又开签名后，加密卡片里出现签名私钥导入入口', (tester) async {
    final store = _FakeStore(
      _FakeApi(),
      android: true,
      initial: const AppSettings({
        'backup': {'dest': '/备份', 'encrypt': true, 'sign': true},
      }),
    );
    await pumpBackup(tester, store);

    expect(find.text('签名私钥'), findsOneWidget);
    expect(find.byTooltip('导入签名私钥'), findsOneWidget);
    expect(find.text('还没有导入，签名前需要导入私钥'), findsOneWidget);

    await tester.tap(find.byTooltip('导入签名私钥'));
    await tester.pumpAndSettle();

    expect(find.text('导入签名私钥'), findsWidgets, reason: '点开后是粘贴私钥的对话框');
    expect(find.byType(TextField), findsOneWidget);

    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsNothing);

    store.dispose();
  });

  testWidgets('开了加密备份但没选签名时没有签名私钥入口', (tester) async {
    final store = _FakeStore(
      _FakeApi(),
      android: true,
      initial: const AppSettings({
        'backup': {'dest': '/备份', 'encrypt': true, 'sign': false},
      }),
    );
    await pumpBackup(tester, store);

    expect(find.text('签名'), findsOneWidget);
    expect(find.text('签名私钥'), findsNothing);
    expect(find.byTooltip('导入签名私钥'), findsNothing);

    store.dispose();
  });

  testWidgets('文件夹更改弹窗可选加密，保存写回 folders', (tester) async {
    final store = _FakeStore(
      _FakeApi(),
      android: false,
      initial: const AppSettings({
        'backup': {
          'dest': '/备份',
          'encrypt': false,
          'folders': [
            {'local': '/照片', 'dest': '/备份/旧'},
          ],
        },
      }),
    );
    await pumpBackup(tester, store);

    await tester.tap(find.text('更改'));
    await tester.pumpAndSettle();

    expect(find.text('文件夹备份设置'), findsOneWidget);
    expect(find.text('/照片'), findsWidgets);
    expect(find.text('加密方式'), findsOneWidget);
    expect(find.text('上传路径'), findsOneWidget);
    expect(find.text('选择网盘文件夹…'), findsOneWidget);
    expect(find.text('不加密'), findsOneWidget);
    expect(find.text('/备份/旧'), findsOneWidget, reason: '显示单独的上传路径');
    expect(find.text('当前：常规备份（跟随全局）'), findsOneWidget);

    await tester.tap(find.text('加密'));
    await tester.pump();
    expect(find.text('当前：加密备份'), findsOneWidget);
    expect(find.textContaining('全局加密未开启'), findsOneWidget);

    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    expect(find.text('文件夹备份设置'), findsNothing);
    expect(store.settings.backupFolders.single['encrypt'], isTrue);
    expect(store.settings.backupFolders.single['dest'], '/备份/旧');
    expect(find.textContaining('· 加密'), findsOneWidget);

    store.dispose();
  });

  testWidgets('取消更改不会写入设置', (tester) async {
    final store = _FakeStore(
      _FakeApi(),
      android: false,
      initial: const AppSettings({
        'backup': {
          'dest': '/备份',
          'encrypt': false,
          'folders': [
            {'local': '/照片'},
          ],
        },
      }),
    );
    await pumpBackup(tester, store);

    await tester.tap(find.text('更改'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('不加密'));
    await tester.pump();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();

    expect(find.text('文件夹备份设置'), findsNothing);
    expect(store.settings.backupFolders.single.containsKey('encrypt'), isFalse);
    expect(store.settings.backupFolders.single.containsKey('dest'), isFalse);

    store.dispose();
  });

  testWidgets('相册行有更改按钮，保存写入 album_encrypt', (tester) async {
    final store = _FakeStore(
      _FakeApi(),
      android: true,
      initial: const AppSettings({
        'backup': {'dest': '/备份', 'encrypt': false},
      }),
    );
    store.albums = const [
      MediaAlbum(
        id: '7',
        name: '相机',
        count: 42,
        path: '/storage/emulated/0/DCIM/Camera',
      ),
    ];
    store.selectedAlbums.add('7');
    await pumpBackup(tester, store);

    await tester.tap(find.text('相册备份'));
    await tester.pumpAndSettle();

    expect(find.text('相机'), findsOneWidget);
    expect(find.text('42 项'), findsOneWidget);
    expect(find.text('更改'), findsOneWidget);
    expect(find.text('加密备份'), findsOneWidget, reason: '只有顶部卡片');

    await tester.tap(find.text('更改'));
    await tester.pumpAndSettle();

    expect(find.text('相册备份设置'), findsOneWidget);
    expect(find.text('42 项 · /storage/emulated/0/DCIM/Camera'), findsOneWidget);
    expect(find.text('上传路径'), findsOneWidget);

    await tester.tap(find.text('加密'));
    await tester.pump();
    expect(find.textContaining('全局加密未开启'), findsOneWidget);

    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    expect(store.settings.backup['album_encrypt'], {'7': true});
    expect(store.settings.backup['album_dest'], isEmpty);
    expect(find.text('42 项 · 加密备份'), findsOneWidget);
    expect(find.byTooltip('此相册加密备份'), findsOneWidget);

    store.dispose();
  });

  testWidgets('相册备份把每相册的路径与加密方式传给核心', (tester) async {
    final api = _FakeApi();
    final store = _FakeStore(
      api,
      android: true,
      initial: const AppSettings({
        'backup': {
          'dest': '/备份',
          'encrypt': false,
          'album_encrypt': {'7': true},
          'album_dest': {'7': '/备份/相册'},
        },
      }),
    );
    store.albums = const [
      MediaAlbum(id: '7', name: '相机', count: 3, path: '/sdcard/DCIM/Camera'),
      MediaAlbum(
        id: '8',
        name: '截图',
        count: 2,
        path: '/sdcard/Pictures/Screenshots',
      ),
    ];
    store.selectedAlbums.addAll(['7', '8']);
    await pumpBackup(tester, store);

    await tester.tap(find.text('相册备份'));
    await tester.pumpAndSettle();
    expect(find.text('更改'), findsNWidgets(2));

    await tester.tap(find.text('立即备份'));
    await tester.pumpAndSettle();

    final folders = api.lastRun;
    expect(folders, isNotNull);
    expect(folders, hasLength(2));
    expect(folders![0], {
      'local': '/sdcard/DCIM/Camera',
      'remote': '相机',
      'encrypt': true,
      'dest': '/备份/相册',
    });
    expect(folders[1], {
      'local': '/sdcard/Pictures/Screenshots',
      'remote': '截图',
      'encrypt': false,
    });

    store.dispose();
  });
}
