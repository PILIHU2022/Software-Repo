import 'package:baidunetgo/core/core_host.dart';
import 'package:baidunetgo/core/models.dart';
import 'package:baidunetgo/core/store.dart';
import 'package:baidunetgo/design/shell.dart';
import 'package:baidunetgo/design/tokens.dart';
import 'package:baidunetgo/screens/video_player_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

AppStore makeStore({String dir = '/', List<BngFile> files = const []}) {
  final store = AppStore()
    ..status = const CoreStatus(phase: CorePhase.ready, version: 'test');
  store.listing = ListingState(dir: dir, files: files);
  return store;
}

Widget wrap(Widget child) {
  bngTheme = BngTheme(BngColors.dark(const Color(0xFF5B8DEF)), AppThemeMode.dark);
  return MaterialApp(theme: bngTheme.toThemeData(), home: Scaffold(body: child));
}

void main() {
  testWidgets('外壳渲染五个标签（手机布局）', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    final store = makeStore();
    await tester.pumpWidget(wrap(AppShell(store: store)));
    await tester.pump();
    for (final label in ['文件', '传输', '备份', '查重', '设置']) {
      expect(find.text(label), findsWidgets, reason: '缺少标签 $label');
    }
    store.dispose();
  });

  testWidgets('视频播放页显示进度条与画质按钮', (tester) async {
    final store = makeStore();
    final file = BngFile(
        name: '影片.mp4', path: '/影片.mp4', isDir: false, size: 1024);
    const qualities = [
      VideoQuality(type: 'original', label: '原画', url: 'http://127.0.0.1:1/a.m3u8'),
      VideoQuality(type: 'M3U8_AUTO_720', label: '高清 720P', url: 'http://127.0.0.1:1/b.m3u8'),
    ];
    await tester.pumpWidget(MaterialApp(
      home: VideoPlayerPage(
        store: store,
        file: file,
        qualities: qualities,
      ),
    ));
    await tester.pump(const Duration(milliseconds: 200));
    // 测试环境不是 Android：显示「交给系统播放器」的说明与按钮。
    expect(find.textContaining('系统播放器'), findsWidgets);
    expect(find.text('影片.mp4'), findsOneWidget);
    expect(find.text('原画'), findsWidgets);
    expect(find.text('高清 720P'), findsWidgets);
    expect(find.byType(Slider), findsOneWidget);
    // 桌面没有内嵌播放器，也就没有全屏按钮。
    expect(find.byIcon(Icons.fullscreen_rounded), findsNothing);
    expect(find.byIcon(Icons.fullscreen_exit_rounded), findsNothing);
    store.dispose();
  });

  testWidgets('视频播放页（Android）：全屏在底栏，点按切换控制层', (tester) async {
    PlatformBridge.debugIsAndroidOverride = true;
    addTearDown(() => PlatformBridge.debugIsAndroidOverride = null);
    final store = makeStore();
    final file = BngFile(
        name: '影片.mp4', path: '/影片.mp4', isDir: false, size: 1024);
    const qualities = [
      VideoQuality(type: 'original', label: '原画', url: 'http://127.0.0.1:1/a.m3u8'),
      VideoQuality(type: 'M3U8_AUTO_720', label: '高清 720P', url: 'http://127.0.0.1:1/b.m3u8'),
    ];
    await tester.pumpWidget(MaterialApp(
      home: VideoPlayerPage(
        store: store,
        file: file,
        qualities: qualities,
      ),
    ));
    await tester.pump(const Duration(milliseconds: 200));

    // 手势层：单点切换控制层、双击播放/暂停都挂在同一层上。
    final layer = find.byKey(const ValueKey('video-gesture-layer'));
    expect(layer, findsOneWidget);
    final detector = tester.widget<GestureDetector>(layer);
    expect(detector.onTap, isNotNull);
    expect(detector.onDoubleTap, isNotNull);

    // 全屏按钮在底栏（返回键那一行的下面、进度条右侧），顶栏没有。
    final fullscreen = find.byIcon(Icons.fullscreen_rounded);
    expect(fullscreen, findsOneWidget);
    final back = find.byIcon(Icons.arrow_back_rounded);
    expect(back, findsOneWidget);
    expect(
      tester.getCenter(fullscreen).dy,
      greaterThan(tester.getCenter(back).dy),
      reason: '全屏按钮应在底栏，而不是顶栏',
    );
    expect(
      tester.getCenter(fullscreen).dx,
      greaterThan(tester.getCenter(find.byType(Slider)).dx),
      reason: '全屏按钮应在进度条右侧',
    );

    // 点一下画面隐藏控制层，再点一下恢复；控制层藏起来后手势层仍在。
    final size = tester.getSize(find.byType(Scaffold));
    final spot = Offset(size.width / 2, size.height * 0.35);
    expect(find.byType(Slider), findsOneWidget);
    await tester.tapAt(spot);
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(Slider), findsNothing);
    expect(find.byIcon(Icons.fullscreen_rounded), findsNothing);
    await tester.tapAt(spot);
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(Slider), findsOneWidget);
    expect(find.byIcon(Icons.fullscreen_rounded), findsOneWidget);

    // 双击只切播放状态，不额外切换控制层。
    await tester.tapAt(spot);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tapAt(spot);
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(Slider), findsOneWidget);

    // 卸载页面，停掉进度轮询的 Timer。
    await tester.pumpWidget(const SizedBox());
    store.dispose();
  });

  test('HLS 地址与 MIME 的判定', () {
    const hls = 'http://127.0.0.1:4321/hls/abc/M3U8_AUTO_720.m3u8';
    expect(isHlsUrl(hls), isTrue);
    expect(isHlsUrl('$hls?token=1'), isTrue);
    expect(isHlsUrl(hls.toUpperCase()), isTrue);
    expect(qualityMime(hls), 'application/x-mpegURL');
    expect(qualityMime('$hls?token=1'), 'application/x-mpegURL');

    const original = 'http://127.0.0.1:4321/abc/%E7%94%B5%E5%BD%B1.mp4';
    expect(isHlsUrl(original), isFalse);
    expect(qualityMime(original), 'video/mp4');
    expect(qualityMime('http://127.0.0.1:4321/abc/movie.mkv'), '');
    expect(isHlsUrl(''), isFalse);
    expect(qualityMime(''), '');
  });

  test('画质超时按档位回退', () {
    const all = [
      VideoQuality(type: 'original', label: '原画'),
      VideoQuality(type: 'M3U8_AUTO_1080', label: '超清 1080P'),
      VideoQuality(type: 'M3U8_AUTO_720', label: '高清 720P'),
      VideoQuality(type: 'M3U8_AUTO_480', label: '流畅 480P'),
      VideoQuality(type: 'M3U8_AUTO_360', label: '省流 360P'),
    ];
    expect(qualityHeight(all[0]), 0);
    expect(qualityHeight(all[1]), 1080);
    expect(qualityHeight(all[2]), 720);
    expect(qualityHeight(all[3]), 480);
    expect(qualityHeight(all[4]), 360);
    // 1080/720 → 480 → 360 → 原画；原画没有更低档。
    expect(nextFallbackQualityIndex(all, 1), 3);
    expect(nextFallbackQualityIndex(all, 2), 3);
    expect(nextFallbackQualityIndex(all, 3), 4);
    expect(nextFallbackQualityIndex(all, 4), 0);
    expect(nextFallbackQualityIndex(all, 0), isNull);

    // 没有 480P 时，1080/720 直接退到 360P。
    const no480 = [
      VideoQuality(type: 'original', label: '原画'),
      VideoQuality(type: 'M3U8_AUTO_720', label: '高清 720P'),
      VideoQuality(type: 'M3U8_AUTO_360', label: '省流 360P'),
    ];
    expect(nextFallbackQualityIndex(no480, 1), 2);
    expect(nextFallbackQualityIndex(no480, 2), 0);
  });

  testWidgets('返回键：子目录回到上一级', (tester) async {
    final store = makeStore(dir: '/照片/2024', files: [
      const BngFile(name: 'a.jpg', path: '/照片/2024/a.jpg', isDir: false),
    ]);
    await tester.pumpWidget(wrap(AppShell(store: store)));
    await tester.pump();
    // 模拟系统返回。
    final dynamic widgetsAppState = tester.state(find.byType(WidgetsApp));
    await widgetsAppState.didPopRoute();
    await tester.pump();
    expect(store.listing.dir, '/照片');
    store.dispose();
  });

  testWidgets('返回键：非文件页回到文件页', (tester) async {
    final store = makeStore();
    store.selectTab(2);
    await tester.pumpWidget(wrap(AppShell(store: store)));
    await tester.pump();
    final dynamic widgetsAppState = tester.state(find.byType(WidgetsApp));
    await widgetsAppState.didPopRoute();
    await tester.pump();
    expect(store.selectedTab, 0);
    store.dispose();
  });

  testWidgets('返回键：有选择时先取消选择', (tester) async {
    final store = makeStore(dir: '/照片', files: [
      const BngFile(name: 'a.jpg', path: '/照片/a.jpg', isDir: false),
    ]);
    store.setSelection({'/照片/a.jpg'});
    await tester.pumpWidget(wrap(AppShell(store: store)));
    await tester.pump();
    final dynamic widgetsAppState = tester.state(find.byType(WidgetsApp));
    await widgetsAppState.didPopRoute();
    await tester.pump();
    expect(store.selection, isEmpty);
    expect(store.listing.dir, '/照片');
    store.dispose();
  });
}
