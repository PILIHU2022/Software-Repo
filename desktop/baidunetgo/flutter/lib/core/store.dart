/// 应用状态与动作：界面只读这里，所有后端调用都在这里。
library;

import 'dart:async';
import 'dart:io';
import 'dart:ui';

import 'package:flutter/foundation.dart';

import 'api.dart';
import 'audio_playback.dart';
import 'core_host.dart';
import 'models.dart';

/// 一条提示。
class Toast {
  final int id;
  final String text;
  final String level;
  const Toast(this.id, this.text, this.level);
}

/// 备份冲突询问。
class ConflictRequest {
  final int runId;
  final List<BackupConflict> conflicts;
  const ConflictRequest(this.runId, this.conflicts);
}

/// 应用状态。
class AppStore extends ChangeNotifier {
  /// [api] 只给测试注入假客户端用，正常启动由 [boot] 创建。
  AppStore({@visibleForTesting ApiClient? api}) {
    _api = api;
  }

  /// 应用级音频播放会话：外壳顶栏与（复用的）播放页共用。它自己的通知刻意
  /// 不走 [AppStore.notifyListeners]——播放进度每 500 ms 变一次，不能因此
  /// 重画整棵树。
  final AudioPlaybackController audio = AudioPlaybackController();

  ApiClient? _api;
  StreamSubscription<ApiEvent>? _events;
  StreamSubscription<UpdateInstall>? _installSub;
  bool _disposed = false;
  int _searchGeneration = 0;
  int _toastId = 0;
  Timer? _toastTimer;
  Timer? _transferTimer;
  Timer? _networkTimer;
  String _transferSig = '';
  final List<Toast> _toasts = [];

  CoreStatus status = const CoreStatus();
  AppSettings settings = const AppSettings({});
  TransferState transfers = const TransferState();
  BackupStatus backup = const BackupStatus();
  BackupSchedule backupSchedule = const BackupSchedule();
  DedupStatus dedup = const DedupStatus();
  ListingState listing = const ListingState();
  List<BngFile> searchResults = const [];
  bool searchMore = false;
  String searchQuery = '';
  String searchDir = '/';
  bool searching = false;
  String searchSource = 'netdisk';
  int indexedFiles = 0;
  bool searchIndexing = false;
  IndexStatus? indexStatus;
  bool searchFailed = false;
  bool searchStale = false;
  String searchCrawledAt = '';

  final Set<String> selection = {};
  int selectedTab = 0; // 0 文件 1 传输 2 备份 3 查重 4 设置
  String sortBy = 'name';
  bool sortDesc = false;
  bool gridView = false;
  bool listLoading = false;
  String lastError = '';
  bool booting = true;
  bool coreFailed = false;
  String coreError = '';
  bool operationBusy = false;
  bool _backupForeground = false;
  bool _backupWasRunning = false;
  UpdateInfo? updateInfo;
  bool updateBusy = false;
  double updateProgress = 0;
  String updateFile = '';

  /// 最近一次「安装更新」的状态（空表示还没安装过）。
  String updateInstallState = '';
  String updateInstallMessage = '';
  ConflictRequest? conflictRequest;
  int undoDepth = 0;
  String undoLabel = '';

  /// 当前网络与省电状态：Android 由 Kotlin 侧检测，桌面恒为「不计流量、
  /// 没有省电」。视频初始画质与自动备份都以它为准。
  NetworkStatus network = const NetworkStatus();

  /// 网络状态的轮询间隔：换到 Wi-Fi 或拔掉 Wi-Fi 后几秒内就能反映出来，
  /// 又不会每分钟都去问系统。
  static const Duration networkPollInterval = Duration(seconds: 10);

  // 备份页的相册选择
  List<MediaAlbum> albums = const [];
  final Set<String> selectedAlbums = {};

  /// 已经处理过「复制到所选下载文件夹」的传输任务 id，避免 SSE 重放时
  /// 重复复制。
  final Set<int> _handledDownloads = {};
  bool _downloadsSeeded = false;

  // 查重页的本地折叠与选择
  final Set<String> collapsedGroups = {};
  final Set<String> dedupChosen = {};
  bool dedupByFolder = false;

  // 回收站、分享、离线
  List<RecycledItem> recycleItems = const [];
  List<ShareItem> shareItems = const [];
  List<OfflineTask> offlineTasks = const [];
  OpenedShare? openedShare;
  List<BngFile> openedShareFiles = const [];

  ApiClient get api => _api ?? (throw StateError('后端还没启动'));
  bool get hasApi => _api != null;
  bool get ready => status.phase == CorePhase.ready;
  bool get isAndroid => PlatformBridge.isAndroid;
  List<Toast> get toasts => List.unmodifiable(_toasts);

  /// 下次自动备份时间：Android 上 Go 的 timer 已关闭，用 WorkManager 给出的
  /// 时间；桌面用 Go 核心自己报告的 nextRun。
  String get backupNextRun =>
      backup.nextRun.isNotEmpty ? backup.nextRun : backupSchedule.nextRun;

  /// 正在走移动流量（只有 Android 检测得到）。
  bool get onCellular => network.connected && network.metered;

  /// 视频是否从最低画质开始：移动流量 + 设置里的「流量下播放最低画质」。
  /// 省电模式不改变画质——Wi-Fi 下省电仍然按正常画质播放。
  bool get preferLowestVideo => onCellular && settings.lowestOnCellular;

  /// 启动核心、连接事件流、加载首屏。
  Future<void> boot({required bool fake}) async {
    _watchInstallStatuses();
    try {
      final info = await CoreLauncher.start(fake: fake);
      _api = ApiClient(CoreEndpoint(info.port, info.token));
      _events = _api!.events().listen(_onEvent, onError: (_) {});
      debugPrint('core started on port ${info.port}');
      // 等核心的 HTTP 服务真正应答，再读首屏。
      try {
        await _api!.get('/api/ping', timeout: const Duration(seconds: 5));
      } catch (_) {
        await Future<void>.delayed(const Duration(milliseconds: 800));
        await _api!.get('/api/ping', timeout: const Duration(seconds: 15));
      }
      await _refreshAll();
      await refreshNetwork();
      _startNetworkPolling();
      await _ensureAndroidDownloadDir();
      await _syncBackupSchedule();
      _backupWasRunning = backup.running;
      if (backup.running) {
        unawaited(_startBackupForeground());
      }
    } catch (e) {
      coreFailed = true;
      coreError = e.toString().replaceFirst('Exception: ', '');
    } finally {
      booting = false;
      _notify();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    audio.dispose();
    _events?.cancel();
    _installSub?.cancel();
    _toastTimer?.cancel();
    _transferTimer?.cancel();
    _networkTimer?.cancel();
    _api?.close();
    CoreLauncher.stop();
    super.dispose();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  /// 读取全部首页状态。
  Future<void> _refreshAll() async {
    final api = _api;
    if (api == null) return;
    try {
      status = await api.status();
      settings = await api.settings();
      transfers = await api.transfers();
      _seedHandledDownloads();
      backup = await api.backupStatus();
      _syncConflictRequestFromBackup();
      dedup = await api.dedupStatus();
      if (status.phase == CorePhase.ready) {
        await _loadListing(listing.dir.isEmpty ? '/' : listing.dir);
        await _loadShareAndOffline();
        await _loadIndexStatus();
      }
    } on ApiException catch (e) {
      _toast(e.message, 'error');
    }
    _notify();
  }

  /// Android 上 /storage/emulated/0/Downloads 需要存储权限，核心直接写会被
  /// 拒绝；第一次启动时把默认下载目录放到应用私有的 files/downloads。
  Future<void> _ensureAndroidDownloadDir() async {
    if (!PlatformBridge.isAndroid) return;
    if (settings.downloadDir.isNotEmpty) return;
    final api = _api;
    if (api == null) return;
    try {
      final dirs = await PlatformBridge.appDirs();
      if (dirs.files.isEmpty) return;
      settings = await api.saveSettings(
        settings.withValue('download_dir', '${dirs.files}/downloads'),
      );
      _notify();
    } catch (_) {}
  }

  /// 把下载目录改成应用内目录；[external] 为 true 时用应用外部目录
  /// （Android/data/<包名>/files/Download，文件管理器可见，卸载时删除）。
  Future<void> setAndroidDownloadDir({required bool external}) async {
    final dirs = await PlatformBridge.appDirs();
    final target = external
        ? (dirs.downloads.isNotEmpty ? dirs.downloads : dirs.files)
        : (dirs.files.isEmpty ? '' : '${dirs.files}/downloads');
    if (target.isEmpty) return;
    await patchSettings({
      'download_dir': target,
      'download_tree_uri': '',
      'download_tree_name': '',
    });
  }

  /// 让用户选一个系统文件夹：下载仍先写应用目录，完成后由 Kotlin 复制到
  /// SAF 树并删掉应用里的原件。
  Future<void> chooseAndroidDownloadTree() async {
    final tree = await PlatformBridge.pickDownloadTree();
    if (tree == null) return;
    final dirs = await PlatformBridge.appDirs();
    final staging = dirs.files.isEmpty ? '' : '${dirs.files}/downloads';
    await patchSettings({
      'download_dir': staging,
      'download_tree_uri': tree.uri,
      'download_tree_name': tree.name.isEmpty ? '所选文件夹' : tree.name,
    });
    _toast('下载完成后会自动复制到所选文件夹', 'done');
  }

  // --- 网络与省电 ------------------------------------------------------

  /// 重新问一次当前网络与省电状态，并把它推给核心（核心据此跳过自动备份）。
  ///
  /// 每次发送完整状态，核心不会留着上一次的旧值；值变了才通知界面，10 秒
  /// 一次的轮询不会因此重画整棵树。检测失败时 [PlatformBridge.networkState]
  /// 给中性值（不计流量、没有省电），播放与备份都不会因为检测失败被卡住。
  Future<void> refreshNetwork() async {
    final next = await PlatformBridge.networkState();
    final changed = next != network;
    network = next;
    final api = _api;
    if (api != null) {
      try {
        await api.setNetworkState(
          metered: next.connected && next.metered,
          powerSave: next.powerSave,
        );
      } catch (_) {
        // 后端还没起来或通道出错：下次轮询、打开视频前再推。
      }
    }
    if (changed) _notify();
  }

  /// 每 [networkPollInterval] 问一次网络状态；只有 Android 有检测。
  void _startNetworkPolling() {
    if (!PlatformBridge.isAndroid) return;
    _networkTimer?.cancel();
    _networkTimer = Timer.periodic(
      networkPollInterval,
      (_) => refreshNetwork(),
    );
  }

  // --- 后台备份宿主（Android WorkManager / 前台服务） -----------------

  /// 按当前设置更新/取消 WorkManager 周期任务，并刷新下次运行时间。
  Future<void> _syncBackupSchedule() async {
    if (!PlatformBridge.isAndroid) return;
    final next = await PlatformBridge.scheduleBackup(
      auto: settings.backupAuto,
      intervalMinutes: settings.backupInterval,
      wifiOnly: settings.wifiOnly,
    );
    if (next != backupSchedule) {
      backupSchedule = next;
      _notify();
    }
  }

  /// 只查询下次运行时间，不重新 enqueue（避免重置周期）。
  Future<void> _refreshBackupScheduleInfo() async {
    if (!PlatformBridge.isAndroid) return;
    final next = await PlatformBridge.backupScheduleInfo(
      intervalMinutes: settings.backupInterval,
    );
    if (next != backupSchedule) {
      backupSchedule = next;
      _notify();
    }
  }

  /// 手动备份开始时启动 dataSync 前台服务。
  Future<void> _startBackupForeground() async {
    if (!PlatformBridge.isAndroid) return;
    // 不因本地标志已置位就跳过：服务可能已经自行结束（备份在后台完成时
    // Flutter 没收到结束事件），重复 start 是幂等的。
    _backupForeground = await PlatformBridge.startBackupService();
  }

  /// 备份从 running 变成结束：停止手动前台服务（若由本页启动），并刷新
  /// WorkManager 的下次运行时间。自动备份由 Worker 自己的 setForeground
  /// 保活，这里不额外启动服务。
  void _onBackupChanged() {
    if (!PlatformBridge.isAndroid) return;
    if (backup.running) {
      _backupWasRunning = true;
      return;
    }
    if (!_backupWasRunning) return;
    _backupWasRunning = false;
    if (_backupForeground) {
      _backupForeground = false;
      unawaited(PlatformBridge.stopBackupService());
    }
    unawaited(_refreshBackupScheduleInfo());
  }

  /// 第一次读到传输列表时，把已完成的旧任务记下来，避免启动后把上次的下载
  /// 又重新复制一遍。
  void _seedHandledDownloads() {
    if (_downloadsSeeded) return;
    _downloadsSeeded = true;
    for (final t in transfers.tasks) {
      if (t.kind == 'download' && t.isDone) _handledDownloads.add(t.id);
    }
  }

  /// 下载完成后复制到用户选定的 SAF 文件夹。没有选文件夹时只记 id。
  void _handleFinishedDownloads() {
    final treeUri = settings.downloadTreeUri;
    for (final t in transfers.tasks) {
      if (t.kind != 'download' || !t.isDone || t.local.isEmpty) continue;
      if (!_handledDownloads.add(t.id)) continue;
      if (treeUri.isEmpty) continue;
      unawaited(_copyDownloadToTree(t, treeUri));
    }
  }

  Future<void> _copyDownloadToTree(TransferTask task, String treeUri) async {
    final ok = await PlatformBridge.copyToTree(task.local, treeUri);
    if (!ok) {
      _toast('下载完成，但复制到所选文件夹失败：${task.name}', 'error');
      return;
    }
    // 复制成功后删掉应用目录里的原件，避免同一份文件占两份空间。
    try {
      final f = File(task.local);
      if (await f.exists()) await f.delete();
    } catch (_) {}
    final name = settings.downloadTreeName;
    _toast('已保存到${name.isEmpty ? '所选文件夹' : '「$name」'}', 'done');
  }

  /// Android 上监听系统安装器的后续状态（确认、成功、失败、取消）。
  void _watchInstallStatuses() {
    if (!PlatformBridge.isAndroid || _installSub != null) return;
    _installSub = PlatformBridge.installStatuses.listen((s) {
      updateInstallState = s.state;
      updateInstallMessage = s.message;
      final level = switch (s.state) {
        'installed' => 'done',
        'confirm' || 'cancelled' => 'info',
        _ => 'error',
      };
      if (s.message.isNotEmpty) _toast(s.message, level);
      _notify();
    });
  }

  Future<void> _loadShareAndOffline() async {
    final api = _api;
    if (api == null) return;
    try {
      shareItems = await api.shares();
      offlineTasks = await api.offlines();
    } catch (_) {}
  }

  /// 读取目录索引状态（老核心没有 /api/index 时静默忽略）。
  Future<void> _loadIndexStatus() async {
    final api = _api;
    if (api == null) return;
    try {
      final st = await api.indexStatus();
      indexStatus = st;
      indexedFiles = st.files;
      searchIndexing = st.running;
      _notify();
    } catch (_) {}
  }

  /// 重新读取状态（登录成功后）。
  Future<void> refreshStatus() async {
    final api = _api;
    if (api == null) return;
    try {
      status = await api.status();
      if (status.phase == CorePhase.ready) {
        settings = await api.settings();
        await _loadListing('/');
      }
    } on ApiException catch (e) {
      _toast(e.message, 'error');
    }
    _notify();
  }

  // --- 事件 ----------------------------------------------------------

  /// 测试用：把一条后端事件直接交给处理函数（正常由 SSE 流喂进来）。
  @visibleForTesting
  void handleEvent(ApiEvent e) => _onEvent(e);

  void _onEvent(ApiEvent e) {
    switch (e.type) {
      case 'status':
        status = CoreStatus.fromJson(e.data);
        if (status.phase == CorePhase.ready) {
          // SSE 连接刚建立/重连时可能错过 index 事件，主动补读一次状态，
          // 免得 searchIndexing 一直卡住。
          unawaited(_loadIndexStatus());
          if (listing.files.isEmpty) _loadListing('/');
        }
      case 'transfers':
        final next = TransferState.fromJson(e.data);
        transfers = next;
        _handleFinishedDownloads();
        final sig = next.visibleSignature;
        // 可见状态没变（后端 50 ms 就推一次，常常只有千分位差别）：不重画。
        if (sig == _transferSig) return;
        // 变了也不必每次重画整棵界面树：攒到 200 ms 一次。
        _transferSig = sig;
        _transferTimer ??= Timer(const Duration(milliseconds: 200), () {
          _transferTimer = null;
          _notify();
        });
        return;
      case 'settings':
        settings = AppSettings.fromJson(e.data);
        unawaited(_syncBackupSchedule());
      case 'backup':
        backup = BackupStatus.fromJson(e.data);
        _onBackupChanged();
        _syncConflictRequestFromBackup();
      case 'backup-conflicts':
        final runId = asInt(e.data['runId']);
        final list = asMapList(e.data['conflicts'])
            .map(BackupConflict.fromJson)
            .toList();
        conflictRequest = ConflictRequest(runId, list);
      case 'dedup':
        dedup = DedupStatus.fromJson(e.data);
        if (!dedup.running && dedup.groups.isEmpty == false) {
          // 扫描结束时清掉旧的选择。
        }
      case 'index':
        indexStatus = IndexStatus.fromJson(e.data);
        indexedFiles = indexStatus!.files;
        searchIndexing = indexStatus!.running;
      case 'undo':
        undoDepth = asInt(e.data['depth']);
        undoLabel = asString(e.data['label']);
      case 'notice':
        final text = asString(e.data['text']);
        if (text.isNotEmpty) _toast(text, asString(e.data['level'], 'info'));
      case 'update':
        final p = e.data['progress'];
        if (p is num) updateProgress = p.toDouble();
        final f = e.data['file'];
        if (f is String) updateFile = f;
    }
    _notify();
  }

  // --- 提示 ----------------------------------------------------------

  void _toast(String text, [String level = 'info']) {
    _toasts.add(Toast(++_toastId, text, level));
    if (_toasts.length > 4) _toasts.removeAt(0);
    _toastTimer?.cancel();
    _toastTimer = Timer(const Duration(seconds: 4), () {
      _toasts.clear();
      _notify();
    });
    _notify();
  }

  void toast(String text, [String level = 'info']) => _toast(text, level);

  void dismissToasts() {
    _toastTimer?.cancel();
    _toastTimer = null;
    _toasts.clear();
    _notify();
  }

  /// 执行一个后端动作，把失败变成提示。
  Future<bool> run(
    Future<void> Function() fn, {
    String? success,
    String? failurePrefix,
  }) async {
    if (operationBusy) return false;
    operationBusy = true;
    _notify();
    try {
      await fn();
      if (success != null) _toast(success, 'done');
      return true;
    } on ApiException catch (e) {
      _toast(
        failurePrefix == null ? e.message : '$failurePrefix：${e.message}',
        'error',
      );
      return false;
    } catch (e) {
      _toast(e.toString().replaceFirst('Exception: ', ''), 'error');
      return false;
    } finally {
      operationBusy = false;
      _notify();
    }
  }

  // --- 登录 ----------------------------------------------------------

  Future<bool> signInCookie(String cookie) async {
    final api = _api;
    if (api == null) return false;
    try {
      status = await api.signInCookie(cookie);
      settings = await api.settings();
      _clearFileClipboard();
      await _loadListing('/');
      await _loadShareAndOffline();
      _toast('已登录', 'done');
      _notify();
      return status.phase == CorePhase.ready;
    } on ApiException catch (e) {
      _toast(e.message, 'error');
      return false;
    }
  }

  /// 取二维码（返回 base64 PNG）。
  Future<String?> startQr() async {
    final api = _api;
    if (api == null) return null;
    try {
      final j = asMap(await api.get('/api/login/qr'));
      return asString(j['image']);
    } on ApiException catch (e) {
      _toast(e.message, 'error');
      return null;
    }
  }

  /// 轮询二维码一次。
  Future<String> pollQr() async {
    final api = _api;
    if (api == null) return 'expired';
    try {
      final j = asMap(await api.post('/api/login/qr/poll'));
      final st = asString(j['state']);
      if (j['status'] is Map) {
        status = CoreStatus.fromJson(asMap(j['status']));
        _notify();
      }
      return st;
    } on ApiException catch (e) {
      return 'error:${e.message}';
    }
  }

  /// 用假网盘登录（演示/调试）。
  Future<void> signInFake() async {
    final api = _api;
    if (api == null) {
      debugPrint('fake login: no api');
      return;
    }
    try {
      status = await api.signInFake();
      debugPrint('fake login: phase=${status.phase}');
      settings = await api.settings();
      _clearFileClipboard();
      await _loadListing('/');
      await _loadShareAndOffline();
      _toast('已登录假网盘演示', 'done');
    } on ApiException catch (e) {
      debugPrint('fake login failed: ${e.message}');
      _toast(e.message, 'error');
    } catch (e) {
      debugPrint('fake login error: $e');
      _toast(e.toString(), 'error');
    }
    _notify();
  }

  Future<void> signOut() async {
    await audio.stop();
    final api = _api;
    if (api == null) return;
    try {
      await api.signOut();
      status = await api.status();
      selection.clear();
      _clearFileClipboard();
      listing = const ListingState();
      _toast('已退出登录');
    } on ApiException catch (e) {
      _toast(e.message, 'error');
    }
    _notify();
  }

  // --- 文件 ----------------------------------------------------------

  Future<void> _loadListing(String dir) async {
    final api = _api;
    if (api == null) {
      listing = ListingState(dir: dir);
      selection.clear();
      _notify();
      return;
    }
    listLoading = true;
    listing = listing.copyWith(dir: dir, loading: true, error: '');
    _notify();
    try {
      final files = await api.list(dir, by: sortBy, desc: sortDesc);
      listing = ListingState(dir: dir, files: files);
      selection.removeWhere((p) => !files.any((f) => f.path == p));
    } on ApiException catch (e) {
      listing = listing.copyWith(loading: false, error: e.message);
      _toast(e.message, 'error');
    } finally {
      listLoading = false;
      _notify();
    }
  }

  Future<void> openDir(String dir, {bool refresh = false}) async {
    if (!refresh && dir == listing.dir && listing.files.isNotEmpty) return;
    selection.clear();
    await _loadListing(dir);
  }

  Future<void> refreshListing() => _loadListing(listing.dir);

  Future<void> setSort(String by, {bool? desc}) async {
    final nextDesc = desc ?? (by == sortBy ? !sortDesc : false);
    sortBy = by;
    sortDesc = nextDesc;
    await _loadListing(listing.dir);
  }

  void setGridView(bool grid) {
    gridView = grid;
    _notify();
  }

  Future<void> search(String query, {bool wholeDisk = false}) async {
    final api = _api;
    if (api == null) return;
    final generation = ++_searchGeneration;
    searching = true;
    searchQuery = query;
    searchDir = wholeDisk ? '/' : listing.dir;
    // 新搜索一开始就清掉上一次的结果，避免旧结果配着新关键词显示。
    searchResults = const [];
    searchMore = false;
    searchFailed = false;
    searchStale = false;
    searchCrawledAt = '';
    _notify();
    try {
      final res = await api.search(searchDir, query);
      // 序号变了说明又发起了新搜索（或已清空），这次的结果作废。
      if (generation != _searchGeneration) return;
      searchResults = res.files;
      searchMore = res.more;
      searchSource = res.source;
      indexedFiles = res.indexed;
      searchIndexing = res.indexing;
      searchStale = res.stale;
      searchCrawledAt = res.crawledAt;
    } on ApiException catch (e) {
      if (generation != _searchGeneration) return;
      searchResults = const [];
      searchMore = false;
      searchSource = 'netdisk';
      indexedFiles = 0;
      searchIndexing = false;
      searchStale = false;
      searchCrawledAt = '';
      searchFailed = true;
      _toast(e.message, 'error');
    } finally {
      if (generation == _searchGeneration) {
        searching = false;
        _notify();
      }
    }
  }

  /// 强制重建目录索引，并把最新状态写回界面。
  Future<void> refreshIndex() async {
    final api = _api;
    if (api == null) return;
    try {
      indexStatus = await api.refreshIndex();
      // POST 可能先返回「已开始」；再读一次的状态更准。
      indexStatus = await api.indexStatus();
      indexedFiles = indexStatus!.files;
      searchIndexing = indexStatus!.running;
      _notify();
    } on ApiException catch (e) {
      _toast(e.message, 'error');
    }
  }

  void clearSearch() {
    // 让还在路上的搜索结果作废，避免清空后又被旧响应填回来。
    _searchGeneration++;
    searchQuery = '';
    searchResults = const [];
    searchMore = false;
    searching = false;
    searchFailed = false;
    searchStale = false;
    searchCrawledAt = '';
    _notify();
  }

  List<BngFile> get visibleFiles =>
      searchQuery.isEmpty ? listing.files : searchResults;

  void toggleSelect(String path, {bool? on}) {
    final next = on ?? !selection.contains(path);
    if (next) {
      selection.add(path);
    } else {
      selection.remove(path);
    }
    _notify();
  }

  void selectAll() {
    selection
      ..clear()
      ..addAll(visibleFiles.map((f) => f.path));
    _notify();
  }

  void clearSelection() {
    selection.clear();
    _notify();
  }

  /// Replace the selection (rubber-band dragging on the desktop).
  void setSelection(Set<String> paths) {
    selection
      ..clear()
      ..addAll(paths);
    _notify();
  }

  /// Open one path: folders change directory, files are returned to the
  /// caller so it can preview them.
  Future<BngFile?> openPath(String path) async {
    final all = visibleFiles;
    for (final f in all) {
      if (f.path != path) continue;
      if (f.isDir) {
        await openDir(path);
        return null;
      }
      return f;
    }
    return null;
  }

  List<String> get selectedPaths => visibleFiles
      .where((f) => selection.contains(f.path))
      .map((f) => f.path)
      .toList();

  List<BngFile> get selectedFiles =>
      visibleFiles.where((f) => selection.contains(f.path)).toList();

  Future<void> mkdir(String name) async {
    await run(() async {
      await api.mkdir(listing.dir, name);
      await _loadListing(listing.dir);
    }, success: '已新建文件夹「$name」');
  }

  Future<void> rename(String path, String name) async {
    await run(() async {
      await api.rename(path, name);
      await _loadListing(listing.dir);
    }, success: '已重命名');
  }

  /// 把 [paths] 移到回收站；多选删除和图片查看器里的单张删除都走这里。
  /// 返回 false 表示被取消或失败（失败已经 toast 过）。
  Future<bool> deletePaths(List<String> paths) async {
    if (paths.isEmpty) return false;
    return run(() async {
      await api.delete(paths);
      selection.removeAll(paths);
      await _loadListing(listing.dir);
    }, success: '已移到回收站');
  }

  Future<void> deleteSelected() async {
    final paths = selectedPaths;
    if (paths.isEmpty) return;
    await deletePaths(paths);
  }

  /// 把 [paths] 移到 [dir]，同名冲突按 [conflictPolicy] 处理。
  /// 返回 false 表示冲突时取消或失败（失败已经 toast 过）。
  Future<bool> movePaths(List<String> paths, String dir) async {
    if (paths.isEmpty) return false;
    final names = paths.map((p) => p.split('/').last).toList();
    final resolved = await _resolveConflicts(dir, names);
    if (!resolved.proceed) return false;
    return run(() async {
      await api.move(paths, dir, conflict: conflictPolicy);
      selection.removeAll(paths);
      await _loadListing(listing.dir);
    }, success: '已移动');
  }

  Future<void> moveTo(String dir) async {
    final paths = selectedPaths;
    if (paths.isEmpty) return;
    await movePaths(paths, dir);
  }

  Future<void> copyTo(String dir) async {
    final paths = selectedPaths;
    if (paths.isEmpty) return;
    final names = paths.map((p) => p.split('/').last).toList();
    final resolved = await _resolveConflicts(dir, names);
    if (!resolved.proceed) return;
    await run(() async {
      await api.copy(paths, dir, conflict: conflictPolicy);
      selection.clear();
      await _loadListing(listing.dir);
    }, success: '已复制');
  }

  /// 目标目录里已有同名项时问用户怎么处理；返回是否继续以及冲突名称。
  Future<({bool proceed, List<String> conflicts})> _resolveConflicts(
    String dir,
    List<String> names,
  ) async {
    if (names.isEmpty) return (proceed: true, conflicts: const <String>[]);
    List<String> conflicts;
    try {
      conflicts = await api.conflicts(dir, names);
    } catch (_) {
      conflictPolicy = 'rename';
      // 查询失败就按默认策略继续。
      return (proceed: true, conflicts: const <String>[]);
    }
    if (conflicts.isEmpty) {
      return (proceed: true, conflicts: const <String>[]);
    }
    final pick = await conflictFn?.call(conflicts);
    if (pick == null) return (proceed: false, conflicts: conflicts);
    conflictPolicy = pick;
    return (proceed: true, conflicts: conflicts);
  }

  Future<void> uploadPaths(List<String> locals) async {
    if (locals.isEmpty) return;
    final names = locals
        .map((p) => p.split(RegExp(r'[/\\]')).last)
        .where((n) => n.isNotEmpty)
        .toList();
    final resolved = await _resolveConflicts(listing.dir, names);
    if (!resolved.proceed) return;
    await run(() async {
      transfers = await api.upload(
        locals,
        listing.dir,
        conflict: conflictPolicy,
      );
    }, success: '已加入上传队列');
  }

  Future<void> downloadSelected() async {
    final paths = selectedPaths;
    if (paths.isEmpty) return;
    await run(() async {
      transfers = await api.download(paths, settings.downloadDir);
    }, success: '已加入下载队列');
  }

  Future<void> downloadPaths(List<String> paths) async {
    if (paths.isEmpty) return;
    await run(() async {
      transfers = await api.download(paths, settings.downloadDir);
    }, success: '已加入下载队列');
  }

  /// 把编辑后的文本覆盖回网盘原文件。临时文件保持与远端完全相同的文件名，
  /// 这样 Go 的 `conflict=replace` 才能找到同名旧文件并先移入回收站。
  /// 成功返回 true 并刷新当前目录；失败/超时返回 false（调用方保留草稿）。
  Future<bool> saveTextFile(String path, String name, String content) async {
    // 保留远端文件名的原始字符（不 trim / 不替换），Go 的 replace
    // 依赖完全同名的旧文件才能先移入回收站。
    if (name.isEmpty ||
        name.trim().isEmpty ||
        name == '.' ||
        name == '..' ||
        name.contains('/') ||
        name.contains('\\')) {
      _toast('文件名无效', 'error');
      return false;
    }
    final api = _api;
    if (api == null) {
      _toast('保存失败：后端还没启动', 'error');
      return false;
    }
    final slash = path.lastIndexOf('/');
    final rawParent = slash <= 0 ? '/' : path.substring(0, slash);
    final parent = rawParent.isEmpty ? '/' : rawParent;
    Directory? tempDir;
    var keepTemp = false;
    try {
      tempDir = await Directory.systemTemp.createTemp('bng-edit-');
      final local = File('${tempDir.path}/$name');
      await local.writeAsString(content, flush: true);
      // Go 的 AddUploads 在后台协程里入队，/api/upload 的即时响应不一定
      // 已经包含新任务；_awaitUploadTask 会轮询等待它出现。
      await api.upload([local.path], parent, conflict: 'replace');
      final outcome = await _awaitUploadTask(api, local.path);
      if (outcome == null) {
        // 超时后 Go 可能仍在读取临时文件，留给后续清理而不是立刻删除。
        keepTemp = true;
        _toast('保存超时，修改未保存', 'error');
        return false;
      }
      if (outcome.isNotEmpty) {
        _toast('保存失败：$outcome', 'error');
        return false;
      }
      await _loadListing(listing.dir);
      // 搜索页显示的是 searchResults，保存后也要重新查一次，否则旧内容会
      // 一直留在结果里。全盘/当前目录按 searchDir 还原。
      if (searchQuery.isNotEmpty) {
        await search(searchQuery, wholeDisk: searchDir == '/');
      }
      _toast('已保存', 'done');
      return true;
    } catch (e) {
      _toast('保存失败：$e', 'error');
      return false;
    } finally {
      if (!keepTemp) {
        try {
          await tempDir?.delete(recursive: true);
        } catch (_) {}
      }
    }
  }

  /// 在当前目录新建一个文本文件。Go 核心没有单独的“创建文本文件”接口，
  /// 所以先在系统临时目录写入内容，再以 conflict=rename 上传，避免覆盖同名项。
  /// 成功返回 true 并刷新当前目录；失败/超时返回 false（已 toast）。
  Future<bool> createTextFileInCurrentDir(String name, String content) async {
    final fileName = name.trim();
    if (fileName.isEmpty ||
        fileName == '.' ||
        fileName == '..' ||
        fileName.contains('/') ||
        fileName.contains('\\')) {
      _toast('文件名无效', 'error');
      return false;
    }
    final api = _api;
    if (api == null) {
      _toast('创建失败：后端还没启动', 'error');
      return false;
    }
    final dir = listing.dir.isEmpty ? '/' : listing.dir;
    if (listing.files.any((f) => f.name == fileName)) {
      _toast('当前目录已存在同名文件', 'error');
      return false;
    }
    Directory? tempDir;
    var keepTemp = false;
    try {
      tempDir = await Directory.systemTemp.createTemp('bng-new-');
      final local = File('${tempDir.path}/$fileName');
      await local.writeAsString(content, flush: true);
      await api.upload([local.path], dir, conflict: 'rename');
      final outcome = await _awaitUploadTask(api, local.path);
      if (outcome == null) {
        keepTemp = true;
        _toast('创建超时，请检查传输队列', 'error');
        return false;
      }
      if (outcome.isNotEmpty) {
        _toast('创建失败：$outcome', 'error');
        return false;
      }
      await _loadListing(listing.dir);
      if (searchQuery.isNotEmpty) {
        await search(searchQuery, wholeDisk: searchDir == '/');
      }
      _toast('已创建 $fileName', 'done');
      return true;
    } catch (e) {
      _toast('创建失败：$e', 'error');
      return false;
    } finally {
      if (!keepTemp) {
        try {
          await tempDir?.delete(recursive: true);
        } catch (_) {}
      }
    }
  }

  /// 轮询上传任务直到结束：完成返回空串，失败返回错误文本，超时返回 null。
  Future<String?> _awaitUploadTask(
    ApiClient api,
    String localPath, {
    Duration timeout = const Duration(seconds: 120),
  }) async {
    final deadline = DateTime.now().add(timeout);
    var seen = false;
    while (DateTime.now().isBefore(deadline)) {
      final state = await api.transfers();
      TransferTask? task;
      for (final t in state.tasks) {
        if (t.kind == 'upload' && t.local == localPath) task = t;
      }
      if (task != null) {
        seen = true;
        if (task.isDone) return '';
        if (task.isFailed) return task.error.isEmpty ? '上传失败' : task.error;
      } else if (seen) {
        return '上传已取消';
      }
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    return null;
  }

  /// 用系统关联程序打开一个本地文件（下载页点击已完成任务）。
  /// 文件不存在或没有可用程序时给出提示并返回 false。
  Future<bool> openLocalFile(String path, {String name = ''}) async {
    if (path.trim().isEmpty || !File(path).existsSync()) {
      _toast('文件已不存在，可能已被移动或删除', 'error');
      return false;
    }
    final ok = await PlatformBridge.openFile(path, name: name);
    if (!ok) {
      _toast('无法用其他应用打开此文件', 'error');
    }
    return ok;
  }

  Future<void> createShare(
    List<String> paths, {
    String pwd = '',
    int days = 7,
  }) async {
    if (paths.isEmpty) return;
    await run(() async {
      final link = await api.createShare(paths, pwd: pwd, days: days);
      _toast('分享链接：$link', 'done');
      shareItems = await api.shares();
    });
  }

  Future<PreviewInfo?> preview(String path) async {
    try {
      return await api.preview(path);
    } on ApiException catch (e) {
      _toast(e.message, 'error');
      return null;
    }
  }

  Future<List<VideoQuality>> videoQualities(String path) async {
    try {
      return await api.videoSession(path);
    } on ApiException catch (e) {
      _toast(e.message, 'error');
      return const [];
    }
  }

  /// 撤销最后一步（重命名/新建/移动/复制/删除/还原）。
  Future<void> undo() async {
    if (undoDepth == 0) {
      _toast('没有可撤销的操作');
      return;
    }
    try {
      final label = await api.undo();
      _toast('已撤销：$label', 'done');
      await _loadListing(listing.dir);
    } on ApiException catch (e) {
      _toast(e.message, 'error');
    }
    _notify();
  }

  Future<void> refreshUndo() async {
    if (_api == null) return;
    try {
      final st = await api.undoStatus();
      undoDepth = st.depth;
      undoLabel = st.label;
      _notify();
    } catch (_) {}
  }

  // --- 传输 ----------------------------------------------------------

  Future<void> refreshTransfers() async {
    if (_api == null) return;
    try {
      transfers = await api.transfers();
      _notify();
    } catch (_) {}
  }

  Future<void> transferAction(String action, List<int> ids) async {
    if (ids.isEmpty) return;
    await run(() async {
      transfers = await api.transferAction(action, ids);
    });
  }

  Future<void> clearFinished() async {
    await run(() async {
      transfers = await api.clearTransfers();
    });
  }

  Future<void> pauseAll() async {
    await run(() async {
      transfers = await api.pauseAllTransfers();
    });
  }

  Future<void> resumeAll() async {
    await run(() async {
      transfers = await api.resumeAllTransfers();
    });
  }

  // --- 设置 ----------------------------------------------------------

  Future<void> patchSettings(Map<String, dynamic> values) async {
    await run(() async {
      var next = settings;
      values.forEach((k, v) => next = next.withValue(k, v));
      settings = await api.saveSettings(next);
    }, success: '设置已保存');
    // 备份开关/间隔、仅 WiFi 与省电模式开关都会影响 WorkManager 的调度或
    // 约束；其余设置变化不必碰调度。
    if (values.containsKey('backup') ||
        values.containsKey('wifi_only') ||
        values.containsKey('no_backup_on_power_save')) {
      await _syncBackupSchedule();
    }
  }

  Future<void> patchBackup(Map<String, dynamic> values) async {
    final next = Map<String, dynamic>.of(settings.backup);
    next.addAll(values);
    await patchSettings({'backup': next});
    if (values['auto'] == true && PlatformBridge.isAndroid) {
      // 自动备份要在后台发进度/结果通知，Android 13+ 需要运行时权限。
      await PlatformBridge.requestNotificationPermission();
    }
    await refreshBackup();
  }

  // --- 备份 ----------------------------------------------------------

  /// 把 [backup] 里挂起的冲突询问同步到全局弹窗状态。
  ///
  /// 新后端会在 BackupStatus 里带上 `pendingConflicts` / `conflictRunId`（同时
  /// 写本地冲突缓存）：页面重开、从后台回来或错过 `backup-conflicts` SSE 时，
  /// 靠它把等待回答的冲突重新弹出来，否则 Go 端会一直卡在等答案。备份结束
  /// （`running` 为假）时清掉，与后端删除冲突缓存对应。
  ///
  /// 老后端没有 `pendingConflicts`：`running` 期间不动 SSE 已设好的询问，只有
  /// 备份结束才清。
  /// 本地刚回答过、尚未被最新一次 backup 状态确认清空的冲突 runId，避免
  /// 在途的旧轮询快照把同一批冲突又弹出来。同一 run 的冲突只问一批，
  /// 因此记到该 run 下次无待答冲突或本轮结束为止即可。
  int? _answeredConflictRunId;

  void _syncConflictRequestFromBackup() {
    if (!backup.running) {
      conflictRequest = null;
      if (backup.pendingConflicts.isEmpty) _answeredConflictRunId = null;
      return;
    }
    final pending = backup.pendingConflicts;
    if (pending.isEmpty) {
      if (backup.conflictRunId == 0) _answeredConflictRunId = null;
      return;
    }
    final runId = backup.conflictRunId > 0
        ? backup.conflictRunId
        : (conflictRequest?.runId ?? 0);
    if (runId != 0 && runId == _answeredConflictRunId) return;
    if (conflictRequest != null && conflictRequest!.runId == runId) return;
    conflictRequest = ConflictRequest(runId, pending);
  }

  Future<void> refreshBackup() async {
    if (_api == null) return;
    try {
      backup = await api.backupStatus();
      _onBackupChanged();
      _syncConflictRequestFromBackup();
      _notify();
    } catch (_) {}
  }

  /// 开始一次手动备份；[folders] 为空时使用设置里的文件夹备份，相册备份
  /// 则传入相册目录。
  Future<void> startBackup({List<Map<String, dynamic>>? folders}) async {
    final manualFolders = folders == null;
    if (PlatformBridge.isAndroid) {
      // SAF 文件夹每次备份前刷新到应用持久目录；相册目录是 MediaStore 的
      // 普通路径，不需要暂存。
      if (manualFolders) {
        await PlatformBridge.stageFolders();
      }
      // 手动备份用前台服务保活，先请求通知权限（被拒绝也继续，只是通知
      // 可能被系统隐藏）。
      await PlatformBridge.requestNotificationPermission();
    }
    // 先问一次网络：核心要按当前状态决定是否跳过自动备份、并在备份页写出
    // 原因。
    await refreshNetwork();
    final ok = await run(() async {
      backup = await api.runBackup(folders: folders);
      _syncConflictRequestFromBackup();
    });
    _backupWasRunning = backup.running;
    if (ok && backup.running) {
      await _startBackupForeground();
    }
    _notify();
  }

  Future<void> cancelBackup() async {
    final ok = await run(() async {
      backup = await api.cancelBackup();
      _syncConflictRequestFromBackup();
    });
    if (!ok) return;
    _backupWasRunning = backup.running;
    if (!backup.running) {
      _backupForeground = false;
      await PlatformBridge.stopBackupService();
      await _refreshBackupScheduleInfo();
    }
    _notify();
  }

  Future<void> pauseBackup() async {
    await run(() async {
      backup = await api.pauseBackup();
      _syncConflictRequestFromBackup();
    }, success: '已暂停备份');
  }

  Future<void> resumeBackup() async {
    await refreshNetwork();
    await run(() async {
      backup = await api.resumeBackup();
      _syncConflictRequestFromBackup();
    }, success: '继续备份');
  }

  /// 只暂停备份里的某一个文件（其他文件照常传）；失败按 [run] 的约定提示。
  Future<void> pauseBackupFile(String remote) async {
    await run(() async {
      backup = await api.pauseBackupFile(remote);
      _syncConflictRequestFromBackup();
    });
  }

  /// 让被单独暂停的那个文件接着传。
  Future<void> resumeBackupFile(String remote) async {
    await run(() async {
      backup = await api.resumeBackupFile(remote);
      _syncConflictRequestFromBackup();
    });
  }

  /// 取消某一个文件的上传；整个备份和其他文件不受影响。
  Future<void> cancelBackupFile(String remote) async {
    await run(() async {
      backup = await api.cancelBackupFile(remote);
      _syncConflictRequestFromBackup();
    });
  }

  Future<void> setBackupPassphrase(String passphrase) async {
    await run(() async {
      backup = await api.setBackupPassphrase(passphrase);
      _syncConflictRequestFromBackup();
    }, success: passphrase.isEmpty ? '已清除备份密码' : '已保存备份密码');
  }

  Future<void> importBackupKey(
    String kind,
    String data, {
    String passphrase = '',
    String? label,
  }) async {
    await run(() async {
      backup = await api.importBackupKey(
        kind,
        data,
        passphrase: passphrase,
        label: label,
      );
      _syncConflictRequestFromBackup();
    }, success: kind == 'signer' ? '已导入签名密钥' : '已导入收件人公钥');
  }

  Future<void> selectBackupSigner(String fingerprint) async {
    await run(() async {
      backup = await api.selectBackupKey(fingerprint);
    }, success: '已切换签名密钥');
  }

  Future<void> labelBackupKey(String fingerprint, String label) async {
    final nextLabel = label.trim();
    await run(() async {
      backup = await api.labelBackupKey(fingerprint, nextLabel);
    }, success: nextLabel.isEmpty ? '已恢复密钥自带名称' : '已更新密钥名称');
  }

  Future<void> setBackupKeyTrusted(String fingerprint, bool trusted) async {
    await run(() async {
      backup = await api.trustBackupKey(fingerprint, trusted);
    }, success: trusted ? '已恢复信任' : '已标记为不信任');
  }

  Future<void> removeBackupKey(String kind, String id) async {
    await run(() async {
      backup = await api.removeBackupKey(kind, id);
      _syncConflictRequestFromBackup();
    }, success: '已移除密钥');
  }

  Future<String?> generateBackupKey(
    String name,
    String email,
    String passphrase, {
    String? algorithm,
  }) async {
    try {
      final pub = await api.generateBackupKey(
        name,
        email,
        passphrase,
        algorithm: algorithm,
      );
      await refreshBackup();
      return pub;
    } on ApiException catch (e) {
      _toast(e.message, 'error');
      return null;
    }
  }

  Future<void> answerConflicts(int runId, List<int> decisions) async {
    if (runId != 0) _answeredConflictRunId = runId;
    conflictRequest = null;
    _notify();
    await run(() async {
      await api.resolveConflicts(runId, decisions);
    }, success: '已按选择继续备份');
  }

  Future<void> cancelConflicts() async {
    conflictRequest = null;
    _notify();
    await cancelBackup();
  }

  Future<void> loadAlbums() async {
    albums = await PlatformBridge.mediaAlbums();
    _notify();
  }

  /// 相册的加密选择：MediaStore bucket id（字符串）→ 是否加密。
  Map<String, bool> get albumEncryptMap {
    final raw = settings.backup['album_encrypt'];
    if (raw is! Map) return <String, bool>{};
    final out = <String, bool>{};
    raw.forEach((k, v) {
      if (v is bool) out[k.toString()] = v;
    });
    return out;
  }

  /// 这个相册是否加密备份。设置里没有记录的相册沿用旧行为（加密）；
  /// 全局「加密备份」关掉时，备份页会按常规备份发送。
  bool albumEncrypted(String id) => albumEncryptMap[id] ?? true;

  /// 这个相册实际使用的加密方式：单独设置过就用它，否则跟随全局
  /// 「加密备份」开关。相册备份的运行路径按它发送 `encrypt`。
  bool albumEncryptEffective(String id) =>
      albumEncryptMap[id] ?? settings.backupEncrypt;

  /// 这个相册是否单独设置过加密方式（不是「跟随全局」）。
  bool albumEncryptOverridden(String id) => albumEncryptMap.containsKey(id);

  /// 每个相册单独的上传路径：MediaStore bucket id（字符串）→ 网盘目录。
  /// 没有记录的相册沿用全局备份目录。
  Map<String, String> get albumDestMap {
    final raw = settings.backup['album_dest'];
    if (raw is! Map) return <String, String>{};
    final out = <String, String>{};
    raw.forEach((k, v) {
      final path = v?.toString() ?? '';
      if (path.isNotEmpty) out[k.toString()] = path;
    });
    return out;
  }

  /// 这个相册的上传路径；空串表示跟随全局备份目录。
  String albumDest(String id) => albumDestMap[id] ?? '';

  /// 设置一个相册的加密方式：null 表示跟随全局「加密备份」，true/false
  /// 是这个相册单独的加密/常规选择。全局开关关闭时也允许写，后端支持
  /// 按相册加密。
  ///
  /// 写回整个 map，因为 `patchBackup` 只合并顶层键。
  Future<void> setAlbumEncrypted(String id, bool? value) async {
    if (id.isEmpty) return;
    final map = albumEncryptMap;
    if (value == null) {
      if (!map.containsKey(id)) return;
      map.remove(id);
    } else {
      if (map[id] == value) return;
      map[id] = value;
    }
    await patchBackup({'album_encrypt': map});
  }

  /// 一次写入一个相册的加密方式与上传路径（「更改」对话框的保存）。
  /// `encrypt` 为 null 表示跟随全局；[dest] 为空表示跟随全局备份目录。
  /// 两者写回整个 map，因为 `patchBackup` 只合并顶层键。
  Future<void> setAlbumOptions(
    String id, {
    bool? encrypt,
    required String dest,
  }) async {
    if (id.isEmpty) return;
    final encryptMap = albumEncryptMap;
    if (encrypt == null) {
      encryptMap.remove(id);
    } else {
      encryptMap[id] = encrypt;
    }
    final destMap = albumDestMap;
    final path = dest.trim();
    if (path.isEmpty) {
      destMap.remove(id);
    } else {
      destMap[id] = path;
    }
    await patchBackup({'album_encrypt': encryptMap, 'album_dest': destMap});
  }

  void toggleAlbum(String id) {
    if (!selectedAlbums.remove(id)) selectedAlbums.add(id);
    _notify();
  }

  // --- 查重 ----------------------------------------------------------

  Future<void> refreshDedup() async {
    if (_api == null) return;
    try {
      dedup = await api.dedupStatus();
      _notify();
    } catch (_) {}
  }

  Future<void> scanDedup(String root) async {
    await run(() async {
      dedup = await api.scanDuplicates(root);
    });
  }

  Future<void> cancelDedup() async {
    await run(() async {
      dedup = await api.cancelDedup();
    });
  }

  void toggleDedupChosen(String path) {
    if (!dedupChosen.remove(path)) dedupChosen.add(path);
    _notify();
  }

  void chooseDedupDefaults() {
    dedupChosen.clear();
    for (final g in dedup.groups) {
      // 每组保留最早的一份，其余选中。
      for (var i = 1; i < g.files.length; i++) {
        dedupChosen.add(g.files[i].path);
      }
    }
    _notify();
  }

  void clearDedupChosen() {
    dedupChosen.clear();
    _notify();
  }

  Future<void> deleteDedupChosen() async {
    if (dedupChosen.isEmpty) return;
    await run(() async {
      dedup = await api.deleteDuplicates(dedupChosen.toList());
      dedupChosen.clear();
    }, success: '已把选中的重复副本移到回收站');
  }

  void selectTab(int i) {
    selectedTab = i;
    _notify();
  }

  /// 工具箱子页面：0 首页、1 备份、2 查重、3 分享、4 回收站、
  /// 5 离线下载、6 打开分享链接。
  int toolboxSubpage = 0;
  bool toolboxGrid = true;
  String toolboxQuery = '';

  void openToolboxTool(int subpage) {
    toolboxSubpage = subpage;
    selectedTab = 5;
    _notify();
  }

  void backToToolbox() {
    toolboxSubpage = 0;
    if (selectedTab != 5) selectedTab = 5;
    _notify();
  }

  void setToolboxLayout({required bool grid}) {
    toolboxGrid = grid;
    _notify();
  }

  void setToolboxQuery(String q) {
    toolboxQuery = q;
    _notify();
  }

  void toggleGroupCollapsed(String key) {
    if (!collapsedGroups.remove(key)) collapsedGroups.add(key);
    _notify();
  }

  void setDedupByFolder(bool byFolder) {
    dedupByFolder = byFolder;
    _notify();
  }

  // --- 回收站/分享/离线 ----------------------------------------------

  Future<void> refreshRecycle() async {
    if (_api == null) return;
    try {
      recycleItems = await api.recycle();
      _notify();
    } on ApiException catch (e) {
      _toast(e.message, 'error');
    }
  }

  Future<void> restoreRecycle(List<int> ids) async {
    await run(() async {
      await api.restoreRecycle(ids);
      recycleItems = await api.recycle();
    }, success: '已还原');
  }

  Future<void> purgeRecycle(List<int> ids) async {
    await run(() async {
      await api.purgeRecycle(ids);
      recycleItems = await api.recycle();
    }, success: '已彻底删除');
  }

  Future<void> emptyRecycle() async {
    final ok = await showConfirmDialogFor('清空回收站？', '回收站里的文件会被永久删除，无法恢复。');
    if (!ok) return;
    await run(() async {
      await api.emptyRecycle();
      recycleItems = await api.recycle();
    }, success: '回收站已清空');
  }

  /// 供 store 内部弹确认框用（由界面层注入）。
  Future<bool> Function(String title, String message)? confirmFn;

  /// 同名冲突的默认策略：rename 保留两者 / replace 替换 / skip 跳过。
  String conflictPolicy = 'rename';

  /// 供 store 弹「同名冲突」选择框（由界面层注入）；返回策略或 null 表示取消。
  Future<String?> Function(List<String> names)? conflictFn;

  Future<bool> showConfirmDialogFor(String title, String message) async {
    final fn = confirmFn;
    if (fn == null) return true;
    return fn(title, message);
  }

  Future<void> refreshShares() async {
    if (_api == null) return;
    try {
      shareItems = await api.shares();
      _notify();
    } on ApiException catch (e) {
      _toast(e.message, 'error');
    }
  }

  Future<void> addOffline(String source, String dir) async {
    await run(() async {
      await api.addOffline(source, dir);
      offlineTasks = await api.offlines();
    }, success: '已添加离线下载');
  }

  Future<void> cancelOffline(int id) async {
    await run(() async {
      await api.cancelOffline(id);
      offlineTasks = await api.offlines();
    }, success: '已取消离线任务');
  }

  Future<void> deleteOffline(int id) async {
    await run(() async {
      await api.deleteOffline(id);
      offlineTasks = await api.offlines();
    }, success: '已删除离线任务');
  }

  Future<void> cancelShare(int id) async {
    await run(() async {
      await api.cancelShares([id]);
      shareItems = await api.shares();
    }, success: '已取消分享');
  }

  Future<int?> saveShareTo(String dir) async {
    final share = openedShare;
    if (share == null) return null;
    int? saved;
    await run(() async {
      saved = await api.saveShare(
        share.token,
        share.files.map((f) => f.fsId).toList(),
        dir,
      );
    }, success: '已保存到网盘');
    return saved;
  }

  Future<void> refreshOfflines() async {
    if (_api == null) return;
    try {
      offlineTasks = await api.offlines();
      _notify();
    } on ApiException catch (e) {
      _toast(e.message, 'error');
    }
  }

  Future<String?> openShare(String link, String pwd) async {
    try {
      openedShare = await api.openShare(link, pwd: pwd);
      openedShareFiles = openedShare!.files;
      _notify();
      return null;
    } on ApiException catch (e) {
      return e.message;
    }
  }

  Future<void> openShareDir(String dir) async {
    final share = openedShare;
    if (share == null) return;
    try {
      openedShareFiles = await api.shareList(share.token, dir);
      _notify();
    } on ApiException catch (e) {
      _toast(e.message, 'error');
    }
  }

  // --- 更新 ----------------------------------------------------------

  Future<void> checkUpdates() async {
    updateBusy = true;
    _notify();
    try {
      updateInfo = await api.checkUpdates();
      _toast(updateInfo!.newer ? '发现新版本 ${updateInfo!.latest}' : '已经是最新版本');
    } on ApiException catch (e) {
      _toast(e.message, 'error');
    } finally {
      updateBusy = false;
      _notify();
    }
  }

  Future<void> downloadUpdate() async {
    updateBusy = true;
    _notify();
    try {
      updateFile = await api.downloadUpdate();
      _toast('更新包已下载：$updateFile', 'done');
    } on ApiException catch (e) {
      _toast(e.message, 'error');
    } finally {
      updateBusy = false;
      _notify();
    }
  }

  /// Android 上把已下载的更新包交给系统安装器：同包名同签名按更新覆盖，
  /// 应用数据、登录会话、设置与传输记录都保留（不卸载重装）。
  ///
  /// 桌面端通过 [installDesktopUpdate] 处理：Linux 应用内覆盖安装，Windows
  /// 在文件管理器中定位已下载的 zip 并提示解压覆盖。
  Future<void> installUpdate() async {
    if (!PlatformBridge.isAndroid) {
      _toast('当前平台不支持在这里安装更新包。');
      return;
    }
    final path = updateFile;
    if (path.isEmpty) {
      _toast('还没有下载更新包，请先点「下载更新」。', 'error');
      return;
    }
    updateBusy = true;
    _notify();
    try {
      final r = await PlatformBridge.installApk(path);
      updateInstallState = r.state;
      updateInstallMessage = r.message;
      if (r.needsPermission) {
        _toast('需要先允许安装未知应用', 'error');
      } else if (r.started) {
        _toast(r.message.isEmpty ? '已交给系统安装器' : r.message);
      } else {
        _toast(r.message.isEmpty ? '无法安装更新' : r.message, 'error');
      }
    } catch (e) {
      updateInstallState = 'error';
      updateInstallMessage = e.toString().replaceFirst('Exception: ', '');
      _toast(updateInstallMessage, 'error');
    } finally {
      updateBusy = false;
      _notify();
    }
  }

  /// 桌面端的「更新应用」：Linux 调用核心就地替换二进制与 bundle 的 lib/data
  /// 文件；Windows 不能覆盖正在运行的程序，改为在资源管理器中定位 zip。
  Future<void> installDesktopUpdate() async {
    if (PlatformBridge.isAndroid) return;
    final path = updateFile;
    if (path.isEmpty) {
      _toast('还没有下载更新包，请先点「下载更新」。', 'error');
      return;
    }
    if (updateBusy) return;
    updateBusy = true;
    _notify();
    try {
      if (PlatformBridge.isLinux) {
        await api.installUpdate();
        updateInstallState = 'installed';
        updateInstallMessage = '已更新程序文件，重启应用后生效（旧程序备份为 .old）。';
        _toast(updateInstallMessage, 'done');
      } else {
        final ok = await PlatformBridge.openDownloadedPackage(path);
        updateInstallState = ok ? 'started' : 'error';
        updateInstallMessage = ok
            ? '已在文件夹中定位更新包：退出应用后，把压缩包内的文件解压覆盖到当前安装目录即可（无需删除旧数据）。'
            : '无法自动打开所在文件夹，请手动解压：$path';
        _toast(updateInstallMessage, ok ? 'done' : 'warning');
      }
    } on ApiException catch (e) {
      updateInstallState = 'error';
      updateInstallMessage = e.message;
      _toast(e.message, 'error');
    } catch (e) {
      updateInstallState = 'error';
      updateInstallMessage = e.toString().replaceFirst('Exception: ', '');
      _toast(updateInstallMessage, 'error');
    } finally {
      updateBusy = false;
      _notify();
    }
  }

  // --- 目录选择 ------------------------------------------------------

  /// 内存里的文件剪贴板（移动/复制）。
  List<String> clipboardPaths = const [];
  bool clipboardCut = false;

  void _clearFileClipboard() {
    clipboardPaths = const [];
    clipboardCut = false;
  }

  void putClipboard(List<String> paths, {required bool cut}) {
    clipboardPaths = List<String>.of(paths);
    clipboardCut = cut;
    _toast(cut ? '已剪切 ${paths.length} 项' : '已复制 ${paths.length} 项');
  }

  Future<void> pasteClipboard(String dir) async {
    if (clipboardPaths.isEmpty || operationBusy) return;
    final to = dir.length > 1 && dir.endsWith('/')
        ? dir.substring(0, dir.length - 1)
        : dir;
    String parentOf(String path) {
      final i = path.lastIndexOf('/');
      if (i < 0) return '/';
      return i == 0 ? '/' : path.substring(0, i);
    }

    // 文件夹不能粘贴到它自己或它的子文件夹里。
    for (final p in clipboardPaths) {
      if (to == p || to.startsWith('$p/')) {
        _toast('不能把「${p.split('/').last}」放进它自己里面', 'error');
        return;
      }
    }

    final cut = clipboardCut;
    final originalClipboard = List<String>.of(clipboardPaths);
    final originalCut = clipboardCut;
    // 剪切到原文件夹不产生任何操作，剪贴板留给其他文件夹。
    final paths = cut
        ? clipboardPaths.where((p) => parentOf(p) != to).toList()
        : List<String>.of(clipboardPaths);
    if (paths.isEmpty) {
      _toast('文件已在当前文件夹');
      return;
    }
    // 同一目录里已有这些文件时，复制会保留两者，不该把它们当成同名冲突来问；
    // 剪切的这些项已在上面被过滤掉。
    final selfCopies = cut
        ? const <String>[]
        : paths.where((p) => parentOf(p) == to).toList();
    final others = cut ? paths : paths.where((p) => parentOf(p) != to).toList();
    final resolved = await _resolveConflicts(
      to,
      others.map((p) => p.split('/').last).toList(),
    );
    if (!resolved.proceed) return;
    final skipped = cut && conflictPolicy == 'skip'
        ? resolved.conflicts.toSet()
        : const <String>{};
    final toMove = cut
        ? paths.where((p) => !skipped.contains(p.split('/').last)).toList()
        : paths;
    if (cut && toMove.isEmpty) return;
    await run(() async {
      if (cut) {
        await api.move(
          toMove,
          to,
          conflict: conflictPolicy == 'skip' ? 'rename' : conflictPolicy,
        );
        // 只清掉这次真正移动的项；操作期间用户可能重新复制了别的内容。
        if (clipboardCut == originalCut &&
            listEquals(clipboardPaths, originalClipboard)) {
          final moved = toMove.toSet();
          final remaining = clipboardPaths
              .where((p) => !moved.contains(p))
              .toList();
          if (remaining.isEmpty) {
            clipboardPaths = const [];
            clipboardCut = false;
          } else {
            clipboardPaths = remaining;
          }
        }
      } else {
        if (selfCopies.isNotEmpty) {
          await api.copy(selfCopies, to, conflict: 'rename');
        }
        if (others.isNotEmpty) {
          await api.copy(others, to, conflict: conflictPolicy);
        }
      }
      selection.clear();
      await _loadListing(listing.dir);
      if (searchQuery.isNotEmpty) {
        await search(searchQuery, wholeDisk: searchDir == '/');
      }
    }, success: cut ? '已移动' : '已复制');
  }

  // --- 工具 ----------------------------------------------------------

  String formatSize(int bytes) {
    if (bytes < 1024) return '$bytes B';
    const units = ['KB', 'MB', 'GB', 'TB', 'PB'];
    var value = bytes.toDouble();
    var unit = -1;
    while (value >= 1024 && unit < units.length - 1) {
      value /= 1024;
      unit++;
    }
    final digits = value >= 100 ? 0 : (value >= 10 ? 1 : 2);
    return '${value.toStringAsFixed(digits)} ${units[unit]}';
  }

  String formatTime(int unix) {
    if (unix <= 0) return '';
    final t = DateTime.fromMillisecondsSinceEpoch(unix * 1000);
    String two(int n) => n.toString().padLeft(2, '0');
    return '${t.year}-${two(t.month)}-${two(t.day)} ${two(t.hour)}:${two(t.minute)}';
  }

  String formatSpeed(double bytes) {
    if (bytes <= 0) return '';
    return '${formatSize(bytes.round())}/s';
  }

  /// 主题模式：system / dark / light（空表示按平台默认）。
  String get themeName => asString(settings.raw['theme']);

  /// 主题强调色。
  Color get accent {
    final raw = settings.accentColor.trim();
    if (raw.startsWith('#') && raw.length == 7) {
      final v = int.tryParse(raw.substring(1), radix: 16);
      if (v != null) return Color(0xFF000000 | v);
    }
    return const Color(0xFF5B8DEF);
  }
}
