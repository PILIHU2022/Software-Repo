/// 与 Go 后端的 HTTP/JSON + SSE 客户端。没有第三方依赖：只用 dart:io。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'models.dart';

/// 后端地址与令牌。
class CoreEndpoint {
  final int port;
  final String token;
  const CoreEndpoint(this.port, this.token);

  String get baseUrl => 'http://127.0.0.1:$port';

  /// 媒体地址（缩略图、预览、视频流）带令牌查询参数。
  String mediaUrl(String path, {Map<String, String>? query}) {
    final uri = Uri.parse('http://127.0.0.1:$port$path');
    final q = <String, String>{'token': token, ...?query};
    return uri.replace(queryParameters: q).toString();
  }
}

/// 后端 API 客户端。
class ApiClient {
  ApiClient(this.endpoint);

  final CoreEndpoint endpoint;
  final HttpClient _client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 15)
    ..idleTimeout = const Duration(seconds: 30);

  String get baseUrl => endpoint.baseUrl;

  /// 关闭连接。
  void close() => _client.close(force: true);

  Uri _uri(String path, [Map<String, String>? query]) {
    final uri = Uri.parse('${endpoint.baseUrl}$path');
    if (query == null || query.isEmpty) return uri;
    return uri.replace(queryParameters: {...uri.queryParameters, ...query});
  }

  Future<HttpClientResponse> _send(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
    Duration timeout = const Duration(seconds: 60),
  }) async {
    // 冷启动时 Go 核心可能还没开始监听（设备休眠时尤其明显），连接超时重试一次。
    HttpClientRequest req;
    try {
      req = await _client
          .openUrl(method, _uri(path, query))
          .timeout(const Duration(seconds: 30));
    } on TimeoutException {
      await Future<void>.delayed(const Duration(milliseconds: 400));
      req = await _client
          .openUrl(method, _uri(path, query))
          .timeout(const Duration(seconds: 30));
    }
    req.headers.set('X-BNG-Token', endpoint.token);
    if (body != null) {
      final data = utf8.encode(jsonEncode(body));
      req.headers.set('Content-Type', 'application/json; charset=utf-8');
      req.headers.contentLength = data.length;
      req.add(data);
    }
    return req.close().timeout(timeout);
  }

  Future<dynamic> _read(HttpClientResponse res) async {
    final text = await utf8.decodeStream(res);
    if (res.statusCode >= 200 && res.statusCode < 300) {
      if (text.isEmpty) return null;
      return jsonDecode(text);
    }
    var message = text;
    try {
      final j = jsonDecode(text);
      if (j is Map && j['error'] != null) message = j['error'].toString();
    } catch (_) {}
    if (message.isEmpty) message = '请求失败（HTTP ${res.statusCode}）';
    throw ApiException(message, res.statusCode);
  }

  Future<dynamic> get(
    String path, {
    Map<String, String>? query,
    Duration timeout = const Duration(seconds: 60),
  }) async {
    final res = await _send('GET', path, query: query, timeout: timeout);
    return _read(res);
  }

  Future<dynamic> post(
    String path, {
    Object? body,
    Duration timeout = const Duration(seconds: 120),
  }) async {
    final res = await _send(
      'POST',
      path,
      body: body ?? const <String, Object>{},
      timeout: timeout,
    );
    return _read(res);
  }

  Future<dynamic> patch(String path, {Object? body}) async {
    final res = await _send(
      'PATCH',
      path,
      body: body ?? const <String, Object>{},
    );
    return _read(res);
  }

  /// SSE 事件流；连接断开后 1 秒重连。
  Stream<ApiEvent> events() async* {
    while (true) {
      try {
        final req = await _client
            .getUrl(_uri('/api/events'))
            .timeout(const Duration(seconds: 15));
        req.headers.set('X-BNG-Token', endpoint.token);
        final res = await req.close();
        if (res.statusCode != 200) {
          await Future<void>.delayed(const Duration(seconds: 1));
          continue;
        }
        var event = '';
        final data = <String>[];
        final lines = res
            .transform(utf8.decoder)
            .transform(const LineSplitter());
        await for (final line in lines) {
          if (line.isEmpty) {
            if (data.isNotEmpty) {
              final text = data.join('\n');
              Map<String, dynamic> parsed = const {};
              try {
                final j = jsonDecode(text);
                if (j is Map) parsed = j.cast<String, dynamic>();
              } catch (_) {}
              yield ApiEvent(event.isEmpty ? 'message' : event, parsed);
            }
            event = '';
            data.clear();
            continue;
          }
          if (line.startsWith('event:')) {
            event = line.substring(6).trim();
          } else if (line.startsWith('data:')) {
            data.add(line.substring(5).trimLeft());
          } else if (line.startsWith(':')) {
            // keep-alive
          }
        }
      } catch (_) {
        // 断开后重连。
      }
      await Future<void>.delayed(const Duration(seconds: 1));
    }
  }

  // --- 便捷方法，返回强类型 -------------------------------------------

  Future<CoreStatus> status() async =>
      CoreStatus.fromJson(asMap(await get('/api/status')));
  Future<CoreStatus> signInCookie(String cookie) async => CoreStatus.fromJson(
    asMap(await post('/api/login/cookie', body: {'cookie': cookie})),
  );
  Future<CoreStatus> signInFake() async =>
      CoreStatus.fromJson(asMap(await post('/api/login/fake')));

  Future<ApiException?> signOut() async {
    try {
      await post('/api/logout');
      return null;
    } on ApiException catch (e) {
      return e;
    }
  }

  Future<AppSettings> settings() async =>
      AppSettings.fromJson(asMap(await get('/api/settings')));
  Future<AppSettings> saveSettings(AppSettings s) async =>
      AppSettings.fromJson(asMap(await patch('/api/settings', body: s.raw)));

  /// 把当前的网络/省电状态告诉核心：核心据此在移动流量或省电模式下跳过
  /// 自动备份。每次发送完整状态，核心不会留着上一次的旧值。
  Future<void> setNetworkState({
    required bool metered,
    required bool powerSave,
  }) async =>
      post('/api/network', body: {'metered': metered, 'powerSave': powerSave});

  Future<List<BngFile>> list(
    String dir, {
    String by = 'name',
    bool desc = false,
  }) async {
    final j = asMap(
      await get(
        '/api/list',
        query: {'dir': dir, 'by': by, 'desc': desc ? '1' : '0'},
      ),
    );
    return asMapList(j['files']).map(BngFile.fromJson).toList();
  }

  Future<SearchOutcome> search(String dir, String q) async {
    final j = asMap(await get('/api/search', query: {'dir': dir, 'q': q}));
    return SearchOutcome.fromJson(j);
  }

  /// 目录索引（搜索缓存）的状态。
  Future<IndexStatus> indexStatus() async =>
      IndexStatus.fromJson(asMap(await get('/api/index')));

  /// 强制重建目录索引（后台抓取，立即返回当前状态）。
  Future<IndexStatus> refreshIndex() async =>
      IndexStatus.fromJson(asMap(await post('/api/index')));

  /// 最近一次预览的下载/解析进度（轮询，不会重新开始下载）。
  Future<PreviewProgress> previewProgress(String path) async {
    final j = asMap(await get('/api/preview/progress', query: {'path': path}));
    return PreviewProgress.fromJson(j, path: path);
  }

  Future<BngFile> detail(String path) async =>
      BngFile.fromJson(asMap(await get('/api/detail', query: {'path': path})));
  Future<PreviewInfo> preview(String path) async => PreviewInfo.fromJson(
    asMap(await get('/api/preview', query: {'path': path})),
  );

  /// PDF 的页信息：Go 侧会下载整份 PDF 再交给 PDFium，允许最多 2 分钟。
  Future<PdfDoc> pdfInfo(String path) async => PdfDoc.fromJson(
    asMap(
      await get(
        '/api/pdf/info',
        query: {'path': path},
        timeout: const Duration(minutes: 2),
      ),
    ),
  );

  /// 一页 PDF 的图片地址（带 token，交由 Image.network 直接读）。
  String pdfPageUrl(String path, int index, {int width = 1200}) =>
      endpoint.mediaUrl(
        '/api/pdf/page',
        query: {'path': path, 'index': '$index', 'width': '$width'},
      );

  Future<LocalListing> localfs({String path = '', bool files = false}) async =>
      LocalListing.fromJson(
        asMap(
          await get(
            '/api/localfs',
            query: {'path': path, if (files) 'files': '1'},
          ),
        ),
      );

  Future<List<VideoQuality>> videoSession(String path) async {
    final j = asMap(await post('/api/video/session', body: {'path': path}));
    return asMapList(j['qualities']).map(VideoQuality.fromJson).toList();
  }

  Future<void> mkdir(String dir, String name) async =>
      post('/api/mkdir', body: {'dir': dir, 'name': name});
  Future<void> rename(String path, String name) async =>
      post('/api/rename', body: {'path': path, 'name': name});
  Future<void> move(
    List<String> paths,
    String dir, {
    String conflict = 'rename',
  }) async => post(
    '/api/move',
    body: {'paths': paths, 'dir': dir, 'conflict': conflict},
  );
  Future<void> copy(
    List<String> paths,
    String dir, {
    String conflict = 'rename',
  }) async => post(
    '/api/copy',
    body: {'paths': paths, 'dir': dir, 'conflict': conflict},
  );
  Future<void> delete(List<String> paths) async =>
      post('/api/delete', body: {'paths': paths});

  Future<({int depth, String label})> undoStatus() async {
    final j = asMap(await get('/api/undo'));
    return (depth: asInt(j['depth']), label: asString(j['label']));
  }

  Future<String> undo() async {
    final j = asMap(await post('/api/undo'));
    return asString(j['undone']);
  }

  Future<List<RecycledItem>> recycle() async {
    final j = asMap(await get('/api/recycle'));
    return asMapList(j['items']).map(RecycledItem.fromJson).toList();
  }

  Future<void> restoreRecycle(List<int> ids) async =>
      post('/api/recycle/restore', body: {'ids': ids});
  Future<void> purgeRecycle(List<int> ids) async =>
      post('/api/recycle/purge', body: {'ids': ids});
  Future<void> emptyRecycle() async => post('/api/recycle/empty');

  Future<List<ShareItem>> shares() async {
    final j = asMap(await get('/api/shares'));
    return asMapList(j['items']).map(ShareItem.fromJson).toList();
  }

  Future<String> createShare(
    List<String> paths, {
    String pwd = '',
    int days = 7,
  }) async {
    final j = asMap(
      await post(
        '/api/shares',
        body: {'paths': paths, 'pwd': pwd, 'days': days},
      ),
    );
    return asString(j['link']);
  }

  Future<void> cancelShares(List<int> ids) async =>
      post('/api/shares/cancel', body: {'ids': ids});

  Future<OpenedShare> openShare(String link, {String pwd = ''}) async =>
      OpenedShare.fromJson(
        asMap(await post('/api/share/open', body: {'link': link, 'pwd': pwd})),
      );

  Future<List<BngFile>> shareList(String token, String dir) async {
    final j = asMap(
      await get('/api/share/list', query: {'token': token, 'dir': dir}),
    );
    return asMapList(j['files']).map(BngFile.fromJson).toList();
  }

  Future<int> saveShare(String token, List<int> fsIds, String dir) async {
    final j = asMap(
      await post(
        '/api/share/save',
        body: {'token': token, 'fsIds': fsIds, 'dir': dir},
      ),
    );
    return asInt(j['saved']);
  }

  Future<List<OfflineTask>> offlines() async {
    final j = asMap(await get('/api/offline'));
    return asMapList(j['items']).map(OfflineTask.fromJson).toList();
  }

  Future<void> addOffline(String source, String dir) async =>
      post('/api/offline', body: {'source': source, 'dir': dir});
  Future<void> cancelOffline(int id) async =>
      post('/api/offline/cancel', body: {'id': id});
  Future<void> deleteOffline(int id) async =>
      post('/api/offline/delete', body: {'id': id});

  Future<TransferState> upload(
    List<String> locals,
    String dir, {
    String conflict = 'rename',
  }) async => TransferState.fromJson(
    asMap(
      await post(
        '/api/upload',
        body: {'locals': locals, 'dir': dir, 'conflict': conflict},
      ),
    ),
  );

  /// 目标文件夹里已经存在的同名项。
  Future<List<String>> conflicts(String dir, List<String> names) async {
    final j = asMap(
      await post('/api/conflicts', body: {'dir': dir, 'names': names}),
    );
    return (j['conflicts'] as List? ?? const [])
        .map((e) => e.toString())
        .toList();
  }

  Future<TransferState> download(List<String> paths, String dir) async =>
      TransferState.fromJson(
        asMap(await post('/api/download', body: {'paths': paths, 'dir': dir})),
      );

  Future<TransferState> transfers() async =>
      TransferState.fromJson(asMap(await get('/api/transfers')));
  Future<TransferState> transferAction(String action, List<int> ids) async =>
      TransferState.fromJson(
        asMap(
          await post(
            '/api/transfers/action',
            body: {'action': action, 'ids': ids},
          ),
        ),
      );
  Future<TransferState> clearTransfers() async =>
      TransferState.fromJson(asMap(await post('/api/transfers/clear')));
  Future<TransferState> pauseAllTransfers() async =>
      TransferState.fromJson(asMap(await post('/api/transfers/pause-all')));
  Future<TransferState> resumeAllTransfers() async =>
      TransferState.fromJson(asMap(await post('/api/transfers/resume-all')));

  Future<BackupStatus> backupStatus() async =>
      BackupStatus.fromJson(asMap(await get('/api/backup')));
  Future<BackupStatus> runBackup({List<Map<String, dynamic>>? folders}) async =>
      BackupStatus.fromJson(
        asMap(
          await post(
            '/api/backup/run',
            body: {if (folders != null) 'folders': folders},
          ),
        ),
      );
  Future<BackupStatus> cancelBackup() async =>
      BackupStatus.fromJson(asMap(await post('/api/backup/cancel')));
  Future<BackupStatus> pauseBackup() async =>
      BackupStatus.fromJson(asMap(await post('/api/backup/pause')));
  Future<BackupStatus> resumeBackup() async =>
      BackupStatus.fromJson(asMap(await post('/api/backup/resume')));

  /// 只暂停某一个文件（整个备份还在跑，其他文件照常传）。
  Future<BackupStatus> pauseBackupFile(String remote) async =>
      BackupStatus.fromJson(
        asMap(await post('/api/backup/file/pause', body: {'remote': remote})),
      );

  /// 让被单独暂停的那个文件接着传。
  Future<BackupStatus> resumeBackupFile(String remote) async =>
      BackupStatus.fromJson(
        asMap(await post('/api/backup/file/resume', body: {'remote': remote})),
      );

  /// 取消某一个文件的上传（不影响其他文件，也不会中断整个备份）。
  Future<BackupStatus> cancelBackupFile(String remote) async =>
      BackupStatus.fromJson(
        asMap(await post('/api/backup/file/cancel', body: {'remote': remote})),
      );
  Future<BackupStatus> setBackupPassphrase(String passphrase) async =>
      BackupStatus.fromJson(
        asMap(
          await post(
            '/api/backup/passphrase',
            body: {'passphrase': passphrase},
          ),
        ),
      );
  Future<BackupStatus> importBackupKey(
    String kind,
    String data, {
    String passphrase = '',
    String? label,
  }) async => BackupStatus.fromJson(
    asMap(
      await post(
        '/api/backup/keys/import',
        body: {
          'kind': kind,
          'data': data,
          'passphrase': passphrase,
          if (label != null && label.trim().isNotEmpty) 'label': label.trim(),
        },
      ),
    ),
  );
  Future<BackupStatus> selectBackupKey(String id) async =>
      BackupStatus.fromJson(
        asMap(await post('/api/backup/keys/select', body: {'id': id})),
      );
  Future<BackupStatus> labelBackupKey(String id, String label) async =>
      BackupStatus.fromJson(
        asMap(
          await post(
            '/api/backup/keys/label',
            body: {'id': id, 'label': label},
          ),
        ),
      );
  Future<BackupStatus> trustBackupKey(String id, bool trusted) async =>
      BackupStatus.fromJson(
        asMap(
          await post(
            '/api/backup/keys/trust',
            body: {'id': id, 'trusted': trusted},
          ),
        ),
      );
  Future<BackupStatus> removeBackupKey(String kind, String id) async =>
      BackupStatus.fromJson(
        asMap(
          await post('/api/backup/keys/remove', body: {'kind': kind, 'id': id}),
        ),
      );
  Future<String> generateBackupKey(
    String name,
    String email,
    String passphrase, {
    String? algorithm,
  }) async {
    final j = asMap(
      await post(
        '/api/backup/keys/generate',
        body: {
          'name': name,
          'email': email,
          'passphrase': passphrase,
          if (algorithm != null) 'algorithm': algorithm,
        },
      ),
    );
    return asString(j['public']);
  }

  Future<void> resolveConflicts(int runId, List<int> decisions) async => post(
    '/api/backup/conflicts',
    body: {'runId': runId, 'decisions': decisions},
  );

  Future<DedupStatus> dedupStatus() async =>
      DedupStatus.fromJson(asMap(await get('/api/dedup')));
  Future<DedupStatus> scanDuplicates(String root) async => DedupStatus.fromJson(
    asMap(await post('/api/dedup/scan', body: {'root': root})),
  );
  Future<DedupStatus> deleteDuplicates(List<String> paths) async {
    final j = asMap(await post('/api/dedup/delete', body: {'paths': paths}));
    return DedupStatus.fromJson(asMap(j['status']));
  }

  Future<DedupStatus> cancelDedup() async =>
      DedupStatus.fromJson(asMap(await post('/api/dedup/cancel')));

  Future<UpdateInfo> checkUpdates() async =>
      UpdateInfo.fromJson(asMap(await get('/api/updates/check')));
  Future<String> downloadUpdate() async {
    final j = asMap(
      await post('/api/updates/download', timeout: const Duration(minutes: 30)),
    );
    return asString(j['file']);
  }

  Future<String> installUpdate() async {
    final j = asMap(await post('/api/updates/install'));
    return asString(j['file']);
  }
}

/// 把任意 JSON 读成 Map。
Map<String, dynamic> asMap(Object? v) {
  if (v is Map) return v.cast<String, dynamic>();
  return const {};
}
