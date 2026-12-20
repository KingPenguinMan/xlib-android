import 'package:bookisle/api.dart';
import 'package:bookisle/controller.dart';
import 'package:bookisle/domain.dart';
import 'package:bookisle/main.dart';
import 'package:bookisle/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class DomainTransport implements ApiTransport {
  @override
  Future<NetResponse> request(
    String origin,
    String path, {
    String method = 'GET',
    Map<String, String>? form,
    Map<String, dynamic>? json,
    Session? session,
    Duration timeout = const Duration(seconds: 14),
  }) async => NetResponse(
    200,
    '{"success":1,"domains":['
    '{"domain":"newmirror.example","contentAvailable":true,"isRedirector":false},'
    '{"domain":"disabled.example","contentAvailable":false,"isRedirector":false},'
    '{"domain":"redirect.example","contentAvailable":true,"isRedirector":true},'
    '{"domain":"bad host","contentAvailable":true,"isRedirector":false}]}',
    Uri.parse(origin).resolve(path),
  );
  @override
  Map<String, String> cookies(String origin) => {};
  @override
  void close() {}
}

class RouteFailoverApi extends LibraryApi {
  final attempts = <String>[];
  RouteFailoverApi() : super(transport: DomainTransport());

  @override
  Future<void> refreshDomains(String origin) async {}

  @override
  Future<RouteInfo> probe(String origin) async => RouteInfo(
    origin,
    status: RouteStatus.healthy,
    milliseconds: origin == 'https://z-lib.by' ? 30 : 10,
  )..resolvedOrigin = origin;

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
    attempts.add(origin);
    if (attempts.length == 1) {
      throw const ApiException('连接超时，请检测线路或检查网络', retryable: true);
    }
    return const BookPage([Book(id: '1', hash: 'a', title: '找到的书')], 1, 1);
  }
}

class MemoryBridge extends NativeBridge {
  Map<String, dynamic> saved = {};
  @override
  Future<void> saveSettings(Map<String, dynamic> data) async => saved = data;
}

void main() {
  tearDown(discoveredHosts.clear);

  test(
    'active-domain discovery keeps only trusted, content-ready hostnames',
    () async {
      discoveredHosts.clear();
      final api = LibraryApi(transport: DomainTransport());
      await api.refreshDomains('https://z-lib.by');
      expect(discoveredHosts, {'newmirror.example'});
      expect(
        trustedOrigin(Uri.parse('https://newmirror.example/eapi/book/search')),
        isTrue,
      );
      expect(trustedOrigin(Uri.parse('https://bad host')), isFalse);
      api.close();
    },
  );

  test(
    'failed search retries a healthy mirror after manual route selection',
    () async {
      discoveredHosts.clear();
      final api = RouteFailoverApi();
      final controller = ReaderController(api: api, native: MemoryBridge())
        ..automatic = false
        ..activeOrigin = 'https://z-lib.by';
      addTearDown(controller.dispose);

      await controller.probeRoutes();
      await controller.search('test');

      expect(api.attempts, hasLength(2));
      expect(api.attempts.first, 'https://z-lib.by');
      expect(api.attempts.last, isNot('https://z-lib.by'));
      expect(controller.searchPage?.books.single.title, '找到的书');
    },
  );

  test(
    'system font is the default and other typeface choices persist',
    () async {
      expect(ReaderController(native: MemoryBridge()).fontFamily, 'system');
      expect(
        readerTheme(Brightness.light).textTheme.titleLarge?.fontFamily,
        isNot('serif'),
      );
      expect(
        readerTheme(
          Brightness.light,
          fontFamily: 'serif',
        ).textTheme.titleLarge?.fontFamily,
        'serif',
      );

      final bridge = MemoryBridge();
      final controller = ReaderController(native: bridge);
      addTearDown(controller.dispose);
      await controller.setFontFamily('LXGWWenKai');
      expect(controller.fontFamily, 'LXGWWenKai');
      expect(bridge.saved['fontFamily'], 'LXGWWenKai');
      await controller.setFontFamily('arbitrary-file-path.ttf');
      expect(controller.fontFamily, 'LXGWWenKai');
    },
  );
}
