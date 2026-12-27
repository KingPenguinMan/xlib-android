import 'dart:convert';
import 'dart:io';

import 'package:bookisle/api.dart';
import 'package:bookisle/controller.dart';
import 'package:bookisle/cover_cache.dart';
import 'package:bookisle/domain.dart';
import 'package:bookisle/native.dart';
import 'package:bookisle/screens.dart';
import 'package:bookisle/tip_page.dart';
import 'package:bookisle/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _R7Transport extends HttpTransport {
  final Map<String, NetResponse> responses;
  final Map<String, Map<String, String>> cookieJar;
  final List<Map<String, String>> forms = [];

  _R7Transport(this.responses, {this.cookieJar = const {}});

  @override
  Map<String, String> cookies(String origin) =>
      Map<String, String>.from(cookieJar[origin] ?? const {});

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
    if (form != null) forms.add(Map<String, String>.from(form));
    return responses[path] ?? NetResponse(404, '{}', Uri.parse('$origin$path'));
  }
}

class _R7Bridge extends NativeBridge {
  final String dirPath;
  Map<String, dynamic> settings = {};
  Session? storedSession;
  List<DownloadRecord> mockDownloads = [];
  final List<String> openedUrls = [];
  final List<({String id, bool deleteFile})> removedRecords = [];

  _R7Bridge(this.dirPath);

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

  @override
  Future<void> removeRecord(String id, {bool deleteFile = false}) async {
    removedRecords.add((id: id, deleteFile: deleteFile));
    mockDownloads.removeWhere((d) => d.id == id);
  }

  @override
  Future<void> openUrl(String url) async {
    openedUrls.add(url);
  }
}

class _R7Api extends LibraryApi {
  _R7Api() : super(transport: _R7Transport(const {}));

  RegistrationResult nextRegisterResult = const RegistrationResult(
    session: Session('u88', 'k88', 'new@example.com'),
    message: '注册成功，已自动登录',
  );
  String nextRecoverMessage = '重置密码邮件已发送，请查收邮箱';
  List<Book> mockFormats = const [];
  List<Book> mockSimilar = const [];
  final List<String> recoverEmails = [];

  @override
  Future<RouteInfo> probe(String origin) async => origin == 'https://z-lib.gd'
      ? RouteInfo(
          origin,
          status: RouteStatus.healthy,
          milliseconds: 30,
          resolvedOrigin: origin,
        )
      : RouteInfo(origin, status: RouteStatus.failed);

  @override
  Future<RegistrationResult> register(
    String origin,
    String email,
    String password, {
    String name = '',
  }) async => nextRegisterResult;

  @override
  Future<String> recoverPassword(String origin, String email) async {
    recoverEmails.add(email);
    return nextRecoverMessage;
  }

  @override
  Future<Map<String, dynamic>> profile(String origin, Session session) async =>
      {'email': 'verified@example.com', 'downloads_today': 2, 'downloads_limit': 10};

  @override
  Future<BookPage> savedBooks(String origin, Session session, int page) async =>
      BookPage(const [], page, 1);

  @override
  Future<Set<String>> fetchPersonalDomains(
    String origin,
    Session session,
  ) async => const {};

  @override
  Future<Book> details(String origin, Session? session, Book book) async =>
      Book(
        id: book.id,
        hash: book.hash,
        title: book.title,
        author: book.author,
        extension: book.extension,
        size: book.size,
        description: '详细简介文本',
      );

  @override
  Future<List<Book>> bookFormats(
    String origin,
    Session? session,
    Book book,
  ) async => mockFormats;

  @override
  Future<List<Book>> similarBooks(
    String origin,
    Session? session,
    Book book,
  ) async => mockSimilar;
}

void main() {
  group('Round 7: In-app registration, password recovery & discovery APIs', () {
    test('register returns immediate session when server sets auth cookies', () async {
      final transport = _R7Transport(
        {
          '/rpc.php': NetResponse(
            200,
            jsonEncode({'errors': [], 'response': {'status': 'ok'}}),
            Uri.parse('https://z-lib.gd/rpc.php'),
          ),
        },
        cookieJar: {
          'https://z-lib.gd': {
            'remix_userid': '123456',
            'remix_userkey': 'abcdef123456',
          },
        },
      );
      final api = LibraryApi(transport: transport);
      final res = await api.register(
        'https://z-lib.gd',
        'reader@example.com',
        'secret123',
        name: '小王',
      );
      expect(res.signedIn, isTrue);
      expect(res.session!.userId, '123456');
      expect(res.session!.userKey, 'abcdef123456');
      expect(res.session!.email, 'reader@example.com');
      expect(transport.forms.single['action'], 'registration');
      expect(transport.forms.single['name'], '小王');
    });

    test('register localizes common Z-Library validation errors', () async {
      final api = LibraryApi(
        transport: _R7Transport({
          '/rpc.php': NetResponse(
            200,
            jsonEncode({
              'errors': [],
              'response': {
                'validationError': true,
                'fields': ['email'],
                'message': 'Email already exist. Please log in to your account',
              },
            }),
            Uri.parse('https://z-lib.gd/rpc.php'),
          ),
        }),
      );
      await expectLater(
        () => api.register('https://z-lib.gd', 'dup@example.com', 'secret123'),
        throwsA(
          isA<ApiException>().having(
            (e) => e.message,
            'message',
            contains('该邮箱已注册'),
          ),
        ),
      );
    });

    test('register returns needsVerification when server requires email confirmation', () async {
      final api = LibraryApi(
        transport: _R7Transport({
          '/rpc.php': NetResponse(
            200,
            jsonEncode({
              'errors': [],
              'response': {
                'message': 'Confirmation code sent to your email',
              },
            }),
            Uri.parse('https://z-lib.gd/rpc.php'),
          ),
        }),
      );
      final res = await api.register(
        'https://z-lib.gd',
        'new@example.com',
        'secret123',
      );
      expect(res.signedIn, isFalse);
      expect(res.needsVerification, isTrue);
      expect(res.webUrl, 'https://z-lib.gd/registration');
    });

    test('recoverPassword handles success and unknown email error', () async {
      final okApi = LibraryApi(
        transport: _R7Transport({
          '/eapi/user/password-recovery': NetResponse(
            200,
            jsonEncode({'success': 1}),
            Uri.parse('https://z-lib.gd/eapi/user/password-recovery'),
          ),
        }),
      );
      final msg = await okApi.recoverPassword('https://z-lib.gd', 'u@example.com');
      expect(msg, contains('重置密码邮件已发送'));

      final errApi = LibraryApi(
        transport: _R7Transport({
          '/eapi/user/password-recovery': NetResponse(
            400,
            jsonEncode({
              'success': 0,
              'error': 'No user found! Please check your email address is entered correctly',
            }),
            Uri.parse('https://z-lib.gd/eapi/user/password-recovery'),
          ),
        }),
      );
      await expectLater(
        () => errApi.recoverPassword('https://z-lib.gd', 'missing@example.com'),
        throwsA(
          isA<ApiException>().having(
            (e) => e.message,
            'message',
            contains('未找到该邮箱对应的账户'),
          ),
        ),
      );
    });

    test('similarBooks and bookFormats parse items and skip current book', () async {
      final api = LibraryApi(
        transport: _R7Transport({
          '/eapi/book/1/h1/similar': NetResponse(
            200,
            jsonEncode({
              'success': 1,
              'books': [
                {'id': 1, 'hash': 'h1', 'title': 'Self'},
                {'id': 2, 'hash': 'h2', 'title': 'Related Book', 'author': 'Author B'},
              ],
            }),
            Uri.parse('https://z-lib.gd/eapi/book/1/h1/similar'),
          ),
          '/eapi/book/1/h1/formats': NetResponse(
            200,
            jsonEncode({
              'success': 1,
              'books': [
                {'id': 10, 'hash': 'h10', 'extension': 'pdf', 'filesizeString': '5.2 MB'},
              ],
            }),
            Uri.parse('https://z-lib.gd/eapi/book/1/h1/formats'),
          ),
        }),
      );
      const book = Book(id: '1', hash: 'h1', title: 'Main Book', author: 'Author A');
      final similar = await api.similarBooks('https://z-lib.gd', null, book);
      expect(similar, hasLength(1));
      expect(similar.single.title, 'Related Book');

      final formats = await api.bookFormats('https://z-lib.gd', null, book);
      expect(formats, hasLength(1));
      expect(formats.single.extension, 'PDF');
      expect(formats.single.title, 'Main Book');
    });
  });

  group('Round 7: Cache management & controller helpers', () {
    test('CoverDiskCache.stats and clear report and remove cached files', () async {
      final dir = await Directory.systemTemp.createTemp('xlib_r7_cache_');
      addTearDown(() async {
        CoverDiskCache.instance.resetForTest();
        if (await dir.exists()) await dir.delete(recursive: true);
      });
      await CoverDiskCache.instance.configure(dir.path);
      final sample = File('${dir.path}/sample.img');
      await sample.writeAsBytes(List<int>.filled(2048, 7));

      final before = await CoverDiskCache.instance.stats();
      expect(before.files, 1);
      expect(before.bytes, 2048);

      final freed = await CoverDiskCache.instance.clear();
      expect(freed, 2048);

      final after = await CoverDiskCache.instance.stats();
      expect(after.files, 0);
      expect(after.bytes, 0);
    });

    test('adoptSession verifies profile email and clearCompletedDownloads preserves files', () async {
      final dir = await Directory.systemTemp.createTemp('xlib_r7_ctrl_');
      addTearDown(() async {
        if (await dir.exists()) await dir.delete(recursive: true);
      });
      final bridge = _R7Bridge(dir.path)
        ..mockDownloads = [
          const DownloadRecord(
            id: 'd1',
            title: 'Done Book',
            status: 'complete',
            uri: 'content://done',
            error: '',
            fileName: 'done.epub',
            received: 100,
            total: 100,
            created: 1,
            book: Book(id: 'b1', hash: 'h1', title: 'Done Book', extension: 'epub'),
          ),
          const DownloadRecord(
            id: 'd2',
            title: 'Active Book',
            status: 'paused',
            uri: '',
            error: '',
            fileName: 'active.pdf',
            received: 50,
            total: 100,
            created: 2,
            book: Book(id: 'b2', hash: 'h2', title: 'Active Book', extension: 'pdf'),
          ),
        ];
      final api = _R7Api();
      final controller = ReaderController(api: api, native: bridge);
      controller.activeOrigin = 'https://z-lib.gd';
      await controller.refreshDownloads();

      await controller.adoptSession(const Session('u7', 'k777777', ''));
      expect(controller.loggedIn, isTrue);
      expect(controller.session!.email, 'verified@example.com');

      controller.language = 'chinese';
      controller.format = 'epub';
      controller.searchYearFrom = 2022;
      controller.searchOrder = 'popular';
      expect(controller.hasActiveSearchFilters, isTrue);
      controller.resetSearchFilters();
      expect(controller.hasActiveSearchFilters, isFalse);

      final cleared = await controller.clearCompletedDownloads();
      expect(cleared, 1);
      expect(bridge.removedRecords.single.id, 'd1');
      expect(bridge.removedRecords.single.deleteFile, isFalse);
      expect(controller.downloads.map((d) => d.id), ['d2']);
    });
  });

  group('Round 7: Widget tests', () {
    testWidgets('LoginSheet has clean copy without 应用内注册 and supports password recovery', (tester) async {
      final bridge = _R7Bridge('');
      final api = _R7Api();
      final controller = ReaderController(api: api, native: bridge);
      controller.activeOrigin = 'https://z-lib.gd';
      controller.routes = [
        RouteInfo(
          'https://z-lib.gd',
          status: RouteStatus.healthy,
          milliseconds: 30,
          resolvedOrigin: 'https://z-lib.gd',
        ),
      ];

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () => showLogin(context, controller),
                  child: const Text('打开登录'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('打开登录'));
      await tester.pumpAndSettle();

      expect(find.textContaining('应用内注册'), findsNothing);
      expect(find.text('注册新账户'), findsOneWidget);
      expect(find.text('网页登录'), findsOneWidget);

      // Test password recovery dialog right inside LoginSheet.
      await tester.tap(find.text('忘记密码'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, 'forgot@example.com');
      await tester.tap(find.text('发送重置邮件'));
      await tester.pumpAndSettle();
      expect(api.recoverEmails, ['forgot@example.com']);
      expect(find.text('重置密码邮件已发送，请查收邮箱'), findsOneWidget);
      expect(bridge.openedUrls, isEmpty);
    });

    testWidgets('ProfileScreen has clean 登录/注册/设置 and SettingsPage hosts grouped settings', (tester) async {
      final bridge = _R7Bridge('');
      final controller = ReaderController(api: _R7Api(), native: bridge);
      controller.activeOrigin = 'https://z-lib.gd';

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: ProfileScreen(controller: controller)),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('登录'), findsOneWidget);
      expect(find.text('注册'), findsOneWidget);
      expect(find.text('应用内注册'), findsNothing);
      expect(find.text('设置'), findsOneWidget);

      await tester.pumpWidget(
        MaterialApp(
          home: SettingsPage(controller: controller),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('显示与外观'), findsOneWidget);
      expect(find.text('外观'), findsOneWidget);
      expect(find.text('下载与存储'), findsOneWidget);
      expect(find.text('下载任务'), findsOneWidget);
      expect(find.text('下载目录'), findsOneWidget);
      expect(find.text('清理缓存'), findsOneWidget);
      await tester.scrollUntilVisible(find.text('历史版本'), 200);
      expect(find.text('捐赠'), findsOneWidget);
      expect(find.text('历史版本'), findsOneWidget);
    });

    testWidgets('TipPage places developer QR code above Z-Library official donation entry', (tester) async {
      final controller = ReaderController(api: _R7Api(), native: _R7Bridge(''));
      controller.activeOrigin = 'https://z-lib.gd';

      await tester.pumpWidget(
        MaterialApp(home: TipPage(controller: controller)),
      );
      await tester.pumpAndSettle();

      final qrFinder = find.text('微信扫码赞赏开发者 · 金额随意');
      final officialFinder = find.text('Z-Library 官方捐款');
      expect(qrFinder, findsOneWidget);
      expect(officialFinder, findsOneWidget);
      expect(
        tester.getTopLeft(qrFinder).dy,
        lessThan(tester.getTopLeft(officialFinder).dy),
      );
    });

    test('readUrl strictly prefers file_access_token over query-only reader link and recovers web hash', () async {
      final api = LibraryApi(
        transport: _R7Transport({
          // Initial web long-hash fails EAPI (returns error without readOnlineUrl).
          '/eapi/book/5722628/longWebHash': NetResponse(
            200,
            jsonEncode({'success': 0, 'error': 'Invalid hash'}),
            Uri.parse('https://libb.la/eapi/book/5722628/longWebHash'),
          ),
          // EAPI search recovers the real 6-char hash 402450.
          '/eapi/book/search': NetResponse(
            200,
            jsonEncode({
              'success': 1,
              'books': [
                {'id': 5722628, 'hash': '402450', 'title': '局外人'},
              ],
            }),
            Uri.parse('https://libb.la/eapi/book/search'),
          ),
          // Canonical EAPI book endpoint returns signed file_access_token URL.
          '/eapi/book/5722628/402450': NetResponse(
            200,
            jsonEncode({
              'success': 1,
              'book': {
                'readOnlineUrl':
                    'https://reader.libb.la/read/abc/book/k1/test.html?client_key=k&signature=s&file_access_token=jwt123',
              },
            }),
            Uri.parse('https://libb.la/eapi/book/5722628/402450'),
          ),
          // HTML page only had a query URL WITHOUT file_access_token.
          '/book/5722628/longWebHash': NetResponse(
            200,
            '<a href="https://reader.libb.la/read/abc?client_key=k&signature=s">Read</a>',
            Uri.parse('https://libb.la/book/5722628/longWebHash'),
          ),
        }),
      );
      const webBook = Book(id: '5722628', hash: 'longWebHash', title: '局外人');
      final url = await api.readUrl('https://libb.la', null, webBook);
      expect(url, contains('file_access_token=jwt123'));

      // Legitimate null result from onlineReadUrl should return null, not throw failover error.
      final controller = ReaderController(api: _R7Api(), native: _R7Bridge(''));
      controller.activeOrigin = 'https://z-lib.gd';
      controller.routes = [
        RouteInfo(
          'https://z-lib.gd',
          status: RouteStatus.healthy,
          milliseconds: 30,
          resolvedOrigin: 'https://z-lib.gd',
        ),
      ];
      final none = await controller.onlineReadUrl(
        const Book(id: '999', hash: 'no_preview', title: 'No Preview'),
      );
      expect(none, isNull);
    });

    testWidgets('BookDetailsSheet renders alternative formats and similar books', (tester) async {
      final bridge = _R7Bridge('');
      final api = _R7Api()
        ..mockFormats = const [
          Book(
            id: '20',
            hash: 'h20',
            title: '三体',
            author: '刘慈欣',
            extension: 'pdf',
            size: '6.5 MB',
          ),
        ]
        ..mockSimilar = const [
          Book(
            id: '30',
            hash: 'h30',
            title: '球状闪电',
            author: '刘慈欣',
            extension: 'epub',
          ),
        ];
      final controller = ReaderController(api: api, native: bridge);
      controller.activeOrigin = 'https://z-lib.gd';
      controller.routes = [
        RouteInfo(
          'https://z-lib.gd',
          status: RouteStatus.healthy,
          milliseconds: 30,
          resolvedOrigin: 'https://z-lib.gd',
        ),
      ];
      controller.session = const Session('u1', 'k1', 'u@example.com');

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: BookDetailsSheet(
              controller: controller,
              initial: const Book(
                id: '10',
                hash: 'h10',
                title: '三体',
                author: '刘慈欣',
                extension: 'epub',
                size: '2.1 MB',
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('其他格式版本'), findsOneWidget);
      expect(find.text('PDF · 6.5 MB'), findsOneWidget);
      expect(find.text('相似图书'), findsOneWidget);
      expect(find.text('球状闪电'), findsWidgets);
    });

    testWidgets('DownloadsScreen filters by status and clears completed records', (tester) async {
      final bridge = _R7Bridge('')
        ..mockDownloads = [
          const DownloadRecord(
            id: 'd1',
            title: '已完成样书',
            status: 'complete',
            uri: 'content://done',
            error: '',
            fileName: 'done.epub',
            received: 100,
            total: 100,
            created: 1,
            book: Book(id: 'b1', hash: 'h1', title: '已完成样书', extension: 'epub'),
          ),
          const DownloadRecord(
            id: 'd2',
            title: '暂停中样书',
            status: 'paused',
            uri: '',
            error: '',
            fileName: 'active.pdf',
            received: 50,
            total: 100,
            created: 2,
            book: Book(id: 'b2', hash: 'h2', title: '暂停中样书', extension: 'pdf'),
          ),
        ];
      final controller = ReaderController(api: _R7Api(), native: bridge);
      await controller.refreshDownloads();

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: DownloadsScreen(controller: controller)),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('全部 (2)'), findsOneWidget);
      expect(find.text('进行中 (1)'), findsOneWidget);
      expect(find.text('已完成 (1)'), findsOneWidget);

      await tester.tap(find.text('进行中 (1)'));
      await tester.pumpAndSettle();
      expect(find.text('暂停中样书'), findsWidgets);
      expect(find.text('已完成样书'), findsNothing);

      await tester.tap(find.text('清空已完成'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('清空记录'));
      await tester.pumpAndSettle();

      expect(controller.downloads, hasLength(1));
      expect(bridge.removedRecords.single.id, 'd1');
      expect(bridge.removedRecords.single.deleteFile, isFalse);
    });
  });
}
