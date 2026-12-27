import 'package:bookisle/api.dart';
import 'package:bookisle/controller.dart';
import 'package:bookisle/domain.dart';
import 'package:bookisle/main.dart';
import 'package:bookisle/native.dart';
import 'package:bookisle/screens.dart';
import 'package:bookisle/weread/weread_controller.dart';
import 'package:bookisle/weread/weread_screens.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _RecordingTransport implements ApiTransport {
  String lastMethod = '';
  String lastPath = '';
  Map<String, String>? lastForm;
  int statusCode = 200;
  String responseBody = '{"success":1}';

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
    lastMethod = method;
    lastPath = path;
    lastForm = form;
    return NetResponse(statusCode, responseBody, Uri.parse(origin).resolve(path));
  }

  @override
  Map<String, String> cookies(String origin) => {};

  @override
  void close() {}
}

class _MemoryNative extends NativeBridge {
  Map<String, dynamic> settings = {};
  Session? savedSession;
  final List<String> downloadedUrls = [];

  @override
  Future<void> saveSettings(Map<String, dynamic> data) async {
    settings = Map<String, dynamic>.from(data);
  }

  @override
  Future<void> saveSession(Session? s) async {
    savedSession = s;
  }

  @override
  Future<List<DownloadRecord>> downloads() async => [];

  @override
  Future<void> download(
    Book book,
    String url,
    Map<String, String> headers,
    String origin,
  ) async {
    downloadedUrls.add('$origin|$url');
  }
}

class _ControllableApi extends LibraryApi {
  bool failUnsave = false;
  List<Book> remoteSaved = [];
  List<Book> remoteHistory = [];
  int fileUrlAttempts = 0;
  int commentCalls = 0;

  @override
  Future<void> unsaveBook(String origin, Session session, String bookId) async {
    if (failUnsave) throw const ApiException('network error');
  }

  @override
  Future<BookPage> savedBooks(String origin, Session session, int page) async =>
      BookPage(remoteSaved, 1, 1);

  @override
  Future<BookPage> history(String origin, Session session, int page) async =>
      BookPage(remoteHistory, 1, 1);

  @override
  Future<Map<String, dynamic>> profile(String origin, Session session) async =>
      {};

  @override
  Future<String> fileUrl(String origin, Session session, Book book) async {
    fileUrlAttempts++;
    if (origin == 'https://z-lib.by') {
      throw const ApiException('线路暂不可用', retryable: true);
    }
    return '$origin/dl/${book.id}';
  }

  @override
  Future<Book> details(String origin, Session? session, Book book) async => book;

  @override
  Future<({int total, List<Map<String, dynamic>> items})> bookComments(
    String origin,
    Session? session,
    Book book,
  ) async {
    commentCalls++;
    return (total: 0, items: const <Map<String, dynamic>>[]);
  }
}

void main() {
  test('voteBook and booklist write endpoints validate JSON error payloads', () async {
    final t = _RecordingTransport();
    final api = LibraryApi(transport: t);
    const session = Session('u1', 'k1', 'a@b.com');

    await api.voteBook('https://z-lib.by', session, '123', 1);
    expect(t.lastMethod, 'PUT');
    expect(t.lastForm, {'score': '1'});

    t.responseBody = '{"success":0,"error":"not authorized"}';
    await expectLater(
      api.voteBook('https://z-lib.by', session, '123', -1),
      throwsA(isA<ApiException>().having((e) => e.needsLogin, 'needsLogin', true)),
    );

    t.responseBody = '{"success":0,"error":"booklist full"}';
    await expectLater(
      api.addBookToBooklist('https://z-lib.by', session, '1', '2'),
      throwsA(isA<ApiException>()),
    );

    t.responseBody = '<html>bad gateway</html>';
    await expectLater(
      api.createBooklist('https://z-lib.by', session, title: '测试'),
      throwsA(isA<ApiException>().having((e) => e.retryable, 'retryable', true)),
    );
  });

  test('logout clears bookmarks, booklists and persisted user state', () async {
    final native = _MemoryNative();
    final c = ReaderController(native: native)
      ..session = const Session('u1', 'k1', 'a@b.com')
      ..bookmarks = [const Book(id: '1', hash: 'h1', title: '书A')]
      ..booklistPage = const BooklistPage([Booklist(id: 'l1', title: '单1')], 1, 1)
      ..myBooklistPage = const BooklistPage([Booklist(id: 'l2', title: '单2')], 1, 1)
      ..favoriteBooklistPage =
          const BooklistPage([Booklist(id: 'l3', title: '单3')], 1, 1);
    addTearDown(c.dispose);

    await c.logout();

    expect(c.session, isNull);
    expect(c.bookmarks, isEmpty);
    expect(c.booklistPage, isNull);
    expect(c.myBooklistPage, isNull);
    expect(c.favoriteBooklistPage, isNull);
    expect(native.savedSession, isNull);
    expect(native.settings['bookmarks'], isEmpty);
  });

  test('failed un-bookmark rollback preserves book across subsequent loadBookmarks', () async {
    final api = _ControllableApi()..failUnsave = true;
    const book = Book(id: '99', hash: 'h99', title: '回滚测试');
    api.remoteSaved = [book];
    final c = ReaderController(api: api, native: _MemoryNative())
      ..session = const Session('u1', 'k1', 'a@b.com')
      ..activeOrigin = 'https://z-lib.by'
      ..bookmarks = [book];
    addTearDown(c.dispose);

    await expectLater(c.toggleBookmark(book), throwsA(isA<ApiException>()));
    expect(c.bookmarked(book), isTrue);

    await c.loadBookmarks();
    expect(c.bookmarked(book), isTrue);
  });

  test('history deduplication preserves same-title books in different formats', () async {
    final api = _ControllableApi()
      ..remoteHistory = const [
        Book(id: '1', hash: 'h1', title: '三体', extension: 'EPUB', downloadedAt: '2026-12-01 10:00'),
        Book(id: '2', hash: 'h2', title: '三体', extension: 'PDF', downloadedAt: '2026-12-01 09:00'),
        Book(id: '3', hash: 'h3', title: '三体', extension: 'EPUB', downloadedAt: '2026-12-01 08:00'),
      ];
    final c = ReaderController(api: api, native: _MemoryNative())
      ..session = const Session('u1', 'k1', 'a@b.com')
      ..activeOrigin = 'https://z-lib.by';
    addTearDown(c.dispose);

    await c.loadHistory();
    expect(c.historyPage!.books.length, 2);
    expect(c.historyPage!.books.map((b) => b.extension), ['EPUB', 'PDF']);
  });

  test('startDownload falls back to backup healthy route when active route fails', () async {
    final api = _ControllableApi();
    final native = _MemoryNative();
    final c = ReaderController(api: api, native: native)
      ..session = const Session('u1', 'k1', 'a@b.com')
      ..activeOrigin = 'https://z-lib.by'
      ..routes = [
        RouteInfo('https://z-lib.by', status: RouteStatus.healthy, milliseconds: 50),
        RouteInfo('https://z-library.sk', status: RouteStatus.healthy, milliseconds: 80),
      ];
    addTearDown(c.dispose);

    final queued = await c.startDownload(
      const Book(id: '7', hash: 'h7', title: '测试书', extension: 'EPUB'),
      onExistingFile: (_) async {},
    );
    expect(queued, isTrue);
    expect(api.fileUrlAttempts, 2);
    expect(c.activeOrigin, 'https://z-library.sk');
    expect(native.downloadedUrls.single, 'https://z-library.sk|https://z-library.sk/dl/7');
  });

  testWidgets('BookDetailsSheet avoids duplicate bookComments fetch when hash did not change', (
    tester,
  ) async {
    final api = _ControllableApi();
    final c = ReaderController(api: api, native: _MemoryNative())
      ..session = const Session('u1', 'k1', 'a@b.com')
      ..activeOrigin = 'https://z-lib.by';
    addTearDown(c.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: BookDetailsSheet(
            controller: c,
            initial: const Book(id: '10', hash: 'samehash', title: '零评论书', extension: 'EPUB'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(api.commentCalls, 0);
  });

  testWidgets('programmatic switch to tab 3 lazily mounts WereadScreen while tab 2 does not', (
    tester,
  ) async {
    final c = ReaderController(native: _MemoryNative())
      ..ready = true
      ..hideGroupInvite = true
      ..hideUpdatePrompt = true;
    final weread = WereadController();
    addTearDown(c.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: AppShell(controller: c, weread: weread),
      ),
    );
    await tester.pump();
    expect(find.byType(WereadScreen), findsNothing);

    c.setTab(2);
    await tester.pump();
    expect(find.byType(WereadScreen), findsNothing);

    c.setTab(3);
    await tester.pump();
    await tester.pump();
    expect(find.byType(WereadScreen), findsOneWidget);
  });
}
