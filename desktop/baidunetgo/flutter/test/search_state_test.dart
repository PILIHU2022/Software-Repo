import 'dart:async';

import 'package:baidunetgo/core/api.dart';
import 'package:baidunetgo/core/models.dart';
import 'package:baidunetgo/core/store.dart';
import 'package:flutter_test/flutter_test.dart';

/// 可手动完成的假客户端：每次 search 返回一个未完成的 Future，测试按需
/// 决定响应顺序，用来验证 store 的请求序号。
class _FakeApi extends ApiClient {
  _FakeApi() : super(CoreEndpoint(1, 'test'));

  final List<Completer<SearchOutcome>> pending = [];
  final List<String> queries = [];

  @override
  Future<SearchOutcome> search(String dir, String q) {
    queries.add(q);
    final completer = Completer<SearchOutcome>();
    pending.add(completer);
    return completer.future;
  }

  @override
  Future<IndexStatus> indexStatus() async =>
      const IndexStatus(complete: true, files: 42, crawledAt: '2026-12-05');

  @override
  Future<IndexStatus> refreshIndex() async =>
      const IndexStatus(running: true, files: 42);
}

const _fileA = BngFile(name: 'a.txt', path: '/a.txt', isDir: false);
const _fileB = BngFile(name: 'b.txt', path: '/b.txt', isDir: false);

void main() {
  test('旧搜索的慢响应不会覆盖新搜索的结果', () async {
    final api = _FakeApi();
    final store = AppStore(api: api);
    final first = store.search('one');
    expect(store.searching, isTrue);
    expect(store.searchResults, isEmpty, reason: '新搜索开始时应清掉旧结果');

    final second = store.search('two');
    api.pending[1].complete(
      const SearchOutcome(
        files: [_fileB],
        source: 'cache',
        indexed: 7,
        stale: true,
        crawledAt: '2026-12-05T12:00:00Z',
      ),
    );
    await second;
    expect(store.searchQuery, 'two');
    expect(store.searchResults.single.path, '/b.txt');
    expect(store.searchSource, 'cache');
    expect(store.searchStale, isTrue);
    expect(store.searchCrawledAt, '2026-12-05T12:00:00Z');
    expect(store.searching, isFalse);

    api.pending[0].complete(
      const SearchOutcome(files: [_fileA], source: 'netdisk'),
    );
    await first;
    // 'one' 的结果到达时序号已经过期，不能覆盖 'two'。
    expect(store.searchResults.single.path, '/b.txt');
    expect(store.searchSource, 'cache');
    expect(store.searchStale, isTrue);
    expect(store.searching, isFalse);
    store.dispose();
  });

  test('搜索失败清空来源与索引字段，并置 searchFailed', () async {
    final api = _FakeApi();
    final store = AppStore(api: api)
      ..searchSource = 'cache'
      ..indexedFiles = 9
      ..searchIndexing = true
      ..searchStale = true
      ..searchCrawledAt = 'x';
    final future = store.search('bad');
    api.pending.single.completeError(const ApiException('网络错误'));
    await future;

    expect(store.searching, isFalse);
    expect(store.searchFailed, isTrue);
    expect(store.searchStale, isFalse);
    expect(store.searchCrawledAt, '');
    expect(store.searchResults, isEmpty);
    expect(store.searchSource, 'netdisk');
    expect(store.indexedFiles, 0);
    expect(store.searchIndexing, isFalse);
    store.dispose();
  });

  test('旧搜索的失败不会清掉新搜索的成功状态', () async {
    final api = _FakeApi();
    final store = AppStore(api: api);
    final first = store.search('one');
    final second = store.search('two');
    api.pending[1].complete(
      const SearchOutcome(files: [_fileB], source: 'cache', indexed: 3),
    );
    await second;
    api.pending[0].completeError(const ApiException('旧请求失败'));
    await first;

    expect(store.searchFailed, isFalse);
    expect(store.searchResults.single.path, '/b.txt');
    expect(store.searchSource, 'cache');
    expect(store.indexedFiles, 3);
    store.dispose();
  });

  test('clearSearch 让还在路上的响应作废', () async {
    final api = _FakeApi();
    final store = AppStore(api: api);
    final future = store.search('one');
    store.clearSearch();
    expect(store.searching, isFalse);
    api.pending.single.complete(
      const SearchOutcome(files: [_fileA], source: 'cache'),
    );
    await future;

    expect(store.searchQuery, '');
    expect(store.searchResults, isEmpty);
    expect(store.searchSource, 'netdisk');
    expect(store.searching, isFalse);
    store.dispose();
  });

  test('refreshIndex 把最新索引状态写回 store', () async {
    final api = _FakeApi();
    final store = AppStore(api: api);
    await store.refreshIndex();

    expect(store.indexStatus?.complete, isTrue);
    expect(store.indexStatus?.files, 42);
    expect(store.indexedFiles, 42);
    expect(store.searchIndexing, isFalse);
    store.dispose();
  });
}
