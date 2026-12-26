import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:baidunetgo/core/api.dart';
import 'package:baidunetgo/core/models.dart';
import 'package:flutter_test/flutter_test.dart';

/// 用本机 HttpServer 模拟 Go 核心新增的三个接口，确认字段契约与查询参数。
void main() {
  late HttpServer server;
  late ApiClient api;
  late StreamSubscription<HttpRequest> sub;
  final requests = <String>[];

  setUp(() async {
    requests.clear();
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    api = ApiClient(CoreEndpoint(server.port, 'test-token'));
    sub = server.listen((HttpRequest req) async {
      await req.drain<void>();
      requests.add('${req.method} ${req.uri.path}?${req.uri.query}');
      if (req.headers.value('X-BNG-Token') != 'test-token') {
        req.response.statusCode = HttpStatus.forbidden;
        req.response.write('{"error":"forbidden"}');
        await req.response.close();
        return;
      }
      req.response.headers.contentType = ContentType.json;
      switch ('${req.method} ${req.uri.path}') {
        case 'GET /api/search':
          req.response.write(
            jsonEncode({
              'files': [
                {'name': 'a.txt', 'path': '/a.txt', 'isDir': false},
                {'name': '文件夹', 'path': '/文件夹', 'isDir': true, 'fsId': 7},
              ],
              'more': true,
              'source': 'cache',
              'indexed': 123,
              'indexing': true,
              'stale': true,
              'crawledAt': '2026-12-05T11:00:00Z',
            }),
          );
        case 'GET /api/index':
          req.response.write(
            jsonEncode({
              'running': false,
              'complete': true,
              'stale': false,
              'dirs': 10,
              'files': 123,
              'crawledAt': '2026-12-05T12:00:00Z',
              'truncated': false,
              'error': '',
            }),
          );
        case 'POST /api/index':
          req.response.write(
            jsonEncode({
              'running': true,
              'complete': false,
              'stale': false,
              'dirs': 10,
              'files': 123,
              'crawledAt': '2026-12-05T12:00:00Z',
              'truncated': true,
              'error': '部分目录未抓取',
            }),
          );
        case 'GET /api/preview/progress':
          // Go 核心的响应里没有 path：由客户端按请求路径补上。
          req.response.write(
            jsonEncode({
              'phase': 'fetching',
              'done': 512,
              'total': 2048,
              'speed': 65536.0,
              'percent': 25.0,
              'elapsed': 1.5,
              'error': '',
            }),
          );
        default:
          req.response.statusCode = HttpStatus.notFound;
          req.response.write('{"error":"not found"}');
      }
      await req.response.close();
    });
  });

  tearDown(() async {
    api.close();
    await sub.cancel();
    await server.close(force: true);
  });

  test('SearchOutcome 解析 source/indexed/indexing', () {
    final out = SearchOutcome.fromJson({
      'files': [
        {'name': 'a.txt', 'path': '/a.txt', 'isDir': false},
      ],
      'more': true,
      'source': 'cache',
      'indexed': 99,
      'indexing': true,
      'stale': true,
      'crawledAt': '2026-12-05T11:00:00Z',
    });
    expect(out.files.single.path, '/a.txt');
    expect(out.more, isTrue);
    expect(out.source, 'cache');
    expect(out.fromCache, isTrue);
    expect(out.indexed, 99);
    expect(out.indexing, isTrue);
    expect(out.stale, isTrue);
    expect(out.crawledAt, '2026-12-05T11:00:00Z');

    // 旧核心没有这些键时按实时网盘结果处理。
    final legacy = SearchOutcome.fromJson({'files': const [], 'more': false});
    expect(legacy.source, 'netdisk');
    expect(legacy.indexed, 0);
    expect(legacy.indexing, isFalse);
    expect(legacy.stale, isFalse);
    expect(legacy.crawledAt, '');
  });

  test('IndexStatus 解析全部字段', () {
    final st = IndexStatus.fromJson({
      'running': true,
      'complete': false,
      'stale': true,
      'dirs': 12,
      'files': 345,
      'crawledAt': '2026-12-05T12:00:00Z',
      'truncated': true,
      'error': '超出上限',
    });
    expect(st.running, isTrue);
    expect(st.complete, isFalse);
    expect(st.stale, isTrue);
    expect(st.dirs, 12);
    expect(st.files, 345);
    expect(st.crawledAt, '2026-12-05T12:00:00Z');
    expect(st.truncated, isTrue);
    expect(st.error, '超出上限');
  });

  test('PreviewProgress 解析，并由请求路径补上 path', () {
    final p = PreviewProgress.fromJson({
      'phase': 'fetching',
      'done': 512,
      'total': 2048,
      'speed': 65536.0,
      'percent': 25.0,
      'elapsed': 1.5,
      'error': '',
    }, path: '/电影/a.mp4');
    expect(p.path, '/电影/a.mp4');
    expect(p.phase, 'fetching');
    expect(p.isFetching, isTrue);
    expect(p.active, isTrue);
    expect(p.done, 512);
    expect(p.total, 2048);
    expect(p.speed, 65536);
    expect(p.percent, 25);
    expect(p.fraction, 0.25);
    expect(p.elapsed, 1.5);
    expect(p.error, '');
  });

  test('ApiClient.search 发送 dir/q 并返回 SearchOutcome', () async {
    final out = await api.search('/照片', '海边');
    expect(out.source, 'cache');
    expect(out.files.length, 2);
    expect(out.files[1].isDir, isTrue);
    expect(out.indexed, 123);
    expect(out.indexing, isTrue);
    expect(out.stale, isTrue);
    expect(out.crawledAt, '2026-12-05T11:00:00Z');
    expect(requests.single, contains('dir=%2F%E7%85%A7%E7%89%87'));
    expect(requests.single, contains('q=%E6%B5%B7%E8%BE%B9'));
  });

  test('ApiClient.previewProgress 带 path 查询参数', () async {
    final p = await api.previewProgress('/文档/报告.pdf');
    expect(p.path, '/文档/报告.pdf');
    expect(p.done, 512);
    expect(p.total, 2048);
    expect(p.speed, 65536);
    expect(p.percent, 25);
    expect(requests.single, contains('path=%2F%E6%96%87%E6%A1%A3%2F'));
  });

  test('ApiClient.indexStatus 与 refreshIndex', () async {
    final st = await api.indexStatus();
    expect(st.running, isFalse);
    expect(st.complete, isTrue);
    expect(st.files, 123);
    expect(st.crawledAt, '2026-12-05T12:00:00Z');

    final refreshed = await api.refreshIndex();
    expect(refreshed.running, isTrue);
    expect(refreshed.truncated, isTrue);
    expect(refreshed.error, '部分目录未抓取');
    expect(requests, ['GET /api/index?', 'POST /api/index?']);
  });
}
