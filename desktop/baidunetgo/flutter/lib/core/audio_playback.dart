/// 应用级音频播放会话：退出播放页后音乐仍在响，外壳顶栏与播放页共用同一份
/// 状态。
///
/// Android 上真正的 ExoPlayer 在 Kotlin 侧（`BngAudioPlayer`，固定通道
/// `com.pengstem.baidunetgo/audio`），它不搭在任何页面视图上，所以弹出播放页
/// 只是关掉界面，播放器与声音都还在。这里保存当前会话、每 500 ms 问一次原生
/// 状态，并把变化发给监听者；外壳的顶栏与播放页都只读这一份状态。
///
/// 桌面（非 Android）没有内嵌播放器：[open] 直接返回 false，播放页沿用视频页
/// 的「交给系统播放器」回退（`openExternalPlayer`），外壳因此不会出现顶栏。
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'core_host.dart';
import 'models.dart';

/// 原生播放器 `state` 通道的一次快照。
///
/// 位置与时长是毫秒；[position] 会夹在 `[0, duration]` 内，时长未知（0）时
/// 只夹掉负数，免得原生偶尔报出的 -1 把进度条画到左边。旧版原生可能少字段：
/// 位置和时长沿用 [previous]，不因为缺键就把进度清零。
class AudioPlaybackState {
  final int position;
  final int duration;
  final int buffered;
  final bool playing;
  final bool buffering;
  final bool ended;
  final String error;
  final String errorCode;

  const AudioPlaybackState({
    this.position = 0,
    this.duration = 0,
    this.buffered = 0,
    this.playing = false,
    this.buffering = false,
    this.ended = false,
    this.error = '',
    this.errorCode = '',
  });

  factory AudioPlaybackState.fromStateMap(
    Map<String, dynamic> state, {
    AudioPlaybackState? previous,
  }) {
    final rawDuration = state.containsKey('duration')
        ? asInt(state['duration'])
        : (previous?.duration ?? 0);
    final duration = rawDuration < 0 ? 0 : rawDuration;
    var position = state.containsKey('position')
        ? asInt(state['position'])
        : (previous?.position ?? 0);
    if (position < 0) position = 0;
    if (duration > 0 && position > duration) position = duration;
    final rawBuffered = asInt(state['buffered']);
    final buffered = rawBuffered < 0 ? 0 : rawBuffered;
    return AudioPlaybackState(
      position: position,
      duration: duration,
      buffered: buffered,
      playing: state['playing'] == true,
      buffering: state['buffering'] == true,
      ended: state['ended'] == true,
      error: (state['error'] ?? '').toString(),
      errorCode: (state['errorCode'] ?? '').toString(),
    );
  }

  /// 时长未知时为 true（原生还在准备，或是一段没有总长的流）。
  bool get hasDuration => duration > 0;

  /// 进度 0..1；总长未知时返回 0。
  double get progress {
    if (duration <= 0) return 0;
    return (position.clamp(0, duration) / duration).clamp(0.0, 1.0).toDouble();
  }

  /// 已缓冲到总长的百分之几（0..100）；总长未知返回 0。
  int get bufferedPercent {
    if (duration <= 0) return 0;
    return (buffered.clamp(0, duration) / duration * 100).round();
  }

  bool get hasError => error.isNotEmpty;

  AudioPlaybackState copyWith({
    int? position,
    int? duration,
    int? buffered,
    bool? playing,
    bool? buffering,
    bool? ended,
    String? error,
    String? errorCode,
  }) => AudioPlaybackState(
    position: position ?? this.position,
    duration: duration ?? this.duration,
    buffered: buffered ?? this.buffered,
    playing: playing ?? this.playing,
    buffering: buffering ?? this.buffering,
    ended: ended ?? this.ended,
    error: error ?? this.error,
    errorCode: errorCode ?? this.errorCode,
  );

  @override
  bool operator ==(Object other) =>
      other is AudioPlaybackState &&
      other.position == position &&
      other.duration == duration &&
      other.buffered == buffered &&
      other.playing == playing &&
      other.buffering == buffering &&
      other.ended == ended &&
      other.error == error &&
      other.errorCode == errorCode;

  @override
  int get hashCode => Object.hash(
    position,
    duration,
    buffered,
    playing,
    buffering,
    ended,
    error,
    errorCode,
  );

  @override
  String toString() =>
      'AudioPlaybackState(position: $position, duration: $duration, '
      'playing: $playing, buffering: $buffering, error: $error)';
}

/// 毫秒写成 `0:07` / `12:34` / `1:02:03`。
String audioClock(int ms) {
  final d = Duration(milliseconds: ms < 0 ? 0 : ms);
  String two(int n) => n.toString().padLeft(2, '0');
  if (d.inHours > 0) {
    return '${d.inHours}:${two(d.inMinutes.remainder(60))}:'
        '${two(d.inSeconds.remainder(60))}';
  }
  return '${two(d.inMinutes)}:${two(d.inSeconds.remainder(60))}';
}

/// 音频类型的中文标签：按 MIME 判断，其次扩展名，最后只说「音频」。
String audioTypeLabel(String mime, String name) {
  final type = mime.toLowerCase();
  if (type.startsWith('audio/')) {
    if (type.contains('mpeg')) return 'MP3 音频';
    if (type.contains('wav')) return 'WAV 音频';
    if (type.contains('flac')) return 'FLAC 音频';
    if (type.contains('ogg') || type.contains('opus')) return 'OGG 音频';
    if (type.contains('mp4') || type.contains('m4a')) return 'M4A 音频';
    if (type.contains('aac')) return 'AAC 音频';
  }
  final i = name.lastIndexOf('.');
  if (i > 0 && i < name.length - 1) {
    final ext = name.substring(i + 1).toUpperCase();
    if (ext.isNotEmpty) return '$ext 音频';
  }
  return '音频';
}

/// 一个音频播放会话（AppStore 持有，外壳与播放页共用）。
class AudioPlaybackController extends ChangeNotifier {
  AudioPlaybackController({
    @visibleForTesting MethodChannel? channel,
    @visibleForTesting bool? android,
  }) : _channel = channel,
       _androidOverride = android;

  /// 原生播放器通道（Kotlin 侧 `BngAudioPlayer`）。固定名字，不按视图 id
  /// 派生：播放器不是视图，一个进程只有一个。
  static const MethodChannel channel = MethodChannel(
    'com.pengstem.baidunetgo/audio',
  );

  /// 播放中轮询原生状态的间隔。太密会一直重画顶栏，太疏进度会跳。
  static const Duration pollInterval = Duration(milliseconds: 500);

  final MethodChannel? _channel;
  final bool? _androidOverride;

  BngFile? _file;
  String _url = '';
  String _mime = '';
  bool _active = false;
  bool _opening = false;
  String _openError = '';
  bool _playIntent = true;
  bool _disposed = false;
  int _session = 0;
  AudioPlaybackState _state = const AudioPlaybackState();
  Timer? _ticker;

  /// 原生播放器是否可用（只有 Android 有；测试可覆盖）。
  bool get android => _androidOverride ?? PlatformBridge.isAndroid;

  /// 当前会话的文件；没有会话时为 null。
  BngFile? get file => _file;

  /// 当前会话的流地址（Go 回环服务器）与 MIME。
  String get url => _url;
  String get mime => _mime;

  /// 有会话（顶栏显示、播放页接着用）。
  bool get active => _active;

  /// 正在开新会话（`setUrl` 还没回来）。
  bool get opening => _opening;

  AudioPlaybackState get state => _state;
  bool get playing => _state.playing;
  bool get buffering => _state.buffering;
  bool get ended => _state.ended;

  /// 播放器报的错，其次是启动失败（通道不可用之类）。
  String get error => _state.error.isNotEmpty ? _state.error : _openError;
  String get errorCode => _state.errorCode;

  /// 缓冲时播放器已经不是 isPlaying，但用户的意图仍是播放：按钮该显示暂停。
  bool get showPause => _state.playing || (_state.buffering && _playIntent);

  /// 开始（或切换）一个音频会话。Android 上返回 true；桌面没有内嵌播放器，
  /// 返回 false，让调用方走「交给系统播放器」。
  ///
  /// 同一个文件再次打开时只刷新一次状态，不从头重播——从顶栏点回播放页就是
  /// 这种情况。失败时 [error] 有中文原因，会话会被收起（顶栏不出现）。
  Future<bool> open({
    required BngFile file,
    required String url,
    String mime = '',
    bool force = false,
  }) async {
    if (!android || url.isEmpty) return false;
    if (!force && _active && _file?.path == file.path && _url == url) {
      await refresh();
      return true;
    }
    _session++;
    _file = file;
    _url = url;
    _mime = mime;
    _active = true;
    _opening = true;
    _openError = '';
    _playIntent = true;
    _state = const AudioPlaybackState(buffering: true, playing: true);
    _notify();
    _startTicker();
    try {
      await _ch.invokeMethod<void>('setUrl', {
        'url': url,
        'mime': mime,
        'position': 0,
        'playing': true,
      });
    } catch (e) {
      _opening = false;
      _active = false;
      _openError = '内置播放器不可用：$e';
      _stopTicker();
      _notify();
      return false;
    }
    if (_disposed || !_active) return false;
    _opening = false;
    _notify();
    await refresh();
    return true;
  }

  /// 重新要一次原生状态。轮询与页面上的手动刷新都走这里。
  Future<void> refresh() async {
    if (!_active) return;
    final session = _session;
    try {
      final map = await _ch.invokeMapMethod<String, dynamic>('state');
      if (_disposed || !_active || session != _session || map == null) return;
      final next = AudioPlaybackState.fromStateMap(map, previous: _state);
      if (next == _state) return;
      _state = next;
      _notify();
    } catch (_) {
      // 原生播放器还没挂载好或已释放：下一拍再问。
    }
  }

  /// 播放/暂停；播完后再按一次从头播。
  Future<void> toggle() async {
    if (!_active) return;
    if (_state.ended) {
      _playIntent = true;
      _state = _state.copyWith(
        position: 0,
        playing: true,
        buffering: true,
        ended: false,
      );
      _notify();
      await _call('seekTo', 0);
      await _call('play');
    } else if (_playIntent) {
      _playIntent = false;
      _state = _state.copyWith(playing: false);
      _notify();
      await _call('pause');
    } else {
      _playIntent = true;
      _state = _state.copyWith(playing: true, buffering: true);
      _notify();
      await _call('play');
    }
    await refresh();
  }

  /// 跳到 [ms] 毫秒（夹在 `[0, duration]` 内）。
  Future<void> seek(int ms) async {
    if (!_active) return;
    var target = ms < 0 ? 0 : ms;
    if (_state.duration > 0 && target > _state.duration) {
      target = _state.duration;
    }
    _state = _state.copyWith(position: target, ended: false);
    _notify();
    await _call('seekTo', target);
    await refresh();
  }

  /// 关掉会话：停止播放、收起顶栏。关闭按钮与注销都调它。
  Future<void> stop() async {
    final had = _active;
    _session++;
    _active = false;
    _opening = false;
    _openError = '';
    _file = null;
    _url = '';
    _mime = '';
    _playIntent = true;
    _state = const AudioPlaybackState();
    _stopTicker();
    if (had) _notify();
    if (had) await _call('stop');
  }

  @override
  void dispose() {
    _disposed = true;
    _active = false;
    _session++;
    _stopTicker();
    super.dispose();
  }

  Future<void> _call(String method, [Object? arg]) async {
    try {
      await _ch.invokeMethod<void>(method, arg);
    } catch (_) {
      // 没有原生实现（桌面、测试、旧版核心）时静默：会话状态自己会收尾。
    }
  }

  void _startTicker() {
    _ticker?.cancel();
    _ticker = Timer.periodic(pollInterval, (_) => refresh());
  }

  void _stopTicker() {
    _ticker?.cancel();
    _ticker = null;
  }

  MethodChannel get _ch => _channel ?? channel;

  void _notify() {
    if (!_disposed) notifyListeners();
  }
}
