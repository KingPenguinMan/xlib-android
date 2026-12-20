import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bookisle/api.dart';
import 'package:bookisle/controller.dart';
import 'package:bookisle/domain.dart';
import 'package:bookisle/native.dart';
import 'package:bookisle/screens.dart';
import 'package:bookisle/weread/weread_client.dart';
import 'package:bookisle/weread/weread_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Book b(int id) => Book(id: '$id', hash: 'h', title: 'Book $id');

class Bridge extends NativeBridge {
  @override
  Future<void> saveSettings(Map<String, dynamic> data) async {}
}

class FakeApi extends LibraryApi {
  String lastFormat = '';
  final profiles = <Completer<Map<String, dynamic>>>[];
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
    lastFormat = format;
    if (query == 'failure') throw const ApiException('failed');
    return BookPage(
      page == 1
          ? [b(1), b(2)]
          : [
              b(2),
              const Book(
                id: '3',
                hash: 'pdf',
                title: 'Book 1',
                extension: 'PDF',
              ),
            ],
      page,
      3,
    );
  }

  @override
  Future<Map<String, dynamic>> profile(String o, Session s) {
    final c = Completer<Map<String, dynamic>>();
    profiles.add(c);
    return c.future;
  }
}

class ListController extends ReaderController {
  final pages = <int>[];
  bool fail = true;
  @override
  Future<BookPage> booklistBooks(String href, {int page = 1}) async {
    pages.add(page);
    if (page == 2 && fail) {
      fail = false;
      throw const ApiException('temporary failure');
    }
    return BookPage(page == 1 ? [b(1)] : [b(1), b(2)], page, page);
  }
}

class Store extends WereadSessionStore {
  @override
  Future<String?> read() async => jsonEncode({
    'vid': 'test',
    'accessToken': 'test',
    'refreshToken': 'test',
    'deviceId': 'test',
  });
  @override
  Future<void> write(String value) async {}
  @override
  Future<void> delete() async {}
}

class Headers implements HttpHeaders {
  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class Response extends Stream<List<int>> implements HttpClientResponse {
  final List<int> data;
  Response(this.data);
  @override
  int get statusCode => 200;
  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int>)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) =>
      Stream<List<int>>.fromIterable([
        for (var i = 0; i < data.length; i += 65536)
          data.sublist(i, (i + 65536).clamp(0, data.length)),
      ]).listen(
        onData,
        onError: onError,
        onDone: onDone,
        cancelOnError: cancelOnError,
      );
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class Request implements HttpClientRequest {
  final List<int> data;
  Request(this.data);
  @override
  final HttpHeaders headers = Headers();
  @override
  set followRedirects(bool value) {}
  @override
  Future<HttpClientResponse> close() async => Response(data);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class Client implements HttpClient {
  final List<int> data;
  Client(this.data);
  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async =>
      Request(data);
  @override
  void close({bool force = false}) {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class Transport implements ApiTransport {
  String body = '';
  String path = '';
  Map<String, String>? form;
  @override
  Future<NetResponse> request(
    String origin,
    String path, {
    String method = 'GET',
    Map<String, String>? form,
    Map<String, dynamic>? json,
    Session? session,
    Duration timeout = const Duration(seconds: 14),
  }) async {
    this.path = path;
    this.form = form;
    return NetResponse(200, body, Uri.parse(origin).resolve(path));
  }

  @override
  Map<String, String> cookies(String origin) => {};
  @override
  void close() {}
}

void main() {
  test('public booklists parse standard linked cards after markup changes', () async {
    final t = Transport()
      ..body =
          '''<main><article class="list-card"><a href="/booklist/42/hash/cozy"><h2>治愈系书单</h2></a><p>适合睡前阅读</p><span>18 本书</span><img src="https://img.example/cover.jpg"></article><a href="/booklists?page=2">下一页</a></main>''';
    final result = await LibraryApi(transport: t)
        .booklists('https://z-lib.by', const Session('a', 'b', ''), 1);
    expect(result.lists.single.id, '42');
    expect(result.lists.single.title, '治愈系书单');
    expect(result.lists.single.quantity, 18);
    expect(result.lists.single.covers.single, 'https://img.example/cover.jpg');
    expect(result.totalPages, 2);
  });
  test('public booklist sort and language use current query parameters', () async {
    final t = Transport()
      ..body =
          '<z-booklist id="42" topic="书单" href="/booklist/42/hash/name"></z-booklist>';
    await LibraryApi(transport: t).booklists(
      'https://z-lib.by',
      const Session('a', 'b', ''),
      1,
      type: 'popular',
      languages: 'chinese',
    );
    expect(t.path, contains('searchQuery='));
    expect(t.path, contains('order=popular'));
    expect(t.path, contains('languages%5B%5D=chinese'));
  });
  test('booklist parses relative/hash pagination and replaces page query', () async {
    final t = Transport()
      ..body =
          '<z-bookcard id="1" href="/book/hash/title"><div slot="title">A</div></z-bookcard><a href="?page=3&amp;sort=year">Next</a>';
    final api = LibraryApi(transport: t);
    final result = await api.booklistBooks(
      'https://z-lib.by',
      const Session('a', 'b', ''),
      '/booklist/12/hash/name?page=1&sort=year',
      2,
    );
    expect(Uri.parse(t.path).queryParameters['page'], '2');
    expect(Uri.parse(t.path).queryParameters['sort'], 'year');
    expect(result.totalPages, 3);
    expect(result.books.length, 1);
  });
  test('format is sent as extensions[]', () async {
    final t = Transport()
      ..body =
          '{"success":1,"books":[],"pagination":{"current":1,"total_pages":1}}';
    await LibraryApi(transport: t)
        .search('https://z-lib.by', null, 'book', 1, 'EPUB', '');
    expect(t.form!['extensions[]'], 'epub');
  });

  test(
    'search appends unique books and changing format resets results',
    () async {
      final api = FakeApi();
      final c = ReaderController(api: api, native: Bridge())
        ..activeOrigin = 'https://z-lib.by';
      addTearDown(c.dispose);
      await c.search('book');
      await c.search('book', page: 2);
      expect(c.searchPage!.books.map((b) => b.id), ['1', '2', '3']);
      expect(c.searchPage!.page, 2);
      await c.search('book', fileFormat: 'epub');
      expect(api.lastFormat, 'epub');
      expect(c.searchPage!.books.length, 2);
    },
  );
  test('profile refresh during in-flight request is not dropped', () async {
    final api = FakeApi();
    final c = ReaderController(api: api, native: Bridge())
      ..activeOrigin = 'https://z-lib.by'
      ..session = const Session('a', 'b', '');
    addTearDown(c.dispose);
    final first = c.loadProfile();
    await Future<void>.delayed(Duration.zero);
    await c.loadProfile();
    api.profiles.first.complete({'downloads_today': 1});
    await first;
    await Future<void>.delayed(Duration.zero);
    expect(api.profiles.length, 2);
    api.profiles.last.complete({'downloads_today': 2});
    await Future<void>.delayed(Duration.zero);
    expect(c.profileData!['downloads_today'], 2);
  });
  testWidgets(
    'booklist loads next page, keeps books on error and retries same page',
    (tester) async {
      final c = ListController();
      addTearDown(c.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: BooklistBooksPage(
            controller: c,
            list: const Booklist(
              id: '1',
              title: 'List',
              href: '/booklist/1/h',
              quantity: 2,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Book 1'), findsWidgets);
      await tester.tap(find.text('显示更多'));
      await tester.pumpAndSettle();
      expect(find.text('Book 1'), findsWidgets);
      expect(find.text('temporary failure'), findsOneWidget);
      await tester.tap(find.text('显示更多'));
      await tester.pumpAndSettle();
      expect(find.text('Book 2'), findsWidgets);
      expect(find.text('显示更多'), findsNothing);
      expect(c.pages, [1, 2, 2]);
    },
  );
  test('1500-book shelf over old 4 MB transport limit is accepted', () async {
    final data = utf8.encode(
      jsonEncode({
        'books': List.generate(
          1500,
          (i) => {'bookId': '$i', 'title': 'Book $i', 'intro': 'x' * 3000},
        ),
      }),
    );
    expect(data.length, greaterThan(4 * 1024 * 1024));
    final client = WereadClient(store: Store(), http: Client(data));
    addTearDown(client.close);
    final result = await client.call('GET', '/shelf/sync');
    expect(result['books'], hasLength(1500));
  });
  test('oversized response still has a bounded limit', () async {
    final client = WereadClient(
      store: Store(),
      http: Client(List.filled(WereadClient.maxResponseBytes + 1, 32)),
    );
    addTearDown(client.close);
    await expectLater(
      client.call('GET', '/shelf/sync'),
      throwsA(isA<WereadException>()),
    );
  });
}
