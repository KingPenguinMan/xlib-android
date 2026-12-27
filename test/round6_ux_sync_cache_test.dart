import 'dart:convert';
import 'dart:io';

import 'package:bookisle/api.dart';
import 'package:bookisle/controller.dart';
import 'package:bookisle/cover_cache.dart';
import 'package:bookisle/domain.dart';
import 'package:bookisle/native.dart';
import 'package:bookisle/tip_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _Round6Bridge extends NativeBridge {
  final String dirPath;
  Map<String, dynamic> settings = {};
  Session? storedSession;
  List<DownloadRecord> mockDownloads = [];

  _Round6Bridge(this.dirPath);

  @override
  Future<Map<String, dynamic>> loadSettings() async => settings;

  @override
  Future<void> saveSettings(Map<String, dynamic> data) async =>
      settings = Map<String, dynamic>.from(data);

  @override
  Future<Session?> loadSession() async => storedSession;

  @override
  Future<void> saveSession(Session? s) async => storedSession = s;

  @override
  Future<String> appVersion() async => '0.3.2';

  @override
  Future<String> directoryLabel() async => 'Download/Books';

  @override
  Future<String> filesDir() async => dirPath;

  @override
  Future<String> fontDir() async => '';

  @override
  Future<String> coverCacheDir() async => '$dirPath/covers';

  @override
  Future<List<DownloadRecord>> downloads() async => mockDownloads;
}

class _SyncTransport extends HttpTransport {
  final Map<String, NetResponse> responses;
  final List<Map<String, String>> lastForms = [];

  _SyncTransport(this.responses);

  @override
  Future<NetResponse> request(
    String origin,
    String path, {
    String method = 'GET',
    Map<String, String>? form,
    Map<String, dynamic>? json,
    Session? session,
    Duration timeout = const Duration(seconds: 25),
  }) async {
    if (form != null) lastForms.add(Map<String, String>.from(form));
    return responses[path] ?? NetResponse(404, '', Uri.parse('$origin$path'));
  }
}

class _Round6Api extends LibraryApi {
  final List<String> savedCalls = [];
  final List<Book> cloudSaved;
  final List<Map<String, dynamic>> searchCalls = [];

  _Round6Api({this.cloudSaved = const []});

  @override
  Future<RouteInfo> probe(String origin) async {
    if (origin == 'https://zlib.bz') {
      return RouteInfo(
        origin,
        status: RouteStatus.healthy,
        milliseconds: 40,
        resolvedOrigin: origin,
      );
    }
    return RouteInfo(origin, status: RouteStatus.failed);
  }

  @override
  Future<Session> login(String origin, String email, String password) async =>
      Session('u99', 'k99', email);

  @override
  Future<BookPage> savedBooks(String origin, Session session, int page) async =>
      BookPage(page == 1 ? cloudSaved : const [], page, 1);

  @override
  Future<void> saveBook(String origin, Session session, String bookId) async {
    savedCalls.add(bookId);
  }

  @override
  Future<Map<String, dynamic>> profile(String origin, Session session) async =>
      const {};

  @override
  Future<BookPage> searchFiltered(
    String origin,
    Session? session,
    String query,
    int page,
    String format,
    String language, {
    int? yearFrom,
    int? yearTo,
    String order = '',
  }) async {
    searchCalls.add({
      'query': query,
      'format': format,
      'language': language,
      'yearFrom': yearFrom,
      'yearTo': yearTo,
      'order': order,
    });
    return const BookPage(
      [Book(id: 'b1', hash: 'h1', title: '缓存验证图书')],
      1,
      1,
    );
  }

  @override
  Future<BookPage> search(
    String origin,
    Session? session,
    String query,
    int page,
    String format,
    String language, {
    int? yearFrom,
  }) async {
    return const BookPage(
      [Book(id: 'b1', hash: 'h1', title: '缓存验证图书')],
      1,
      1,
    );
  }
}

void main() {
  tearDown(() {
    CoverDiskCache.instance.resetForTest();
  });

  test('login pushes local pre-login bookmarks to cloud and merges cloud saved books', () async {
    final tmp = await Directory.systemTemp.createTemp('xlib_r6_bm_');
    addTearDown(() => tmp.delete(recursive: true));
    final api = _Round6Api(
      cloudSaved: const [Book(id: 'cloud-1', hash: 'ch1', title: '云端收藏')],
    );
    final c = ReaderController(api: api, native: _Round6Bridge(tmp.path))
      ..activeOrigin = 'https://zlib.bz'
      ..routes = [
        RouteInfo('https://zlib.bz', status: RouteStatus.healthy, milliseconds: 40),
      ]
      ..bookmarks = [const Book(id: 'local-1', hash: 'lh1', title: '本地先收藏')];
    addTearDown(c.dispose);

    await c.login('user@example.com', 'secret');
    // Allow unawaited loadBookmarks(pushLocal: true) triggered by login to settle.
    await Future<void>.delayed(const Duration(milliseconds: 50));

    expect(api.savedCalls, contains('local-1'));
    expect(c.bookmarks.map((b) => b.id), containsAll(['local-1', 'cloud-1']));
    expect(c.bookmarksSyncedAt, isNotNull);
  });

  test('readUrl extracts official online reader URL from EAPI or HTML without download', () async {
    const book = Book(id: '42', hash: 'abc123', title: '测试书');
    const session = Session('u1', 'k1', 'a@b.com');

    final eapiApi = LibraryApi(
      transport: _SyncTransport({
        '/eapi/book/42/abc123': NetResponse(
          200,
          jsonEncode({
            'success': 1,
            'book': {'readOnlineUrl': 'https://reader.zlib.bz/read/token123'},
          }),
          Uri.parse('https://zlib.bz/eapi/book/42/abc123'),
        ),
      }),
    );
    expect(
      await eapiApi.readUrl('https://zlib.bz', session, book),
      'https://reader.zlib.bz/read/token123',
    );

    final htmlApi = LibraryApi(
      transport: _SyncTransport({
        '/eapi/book/42/abc123': NetResponse(
          200,
          jsonEncode({
            'success': 1,
            'book': {'readOnlineUrl': 'https://reader.zlib.bz/read/bare-no-token'},
          }),
          Uri.parse('https://zlib.bz/eapi/book/42/abc123'),
        ),
        '/book/42/abc123': NetResponse(
          200,
          '<a href="https://reader.zlib.bz/read/htmltok?file_access_token=xyz&amp;lang=zh">Read Online</a>',
          Uri.parse('https://zlib.bz/book/42/abc123'),
        ),
      }),
    );
    expect(
      await htmlApi.readUrl('https://zlib.bz', session, book),
      'https://reader.zlib.bz/read/htmltok?file_access_token=xyz&lang=zh',
    );
  });

  test('CoverDiskCache caches image bytes on disk and serves synchronous peek hit', () async {
    final prevOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = prevOverrides);
    final tmp = await Directory.systemTemp.createTemp('xlib_r6_cover_');
    addTearDown(() => tmp.delete(recursive: true));
    await CoverDiskCache.instance.configure(tmp.path);

    var requestCount = 0;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(server.close);
    server.listen((req) async {
      requestCount++;
      if (req.uri.path == '/good.jpg') {
        req.response.statusCode = 200;
        req.response.headers.contentType = ContentType('image', 'jpeg');
        req.response.add(List<int>.filled(512, 0x42));
      } else {
        req.response.statusCode = 200;
        req.response.headers.contentType = ContentType('image', 'gif');
        req.response.add(List<int>.filled(43, 0x00));
      }
      await req.response.close();
    });

    final goodUrl = 'http://127.0.0.1:${server.port}/good.jpg';
    expect(CoverDiskCache.instance.peek(goodUrl), isNull);
    final file1 = await CoverDiskCache.instance.getOrFetch(goodUrl);
    expect(file1, isNotNull);
    expect(requestCount, 1);

    // Subsequent peek & getOrFetch hit disk with zero extra HTTP requests.
    expect(CoverDiskCache.instance.peek(goodUrl)?.path, file1!.path);
    final file2 = await CoverDiskCache.instance.getOrFetch(goodUrl);
    expect(file2?.path, file1.path);
    expect(requestCount, 1);

    // Tiny 1x1 pixel fallback responses are rejected.
    final tinyUrl = 'http://127.0.0.1:${server.port}/tiny.gif';
    expect(await CoverDiskCache.instance.getOrFetch(tinyUrl), isNull);
  });

  test('home sections cache restores immediately on cold start and search filters propagate', () async {
    final tmp = await Directory.systemTemp.createTemp('xlib_r6_home_');
    addTearDown(() => tmp.delete(recursive: true));
    final bridge = _Round6Bridge(tmp.path);
    final api = _Round6Api();

    final first = ReaderController(api: api, native: bridge)
      ..activeOrigin = 'https://zlib.bz'
      ..routes = [
        RouteInfo('https://zlib.bz', status: RouteStatus.healthy, milliseconds: 40),
      ];
    await first.loadSection(first.sections.first);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    first.dispose();

    // Cold-start second controller restores cached books before network completes.
    final second = ReaderController(api: api, native: bridge);
    addTearDown(second.dispose);
    await second.init();
    expect(second.sectionBooks['popular'], isNotEmpty);
    expect(second.sectionBooks['popular']!.first.title, '缓存验证图书');

    // Extended search filters propagate cleanly to api.searchFiltered.
    await second.search(
      '算法',
      fileFormat: 'epub',
      lang: 'chinese',
      yearFrom: 2022,
      order: 'popular',
    );
    expect(api.searchCalls.last, {
      'query': '算法',
      'format': 'epub',
      'language': 'chinese',
      'yearFrom': 2022,
      'yearTo': null,
      'order': 'popular',
    });

    // Duplicate-download lookup matches only completed downloads.
    const book = Book(id: 'b1', hash: 'h1', title: '缓存验证图书');
    second.downloads = const [
      DownloadRecord(
        id: 'd1',
        title: '缓存验证图书',
        status: 'failed',
        uri: '',
        error: '中断',
        fileName: 'a.epub',
        received: 100,
        total: 1000,
        created: 1,
        book: book,
      ),
    ];
    expect(second.isBookDownloaded(book), isFalse);
    second.downloads = const [
      DownloadRecord(
        id: 'd2',
        title: '缓存验证图书',
        status: 'complete',
        uri: 'content://book/1',
        error: '',
        fileName: 'a.epub',
        received: 1000,
        total: 1000,
        created: 2,
        book: book,
      ),
    ];
    expect(second.isBookDownloaded(book), isTrue);
    expect(second.completedDownloadFor(book)?.id, 'd2');
  });

  testWidgets('TipPage displays 捐赠 title and Z-Library official donation entry', (
    tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: TipPage()));
    expect(find.text('捐赠'), findsOneWidget);
    expect(find.text('前往 Z-Library 官方捐款页'), findsOneWidget);
    expect(find.textContaining('赞赏开发者'), findsOneWidget);
  });
}
