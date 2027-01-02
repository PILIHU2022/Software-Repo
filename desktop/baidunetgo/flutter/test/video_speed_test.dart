import 'package:baidunetgo/core/core_host.dart';
import 'package:baidunetgo/core/models.dart';
import 'package:baidunetgo/core/store.dart';
import 'package:baidunetgo/design/tokens.dart';
import 'package:baidunetgo/screens/video_player_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('formatBps', () {
    test('按 1024 进位显示 KB/s、MB/s', () {
      expect(formatBps(0), '');
      expect(formatBps(-8), '');
      expect(formatBps(8 * 512), '512 B/s');
      expect(formatBps(8 * 1536), '1.5 KB/s');
      expect(formatBps(8 * 12 * 1024), '12.0 KB/s');
      expect(formatBps(8 * 1024 * 1024), '1.0 MB/s');
      expect(formatBps(8 * 120 * 1024 * 1024), '120 MB/s');
      expect(formatBps(double.nan), '');
      expect(formatBps(double.infinity), '');
      expect(formatBps(double.negativeInfinity), '');
    });
  });

  group('bufferedPercent', () {
    test('时长未知返回 0', () {
      expect(bufferedPercent(5000, 0), 0);
      expect(bufferedPercent(-1, 10000), 0);
    });

    test('ExoPlayer 的 bufferedPosition 是绝对位置', () {
      // 已缓冲到 30s / 总长 100s。
      expect(bufferedPercent(30000, 100000), 30);
    });

    test('相对缓冲量按 position + ahead 换算', () {
      // 10s 处又缓冲了 10s，即缓冲到 20s。
      expect(bufferedAheadPercent(10000, 10000, 100000), 20);
    });

    test('越界会被夹到 0..100', () {
      expect(bufferedPercent(200000, 100000), 100);
      expect(bufferedPercent(0, 100000), 0);
    });
  });

  group('bufferStatusText', () {
    test('时长未知时只说缓冲中', () {
      expect(
        bufferStatusText(position: 0, buffered: 0, duration: 0, bandwidth: 0),
        '正在缓冲…',
      );
    });

    test('有百分比与网速时一起显示', () {
      expect(
        bufferStatusText(
          position: 10000,
          buffered: 30000,
          duration: 100000,
          bandwidth: 0,
        ),
        '正在缓冲 30%',
      );
      expect(
        bufferStatusText(
          position: 0,
          buffered: 50000,
          duration: 100000,
          bandwidth: 8 * 1024 * 1024,
        ),
        '正在缓冲 50% · 1.0 MB/s',
      );
    });

    test('时长未知但有网速时也显示网速', () {
      expect(
        bufferStatusText(
          position: 0,
          buffered: 0,
          duration: 0,
          bandwidth: 8 * 1024 * 1024,
        ),
        '正在缓冲… · 1.0 MB/s',
      );
    });

    test('缓存速度与下载速度分开带标签显示', () {
      expect(
        bufferStatusText(
          position: 0,
          buffered: 50000,
          duration: 100000,
          bandwidth: 0,
          cacheBandwidth: 8 * 1024 * 1024,
          downloadBandwidth: 16 * 1024 * 1024,
        ),
        '正在缓冲 50% · 缓存速度 1.0 MB/s · 下载速度 2.0 MB/s',
      );
      expect(
        videoSpeedSummary(
          cacheBandwidth: 8 * 1024 * 1024,
          downloadBandwidth: 16 * 1024 * 1024,
        ),
        '缓存速度 1.0 MB/s · 下载速度 2.0 MB/s',
      );
      expect(
        videoSpeedSummary(cacheBandwidth: 0, downloadBandwidth: 0),
        '',
      );
    });

    test('平台报相对缓冲量（小于 position）时按 position + ahead 换算', () {
      expect(
        bufferStatusText(
          position: 10000,
          buffered: 5000,
          duration: 100000,
          bandwidth: 0,
        ),
        '正在缓冲 15%',
      );
    });
  });

  group('VideoPlaybackState.fromStateMap', () {
    test('解析位置、缓冲、码率与标志位', () {
      final s = VideoPlaybackState.fromStateMap({
        'position': 1200,
        'duration': 60000,
        'buffered': 30000,
        'bandwidth': 8000000,
        'playing': true,
        'buffering': false,
        'ended': false,
        'error': '',
        'errorCode': '',
      });
      expect(s.position, 1200);
      expect(s.duration, 60000);
      expect(s.buffered, 30000);
      expect(s.bandwidth, 8000000);
      expect(s.playing, isTrue);
      expect(s.buffering, isFalse);
      expect(s.ended, isFalse);
      expect(s.error, '');
      expect(s.errorCode, '');
    });

    test('旧版原生只返回旧字段时新字段为 0', () {
      final s = VideoPlaybackState.fromStateMap({
        'position': 0,
        'duration': 0,
        'playing': false,
        'buffering': true,
        'ended': false,
        'error': '出错了',
        'errorCode': 'E1',
      });
      expect(s.buffered, 0);
      expect(s.bandwidth, 0);
      expect(s.buffering, isTrue);
      expect(s.error, '出错了');
      expect(s.errorCode, 'E1');
    });

    test('缺 position/duration 时沿用上一帧，版本错配不清零进度', () {
      const previous = VideoPlaybackState(
        position: 5000,
        duration: 60000,
        buffered: 20000,
        bandwidth: 0,
      );
      final s = VideoPlaybackState.fromStateMap({
        'buffered': 30000,
        'playing': true,
      }, previous: previous);
      expect(s.position, 5000);
      expect(s.duration, 60000);
      expect(s.buffered, 30000);
      expect(s.playing, isTrue);

      final next = VideoPlaybackState.fromStateMap({
        'position': 6000,
        'duration': 61000,
      }, previous: previous);
      expect(next.position, 6000);
      expect(next.duration, 61000);
    });
  });

  group('VideoSpeedTracker', () {
    test('同时给出缓冲增长折算的缓存速度与原生样本的下载速度', () {
      final t = VideoSpeedTracker();
      t.update(
        bandwidth: 8 * 1024 * 1024,
        buffered: 20000,
        duration: 100000,
        fileSize: 1000000,
        nowMs: 1000,
      );
      t.update(
        bandwidth: 8 * 1024 * 1024,
        buffered: 40000,
        duration: 100000,
        fileSize: 1000000,
        nowMs: 1500,
      );
      expect(t.downloadBandwidth, 8 * 1024 * 1024);
      expect(t.cacheBandwidth, closeTo(3_200_000, 1000));
      t.reset();
      expect(t.cacheBandwidth, 0);
      expect(t.downloadBandwidth, 0);
    });

    test('原生带宽只在新样本/缓冲增长后的 2 秒内显示', () {
      final t = VideoSpeedTracker();
      int sample(int now) => t.update(
        bandwidth: 8 * 1024 * 1024,
        buffered: 20000,
        duration: 100000,
        fileSize: 1000000,
        nowMs: now,
      );
      // 第一次采样：原生值直接显示。
      expect(sample(1000), 8 * 1024 * 1024);
      // 1.4 秒后缓冲仍在长，继续显示。
      expect(
        t.update(
          bandwidth: 8 * 1024 * 1024,
          buffered: 22000,
          duration: 100000,
          fileSize: 1000000,
          nowMs: 1500,
        ),
        8 * 1024 * 1024,
      );
      // 2 秒内还没过期（最后一次新鲜样本是 1.5s）。
      expect(sample(3000), 8 * 1024 * 1024);
      // 超过 2 秒没有新样本、缓冲也没长：不再显示陈旧速度。
      expect(sample(4000), 0);
    });

    test('原生带宽为 0 时用 buffered 增长和平均码率估算', () {
      final t = VideoSpeedTracker();
      int sample(int now, int buffered) => t.update(
        bandwidth: 0,
        buffered: buffered,
        duration: 100000,
        fileSize: 1000000,
        nowMs: now,
      );
      expect(sample(1000, 10000), 0);
      // 1 秒真实时间内缓冲从 10s 涨到 30s：平均码率 10 B/媒体ms，
      // 即 10 × 20000 / 1000 × 1000 × 8 = 1.6 Mbit/s。
      expect(sample(2000, 30000), 1600000);
      // 缓冲不再增长，2 秒后估算值也过期。
      expect(sample(4500, 30000), 0);
    });

    test('reset 后丢掉上一个视频的缓冲历史', () {
      final t = VideoSpeedTracker();
      t.update(
        bandwidth: 0,
        buffered: 10000,
        duration: 100000,
        fileSize: 1000000,
        nowMs: 1000,
      );
      t.update(
        bandwidth: 0,
        buffered: 30000,
        duration: 100000,
        fileSize: 1000000,
        nowMs: 2000,
      );
      t.reset();
      expect(
        t.update(
          bandwidth: 0,
          buffered: 50000,
          duration: 100000,
          fileSize: 1000000,
          nowMs: 3000,
        ),
        0,
      );
    });
  });

  testWidgets('Android 缓冲时顶部提示条显示网速与缓冲进度，隐藏控制层后仍在', (tester) async {
    PlatformBridge.debugIsAndroidOverride = true;
    addTearDown(() => PlatformBridge.debugIsAndroidOverride = null);
    bngTheme = BngTheme(
      BngColors.dark(const Color(0xFF5B8DEF)),
      AppThemeMode.dark,
    );
    final store = AppStore()
      ..status = const CoreStatus(phase: CorePhase.ready, version: 'test');
    final file = BngFile(
      name: '影片.mp4',
      path: '/影片.mp4',
      isDir: false,
      size: 1024,
    );
    const qualities = [
      VideoQuality(
        type: 'original',
        label: '原画',
        url: 'http://127.0.0.1:1/a.m3u8',
      ),
      VideoQuality(
        type: 'M3U8_AUTO_720',
        label: '高清 720P',
        url: 'http://127.0.0.1:1/b.m3u8',
      ),
    ];
    await tester.pumpWidget(
      MaterialApp(
        theme: bngTheme.toThemeData(),
        home: VideoPlayerPage(store: store, file: file, qualities: qualities),
      ),
    );
    await tester.pump(const Duration(milliseconds: 200));

    // 平台视图还没连上通道时按「缓冲中」显示，没有百分比与码率。
    final banner = find.byKey(const ValueKey('video-buffering-banner'));
    expect(banner, findsOneWidget);
    expect(find.textContaining('正在缓冲'), findsOneWidget);

    // 点一下画面隐藏控制层：进度条消失，缓冲提示条（含网速位）仍在。
    final size = tester.getSize(find.byType(Scaffold));
    await tester.tapAt(Offset(size.width / 2, size.height * 0.35));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(Slider), findsNothing);
    expect(banner, findsOneWidget);
    expect(find.textContaining('正在缓冲'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    store.dispose();
  });

  testWidgets('Android 通道返回 bandwidth/buffered 时显示网速，归零后隐藏', (tester) async {
    PlatformBridge.debugIsAndroidOverride = true;
    addTearDown(() => PlatformBridge.debugIsAndroidOverride = null);
    bngTheme = BngTheme(
      BngColors.dark(const Color(0xFF5B8DEF)),
      AppThemeMode.dark,
    );
    const channel = MethodChannel('com.pengstem.baidunetgo/video/99');
    final state = <String, dynamic>{
      'position': 10000,
      'duration': 100000,
      'buffered': 20000,
      'bandwidth': 8 * 1024 * 1024,
      'playing': true,
      'buffering': true,
      'ended': false,
      'error': '',
      'errorCode': '',
    };
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      if (call.method == 'state') return state;
      return null;
    });
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      ),
    );
    final store = AppStore()
      ..status = const CoreStatus(phase: CorePhase.ready, version: 'test');
    final file = BngFile(
      name: '影片.mp4',
      path: '/影片.mp4',
      isDir: false,
      size: 1024,
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: bngTheme.toThemeData(),
        home: VideoPlayerPage(
          store: store,
          file: file,
          qualities: const [
            VideoQuality(
              type: 'original',
              label: '原画',
              url: 'http://127.0.0.1:1/a.m3u8',
            ),
          ],
          debugChannel: channel,
        ),
      ),
    );
    // 第一拍轮询在 400ms 后。
    await tester.pump(const Duration(milliseconds: 450));
    await tester.pump();
    expect(find.textContaining('正在缓冲 20%'), findsOneWidget);
    expect(find.textContaining('1.0 MB/s'), findsWidgets);

    // 原生样本过期/归零后，界面不再显示旧网速。
    state['bandwidth'] = 0;
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump();
    expect(find.textContaining('MB/s'), findsNothing);
    expect(find.textContaining('正在缓冲 20%'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    store.dispose();
  });

  for (final scale in const [1.3, 2.0]) {
    testWidgets('320dp 窄屏、文字缩放 $scale 时顶栏与缓冲提示不溢出', (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      PlatformBridge.debugIsAndroidOverride = true;
      addTearDown(() => PlatformBridge.debugIsAndroidOverride = null);
      bngTheme = BngTheme(
        BngColors.dark(const Color(0xFF5B8DEF)),
        AppThemeMode.dark,
      );
      const channel = MethodChannel('com.pengstem.baidunetgo/video/98');
      final state = <String, dynamic>{
        'position': 10000,
        'duration': 100000,
        'buffered': 20000,
        'bandwidth': 8 * 1024 * 1024,
        'playing': true,
        'buffering': true,
        'ended': false,
        'error': '',
        'errorCode': '',
      };
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        if (call.method == 'state') return state;
        return null;
      });
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        ),
      );
      final store = AppStore()
        ..status = const CoreStatus(phase: CorePhase.ready, version: 'test');
      addTearDown(store.dispose);
      final file = BngFile(
        name: '在窄屏和大字号下仍然要能看清的影片文件名.mp4',
        path: '/影片.mp4',
        isDir: false,
        size: 10 * 1024 * 1024,
      );
      const qualities = [
        VideoQuality(
          type: 'original',
          label: '原画',
          url: 'http://127.0.0.1:1/a.m3u8',
        ),
        VideoQuality(
          type: 'M3U8_AUTO_1080',
          label: '超清 1080P',
          url: 'http://127.0.0.1:1/b.m3u8',
        ),
        VideoQuality(
          type: 'M3U8_AUTO_720',
          label: '高清 720P',
          url: 'http://127.0.0.1:1/c.m3u8',
        ),
      ];
      await tester.pumpWidget(
        MaterialApp(
          theme: bngTheme.toThemeData(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: TextScaler.linear(scale),
            ),
            child: child!,
          ),
          home: VideoPlayerPage(
            store: store,
            file: file,
            qualities: qualities,
            debugChannel: channel,
          ),
        ),
      );
      // 第一拍拿到原生下载速度；第二拍 buffered 增长后同时得到缓存速度。
      await tester.pump(const Duration(milliseconds: 450));
      await tester.pump();
      state['buffered'] = 50000;
      await tester.pump(const Duration(milliseconds: 450));
      await tester.pump();

      expect(tester.takeException(), isNull);
      final speed = find.byKey(const ValueKey('video-topbar-speed'));
      final banner = find.byKey(const ValueKey('video-buffering-banner'));
      expect(speed, findsOneWidget);
      expect(banner, findsOneWidget);
      final speedText = tester.widget<Text>(speed).data ?? '';
      expect(speedText, contains('缓存速度'));
      expect(speedText, contains('下载速度'));
      expect(find.textContaining('缓存速度'), findsWidgets);
      expect(find.textContaining('下载速度'), findsWidgets);
      final quality = find.byType(PopupMenuButton<int>);
      expect(quality, findsOneWidget);
      // 顶栏文件名和画质按钮都留在 320dp 屏幕内。
      final filename = find.text(file.name);
      expect(filename, findsOneWidget);
      expect(tester.getSize(filename).width, greaterThan(0));
      final qualityRect = tester.getRect(quality);
      expect(qualityRect.left, greaterThanOrEqualTo(0));
      expect(qualityRect.right, lessThanOrEqualTo(320));
      final bannerRect = tester.getRect(banner);
      expect(bannerRect.left, greaterThanOrEqualTo(0));
      expect(bannerRect.right, lessThanOrEqualTo(320));

      await tester.pumpWidget(const SizedBox());
    });
  }
}
