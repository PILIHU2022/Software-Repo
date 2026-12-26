/// 音频预览与顶栏播放器：音频文件不再落进「不能预览」，而是复用视频播放页的
/// 音频模式；Android 上的播放器是应用级的，退出播放页后继续播，外壳顶栏显示
/// 播放状态、文件信息、进度与时间，最右侧的关闭按钮停止并收起顶栏。
library;

import 'package:baidunetgo/core/audio_playback.dart';
import 'package:baidunetgo/core/core_host.dart';
import 'package:baidunetgo/core/models.dart';
import 'package:baidunetgo/core/store.dart';
import 'package:baidunetgo/design/shell.dart';
import 'package:baidunetgo/design/tokens.dart';
import 'package:baidunetgo/screens/files.dart';
import 'package:baidunetgo/screens/video_player_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const MethodChannel _channel = MethodChannel('com.pengstem.baidunetgo/audio');

/// 假的原生播放器：记下每次调用，`state` 返回一份可改的快照。
class _FakePlayer {
  final List<MethodCall> calls = [];
  int setUrls = 0;
  Map<String, dynamic> native = <String, dynamic>{
    'position': 0,
    'duration': 0,
    'buffered': 0,
    'playing': false,
    'buffering': true,
    'ended': false,
    'error': '',
    'errorCode': '',
  };

  List<String> get methods => calls.map((c) => c.method).toList();

  Future<Object?> handle(MethodCall call) async {
    calls.add(call);
    switch (call.method) {
      case 'setUrl':
        setUrls++;
        native = <String, dynamic>{
          ...native,
          'position': 0,
          'playing': true,
          'buffering': true,
        };
        return null;
      case 'play':
        native = <String, dynamic>{...native, 'playing': true};
        return null;
      case 'pause':
        native = <String, dynamic>{...native, 'playing': false};
        return null;
      case 'seekTo':
        native = <String, dynamic>{...native, 'position': call.arguments};
        return null;
      case 'state':
        return native;
      default:
        return null;
    }
  }
}

_FakePlayer installFakePlayer() {
  final fake = _FakePlayer();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(_channel, fake.handle);
  addTearDown(() => messenger.setMockMethodCallHandler(_channel, null));
  return fake;
}

const BngFile _wav = BngFile(
  name: '和弦.wav',
  path: '/音乐/和弦.wav',
  isDir: false,
  size: 153000,
);

/// 走真实预览接口的假 store：音频预览返回 kind=audio 与回环地址。
class _AudioStore extends AppStore {
  _AudioStore() {
    status = const CoreStatus(phase: CorePhase.ready, version: 'test');
    listing = const ListingState(dir: '/音乐', files: [_wav]);
  }

  @override
  Future<PreviewInfo?> preview(String path) async => const PreviewInfo(
    kind: 'audio',
    url: 'http://127.0.0.1:1/音乐/和弦.wav',
    mime: 'audio/wav',
    size: 153000,
    name: '和弦.wav',
  );
}

AppStore makeStore() {
  final store = AppStore()
    ..status = const CoreStatus(phase: CorePhase.ready, version: 'test');
  store.listing = const ListingState(dir: '/音乐', files: [_wav]);
  return store;
}

Widget wrap(Widget child) {
  bngTheme = BngTheme(
    BngColors.dark(const Color(0xFF5B8DEF)),
    AppThemeMode.dark,
  );
  return MaterialApp(theme: bngTheme.toThemeData(), home: child);
}

Widget wrapShell(AppStore store) =>
    wrap(Scaffold(body: AppShell(store: store)));

/// 让音频会话起来：原生侧报 2:00 的总长，当前在 0:30。
Future<AudioPlaybackController> startSession(
  WidgetTester tester,
  AppStore store,
  _FakePlayer fake,
) async {
  await store.audio.open(
    file: _wav,
    url: 'http://127.0.0.1:1/音乐/和弦.wav',
    mime: 'audio/wav',
  );
  fake.native = <String, dynamic>{
    ...fake.native,
    'position': 30000,
    'duration': 120000,
    'buffered': 60000,
    'playing': true,
    'buffering': false,
  };
  await store.audio.refresh();
  await tester.pump();
  return store.audio;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => PlatformBridge.debugIsAndroidOverride = true);
  tearDown(() => PlatformBridge.debugIsAndroidOverride = null);

  test('原生 state 快照的解析与夹取', () {
    final state = AudioPlaybackState.fromStateMap(<String, dynamic>{
      'position': 12500,
      'duration': 60000,
      'buffered': 30000,
      'playing': true,
      'buffering': false,
      'ended': false,
      'error': '',
      'errorCode': '',
    });
    expect(state.position, 12500);
    expect(state.duration, 60000);
    expect(state.playing, isTrue);
    expect(state.buffering, isFalse);
    expect(state.hasDuration, isTrue);
    expect(state.progress, closeTo(0.2083, 1e-4));
    expect(state.bufferedPercent, 50);

    // 越界位置夹进 [0, duration]；负的缓冲位置当 0。
    final over = AudioPlaybackState.fromStateMap(<String, dynamic>{
      'position': 99999,
      'duration': 60000,
      'buffered': -5,
    });
    expect(over.position, 60000);
    expect(over.progress, 1);
    expect(over.buffered, 0);

    final negative = AudioPlaybackState.fromStateMap(<String, dynamic>{
      'position': -1200,
      'duration': -1,
    });
    expect(negative.position, 0);
    expect(negative.duration, 0);
    expect(negative.hasDuration, isFalse);
    expect(negative.progress, 0);

    // 旧版原生少字段：沿用上一份快照，而不是把进度清零。
    const previous = AudioPlaybackState(position: 5000, duration: 90000);
    final partial = AudioPlaybackState.fromStateMap(const <String, dynamic>{
      'playing': true,
    }, previous: previous);
    expect(partial.position, 5000);
    expect(partial.duration, 90000);
    expect(partial.playing, isTrue);

    // 原生报错带错误码。
    final failed = AudioPlaybackState.fromStateMap(const <String, dynamic>{
      'error': '解码失败',
      'errorCode': 'ERROR_CODE_DECODING_FAILED',
    });
    expect(failed.hasError, isTrue);
    expect(failed.errorCode, 'ERROR_CODE_DECODING_FAILED');
  });

  test('时间与音频类型文案', () {
    expect(audioClock(0), '00:00');
    expect(audioClock(7300), '00:07');
    expect(audioClock(754000), '12:34');
    expect(audioClock(3723000), '1:02:03');
    expect(audioClock(-500), '00:00');
    expect(audioTypeLabel('audio/mpeg', 'a.mp3'), 'MP3 音频');
    expect(audioTypeLabel('audio/wav', '和弦.wav'), 'WAV 音频');
    expect(audioTypeLabel('audio/flac', '晴天.flac'), 'FLAC 音频');
    expect(audioTypeLabel('audio/ogg', 'a.ogg'), 'OGG 音频');
    expect(audioTypeLabel('audio/mp4', 'a.m4a'), 'M4A 音频');
    expect(audioTypeLabel('audio/aac', 'a.aac'), 'AAC 音频');
    // MIME 未知时退回扩展名，最后只说「音频」。
    expect(audioTypeLabel('', 'x.WMA'), 'WMA 音频');
    expect(audioTypeLabel('', ''), '音频');
  });

  test('控制器把播放/暂停、seek 与 stop 发给原生', () async {
    final fake = installFakePlayer();
    fake.native = <String, dynamic>{
      ...fake.native,
      'duration': 60000,
      'playing': true,
      'buffering': false,
    };
    final controller = AudioPlaybackController(
      channel: _channel,
      android: true,
    );
    addTearDown(controller.dispose);

    expect(
      await controller.open(
        file: _wav,
        url: 'http://127.0.0.1:1/音乐/和弦.wav',
        mime: 'audio/wav',
      ),
      isTrue,
    );
    expect(controller.active, isTrue);
    expect(controller.file?.path, '/音乐/和弦.wav');
    expect(controller.mime, 'audio/wav');
    final setUrl = fake.calls.firstWhere((c) => c.method == 'setUrl');
    final args = setUrl.arguments as Map<Object?, Object?>;
    expect(args['url'], 'http://127.0.0.1:1/音乐/和弦.wav');
    expect(args['mime'], 'audio/wav');

    // 暂停/继续各发一次；seek 夹在总长内。
    await controller.toggle();
    expect(fake.methods, contains('pause'));
    await controller.toggle();
    expect(
      fake.methods.where((m) => m == 'play').length,
      greaterThanOrEqualTo(1),
    );
    await controller.seek(999999);
    expect(controller.state.position, 60000);
    final seek = fake.calls.lastWhere((c) => c.method == 'seekTo');
    expect(seek.arguments, 60000);

    await controller.stop();
    expect(controller.active, isFalse);
    expect(fake.methods, contains('stop'));
  });

  testWidgets('音频预览打开音频播放页（复用视频播放页）', (tester) async {
    final fake = installFakePlayer();
    fake.native = <String, dynamic>{
      ...fake.native,
      'duration': 60000,
      'playing': true,
      'buffering': false,
    };
    final store = _AudioStore();
    await tester.pumpWidget(wrap(Scaffold(body: FilesScreen(store: store))));
    await tester.pump();

    await tester.tap(find.text('和弦.wav'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));

    expect(find.byType(VideoPlayerPage), findsOneWidget);
    // 音频模式：有播放按钮与进度条，没有画质、全屏与网速这些视频控件。
    expect(find.byKey(const ValueKey('audio-page-play')), findsOneWidget);
    expect(find.byKey(const ValueKey('audio-page-slider')), findsOneWidget);
    expect(find.byIcon(Icons.fullscreen_rounded), findsNothing);
    expect(find.byIcon(Icons.high_quality_rounded), findsNothing);
    expect(fake.setUrls, 1);

    // 退出播放页：播放不停止，也不发 stop。
    final navigator = tester.state<NavigatorState>(find.byType(Navigator));
    navigator.pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(store.audio.active, isTrue);
    expect(fake.methods, isNot(contains('stop')));

    await store.audio.stop();
    store.dispose();
  });

  testWidgets('音频顶栏显示名称、进度、时间与状态，关闭后停止并收起', (tester) async {
    final fake = installFakePlayer();
    final store = makeStore();
    await tester.pumpWidget(wrapShell(store));
    await tester.pump();
    expect(find.byKey(const ValueKey('audio-topbar')), findsNothing);

    await startSession(tester, store, fake);
    expect(find.byKey(const ValueKey('audio-topbar')), findsOneWidget);
    final name = tester.widget<Text>(
      find.byKey(const ValueKey('audio-topbar-name')),
    );
    expect(name.data, '和弦.wav');
    expect(find.text('00:30 / 02:00'), findsOneWidget);
    expect(find.textContaining('正在播放'), findsOneWidget);
    expect(find.textContaining('WAV 音频'), findsOneWidget);
    final bar = tester.widget<LinearProgressIndicator>(
      find.byKey(const ValueKey('audio-topbar-progress')),
    );
    expect(bar.value, closeTo(0.25, 1e-6));

    // 关闭按钮在最右侧：停止播放并收起顶栏。
    final close = find.byKey(const ValueKey('audio-topbar-close'));
    expect(close, findsOneWidget);
    await tester.tap(close);
    await tester.pump();
    expect(fake.methods, contains('stop'));
    expect(store.audio.active, isFalse);
    expect(find.byKey(const ValueKey('audio-topbar')), findsNothing);
    store.dispose();
  });

  testWidgets('点顶栏回到播放页，同一个会话不重新开始', (tester) async {
    final fake = installFakePlayer();
    final store = makeStore();
    await tester.pumpWidget(wrapShell(store));
    await tester.pump();
    await startSession(tester, store, fake);

    await tester.tap(find.byKey(const ValueKey('audio-topbar-info')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byKey(const ValueKey('audio-page-slider')), findsOneWidget);
    expect(fake.setUrls, 1, reason: '同一个文件只 setUrl 一次，不从头重播');

    // 退出播放页后顶栏还在，声音继续。
    tester.state<NavigatorState>(find.byType(Navigator)).pop();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(store.audio.active, isTrue);
    expect(find.byKey(const ValueKey('audio-topbar')), findsOneWidget);
    expect(fake.methods, isNot(contains('stop')));
    await store.audio.stop();
    store.dispose();
  });

  testWidgets('顶栏在 360 宽的手机上不溢出', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    final fake = installFakePlayer();
    final store = makeStore();
    await tester.pumpWidget(wrapShell(store));
    await tester.pump();
    await store.audio.open(
      file: const BngFile(
        name: '一段很长的音频文件名用来验证顶栏不会换行溢出.flac',
        path: '/音乐/一段很长的音频文件名用来验证顶栏不会换行溢出.flac',
        isDir: false,
        size: 58600000,
      ),
      url: 'http://127.0.0.1:1/音乐/long.flac',
      mime: 'audio/flac',
    );
    fake.native = <String, dynamic>{
      ...fake.native,
      'position': 187000,
      'duration': 5420000,
      'playing': true,
      'buffering': false,
    };
    await store.audio.refresh();
    await tester.pump();
    expect(find.byKey(const ValueKey('audio-topbar')), findsOneWidget);
    expect(find.text('03:07 / 1:30:20'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await store.audio.stop();
    store.dispose();
  });
}
