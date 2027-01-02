/// 内置视频播放器：ExoPlayer（Android 平台视图）+ Flutter 画的控制层
/// （进度条、播放/暂停、时间、画质切换、隐藏控件）。
///
/// 不用 pub 上的 video_player 插件：它要拉 media3 1.9.2 与 DASH/RTSP/
/// SmoothStreaming 三个用不到的扩展，而这里只需要「换 URL、seek、读进度」。
/// 桌面没有内嵌播放器，直接交给系统播放器（mpv / VLC）。
///
/// 音频走同一个页面的 [VideoPlayerPage.audio] 模式：Android 上真正的播放器
/// 在应用级的 `BngAudioPlayer` 里（不是这个页面），所以退出页面后声音继续，
/// 外壳顶栏接着显示进度；这个页面只是那份会话的一个观察者。
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/audio_playback.dart';
import '../core/core_host.dart';
import '../core/models.dart';
import '../core/store.dart';
import '../design/tokens.dart';
import '../design/widgets.dart';

/// 画质切换的保护时间：超过这个时间还在缓冲，就退回原画。
const Duration kQualitySwitchTimeout = Duration(seconds: 12);

/// 是否是 Go 回环流服务器提供的 HLS 播放列表。
bool isHlsUrl(String url) {
  if (url.isEmpty) return false;
  final path = Uri.tryParse(url)?.path ?? url;
  return path.toLowerCase().endsWith('.m3u8');
}

/// 交给 ExoPlayer 的 MIME。HLS 明确标成 m3u8，不再让它只靠 URL 后缀去猜；
/// 原画可能是 mkv/webm，返回空串让 ExoPlayer 自己判断；mp4 直接标出来。
String qualityMime(String url) {
  if (isHlsUrl(url)) return 'application/x-mpegURL';
  final path = (Uri.tryParse(url)?.path ?? url).toLowerCase();
  if (path.endsWith('.mp4') || path.endsWith('.m4v')) return 'video/mp4';
  return '';
}

/// 从画质的 type/label 里取分辨率（1080/720/480/360）；原画或取不到返回 0。
int qualityHeight(VideoQuality quality) {
  final m = RegExp(r'(1080|720|480|360)')
      .firstMatch('${quality.type} ${quality.label}');
  return m == null ? 0 : int.parse(m.group(1)!);
}

/// 画质超时后的下一档：1080/720 → 480 → 360 → 原画。返回 null 表示已经在
/// 原画、没有更低的档位可退。
///
/// 只按当前失败的那一档往下走一步，分辨率严格递减，所以调用方每超时一次
/// 最多退一档，不会在两档之间来回跳。
int? nextFallbackQualityIndex(List<VideoQuality> qualities, int failed) {
  if (failed <= 0 || failed >= qualities.length) return null;

  int? indexOfHeight(int height) {
    for (var i = 0; i < qualities.length; i++) {
      if (qualityHeight(qualities[i]) == height) return i;
    }
    return null;
  }

  final height = qualityHeight(qualities[failed]);
  final i480 = indexOfHeight(480);
  final i360 = indexOfHeight(360);
  if ((height == 1080 || height == 720 || height == 0) &&
      i480 != null &&
      i480 != failed) {
    return i480;
  }
  if ((height == 1080 || height == 720 || height == 480 || height == 0) &&
      i360 != null &&
      i360 != failed) {
    return i360;
  }
  return 0;
}

/// 最低画质的序号：网盘给的画质列表是 [原画, ...转码从高到低]（Go 侧
/// `Service.VideoSession` 的顺序），所以最后一档就是最低画质；只有原画、
/// 或列表为空时仍是 0。
///
/// 移动流量下文件页用它给播放页挑初始画质，和设置里的「流量下播放最低画质」
/// 一起生效；纯函数，方便单测。
int lowestQualityIndex(List<VideoQuality> qualities) {
  if (qualities.length <= 1) return 0;
  return qualities.length - 1;
}

/// 平台视图 `state` 通道的一次快照。抽成纯数据，方便单测解析。
class VideoPlaybackState {
  final int position;
  final int duration;

  /// ExoPlayer 的 bufferedPosition（绝对位置，毫秒）。
  final int buffered;

  /// 原生侧最近 2 秒内真实字节样本算出的码率（bit/s），过期或未知为 0。
  final int bandwidth;
  final bool playing;
  final bool buffering;
  final bool ended;
  final String error;
  final String errorCode;

  const VideoPlaybackState({
    this.position = 0,
    this.duration = 0,
    this.buffered = 0,
    this.bandwidth = 0,
    this.playing = false,
    this.buffering = false,
    this.ended = false,
    this.error = '',
    this.errorCode = '',
  });

  /// 解析原生 state map。旧版原生可能少字段（版本错配）：位置和时长沿用
  /// [previous]，不要因为缺键就把进度清零。
  factory VideoPlaybackState.fromStateMap(
    Map<String, dynamic> state, {
    VideoPlaybackState? previous,
  }) => VideoPlaybackState(
    position: state.containsKey('position')
        ? asInt(state['position'])
        : (previous?.position ?? 0),
    duration: state.containsKey('duration')
        ? asInt(state['duration'])
        : (previous?.duration ?? 0),
    buffered: asInt(state['buffered']),
    bandwidth: asInt(state['bandwidth']),
    playing: state['playing'] == true,
    buffering: state['buffering'] == true,
    ended: state['ended'] == true,
    error: (state['error'] ?? '').toString(),
    errorCode: (state['errorCode'] ?? '').toString(),
  );
}

/// 已缓冲到视频的百分之几（0..100）；时长未知返回 0。
///
/// [bufferedPosition] 是 ExoPlayer 的 bufferedPosition：已缓冲到的绝对位置
/// （毫秒），所以直接除以总时长。
double bufferedPercent(int bufferedPosition, int duration) {
  if (duration <= 0 || bufferedPosition < 0) return 0;
  return (bufferedPosition.clamp(0, duration) / duration * 100)
      .clamp(0, 100)
      .toDouble();
}

/// 当前位置之后又缓冲了 [ahead] 毫秒时，已缓冲到的百分比。
///
/// 有些播放器只报「缓冲了多少」而不是绝对位置；两者换算成同一个口径。
double bufferedAheadPercent(int position, int ahead, int duration) =>
    bufferedPercent(position + ahead, duration);

/// 缓冲提示文案：「正在缓冲 42% · 1.2 MB/s」。时长或码率未知时省略对应部分。
///
/// ExoPlayer 的 `buffered` 是绝对位置，直接除以总时长；如果某个平台报的是
/// 「当前位置之后又缓冲了多少」（小于 position），按相对量换算，两种口径
/// 得到的百分比一致。
String bufferStatusText({
  required int position,
  required int buffered,
  required int duration,
  required int bandwidth,
  int cacheBandwidth = 0,
  int downloadBandwidth = 0,
}) {
  final percent = buffered < position
      ? bufferedAheadPercent(position, buffered, duration)
      : bufferedPercent(buffered, duration);
  final head = duration > 0 ? '正在缓冲 ${percent.round()}%' : '正在缓冲…';
  final parts = <String>[];
  final cache = formatBps(cacheBandwidth);
  if (cache.isNotEmpty) parts.add('缓存速度 $cache');
  final download = formatBps(downloadBandwidth);
  if (download.isNotEmpty) parts.add('下载速度 $download');
  if (parts.isEmpty) {
    final speed = formatBps(bandwidth);
    if (speed.isNotEmpty) parts.add(speed);
  }
  return parts.isEmpty ? head : '$head · ${parts.join(' · ')}';
}

/// 顶部状态行的速度摘要：「缓存速度 1.0 MB/s · 下载速度 1.2 MB/s」。
/// 某个值未知（<=0）时省略该部分；两者都未知时返回空串（不画这行）。
String videoSpeedSummary({
  required int cacheBandwidth,
  required int downloadBandwidth,
}) {
  final parts = <String>[];
  final cache = formatBps(cacheBandwidth);
  if (cache.isNotEmpty) parts.add('缓存速度 $cache');
  final download = formatBps(downloadBandwidth);
  if (download.isNotEmpty) parts.add('下载速度 $download');
  return parts.join(' · ');
}

/// 把原生带宽采样和 bufferedPosition 的增长变成界面上显示的网速（bit/s）。
///
/// ExoPlayer 的 `getBitrateEstimate()` 只是估算：刚开始播放时它给的是按网络
/// 类型猜的种子值（可能 1 Mbit/s），停住不读数据时也不会自己衰减。原生侧
/// 现在只在最近 2 秒收到过真实字节样本时才返回 bandwidth；这里再兜一层：
/// 原生值和缓冲增长都超过 2 秒没有新样本就当作未知，返回 0，绝不显示陈旧
/// 速度。
///
/// 原生没有可用值时，用 `bufferedPosition` 的增长折算：文件平均码率
/// （size/duration，字节每媒体毫秒）× 缓冲增长（媒体毫秒/真实毫秒）。HLS
/// 转码流的实际码率可能和原文件不同，所以这只是估算，优先用原生采样。
class VideoSpeedTracker {
  static const Duration staleAfter = Duration(milliseconds: 2000);

  int _lastBuffered = 0;
  int _lastBandwidth = 0;
  int _lastSampleAt = 0;
  int _nativeAt = 0;
  int _measuredBps = 0;
  int _measuredAt = 0;

  /// 最近一次 [update] 得到的两种速度（bit/s）：缓冲增长折算的缓存速度与
  /// 原生真实样本的下载速度；过期或未知为 0。
  int cacheBandwidth = 0;
  int downloadBandwidth = 0;

  /// 换源/重试时清掉历史，避免拿上一个视频的缓冲增长算速度。
  void reset() {
    _lastBuffered = 0;
    _lastBandwidth = 0;
    _lastSampleAt = 0;
    _nativeAt = 0;
    _measuredBps = 0;
    _measuredAt = 0;
    cacheBandwidth = 0;
    downloadBandwidth = 0;
  }

  /// 吃进一次 state 快照，返回应显示的 bit/s；0 表示未知/已过期。
  int update({
    required int bandwidth,
    required int buffered,
    required int duration,
    required int fileSize,
    required int nowMs,
  }) {
    var active = false;
    if (_lastSampleAt != 0) {
      final dt = nowMs - _lastSampleAt;
      final grew = buffered - _lastBuffered;
      if (dt > 0 && grew > 0) {
        active = true;
        if (duration > 0 && fileSize > 0) {
          final bytesPerMediaMs = fileSize / duration;
          final bps = bytesPerMediaMs * grew / dt * 1000 * 8;
          if (bps.isFinite && bps > 0) {
            _measuredBps = bps.round();
            _measuredAt = nowMs;
          }
        }
      }
    }
    if (bandwidth > 0 && (bandwidth != _lastBandwidth || active)) {
      _nativeAt = nowMs;
    }
    if (bandwidth <= 0) _nativeAt = 0;
    _lastBandwidth = bandwidth;
    _lastBuffered = buffered;
    _lastSampleAt = nowMs;

    final staleMs = staleAfter.inMilliseconds;
    downloadBandwidth = bandwidth > 0 &&
            _nativeAt != 0 &&
            nowMs - _nativeAt <= staleMs
        ? bandwidth
        : 0;
    cacheBandwidth = _measuredBps > 0 &&
            _measuredAt != 0 &&
            nowMs - _measuredAt <= staleMs
        ? _measuredBps
        : 0;
    if (downloadBandwidth > 0) return downloadBandwidth;
    if (cacheBandwidth > 0) return cacheBandwidth;
    return 0;
  }
}

class VideoPlayerPage extends StatefulWidget {
  const VideoPlayerPage({
    super.key,
    required this.store,
    required this.file,
    required this.qualities,
    this.initialQuality = 0,
    this.debugChannel,
  }) : audio = false,
       url = '',
       mime = '';

  /// 音频模式：复用同一套页面与同一个播放器，但只画音频该有的东西（文件
  /// 信息、播放/暂停、进度与时间），不画画质、全屏与网速。Android 上播放器
  /// 是应用级的，退出这个页面后仍在播；桌面没有内嵌播放器，交给系统播放器。
  const VideoPlayerPage.audio({
    super.key,
    required this.store,
    required this.file,
    required this.url,
    this.mime = '',
  }) : audio = true,
       qualities = const [],
       initialQuality = 0,
       debugChannel = null;

  final AppStore store;
  final BngFile file;
  final List<VideoQuality> qualities;

  /// 打开时停在第几档画质。文件页在移动流量下（且设置允许）传最低画质，
  /// 其余情况是 0（原画）。用户之后自己换画质，绝不被改回来。
  final int initialQuality;

  /// 音频流的回环地址与 MIME（只有 [audio] 模式用）。
  final String url;
  final String mime;

  /// 是否是音频模式。
  final bool audio;

  /// 只给 widget 测试注入一个假的平台通道，正常运行时为 null。
  @visibleForTesting
  final MethodChannel? debugChannel;

  @override
  State<VideoPlayerPage> createState() => _VideoPlayerPageState();
}

class _VideoPlayerPageState extends State<VideoPlayerPage> {
  static const _viewType = 'bng/video';
  final GlobalKey _viewKey = GlobalKey();
  MethodChannel? _channel;
  int _quality = 0;
  /// 自动选了最低画质时的那句说明（空串表示没自动选）；用户手动换画质后
  /// 就撤掉，因为它说的「已选」不再成立。
  String _autoQualityHint = '';
  bool _playing = true;
  bool _buffering = true;
  bool _ended = false;
  String _error = '';
  String _errorCode = '';
  int _position = 0;
  int _duration = 0;
  int _buffered = 0;
  int _bandwidth = 0;
  int _cacheBandwidth = 0;
  int _downloadBandwidth = 0;
  final VideoSpeedTracker _speedTracker = VideoSpeedTracker();
  VideoPlaybackState? _lastState;
  bool _controls = true;
  Timer? _ticker;
  bool _openedExternally = false;
  bool _fullscreen = false;
  bool _playIntent = true;
  int? _switchTarget;
  DateTime? _switchStartedAt;
  Timer? _switchWatchdog;
  int _fallbackDepth = 0;
  /// 音频模式里拖动进度条时的临时值（松手前只动画面，不去 seek 原生）。
  double? _audioSeek;
  /// 音频会话正在起来（第一帧别先闪一下「播放已停止」）。
  bool _audioStarting = false;

  @override
  void initState() {
    super.initState();
    // 移动流量下文件页已经按设置挑好初始画质；只有一档时它仍然是 0。
    final initial = widget.qualities.isEmpty
        ? 0
        : widget.initialQuality.clamp(0, widget.qualities.length - 1);
    _quality = initial;
    if (!widget.audio && initial > 0) {
      _autoQualityHint = '移动流量下已选最低画质';
    }
    if (widget.audio) {
      _initAudio();
      return;
    }
    if (!PlatformBridge.isAndroid) {
      // 桌面直接交给系统播放器（路径与画质切换都重新打开一次）。
      _openedExternally = true;
      _buffering = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        openExternalPlayer(_current.url, title: widget.file.name);
      });
      return;
    }
    _channel = widget.debugChannel;
    _ticker = Timer.periodic(const Duration(milliseconds: 400), (_) => _poll());
    // 触摸不再常驻控制层：AndroidView 上面盖了一层透明手势层（见 build），
    // 单点切换控制层、双击播放/暂停。
  }

  /// 音频模式：Android 上把会话交给 AppStore 里的应用级控制器（页面只是它
  /// 的一个观察者，退出页面不会停止播放）；桌面和视频一样交给系统播放器。
  void _initAudio() {
    if (!PlatformBridge.isAndroid) {
      _openedExternally = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) openExternalPlayer(widget.url, title: widget.file.name);
      });
      return;
    }
    _audioStarting = true;
    WidgetsBinding.instance.addPostFrameCallback((_) => _startAudio());
  }

  /// 打开音频会话。已经在播同一个文件时只刷新状态，不从头重播（从顶栏点
  /// 回播放页就是这种情况）。
  Future<void> _startAudio({bool force = false}) async {
    final controller = widget.store.audio;
    if (!force &&
        controller.active &&
        controller.file?.path == widget.file.path) {
      await controller.refresh();
      if (mounted) setState(() => _audioStarting = false);
      return;
    }
    if (mounted) setState(() => _audioStarting = true);
    await controller.open(
      file: widget.file,
      url: widget.url,
      mime: widget.mime,
      force: force,
    );
    if (mounted) setState(() => _audioStarting = false);
  }

  @override
  void dispose() {
    _ticker?.cancel();
    _clearSwitch();
    if (_fullscreen) {
      _fullscreen = false;
      unawaited(_restoreSystemChrome());
    }
    super.dispose();
  }

  VideoQuality get _current => widget.qualities.isEmpty
      ? const VideoQuality(type: 'original', label: '原画', url: '')
      : widget.qualities[_quality.clamp(0, widget.qualities.length - 1)];

  /// 缓冲时播放器已经不是 isPlaying，但用户的意图仍是播放，按钮应显示暂停。
  bool get _showPause => _playing || (_buffering && _playIntent);

  Future<void> _poll() async {
    final ch = _channel;
    if (ch == null) return;
    try {
      final state = await ch.invokeMapMethod<String, dynamic>('state');
      if (state == null || !mounted) return;
      final snapshot = VideoPlaybackState.fromStateMap(
        state,
        previous: _lastState,
      );
      _lastState = snapshot;
      final ended = snapshot.ended;
      final error = snapshot.error;
      final buffering = snapshot.buffering;
      // 切换画质后，一旦不再缓冲（或报错）就撤掉超时保护；报错时由错误
      // 面板负责，不再偷偷回退。
      if (_switchTarget != null) {
        final started = _switchStartedAt;
        final settled =
            started != null &&
            DateTime.now().difference(started) >
                const Duration(milliseconds: 700);
        if (error.isNotEmpty || (settled && !buffering)) {
          _clearSwitch();
          // 这一轮切换结束了（成功或报错），下一次手动选画质重新开始退档。
          _fallbackDepth = 0;
        }
      }
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final speed = _speedTracker.update(
        bandwidth: snapshot.bandwidth,
        buffered: snapshot.buffered,
        duration: snapshot.duration,
        fileSize: widget.file.size,
        nowMs: nowMs,
      );
      setState(() {
        _position = snapshot.position;
        _duration = snapshot.duration;
        _buffered = snapshot.buffered;
        _bandwidth = speed;
        _cacheBandwidth = _speedTracker.cacheBandwidth;
        _downloadBandwidth = _speedTracker.downloadBandwidth;
        _playing = snapshot.playing;
        _buffering = buffering;
        _ended = ended;
        _error = error;
        _errorCode = snapshot.errorCode;
      });
    } catch (_) {
      // 视图还没挂载好，下一拍再试。
    }
  }

  Future<void> _call(String method, [Object? arg]) async {
    final ch = _channel;
    if (ch == null) return;
    try {
      await ch.invokeMethod<void>(method, arg);
    } catch (_) {}
  }

  Future<void> _togglePlay() async {
    if (_ended) {
      _playIntent = true;
      await _call('seekTo', 0);
      await _call('play');
    } else if (_playIntent) {
      _playIntent = false;
      await _call('pause');
    } else {
      _playIntent = true;
      await _call('play');
    }
    await _poll();
  }

  Future<void> _seekTo(int ms) async {
    await _call('seekTo', ms);
    await _poll();
  }

  Future<void> _switchQuality(int index) async {
    if (index == _quality) return;
    // 一次只切一个：上一次还没落地时忽略新的选择，避免两条 setUrl 互相打架。
    if (_switchTarget != null) return;
    // 用户自己挑了画质：那句「移动流量下已选最低画质」不再成立。
    if (_autoQualityHint.isNotEmpty) {
      setState(() => _autoQualityHint = '');
    }
    // 手动选画质是新一轮尝试，重置自动退档的深度。
    _fallbackDepth = 0;
    if (!PlatformBridge.isAndroid) {
      setState(() => _quality = index);
      openExternalPlayer(_current.url, title: widget.file.name);
      return;
    }
    await _openQuality(index, switching: true);
  }

  /// 让平台视图切到 [index] 画质，从当前进度继续。切换画质和错误重试都走
  /// 这里：Dart 把位置、播放意图和 MIME 一起送过去，原生一次
  /// `setMediaItem(item, position)` 完成换源，不留下“换了一半”的状态。
  Future<void> _openQuality(int index, {bool switching = false}) async {
    final last = widget.qualities.isEmpty ? 0 : widget.qualities.length - 1;
    final target = index.clamp(0, last);
    final url = widget.qualities.isEmpty ? '' : widget.qualities[target].url;
    final ended = _ended;
    final start = ended ? 0 : _position;
    final playing = ended ? true : _playIntent;
    if (ended) _playIntent = true;
    if (switching) _clearSwitch();
    setState(() {
      _quality = target;
      _buffering = true;
      _ended = false;
      _error = '';
      _errorCode = '';
      _buffered = 0;
      _bandwidth = 0;
      _cacheBandwidth = 0;
      _downloadBandwidth = 0;
      _lastState = null;
      _speedTracker.reset();
      if (switching) _switchTarget = target;
    });
    if (url.isEmpty || !PlatformBridge.isAndroid) {
      setState(() => _buffering = false);
      return;
    }
    await _call('setUrl', {
      'url': url,
      'position': start,
      'playing': playing,
      'mime': qualityMime(url),
    });
    if (!mounted) return;
    if (switching) {
      _switchStartedAt = DateTime.now();
      _switchWatchdog = Timer(kQualitySwitchTimeout, _onSwitchTimeout);
    }
    await _poll();
  }

  /// 画质切换超时：每次只沿 1080/720 → 480 → 360 → 原画 退一档，并明确
  /// 告诉用户，而不是一直转圈。`_fallbackDepth` 记录本轮手动选择已经自动
  /// 退了几档，作为防循环的安全阀；正常路径上分辨率严格递减，不会回头。
  Future<void> _onSwitchTimeout() async {
    if (!mounted || _switchTarget == null) return;
    final failed = _switchTarget!;
    _clearSwitch();
    final next = _fallbackDepth > 3
        ? null
        : nextFallbackQualityIndex(widget.qualities, failed);
    if (next == null) {
      // 已经在原画（或退档到了尽头）：没有更低的档位，亮出错误让用户重试。
      setState(() {
        _buffering = false;
        _error = '画质切换超时';
      });
      _fallbackDepth = 0;
      return;
    }
    final notice = _fallbackNotice(next);
    debugPrint(
      'BngVideo: 画质 ${_qualityName(failed)} 超时，自动退到 '
      '${_qualityName(next)}（第 ${_fallbackDepth + 1} 档）',
    );
    _fallbackDepth += 1;
    await _openQuality(next, switching: true);
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)
        ?.showSnackBar(SnackBar(content: Text(notice)));
  }

  String _qualityName(int index) {
    final q = widget.qualities[index];
    return q.label.isEmpty ? q.type : q.label;
  }

  String _fallbackNotice(int index) {
    switch (qualityHeight(widget.qualities[index])) {
      case 480:
        return '画质切换超时，已切到 流畅 480P';
      case 360:
        return '画质切换超时，已切到 省流 360P';
      default:
        return '画质切换超时，已回到原画';
    }
  }

  void _clearSwitch() {
    _switchWatchdog?.cancel();
    _switchWatchdog = null;
    _switchTarget = null;
    _switchStartedAt = null;
  }

  Future<void> _retry() async {
    if (!PlatformBridge.isAndroid) return;
    _fallbackDepth = 0;
    await _openQuality(_quality);
  }

  Future<void> _toggleFullscreen() async {
    if (!PlatformBridge.isAndroid) return;
    if (_fullscreen) {
      setState(() => _fullscreen = false);
      await _restoreSystemChrome();
      return;
    }
    setState(() => _fullscreen = true);
    try {
      await SystemChrome.setPreferredOrientations(const [
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    } catch (_) {
      // 测试或没有 Android 宿主时忽略。
    }
  }

  Future<void> _restoreSystemChrome() async {
    try {
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
      await SystemChrome.setPreferredOrientations(DeviceOrientation.values);
    } catch (_) {
      // 测试或没有 Android 宿主时忽略。
    }
  }

  void _toggleControls() {
    if (!PlatformBridge.isAndroid) return;
    setState(() => _controls = !_controls);
  }

  String _clock(int ms) {
    final d = Duration(milliseconds: ms < 0 ? 0 : ms);
    String two(int n) => n.toString().padLeft(2, '0');
    if (d.inHours > 0) {
      return '${d.inHours}:${two(d.inMinutes.remainder(60))}:${two(d.inSeconds.remainder(60))}';
    }
    return '${two(d.inMinutes)}:${two(d.inSeconds.remainder(60))}';
  }

  // --- 音频模式 -------------------------------------------------------

  /// 音频模式的整页：设计系统配色（不是视频的全屏黑），顶部返回 + 文件名，
  /// 中间是文件信息与状态，底部是进度、时间与播放/暂停；画质、全屏、网速这
  /// 些只有视频才有的控件都不画。桌面没有内嵌播放器，中间换成和视频页一样的
  /// 「交给系统播放器」面板。
  Widget _audioBuild(BuildContext context) {
    final controller = widget.store.audio;
    return Scaffold(
      backgroundColor: c.background,
      body: SafeArea(
        child: Column(
          children: [
            _audioHeader(context),
            Expanded(
              child: ListenableBuilder(
                listenable: controller,
                builder: (context, _) {
                  if (PlatformBridge.isAndroid && controller.active) {
                    return _audioActive(controller);
                  }
                  return _audioFallback(controller);
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _audioHeader(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 4, BngSpace.lg, 4),
      child: Row(
        children: [
          IconButton(
            tooltip: '返回（继续播放）',
            icon: const Icon(Icons.arrow_back_rounded),
            color: c.text,
            onPressed: () => Navigator.of(context).pop(),
          ),
          const SizedBox(width: BngSpace.xs),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  widget.file.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: BngType.bodyStrong.copyWith(color: c.text),
                ),
                Text(
                  audioTypeLabel(widget.mime, widget.file.name),
                  style: BngType.tiny.copyWith(color: c.muted),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _audioActive(AudioPlaybackController controller) {
    final state = controller.state;
    return Column(
      children: [
        Expanded(child: _audioInfo(state, controller)),
        _audioControls(state, controller),
      ],
    );
  }

  Widget _audioInfo(
    AudioPlaybackState state,
    AudioPlaybackController controller,
  ) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(
          horizontal: BngSpace.xl,
          vertical: BngSpace.lg,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 116,
              height: 116,
              decoration: BoxDecoration(
                color: c.accent.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(BngSpace.radiusXl),
              ),
              child: Icon(
                Icons.music_note_rounded,
                size: 56,
                color: c.accent,
              ),
            ),
            const SizedBox(height: BngSpace.lg),
            Text(
              widget.file.name,
              maxLines: 2,
              textAlign: TextAlign.center,
              overflow: TextOverflow.ellipsis,
              style: BngType.heading.copyWith(color: c.text),
            ),
            const SizedBox(height: 6),
            Text(
              _audioMeta(state),
              textAlign: TextAlign.center,
              style: BngType.small.copyWith(color: c.muted),
            ),
            const SizedBox(height: BngSpace.md),
            _audioStatus(state, controller),
          ],
        ),
      ),
    );
  }

  /// 「WAV 音频 · 153 KB · 时长 0:06」。
  String _audioMeta(AudioPlaybackState state) {
    final parts = <String>[
      audioTypeLabel(widget.mime, widget.file.name),
      widget.store.formatSize(widget.file.size),
    ];
    if (state.hasDuration) parts.add('时长 ${audioClock(state.duration)}');
    return parts.join(' · ');
  }

  Widget _audioStatus(
    AudioPlaybackState state,
    AudioPlaybackController controller,
  ) {
    final error = controller.error;
    if (error.isNotEmpty) {
      final text = state.errorCode.isEmpty
          ? error
          : '$error（${state.errorCode}）';
      return Column(
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.error_outline_rounded, size: 16, color: c.danger),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  text,
                  textAlign: TextAlign.center,
                  style: BngType.small.copyWith(color: c.danger),
                ),
              ),
            ],
          ),
          const SizedBox(height: BngSpace.md),
          Wrap(
            spacing: 10,
            runSpacing: 8,
            alignment: WrapAlignment.center,
            children: [
              BngButton(
                '重试',
                icon: Icons.refresh_rounded,
                onPressed: PlatformBridge.isAndroid
                    ? () => _startAudio(force: true)
                    : null,
              ),
              BngButton(
                '用系统播放器打开',
                filled: false,
                icon: Icons.open_in_new_rounded,
                onPressed: () =>
                    openExternalPlayer(widget.url, title: widget.file.name),
              ),
            ],
          ),
        ],
      );
    }
    final String text;
    if (state.buffering && !controller.showPause) {
      text = state.hasDuration
          ? '正在缓冲 ${state.bufferedPercent}%'
          : '正在缓冲…';
    } else if (state.ended) {
      text = '已播完';
    } else if (controller.showPause) {
      text = '正在播放';
    } else {
      text = '已暂停';
    }
    return Text(
      text,
      key: const ValueKey('audio-page-status'),
      style: BngType.small.copyWith(color: c.muted),
    );
  }

  Widget _audioControls(
    AudioPlaybackState state,
    AudioPlaybackController controller,
  ) {
    final duration = state.duration;
    final max = duration > 0 ? duration.toDouble() : 1.0;
    final value = _audioSeek ??
        (duration > 0 ? state.position.clamp(0, duration).toDouble() : 0.0);
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        BngSpace.md,
        0,
        BngSpace.md,
        BngSpace.lg,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackHeight: 3,
              activeTrackColor: c.accent,
              thumbColor: c.accent,
              inactiveTrackColor: c.surfaceHigher,
              overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
            ),
            child: Slider(
              key: const ValueKey('audio-page-slider'),
              min: 0,
              max: max,
              value: value,
              onChanged: (v) => setState(() => _audioSeek = v),
              onChangeEnd: (v) {
                setState(() => _audioSeek = null);
                controller.seek(v.round());
              },
            ),
          ),
          Row(
            children: [
              Text(
                audioClock(state.position),
                key: const ValueKey('audio-page-position'),
                style: BngType.tiny.copyWith(color: c.muted),
              ),
              Expanded(
                child: Center(
                  child: Container(
                    width: 64,
                    height: 64,
                    decoration: BoxDecoration(
                      color: c.accent,
                      shape: BoxShape.circle,
                    ),
                    child: IconButton(
                      key: const ValueKey('audio-page-play'),
                      tooltip: controller.showPause ? '暂停' : '播放',
                      iconSize: 34,
                      color: c.onAccent,
                      icon: Icon(
                        state.ended
                            ? Icons.replay_rounded
                            : (controller.showPause
                                  ? Icons.pause_rounded
                                  : Icons.play_arrow_rounded),
                      ),
                      onPressed: controller.toggle,
                    ),
                  ),
                ),
              ),
              Text(
                duration > 0 ? audioClock(duration) : '--:--',
                key: const ValueKey('audio-page-duration'),
                style: BngType.tiny.copyWith(color: c.muted),
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// 桌面（没有内嵌播放器）或 Android 上会话还没起来/已经失败时的内容。
  Widget _audioFallback(AudioPlaybackController controller) {
    if (_audioStarting || controller.opening) {
      return const Center(child: BngLoading(label: '正在打开播放器…'));
    }
    if (!PlatformBridge.isAndroid) {
      return _externalPlayerPanel(widget.url, dark: false);
    }
    final error = controller.error;
    if (error.isNotEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(BngSpace.xl),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.error_outline_rounded, size: 36, color: c.danger),
              const SizedBox(height: BngSpace.md),
              Text(
                error,
                textAlign: TextAlign.center,
                style: BngType.small.copyWith(color: c.danger),
              ),
              const SizedBox(height: BngSpace.lg),
              Wrap(
                spacing: 10,
                runSpacing: 8,
                alignment: WrapAlignment.center,
                children: [
                  BngButton(
                    '重试',
                    icon: Icons.refresh_rounded,
                    onPressed: () => _startAudio(force: true),
                  ),
                  BngButton(
                    '用系统播放器打开',
                    filled: false,
                    icon: Icons.open_in_new_rounded,
                    onPressed: () => openExternalPlayer(
                      widget.url,
                      title: widget.file.name,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      );
    }
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(BngSpace.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.music_off_rounded, size: 36, color: c.muted),
            const SizedBox(height: BngSpace.md),
            Text('播放已停止', style: BngType.small.copyWith(color: c.muted)),
            const SizedBox(height: BngSpace.lg),
            BngButton(
              '重新播放',
              icon: Icons.play_arrow_rounded,
              onPressed: () => _startAudio(force: true),
            ),
          ],
        ),
      ),
    );
  }

  /// 桌面没有内嵌播放器：把地址交给系统播放器（mpv / VLC），这里说明一句并
  /// 给按钮。视频页在全黑背景上用白色文字，音频页用设计系统的颜色。
  Widget _externalPlayerPanel(String url, {bool dark = true}) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.open_in_new_rounded,
              size: 40,
              color: dark ? Colors.white.withValues(alpha: 0.6) : c.muted,
            ),
            const SizedBox(height: 12),
            Text(
              '桌面版用系统播放器（mpv / VLC）播放',
              textAlign: TextAlign.center,
              style: BngType.body.copyWith(color: dark ? Colors.white : c.muted),
            ),
            const SizedBox(height: 16),
            BngButton(
              _openedExternally ? '再次打开播放器' : '交给系统播放器',
              icon: Icons.play_arrow_rounded,
              onPressed: () =>
                  openExternalPlayer(url, title: widget.file.name),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.audio) return _audioBuild(context);
    final content = Stack(
      fit: StackFit.expand,
      children: [
        if (PlatformBridge.isAndroid)
          // 平台视图（SurfaceView）会自己吃掉触摸事件，IgnorePointer 让触摸
          // 落到它上面的 Flutter 手势层，而不是被原生 View 截走。
          IgnorePointer(
            child: AndroidView(
              key: _viewKey,
              viewType: _viewType,
              creationParams: {
                'url': _current.url,
                'mime': qualityMime(_current.url),
              },
              creationParamsCodec: const StandardMessageCodec(),
              onPlatformViewCreated: (id) {
                _channel ??= MethodChannel('com.pengstem.baidunetgo/video/$id');
                _poll();
              },
            ),
          )
        else
          _externalPlayerPanel(_current.url),
        // 透明手势层：点按切换控制层，双击播放/暂停。它排在平台视图之上、
        // 控制层之下，所以按钮仍能正常点击；控制层隐藏时这一层也一直在，
        // 否则隐藏后就再也点不出来了。
        // 注意：onTap 和 onDoubleTap 同时挂着时，Flutter 会等约 300 ms 确认
        // 不是双击后才派发单击，所以「点一下隐藏控件」会略微延迟。
        if (PlatformBridge.isAndroid)
          Positioned.fill(
            child: GestureDetector(
              key: const ValueKey('video-gesture-layer'),
              behavior: HitTestBehavior.opaque,
              onTap: _toggleControls,
              onDoubleTap: _togglePlay,
            ),
          ),
        if (_buffering && _error.isEmpty) _bufferingBanner(),
        if (_error.isNotEmpty)
          Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    _errorCode.isEmpty ? _error : '$_error（$_errorCode）',
                    textAlign: TextAlign.center,
                    style: BngType.small.copyWith(color: Colors.white70),
                  ),
                  const SizedBox(height: 16),
                  Wrap(
                    spacing: 10,
                    runSpacing: 8,
                    alignment: WrapAlignment.center,
                    children: [
                      BngButton(
                        '重试',
                        icon: Icons.refresh_rounded,
                        onPressed: PlatformBridge.isAndroid ? _retry : null,
                      ),
                      BngButton(
                        '用系统播放器打开',
                        icon: Icons.open_in_new_rounded,
                        onPressed: () => openExternalPlayer(
                          _current.url,
                          title: widget.file.name,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        if (_controls) _topBar(),
        if (_controls) _bottomBar(),
      ],
    );
    return Scaffold(
      backgroundColor: Colors.black,
      body: PopScope(
        onPopInvokedWithResult: (didPop, _) {
          // 返回键离开时也要恢复系统栏与方向，dispose 只是兜底。
          if (didPop && _fullscreen) unawaited(_restoreSystemChrome());
        },
        child: _fullscreen ? content : SafeArea(child: content),
      ),
    );
  }

  Widget _topBar() {
    return Positioned(
      top: 0,
      left: 0,
      right: 0,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Colors.black54, Colors.transparent],
          ),
        ),
        child: Row(
          children: [
            IconButton(
              icon: const Icon(Icons.arrow_back_rounded, color: Colors.white),
              onPressed: () => Navigator.of(context).pop(),
            ),
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final summary = videoSpeedSummary(
                    cacheBandwidth: _cacheBandwidth,
                    downloadBandwidth: _downloadBandwidth,
                  );
                  final speedMaxWidth = (constraints.maxWidth * 0.45)
                      .clamp(0.0, 200.0)
                      .toDouble();
                  final showSpeedIcon = speedMaxWidth >= 36;
                  return Row(
                    children: [
                      Expanded(
                        child: Text(
                          widget.file.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: BngType.bodyStrong.copyWith(
                            color: Colors.white,
                          ),
                        ),
                      ),
                      if (summary.isNotEmpty)
                        ConstrainedBox(
                          constraints: BoxConstraints(maxWidth: speedMaxWidth),
                          child: Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (showSpeedIcon) ...[
                                  const Icon(
                                    Icons.speed_rounded,
                                    size: 16,
                                    color: Colors.white70,
                                  ),
                                  const SizedBox(width: 4),
                                ],
                                Flexible(
                                  child: Text(
                                    summary,
                                    key: const ValueKey('video-topbar-speed'),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    softWrap: false,
                                    style: BngType.tiny.copyWith(
                                      color: Colors.white,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                    ],
                  );
                },
              ),
            ),
            if (widget.qualities.length > 1) _qualityMenu(),
          ],
        ),
      ),
    );
  }

  /// 缓冲时的顶部提示条：缓冲百分比 + 当前网速。控制层隐藏时也保留（缩到
  /// 屏幕最上沿），这样用户切走控件后仍能看到是不是在下载、有多快。
  Widget _bufferingBanner() {
    return Positioned(
      top: _controls ? 64 : 8,
      left: 0,
      right: 0,
      child: IgnorePointer(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Container(
              key: const ValueKey('video-buffering-banner'),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.62),
                borderRadius: BorderRadius.circular(999),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white70,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Flexible(
                    child: Text(
                      bufferStatusText(
                        position: _position,
                        buffered: _buffered,
                        duration: _duration,
                        bandwidth: _bandwidth,
                        cacheBandwidth: _cacheBandwidth,
                        downloadBandwidth: _downloadBandwidth,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: BngType.tiny.copyWith(color: Colors.white),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _qualityMenu() {
    return PopupMenuButton<int>(
      tooltip: '画质',
      color: c.surfaceHigh,
      initialValue: _quality,
      onSelected: _switchQuality,
      itemBuilder: (context) => [
        for (var i = 0; i < widget.qualities.length; i++)
          PopupMenuItem(
            value: i,
            child: Row(
              children: [
                SizedBox(
                  width: 18,
                  child: i == _quality
                      ? Icon(Icons.check_rounded, size: 16, color: c.accent)
                      : null,
                ),
                Text(
                  widget.qualities[i].label.isEmpty
                      ? widget.qualities[i].type
                      : widget.qualities[i].label,
                ),
              ],
            ),
          ),
      ],
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: Colors.white24,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.high_quality_rounded,
              size: 18,
              color: Colors.white,
            ),
            const SizedBox(width: 4),
            Text(
              _current.label.isEmpty ? _current.type : _current.label,
              style: BngType.tiny.copyWith(color: Colors.white),
            ),
          ],
        ),
      ),
    );
  }

  Widget _bottomBar() {
    final max = _duration <= 0 ? 1.0 : _duration.toDouble();
    final value = _position.clamp(0, _duration <= 0 ? 1 : _duration).toDouble();
    return Positioned(
      left: 0,
      right: 0,
      bottom: 0,
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 24, 12, 10),
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.bottomCenter,
            end: Alignment.topCenter,
            colors: [Colors.black87, Colors.transparent],
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                IconButton(
                  iconSize: 32,
                  icon: Icon(
                    _ended
                        ? Icons.replay_rounded
                        : (_showPause
                              ? Icons.pause_rounded
                              : Icons.play_arrow_rounded),
                    color: Colors.white,
                  ),
                  onPressed: PlatformBridge.isAndroid ? _togglePlay : null,
                ),
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final timeMaxWidth = (constraints.maxWidth * 0.6)
                          .clamp(0.0, 240.0)
                          .toDouble();
                      return Row(
                        children: [
                          Expanded(
                            child: SliderTheme(
                              data: SliderTheme.of(context).copyWith(
                                trackHeight: 3,
                                activeTrackColor: c.accent,
                                thumbColor: c.accent,
                                inactiveTrackColor: Colors.white30,
                                overlayShape: const RoundSliderOverlayShape(
                                  overlayRadius: 12,
                                ),
                              ),
                              child: Slider(
                                min: 0,
                                max: max,
                                value: value,
                                onChanged: PlatformBridge.isAndroid
                                    ? (v) => _seekTo(v.round())
                                    : null,
                              ),
                            ),
                          ),
                          ConstrainedBox(
                            constraints: BoxConstraints(maxWidth: timeMaxWidth),
                            child: Text(
                              '${_clock(_position)} / ${_clock(_duration)}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              softWrap: false,
                              style: BngType.tiny.copyWith(color: Colors.white),
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                ),
                // 全屏按钮就放在进度条这一行的右端（时间之后），不再放顶栏。
                if (PlatformBridge.isAndroid)
                  IconButton(
                    tooltip: _fullscreen ? '退出全屏' : '全屏',
                    icon: Icon(
                      _fullscreen
                          ? Icons.fullscreen_exit_rounded
                          : Icons.fullscreen_rounded,
                      color: Colors.white,
                    ),
                    onPressed: _toggleFullscreen,
                  ),
              ],
            ),
            // 自动挑了最低画质时的一行小字：不挡画面、不挤占控件，换画质后
            // 自己消失。
            if (_autoQualityHint.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(
                  _autoQualityHint,
                  key: const ValueKey('video-quality-hint'),
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: BngType.tiny.copyWith(color: Colors.white70),
                ),
              ),
            if (widget.qualities.length > 1)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Wrap(
                  spacing: 6,
                  alignment: WrapAlignment.center,
                  children: [
                    for (var i = 0; i < widget.qualities.length; i++)
                      GestureDetector(
                        onTap: () => _switchQuality(i),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: i == _quality ? c.accent : Colors.white24,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            widget.qualities[i].label.isEmpty
                                ? widget.qualities[i].type
                                : widget.qualities[i].label,
                            style: BngType.tiny.copyWith(color: Colors.white),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
