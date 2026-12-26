/// 启动进程内的 Go 核心（libbngcore）并桥接平台能力。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart';

import 'api.dart';

/// 应用的数据目录与缓存目录。
class CoreDirs {
  final String files;
  final String cache;
  final String downloads;
  const CoreDirs(this.files, this.cache, [this.downloads = '']);

  static const CoreDirs current = CoreDirs('', '');
}

/// 用户用系统文件夹选择器挑的下载目录（Android SAF 树）。
///
/// Go 核心写不了 `content://` 树，所以下载先落到应用私有目录，
/// 每个文件完成后由 Kotlin 侧复制到 [uri] 并删掉原件。
class DownloadTree {
  final String uri;
  final String name;
  const DownloadTree({this.uri = '', this.name = ''});

  bool get isEmpty => uri.isEmpty;

  factory DownloadTree.fromJson(Map<String, dynamic> j) => DownloadTree(
    uri: j['uri']?.toString() ?? '',
    name: j['name']?.toString() ?? '',
  );
}

/// Android 后台文件夹备份的调度状态。
///
/// Android 上 Go 核心自己的 timer 已关闭，由 WorkManager 按设置调度；
/// [nextRun] 是系统给出的下次运行时间（ISO-8601，空串表示没有安排）。
/// 桌面端没有这个调度，[scheduled] 恒为 false。
class BackupSchedule {
  final bool scheduled;
  final String nextRun;
  const BackupSchedule({this.scheduled = false, this.nextRun = ''});

  factory BackupSchedule.fromJson(Map<String, dynamic> j) => BackupSchedule(
    scheduled: j['scheduled'] == true,
    nextRun: j['nextRun']?.toString() ?? '',
  );

  @override
  bool operator ==(Object other) =>
      other is BackupSchedule &&
      other.scheduled == scheduled &&
      other.nextRun == nextRun;

  @override
  int get hashCode => Object.hash(scheduled, nextRun);
}

/// 后端启动结果。
class CoreInfo extends CoreEndpoint {
  final String version;
  const CoreInfo(super.port, super.token, this.version);
}

/// 当前的网络与省电状态（Android 才有真正的检测）。
///
/// [metered] 是「走流量」：移动数据以及运营商计费的链路都算；[wifi] 表示
/// 活动网络是 Wi-Fi 或以太网；[powerSave] 是系统的省电模式，不是应用自己的
/// 选择。桌面没有这两样检测，一律当作不计流量、没有省电。
class NetworkStatus {
  /// 有没有活动网络（拿得到它的能力）。
  final bool connected;
  final bool wifi;
  final bool metered;
  final bool powerSave;
  const NetworkStatus({
    this.connected = false,
    this.wifi = false,
    this.metered = false,
    this.powerSave = false,
  });

  factory NetworkStatus.fromJson(Map<String, dynamic> j) => NetworkStatus(
    connected: j['connected'] == true,
    wifi: j['wifi'] == true,
    metered: j['metered'] == true,
    powerSave: j['powerSave'] == true,
  );

  @override
  bool operator ==(Object other) =>
      other is NetworkStatus &&
      other.connected == connected &&
      other.wifi == wifi &&
      other.metered == metered &&
      other.powerSave == powerSave;

  @override
  int get hashCode => Object.hash(connected, wifi, metered, powerSave);

  @override
  String toString() =>
      'NetworkStatus(connected: $connected, wifi: $wifi, '
      'metered: $metered, powerSave: $powerSave)';
}

/// FFI 签名。
typedef _StartNative = Pointer<Utf8> Function(Pointer<Utf8>);
typedef _StartDart = Pointer<Utf8> Function(Pointer<Utf8>);
typedef _FreeNative = Void Function(Pointer<Utf8>);
typedef _FreeDart = void Function(Pointer<Utf8>);
typedef _StopNative = Void Function();
typedef _StopDart = void Function();

/// 一个相册。
class MediaAlbum {
  final String id;
  final String name;
  final int count;
  final String cover;

  /// 相册在手机上的目录（MediaStore 的 relative path 拼出的绝对路径）。
  final String path;
  const MediaAlbum({
    this.id = '',
    this.name = '',
    this.count = 0,
    this.cover = '',
    this.path = '',
  });

  factory MediaAlbum.fromJson(Map<String, dynamic> j) => MediaAlbum(
    id: j['id']?.toString() ?? '',
    name: j['name']?.toString() ?? '',
    count: (j['count'] as num?)?.toInt() ?? 0,
    cover: j['cover']?.toString() ?? '',
    path: j['path']?.toString() ?? '',
  );
}

/// 一张照片或一段视频。
class MediaItem {
  final String id;
  final String path;
  final String name;
  final int size;
  final int mtime;
  final bool video;
  const MediaItem({
    this.id = '',
    this.path = '',
    this.name = '',
    this.size = 0,
    this.mtime = 0,
    this.video = false,
  });

  factory MediaItem.fromJson(Map<String, dynamic> j) => MediaItem(
    id: j['id']?.toString() ?? '',
    path: j['path']?.toString() ?? '',
    name: j['name']?.toString() ?? '',
    size: (j['size'] as num?)?.toInt() ?? 0,
    mtime: (j['mtime'] as num?)?.toInt() ?? 0,
    video: j['video'] == true,
  );
}

/// 一次「安装更新」的结果。
///
/// [state] 的取值：
/// - `started`：安装会话已交给系统安装器，等用户在弹窗里确认；
/// - `fallback`：会话不可用，已用系统「打开方式」把 APK 交给安装器；
/// - `permission`：还没允许本应用安装未知应用，需要去系统设置打开；
/// - `confirm` / `installed` / `cancelled` / `failed`：安装过程的状态回调；
/// - `error`：请求本身失败。
class UpdateInstall {
  final String state;
  final String message;
  const UpdateInstall({this.state = '', this.message = ''});

  factory UpdateInstall.fromJson(Map<String, dynamic> j) => UpdateInstall(
    state: j['state']?.toString() ?? '',
    message: j['message']?.toString() ?? '',
  );

  /// 已经交给系统安装器（用户随后还要在系统弹窗里确认）。
  bool get started =>
      state == 'started' || state == 'fallback' || state == 'confirm';

  /// 需要先允许「安装未知应用」。
  bool get needsPermission => state == 'permission';
}

/// 平台通道：目录、文件选择、相册、打开/分享、通知。
class PlatformBridge {
  static const MethodChannel _channel = MethodChannel(
    'com.pengstem.baidunetgo/platform',
  );
  static const MethodChannel _backupChannel = MethodChannel(
    'com.pengstem.baidunetgo/backup',
  );

  /// 测试里用来模拟 Android；正式运行时保持 null，按 [Platform.isAndroid]。
  @visibleForTesting
  static bool? debugIsAndroidOverride;

  /// 测试里用来模拟网络状态；正式运行时保持 null，按平台通道的结果。
  @visibleForTesting
  static NetworkStatus? debugNetworkOverride;

  static bool get isAndroid => debugIsAndroidOverride ?? Platform.isAndroid;

  /// 当前网络与省电状态。
  ///
  /// 只有 Android 能检测：Kotlin 侧读 ConnectivityManager 与 PowerManager，
  /// 桌面一律返回中性值（不计流量、没有省电）。通道不可用或报错也回落到中性
  /// 值——检测失败不能挡住播放，也不该让自动备份白白停掉。
  static Future<NetworkStatus> networkState() async {
    final override = debugNetworkOverride;
    if (override != null) return override;
    if (!isAndroid) return const NetworkStatus();
    try {
      final j = await _channel.invokeMapMethod<String, dynamic>('networkState');
      if (j != null) return NetworkStatus.fromJson(j);
    } catch (_) {
      // 旧的核心库没有这个方法，或通道报错：当作不计流量、没有省电。
    }
    return const NetworkStatus();
  }

  // --- 后台备份宿主 ---------------------------------------------------

  /// 按当前备份设置更新/取消 WorkManager 周期任务，返回下次运行时间。
  ///
  /// 只在 Android 生效；通道不可用或桌面端返回未调度。
  static Future<BackupSchedule> scheduleBackup({
    required bool auto,
    required int intervalMinutes,
    required bool wifiOnly,
  }) async {
    if (!isAndroid) return const BackupSchedule();
    try {
      final j = await _backupChannel.invokeMapMethod<String, dynamic>(
        'schedule',
        {
          'auto': auto,
          'intervalMinutes': intervalMinutes,
          'wifiOnly': wifiOnly,
        },
      );
      if (j != null) return BackupSchedule.fromJson(j);
    } catch (_) {
      // 旧宿主没有这个通道，或 WorkManager 不可用：保持未调度状态。
    }
    return const BackupSchedule();
  }

  /// 只查询调度状态，不重新 enqueue（避免重置下一次运行时间）。
  static Future<BackupSchedule> backupScheduleInfo({
    required int intervalMinutes,
  }) async {
    if (!isAndroid) return const BackupSchedule();
    try {
      final j = await _backupChannel.invokeMapMethod<String, dynamic>(
        'info',
        {'intervalMinutes': intervalMinutes},
      );
      if (j != null) return BackupSchedule.fromJson(j);
    } catch (_) {}
    return const BackupSchedule();
  }

  /// 手动备份开始时启动 dataSync 前台服务。
  static Future<bool> startBackupService() async {
    if (!isAndroid) return false;
    try {
      return await _backupChannel.invokeMethod<bool>('startForeground') ?? false;
    } catch (_) {
      return false;
    }
  }

  /// 手动备份结束/取消时停止前台服务。
  static Future<void> stopBackupService() async {
    if (!isAndroid) return;
    try {
      await _backupChannel.invokeMethod('stopForeground');
    } catch (_) {}
  }

  /// Android 13+ 的通知运行时权限是否已授予。
  static Future<bool> notificationPermission() async {
    if (!isAndroid) return true;
    try {
      return await _channel.invokeMethod<bool>('notificationPermission') ?? true;
    } catch (_) {
      return true;
    }
  }

  /// 请求通知权限（Android 13+）；其他版本返回当前通知开关状态。
  static Future<bool> requestNotificationPermission() async {
    if (!isAndroid) return true;
    try {
      return await _channel.invokeMethod<bool>('requestNotificationPermission') ??
          true;
    } catch (_) {
      return true;
    }
  }

  /// 把已持久化的 SAF 树刷新到应用持久目录；返回可读的本地路径。
  ///
  /// 手动文件夹备份前调用；自动备份由 Worker 直接暂存。
  static Future<List<String>> stageFolders() async {
    if (!isAndroid) return const [];
    try {
      return await _channel.invokeListMethod<String>('stageFolders') ??
          const [];
    } catch (_) {
      return const [];
    }
  }

  /// 安装包的 versionName；桌面没有包信息时返回空串。
  static Future<String> appVersion() async {
    if (!isAndroid) return '';
    try {
      final v = await _channel.invokeMethod<String>('appVersion');
      if (v != null && v.isNotEmpty) return v;
    } catch (_) {
      // 旧的核心库或测试环境没有这个方法：交给调用方回落到 dev。
    }
    return '';
  }

  /// 应用数据目录。Android 走 Kotlin 的 filesDir/cacheDir，桌面用 XDG 路径。
  static Future<CoreDirs> appDirs() async {
    if (isAndroid) {
      try {
        final j = await _channel.invokeMapMethod<String, dynamic>('appDirs');
        if (j != null) {
          return CoreDirs(
            j['files']?.toString() ?? '',
            j['cache']?.toString() ?? '',
            j['downloads']?.toString() ?? '',
          );
        }
      } catch (_) {
        // 落到下面的临时目录。
      }
      return const CoreDirs(
        '/data/data/com.pengstem.baidunetgo/files',
        '/data/data/com.pengstem.baidunetgo/cache',
        '/data/data/com.pengstem.baidunetgo/files/downloads',
      );
    }
    final env = Platform.environment;
    final profile = env['BAIDUNETGO_PROFILE'] ?? '';
    final configHome = env['XDG_CONFIG_HOME'] ?? '';
    final home = env['HOME'] ?? '.';
    final data = profile.isNotEmpty
        ? profile
        : (configHome.isNotEmpty
              ? '$configHome/BaiduNetGo'
              : '$home/.config/BaiduNetGo');
    final cache = env['BAIDUNETGO_CACHE'] ?? '$data/cache';
    return CoreDirs(data, cache, '$data/downloads');
  }

  /// 选择文件（Android SAF；桌面返回路径列表）。
  static Future<List<String>> pickFiles({bool allowMultiple = true}) async {
    if (!isAndroid) return const [];
    try {
      final paths = await _channel.invokeListMethod<String>('pickFiles', {
        'multiple': allowMultiple,
      });
      return paths ?? const [];
    } catch (_) {
      return const [];
    }
  }

  /// 选择文件夹（桌面用系统对话框；Android 用 SAF 树并在缓存里展开）。
  static Future<List<String>> pickFolders() async {
    if (!isAndroid) return const [];
    try {
      final paths = await _channel.invokeListMethod<String>('pickFolders');
      return paths ?? const [];
    } catch (_) {
      return const [];
    }
  }

  /// 选择下载目录（Android SAF 树）；桌面返回 null，由本机目录选择器处理。
  static Future<DownloadTree?> pickDownloadTree() async {
    if (!isAndroid) return null;
    try {
      final j = await _channel.invokeMapMethod<String, dynamic>(
        'pickDownloadTree',
      );
      if (j == null) return null;
      final tree = DownloadTree.fromJson(j);
      return tree.isEmpty ? null : tree;
    } catch (_) {
      return null;
    }
  }

  /// 把完成的下载复制到 SAF 目录；返回是否成功。
  static Future<bool> copyToTree(String path, String treeUri) async {
    if (!isAndroid || path.isEmpty || treeUri.isEmpty) return false;
    try {
      return await _channel.invokeMethod<bool>('copyToTree', {
            'path': path,
            'treeUri': treeUri,
          }) ??
          false;
    } catch (_) {
      return false;
    }
  }

  /// Android 的相册列表。
  static Future<List<MediaAlbum>> mediaAlbums() async {
    if (!isAndroid) return const [];
    try {
      final items = await _channel.invokeListMethod<dynamic>('mediaAlbums');
      return (items ?? const [])
          .whereType<Map>()
          .map((e) => MediaAlbum.fromJson(e.cast<String, dynamic>()))
          .toList();
    } catch (_) {
      return const [];
    }
  }

  /// 一个相册里的条目。
  static Future<List<MediaItem>> mediaItems(String albumId) async {
    if (!isAndroid) return const [];
    try {
      final items = await _channel.invokeListMethod<dynamic>('mediaItems', {
        'albumId': albumId,
      });
      return (items ?? const [])
          .whereType<Map>()
          .map((e) => MediaItem.fromJson(e.cast<String, dynamic>()))
          .toList();
    } catch (_) {
      return const [];
    }
  }

  /// 交给系统打开一个文件。
  static Future<void> openFile(String path, {String mime = ''}) async {
    if (!isAndroid) return;
    try {
      await _channel.invokeMethod('openFile', {'path': path, 'mime': mime});
    } catch (_) {}
  }

  /// 分享文件。
  static Future<void> shareFiles(List<String> paths) async {
    if (!isAndroid) return;
    try {
      await _channel.invokeMethod('shareFiles', {'paths': paths});
    } catch (_) {}
  }

  /// 下载到本地后交给系统打开。
  static Future<void> saveToDownloads(String path, {String name = ''}) async {
    if (!isAndroid) return;
    try {
      await _channel.invokeMethod('saveToDownloads', {
        'path': path,
        'name': name,
      });
    } catch (_) {}
  }

  /// 选择图片/视频（用于头像之类；保留给后续功能）。
  static Future<String?> pickImage() async {
    if (!isAndroid) return null;
    try {
      return await _channel.invokeMethod<String>('pickImage');
    } catch (_) {
      return null;
    }
  }

  /// 用系统播放器播放一个视频地址（Android 的 VideoView）。
  static Future<void> playVideo(String url, {String title = ''}) async {
    if (!isAndroid) return;
    try {
      await _channel.invokeMethod('playVideo', {'url': url, 'title': title});
    } catch (_) {}
  }

  /// 复制一个 content:// URI 到应用缓存，返回可读的普通路径。
  static Future<String?> copyUriToCache(String uri) async {
    if (!isAndroid) return null;
    try {
      return await _channel.invokeMethod<String>('copyUriToCache', {
        'uri': uri,
      });
    } catch (_) {
      return null;
    }
  }

  /// 把已下载的更新包交给系统安装器（仅 Android）。
  ///
  /// Kotlin 侧用 PackageInstaller 会话按本应用包名发起安装，系统会把它当作
  /// 更新覆盖安装，不卸载旧版本，应用数据、登录会话与设置都保留。
  static Future<UpdateInstall> installApk(String path) async {
    if (!isAndroid) {
      return const UpdateInstall(
        state: 'error',
        message: '只有 Android 版可以安装更新包。',
      );
    }
    try {
      final j = await _channel.invokeMapMethod<String, dynamic>(
        'installUpdate',
        {'path': path},
      );
      if (j != null) return UpdateInstall.fromJson(j);
      return const UpdateInstall(state: 'error', message: '系统安装器没有返回结果。');
    } on PlatformException catch (e) {
      return UpdateInstall(state: 'error', message: e.message ?? '无法安装更新包。');
    } catch (e) {
      return UpdateInstall(state: 'error', message: e.toString());
    }
  }

  /// 打开系统设置里的「安装未知应用」页，让用户为 BaiduNetGo 放开权限。
  static Future<bool> openInstallPermission() async {
    if (!isAndroid) return false;
    try {
      return await _channel.invokeMethod<bool>('openInstallPermission') ??
          false;
    } catch (_) {
      return false;
    }
  }

  static final StreamController<UpdateInstall> _installStatuses =
      StreamController<UpdateInstall>.broadcast();
  static bool _installStatusReady = false;

  /// 系统安装器的后续状态（确认、成功、失败、取消）。
  static Stream<UpdateInstall> get installStatuses {
    if (!_installStatusReady && isAndroid) {
      _installStatusReady = true;
      _channel.setMethodCallHandler((call) async {
        if (call.method != 'installStatus') return null;
        final args = call.arguments;
        if (args is Map) {
          _installStatuses.add(
            UpdateInstall.fromJson(args.cast<String, dynamic>()),
          );
        }
        return null;
      });
    }
    return _installStatuses.stream;
  }
}

/// 启动、停止进程内的 Go 核心。
class CoreLauncher {
  static DynamicLibrary? _lib;

  /// 启动核心并返回它的地址与令牌。
  static Future<CoreInfo> start({
    required bool fake,
    String version = '',
  }) async {
    // 设置页的「当前版本」读的是核心报回来的版本：桌面用构建时注入的
    // BNG_VERSION，Android 直接读安装包的 versionName（补丁版是
    // 0.10.0-patchwork.2，而不是写死的上游版本）。
    if (version.isEmpty) {
      version = const String.fromEnvironment('BNG_VERSION');
    }
    if (version.isEmpty) {
      version = await PlatformBridge.appVersion();
    }
    if (version.isEmpty) {
      version = 'dev';
    }
    final dirs = await PlatformBridge.appDirs();
    final lib = _openLibrary();
    final start = lib.lookupFunction<_StartNative, _StartDart>('BngStart');
    // Android 上关闭 Go 自己的自动备份 timer，交给 WorkManager 调度；桌面
    // 仍由 Go 核心按设置定时。
    final background = PlatformBridge.isAndroid;
    final config =
        '{"dataDir":"${_escape(dirs.files)}",'
        '"cacheDir":"${_escape(dirs.cache)}",'
        '"background":$background,'
        '"fake":$fake,"version":"${_escape(version)}"}';
    final cfg = config.toNativeUtf8();
    final result = start(cfg);
    malloc.free(cfg);
    final text = result.toDartString();
    final free = lib.lookupFunction<_FreeNative, _FreeDart>('BngFree');
    free(result);
    final j = asMap(_tryDecode(text));
    final error = j['error']?.toString() ?? '';
    if (error.isNotEmpty) {
      throw Exception('后端启动失败：$error');
    }
    final port = (j['port'] as num?)?.toInt() ?? 0;
    final token = j['token']?.toString() ?? '';
    if (port == 0 || token.isEmpty) {
      throw Exception('后端没有返回地址（$text）');
    }
    return CoreInfo(port, token, j['version']?.toString() ?? version);
  }

  /// 停止核心。
  static void stop() {
    final lib = _lib;
    if (lib == null) return;
    try {
      final stop = lib.lookupFunction<_StopNative, _StopDart>('BngStop');
      stop();
    } catch (_) {}
  }

  static DynamicLibrary _openLibrary() {
    final cached = _lib;
    if (cached != null) return cached;
    if (Platform.isAndroid) {
      _lib = DynamicLibrary.open('libbngcore.so');
      return _lib!;
    }
    final candidates = <String>[];
    final env = Platform.environment;
    final configured = env['BNG_CORE_LIB'] ?? '';
    if (configured.isNotEmpty) candidates.add(configured);
    final exe = File(Platform.resolvedExecutable).parent.path;
    candidates.addAll([
      '$exe/lib/libbngcore.so',
      '$exe/libbngcore.so',
      '$exe/../libbngcore.so',
    ]);
    for (final path in candidates) {
      if (File(path).existsSync()) {
        _lib = DynamicLibrary.open(path);
        return _lib!;
      }
    }
    // 最后再按名字找，交给动态链接器。
    _lib = DynamicLibrary.open('libbngcore.so');
    return _lib!;
  }

  static String _escape(String s) =>
      s.replaceAll('\\', '\\\\').replaceAll('"', '\\"');

  static Object? _tryDecode(String text) {
    try {
      return jsonDecode(text);
    } catch (_) {
      return null;
    }
  }
}

/// 把视频地址交给系统播放器（桌面端：mpv/VLC/系统默认；Android 用内置
/// 播放页，不走这里）。
Future<void> openExternalPlayer(String url, {String title = ''}) async {
  if (PlatformBridge.isAndroid)
    return PlatformBridge.playVideo(url, title: title);
  try {
    await Process.start('xdg-open', [
      url,
      if (title.isNotEmpty) title,
    ], mode: ProcessStartMode.detached);
  } catch (_) {}
}
