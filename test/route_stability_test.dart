import 'package:bookisle/api.dart';
import 'package:bookisle/controller.dart';
import 'package:bookisle/domain.dart';
import 'package:bookisle/native.dart';
import 'package:flutter_test/flutter_test.dart';

class _MemBridge extends NativeBridge {
  Map<String, dynamic> saved = {};
  @override
  Future<void> saveSettings(Map<String, dynamic> data) async =>
      saved = Map<String, dynamic>.from(data);
  @override
  Future<void> saveSession(Session? s) async {}
}

class _StabilityApi extends LibraryApi {
  final Map<String, int> latencies;
  final Set<String> failingOrigins;
  final Set<String> probeBrokenOrigins;
  final List<String> searchCalls = [];
  final List<String> loginCalls = [];
  int probeCalls = 0;
  bool discoverOnProbe = false;
  bool badPassword = false;

  _StabilityApi({
    Map<String, int>? latencies,
    Set<String>? failingOrigins,
    Set<String>? probeBrokenOrigins,
  }) : latencies = latencies ?? {},
       failingOrigins = failingOrigins ?? {},
       probeBrokenOrigins = probeBrokenOrigins ?? {};

  @override
  Future<RouteInfo> probe(String origin) async {
    probeCalls++;
    if (probeBrokenOrigins.contains(origin)) {
      return RouteInfo(
        origin,
        status: RouteStatus.timeout,
        detail: '连接超时',
        milliseconds: 6000,
      );
    }
    if (discoverOnProbe && origin == 'https://z-lib.by') {
      discoveredHosts.add('fresh-mirror.example');
    }
    if (latencies.containsKey(origin)) {
      return RouteInfo(
        origin,
        status: RouteStatus.healthy,
        detail: '可连接',
        milliseconds: latencies[origin]!,
        resolvedOrigin: origin,
      );
    }
    return RouteInfo(origin, status: RouteStatus.failed, detail: '不可用');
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
    searchCalls.add(origin);
    if (failingOrigins.contains(origin)) {
      throw const ApiException('连接超时，请检测线路或检查网络', retryable: true);
    }
    return const BookPage([Book(id: '1', hash: 'h', title: '命中')], 1, 1);
  }

  @override
  Future<Session> login(String origin, String email, String password) async {
    loginCalls.add(origin);
    if (badPassword) {
      throw const ApiException('邮箱或密码不正确，请检查后重试');
    }
    if (failingOrigins.contains(origin)) {
      throw const ApiException('TLS 握手未完成', retryable: true);
    }
    return Session('u1', 'k1', email);
  }
}

void main() {
  tearDown(discoveredHosts.clear);

  test('circuit breaker cools down failed route so subsequent requests skip it', () async {
    final api = _StabilityApi(failingOrigins: {'https://z-lib.by'});
    final c = ReaderController(api: api, native: _MemBridge())
      ..activeOrigin = 'https://z-lib.by'
      ..routes = [
        RouteInfo('https://z-lib.by', status: RouteStatus.healthy, milliseconds: 40),
        RouteInfo('https://z-library.sk', status: RouteStatus.healthy, milliseconds: 80),
      ];
    addTearDown(c.dispose);

    await c.search('三体');
    expect(api.searchCalls, ['https://z-lib.by', 'https://z-library.sk']);
    expect(c.activeOrigin, 'https://z-library.sk');
    expect(c.routes.first.coolingDown, isTrue);

    api.searchCalls.clear();
    await c.search('流浪地球');
    expect(api.searchCalls, ['https://z-library.sk']);
  });

  test('sticky routing keeps healthy previous route unless new route is much faster', () async {
    final api = _StabilityApi(
      latencies: {'https://z-lib.by': 150, 'https://z-library.sk': 220},
    );
    final c = ReaderController(api: api, native: _MemBridge())
      ..automatic = true
      ..activeOrigin = 'https://z-library.sk';
    addTearDown(c.dispose);

    await c.probeRoutes();
    expect(c.activeOrigin, 'https://z-library.sk');

    // 当原线路明显变慢（超过 400ms 且超过 1.5 倍）时自动切换。
    api.latencies['https://z-library.sk'] = 950;
    await c.probeRoutes();
    expect(c.activeOrigin, 'https://z-lib.by');
  });

  test('auto self-heal re-probes and recovers when all known candidates fail', () async {
    final api = _StabilityApi(
      latencies: {'https://z-lib.gd': 90},
      failingOrigins: {'https://z-lib.by', 'https://z-library.sk'},
    );
    final c = ReaderController(api: api, native: _MemBridge())
      ..ready = true
      ..activeOrigin = 'https://z-lib.by'
      ..routes = [
        RouteInfo('https://z-lib.by', status: RouteStatus.healthy, milliseconds: 40),
        RouteInfo('https://z-library.sk', status: RouteStatus.healthy, milliseconds: 60),
      ];
    addTearDown(c.dispose);

    final page = await c.readAnon((o) => api.search(o, null, '测试', 1, '', ''));
    expect(page.books.single.title, '命中');
    expect(c.activeOrigin, 'https://z-lib.gd');
    expect(api.probeCalls, greaterThan(0));
  });

  test('login fails over on retryable error and stops immediately on wrong password', () async {
    final api = _StabilityApi(failingOrigins: {'https://z-lib.by'});
    final c = ReaderController(api: api, native: _MemBridge())
      ..activeOrigin = 'https://z-lib.by'
      ..routes = [
        RouteInfo('https://z-lib.by', status: RouteStatus.healthy, milliseconds: 30),
        RouteInfo('https://z-library.sk', status: RouteStatus.healthy, milliseconds: 60),
      ];
    addTearDown(c.dispose);

    await c.login('reader@example.com', 'secret');
    expect(api.loginCalls, ['https://z-lib.by', 'https://z-library.sk']);
    expect(c.loggedIn, isTrue);

    api.loginCalls.clear();
    api.badPassword = true;
    await expectLater(
      c.login('reader@example.com', 'wrong'),
      throwsA(isA<ApiException>()),
    );
    expect(api.loginCalls, hasLength(1));
  });

  test('probe harvests newly discovered hosts, probes them, and persists them', () async {
    discoveredHosts.clear();
    final bridge = _MemBridge();
    final api = _StabilityApi(
      latencies: {
        'https://z-lib.by': 120,
        'https://fresh-mirror.example': 70,
      },
    )..discoverOnProbe = true;
    final c = ReaderController(api: api, native: bridge);
    addTearDown(c.dispose);

    await c.probeRoutes();
    expect(discoveredHosts, contains('fresh-mirror.example'));
    expect(bridge.saved['discoveredHosts'], contains('fresh-mirror.example'));
    expect(
      c.routes.any((r) => r.origin == 'https://fresh-mirror.example' && r.usable),
      isTrue,
    );
  });

  test('switchToNextRoute rotates away from active route and cools it down', () async {
    final c = ReaderController(api: _StabilityApi(), native: _MemBridge())
      ..activeOrigin = 'https://z-lib.by'
      ..routes = [
        RouteInfo('https://z-lib.by', status: RouteStatus.healthy, milliseconds: 50),
        RouteInfo('https://z-library.sk', status: RouteStatus.healthy, milliseconds: 90),
      ];
    addTearDown(c.dispose);

    final switched = await c.switchToNextRoute();
    expect(switched, isTrue);
    expect(c.activeOrigin, 'https://z-library.sk');
    expect(c.routes.first.coolingDown, isTrue);
  });

  test('onAppResumed detects broken active route and triggers background re-probe', () async {
    final api = _StabilityApi(
      latencies: {'https://z-library.sk': 80},
      probeBrokenOrigins: {'https://z-lib.by'},
    );
    final c = ReaderController(api: api, native: _MemBridge())
      ..activeOrigin = 'https://z-lib.by'
      ..routes = [
        RouteInfo('https://z-lib.by', status: RouteStatus.healthy, milliseconds: 50),
      ];
    addTearDown(c.dispose);

    await c.onAppResumed(checkRoute: true);
    // 等待后台 probeRoutes 完成
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(c.activeOrigin, 'https://z-library.sk');
  });
}
