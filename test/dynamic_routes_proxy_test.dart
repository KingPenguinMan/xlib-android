import 'dart:convert';
import 'dart:typed_data';

import 'package:bookisle/api.dart';
import 'package:bookisle/controller.dart';
import 'package:bookisle/domain.dart';
import 'package:bookisle/native.dart';
import 'package:bookisle/proxy.dart';
import 'package:bookisle/remote_routes.dart';
import 'package:flutter_test/flutter_test.dart';

class _ProxyTestBridge extends NativeBridge {
  Map<String, dynamic> saved = {};
  String? mockSystemProxy;
  final List<String> customProxyHistory = [];
  final Map<String, Uint8List?> httpResponses;

  _ProxyTestBridge({
    this.mockSystemProxy,
    Map<String, Uint8List?>? httpResponses,
  }) : httpResponses = httpResponses ?? {};

  @override
  Future<void> saveSettings(Map<String, dynamic> data) async =>
      saved = Map<String, dynamic>.from(data);

  @override
  Future<void> saveSession(Session? s) async {}

  @override
  Future<String?> systemProxy() async => mockSystemProxy;

  @override
  Future<void> setCustomProxy(String spec) async {
    customProxyHistory.add(spec);
  }

  @override
  Future<Uint8List?> httpGetBytes(String url) async => httpResponses[url];
}

class _SlowMirrorBridge extends NativeBridge {
  final String slowUrl;
  final String fastUrl;
  final Uint8List fastBody;

  _SlowMirrorBridge({
    required this.slowUrl,
    required this.fastUrl,
    required this.fastBody,
  });

  @override
  Future<Uint8List?> httpGetBytes(String url) async {
    if (url == slowUrl) {
      await Future<void>.delayed(const Duration(seconds: 5));
      return null;
    }
    if (url == fastUrl) return fastBody;
    return null;
  }
}

class _DynamicRoutesApi extends LibraryApi {
  final Map<String, int> latencies;
  final List<String> probedOrigins = [];

  _DynamicRoutesApi({Map<String, int>? latencies})
    : latencies = latencies ?? {};

  @override
  Future<RouteInfo> probe(String origin) async {
    probedOrigins.add(origin);
    final ms = latencies[origin];
    if (ms != null) {
      return RouteInfo(
        origin,
        status: RouteStatus.healthy,
        detail: '可连接',
        milliseconds: ms,
        resolvedOrigin: origin,
      );
    }
    return RouteInfo(origin, status: RouteStatus.failed, detail: '不可用');
  }
}

void main() {
  tearDown(() {
    discoveredHosts.clear();
    personalHosts.clear();
    remoteHosts.clear();
    AppHttpOverrides.activeProxy = '';
    AppHttpOverrides.forceDirect = false;
  });

  group('isPlaceholderCoverUrl', () {
    test('detects empty and Z-Library missing-cover placeholder URLs', () {
      for (final url in [
        '',
        'https://z-lib.by/img/cover-not-exists.png',
        'https://articles.sk/img/cover-not-exists.svg',
        'https://cdn.example/cover-not-available.jpg',
        'https://cdn.example/no-cover.png',
      ]) {
        expect(isPlaceholderCoverUrl(url), isTrue, reason: 'should flag $url');
      }
      for (final real in [
        'https://s3proxy-alp2-covers.cdn-zlib.sk/covers299/collections/books/abc123.jpg',
        'https://covers.openlibrary.org/isbn/9787536692930-M.jpg?default=false',
      ]) {
        expect(isPlaceholderCoverUrl(real), isFalse, reason: 'should keep $real');
      }
    });
  });

  group('normalizeProxySpec', () {
    test('normalizes valid host:port and http URL inputs', () {
      expect(normalizeProxySpec('10.0.2.2:7890'), '10.0.2.2:7890');
      expect(normalizeProxySpec('http://127.0.0.1:10809/'), '127.0.0.1:10809');
      expect(normalizeProxySpec('  http://proxy.local:8080  '), 'proxy.local:8080');
      expect(normalizeProxySpec('[::1]:7890'), '[::1]:7890');
    });

    test('rejects invalid proxy specs', () {
      for (final bad in [
        '',
        '   ',
        '10.0.2.2',
        '10.0.2.2:0',
        '10.0.2.2:70000',
        'socks5://10.0.2.2:7891',
        'http://user:pass@10.0.2.2:7890',
        'http://10.0.2.2:7890/path',
        'http://10.0.2.2:7890?a=1',
      ]) {
        expect(normalizeProxySpec(bad), isNull, reason: 'should reject $bad');
      }
    });
  });

  group('remote_routes', () {
    test('parseRemoteRoutes validates, lowercases, and deduplicates hosts', () {
      final hosts = parseRemoteRoutes(
        jsonEncode({
          'schema': 1,
          'hosts': [
            'Z-Lib.FM',
            'z-lib.fm',
            'new-mirror.example',
            'localhost',
            '127.0.0.1',
            'bad/host',
            '',
          ],
        }),
      );
      expect(hosts, ['z-lib.fm', 'new-mirror.example']);
      expect(parseRemoteRoutes('not-json'), isEmpty);
      expect(parseRemoteRoutes('{}'), isEmpty);
    });

    test('fetchRemoteRoutes falls back across mirror URLs', () async {
      final urls = [
        'https://mirror1.example/routes.json',
        'https://mirror2.example/routes.json',
        'https://mirror3.example/routes.json',
      ];
      final bridge = _ProxyTestBridge(
        httpResponses: {
          urls[0]: null,
          urls[1]: Uint8List.fromList(utf8.encode('{"hosts": []}')),
          urls[2]: Uint8List.fromList(
            utf8.encode(
              jsonEncode({
                'schema': 1,
                'hosts': ['cloud-alive.example'],
              }),
            ),
          ),
        },
      );
      final hosts = await fetchRemoteRoutes(bridge, urls: urls);
      expect(hosts, ['cloud-alive.example']);
    });

    test('fetchRemoteRoutes returns fastest valid mirror without waiting for slow mirrors', () async {
      final urls = [
        'https://blocked-slow.example/routes.json',
        'https://fast-cdn.example/routes.json',
      ];
      final bridge = _SlowMirrorBridge(
        slowUrl: urls[0],
        fastUrl: urls[1],
        fastBody: Uint8List.fromList(
          utf8.encode(
            jsonEncode({
              'schema': 1,
              'hosts': ['fast-cloud.example'],
            }),
          ),
        ),
      );
      final hosts = await fetchRemoteRoutes(bridge, urls: urls)
          .timeout(const Duration(seconds: 1));
      expect(hosts, ['fast-cloud.example']);
    });
  });

  group('extractPersonalDomains', () {
    test('extracts personal domains from domains and profile payloads', () {
      final fromDomains = LibraryApi.extractPersonalDomains({
        'domains': [
          {'domain': 'public.example', 'isPersonal': false},
          {'domain': 'my-personal-1.example', 'isPersonal': true},
          {'domain': 'https://my-personal-2.example/', 'type': 'personal'},
        ],
        'personalDomains': ['my-personal-3.example', 'localhost'],
      });
      expect(
        fromDomains,
        containsAll([
          'my-personal-1.example',
          'my-personal-2.example',
          'my-personal-3.example',
        ]),
      );
      expect(fromDomains, isNot(contains('public.example')));
      expect(fromDomains, isNot(contains('localhost')));

      final fromProfile = LibraryApi.extractPersonalDomains({
        'user': {
          'personalDomains': ['profile-personal.example'],
        },
      });
      expect(fromProfile, {'profile-personal.example'});
    });
  });

  group('ReaderController proxy, batch routes, personal & cloud routes', () {
    test('proxy modes sync Dart AppHttpOverrides and Android native bridge', () async {
      final bridge = _ProxyTestBridge(mockSystemProxy: '10.0.2.2:7890');
      final api = _DynamicRoutesApi(latencies: {'https://z-lib.by': 50});
      final c = ReaderController(api: api, native: bridge);
      addTearDown(c.dispose);

      await c.refreshProxy();
      expect(c.detectedSystemProxy, '10.0.2.2:7890');
      expect(c.effectiveProxy, '10.0.2.2:7890');
      expect(AppHttpOverrides.activeProxy, '10.0.2.2:7890');
      expect(AppHttpOverrides.forceDirect, isFalse);
      expect(bridge.customProxyHistory.last, '');

      await c.setProxySettings(mode: 'custom', custom: 'http://10.0.2.2:10809');
      expect(c.proxyMode, 'custom');
      expect(c.customProxy, '10.0.2.2:10809');
      expect(AppHttpOverrides.activeProxy, '10.0.2.2:10809');
      expect(AppHttpOverrides.forceDirect, isFalse);
      expect(bridge.customProxyHistory.last, '10.0.2.2:10809');
      expect(bridge.saved['proxyMode'], 'custom');
      expect(bridge.saved['customProxy'], '10.0.2.2:10809');

      await c.setProxySettings(mode: 'direct');
      expect(c.proxyMode, 'direct');
      expect(c.effectiveProxy, '');
      expect(AppHttpOverrides.forceDirect, isTrue);
      expect(bridge.customProxyHistory.last, 'DIRECT');

      await expectLater(
        c.setProxySettings(mode: 'custom', custom: 'not-a-proxy'),
        throwsA(isA<ApiException>()),
      );
    });

    test('addRoutesBatch imports multiple domains and skips invalid/duplicates', () async {
      final bridge = _ProxyTestBridge();
      final api = _DynamicRoutesApi(latencies: {'https://a.example': 40});
      final c = ReaderController(api: api, native: bridge);
      addTearDown(c.dispose);

      final added = await c.addRoutesBatch(
        'a.example\nhttps://b.example, z-lib.by invalid/path a.example',
      );
      expect(added, 2);
      expect(api.customOrigins, {'https://a.example', 'https://b.example'});

      await expectLater(
        c.addRoutesBatch('a.example\nb.example'),
        throwsA(isA<ApiException>()),
      );
    });

    test('probeRoutes syncs remote routes in parallel and probes wave 2', () async {
      final bridge = _ProxyTestBridge(
        httpResponses: {
          remoteRoutesUrls.first: Uint8List.fromList(
            utf8.encode(
              jsonEncode({
                'schema': 1,
                'hosts': ['cloud-only-mirror.example'],
              }),
            ),
          ),
        },
      );
      final api = _DynamicRoutesApi(
        latencies: {'https://cloud-only-mirror.example': 65},
      );
      final c = ReaderController(api: api, native: bridge);
      addTearDown(c.dispose);

      await c.probeRoutes();
      expect(remoteHosts, contains('cloud-only-mirror.example'));
      expect(api.probedOrigins, contains('https://cloud-only-mirror.example'));
      expect(c.activeOrigin, 'https://cloud-only-mirror.example');
      expect(bridge.saved['remoteHosts'], contains('cloud-only-mirror.example'));
    });

    test('personal domains take priority over public mirrors and clear on logout', () async {
      personalHosts.add('my-personal.example');
      final bridge = _ProxyTestBridge();
      final api = _DynamicRoutesApi(
        latencies: {
          'https://z-lib.by': 80,
          'https://my-personal.example': 140,
        },
      );
      final c = ReaderController(api: api, native: bridge)
        ..session = const Session('u1', 'k1', 'user@example.com')
        ..activeOrigin = 'https://z-lib.by';
      api.activeSession = c.session;
      addTearDown(c.dispose);

      await c.probeRoutes();
      expect(c.activeOrigin, 'https://my-personal.example');

      await c.logout();
      expect(personalHosts, isEmpty);
      expect(api.activeSession, isNull);
      expect(c.activeOrigin, 'https://z-lib.by');
    });
  });
}
