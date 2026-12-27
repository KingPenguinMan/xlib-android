import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:html/parser.dart' as html;
import 'package:flutter/foundation.dart';

import 'domain.dart';
import 'proxy.dart';

class ApiException implements Exception {
  final String message;
  final bool retryable, needsLogin;
  const ApiException(
    this.message, {
    this.retryable = false,
    this.needsLogin = false,
  });
  @override
  String toString() => message;
}

class RegistrationResult {
  final Session? session;
  final bool needsVerification;
  final String message;
  final String? webUrl;
  const RegistrationResult({
    this.session,
    this.needsVerification = false,
    this.message = '',
    this.webUrl,
  });
  bool get signedIn => session != null && session!.valid;
}

String solveProof(String token) {
  if (!RegExp(r'^[0-9a-fA-F]{40}$').hasMatch(token)) return '';
  final index = int.parse(token[0], radix: 16);
  for (var i = 0; i < 1000000; i++) {
    final candidate = '$token$i';
    final bytes = sha1.convert(utf8.encode(candidate)).bytes;
    if (bytes[index] == 0xb0 && bytes[index + 1] == 0x0b) return candidate;
  }
  return '';
}

class NetResponse {
  final int status;
  final String body;
  final Uri uri;
  const NetResponse(this.status, this.body, this.uri);
}

abstract class ApiTransport {
  Future<NetResponse> request(
    String origin,
    String path, {
    String method = 'GET',
    Map<String, String>? form,
    Map<String, dynamic>? json,
    Session? session,
    Duration timeout = const Duration(seconds: 14),
  });
  Map<String, String> cookies(String origin);
  void close();
}

class HttpTransport implements ApiTransport {
  final Set<String> customOrigins;
  HttpTransport({this.customOrigins = const {}});
  HttpClient _client = _newClient();
  static HttpClient _newClient() {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 4)
      ..idleTimeout = const Duration(seconds: 12);
    AppHttpOverrides.apply(client);
    return client;
  }
  final Map<String, Map<String, String>> _cookies = {};
  static const userAgent =
      'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36';
  @override
  Map<String, String> cookies(String origin) => Map.of(_cookies[origin] ?? {});
  void clearCookies() => _cookies.clear();

  /// 丢弃陈旧连接池（切 Wi-Fi / 5G / 代理或回前台时调用），避免复用已断连的 Keep-Alive。
  void resetConnections() {
    final old = _client;
    _client = _newClient();
    old.close();
  }

  @override
  void close() => _client.close(force: true);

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
    var uri = Uri.parse(origin).resolve(path);
    if (!trustedOrigin(uri, customOrigins))
      throw const ApiException('线路地址不受支持，请选择列表中的线路');
    var verb = method;
    var payload = form;
    var challengeCount = 0;
    var redirects = 0;
    var retriedSocket = false;
    final deadline = DateTime.now().add(timeout);
    while (true) {
      try {
        final left = deadline.difference(DateTime.now());
        if (left.isNegative) throw TimeoutException('request deadline');
        final req = await _client.openUrl(verb, uri).timeout(left);
        req.followRedirects = false;
        req.headers.set(HttpHeaders.userAgentHeader, userAgent);
        req.headers.set(
          HttpHeaders.acceptHeader,
          'application/json, text/html;q=0.9',
        );
        // 官方 Android 客户端所有 /eapi/ 接口均带 source: android，避免镜像站风控拦截。
        if (uri.path.startsWith('/eapi/')) {
          req.headers.set('source', 'android');
        }
        // 只对 /papi/ 的请求加，EAPI 不需要（全局加会导致搜索返回空）。
        if (uri.path.startsWith('/papi/')) {
          req.headers.set('X-Requested-With', 'XMLHttpRequest');
        }
        final cookieMap = cookies(uri.origin);
        if (session != null && session.valid) {
          req.headers.set('remix-userid', session.userId);
          req.headers.set('remix-userkey', session.userKey);
          cookieMap.addAll({
            'remix_userid': session.userId,
            'remix_userkey': session.userKey,
          });
        }
        for (final entry in cookieMap.entries) {
          if (!entry.key.contains(RegExp(r'[\r\n;]')) &&
              !entry.value.contains(RegExp(r'[\r\n;]'))) {
            req.cookies.add(Cookie(entry.key, entry.value));
          }
        }
        if (json != null) {
          req.headers.contentType = ContentType.json;
          req.write(jsonEncode(json));
        } else if (verb == 'POST' || (payload != null && payload.isNotEmpty)) {
          req.headers.contentType = ContentType(
            'application',
            'x-www-form-urlencoded',
            charset: 'utf-8',
          );
          req.write(Uri(queryParameters: payload ?? {}).query);
        }
        final response = await req.close().timeout(
          deadline.difference(DateTime.now()),
        );
        final jar = _cookies.putIfAbsent(uri.origin, () => {});
        for (final cookie in response.cookies) {
          if (cookie.maxAge == 0 ||
              (cookie.expires?.isBefore(DateTime.now()) ?? false)) {
            jar.remove(cookie.name);
          } else {
            jar[cookie.name] = cookie.value;
          }
        }
        final bytes = <int>[];
        await for (final part in response.timeout(
          deadline.difference(DateTime.now()),
        )) {
          bytes.addAll(part);
          if (bytes.length > 8 * 1024 * 1024) {
            throw const ApiException('服务器返回的数据过大，请缩小搜索范围');
          }
        }
        final body = utf8.decode(bytes, allowMalformed: true);
        final challenge = RegExp("'([0-9A-Fa-f]{40})','c_token=")
            .firstMatch(body);
        if (challenge != null && challengeCount++ < 4) {
          final proof = await compute(
            solveProof,
            challenge.group(1)!,
          ).timeout(deadline.difference(DateTime.now()));
          if (proof.isEmpty)
            throw const ApiException('线路验证暂未通过，请换一条线路', retryable: true);
          jar['c_token'] = proof;
          await Future<void>.delayed(
            Duration(milliseconds: 300 * challengeCount),
          );
          continue;
        }
        if (response.isRedirect ||
            [301, 302, 303, 307, 308].contains(response.statusCode)) {
          final location = response.headers.value(HttpHeaders.locationHeader);
          if (location == null || redirects++ >= 4) {
            throw const ApiException('线路反复跳转，请换一条线路', retryable: true);
          }
          final next = uri.resolve(location);
          if (!trustedOrigin(next, customOrigins))
            throw const ApiException('线路跳转到未知地址，已停止连接', retryable: true);
          if (verb == 'POST' && next.origin != uri.origin) {
            throw const ApiException('登录线路发生变化，请重新检测线路后再登录', retryable: true);
          }
          if ([301, 302, 303].contains(response.statusCode)) {
            verb = 'GET';
            payload = null;
          }
          uri = next;
          continue;
        }
        final isJson = body.trimLeft().startsWith('{');
        if (!isJson &&
            (response.statusCode == 517 ||
                body.toLowerCase().contains('diamwall') ||
                challenge != null)) {
          throw const ApiException('此线路被防护页面拦截，请切换线路', retryable: true);
        }
        if (!isJson && response.statusCode >= 400) {
          throw ApiException(
            '线路暂不可用（HTTP ${response.statusCode}）',
            retryable: true,
          );
        }
        return NetResponse(response.statusCode, body, uri);
      } on TimeoutException {
        throw const ApiException('连接超时，请检测线路或检查网络', retryable: true);
      } on HandshakeException catch (error) {
        final certificateError = error.toString().toUpperCase().contains(
          'CERTIFICATE_VERIFY_FAILED',
        );
        if (!certificateError &&
            verb == 'GET' &&
            !retriedSocket &&
            deadline.difference(DateTime.now()) > const Duration(seconds: 3)) {
          retriedSocket = true;
          resetConnections();
          continue;
        }
        throw ApiException(
          certificateError ? '线路证书校验失败，请检查系统日期或更换线路' : 'TLS 握手未完成，请更换线路或网络后重新检测',
          retryable: true,
        );
      } on HttpException {
        // 移动端切换网络或镜像关闭空闲长连接时常见陈旧 Keep-Alive 断连：
        // 对幂等 GET 重建连接重试一次，减少无谓报错。
        if (verb == 'GET' &&
            !retriedSocket &&
            deadline.difference(DateTime.now()) > const Duration(seconds: 3)) {
          retriedSocket = true;
          resetConnections();
          continue;
        }
        throw const ApiException('连接被中断，请重试或切换线路', retryable: true);
      } on SocketException {
        if (verb == 'GET' &&
            !retriedSocket &&
            deadline.difference(DateTime.now()) > const Duration(seconds: 3)) {
          retriedSocket = true;
          resetConnections();
          continue;
        }
        throw const ApiException('无法连接服务器，请检查网络或切换线路', retryable: true);
      }
    }
  }
}

class LibraryApi {
  final Set<String> customOrigins = {};
  Session? activeSession;
  late final ApiTransport transport;
  LibraryApi({ApiTransport? transport}) {
    this.transport = transport ?? HttpTransport(customOrigins: customOrigins);
  }
  void clearCookies() {
    final t = transport;
    if (t is HttpTransport) t.clearCookies();
  }

  void resetConnections() {
    final t = transport;
    if (t is HttpTransport) t.resetConnections();
  }

  void close() => transport.close();

  static final RegExp _validDomainRe = RegExp(
    r'^(?=.{1,253}$)(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,63}$',
  );

  static bool isValidDiscoveredHost(String host) =>
      host.length <= 253 && _validDomainRe.hasMatch(host);

  static String? _cleanHost(dynamic raw) {
    var value = textValue(raw).trim().toLowerCase();
    if (value.isEmpty) return null;
    if (value.contains('://')) {
      final uri = Uri.tryParse(value);
      if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) return null;
      value = uri.host.toLowerCase();
    }
    return isValidDiscoveredHost(value) ? value : null;
  }

  static Set<String> extractDomains(Map<String, dynamic> data) {
    final entries =
        data['domains'] ??
        (data['data'] is Map ? (data['data'] as Map)['domains'] : null);
    if (entries is! List) return const {};
    final hosts = <String>{};
    for (final entry in entries.whereType<Map>()) {
      final host = _cleanHost(entry['domain']);
      if (host == null ||
          entry['contentAvailable'] != true ||
          entry['isRedirector'] == true) {
        continue;
      }
      hosts.add(host);
    }
    return hosts;
  }

  /// 从 `/eapi/info/domains` 或 `/eapi/user/profile` 提取当前账号的 Z-Lib 个人专属抗封域名。
  static Set<String> extractPersonalDomains(Map<String, dynamic> data) {
    final hosts = <String>{};
    void collectList(dynamic raw) {
      if (raw is! List) return;
      for (final item in raw) {
        if (item is String) {
          final host = _cleanHost(item);
          if (host != null) hosts.add(host);
        } else if (item is Map) {
          if (item['isRedirector'] == true) continue;
          if (item['contentAvailable'] == false) continue;
          final host = _cleanHost(item['domain'] ?? item['host'] ?? item['url']);
          if (host != null) hosts.add(host);
        }
      }
    }

    final entries =
        data['domains'] ??
        (data['data'] is Map ? (data['data'] as Map)['domains'] : null);
    if (entries is List) {
      for (final entry in entries.whereType<Map>()) {
        final flagged =
            entry['isPersonal'] == true ||
            entry['personal'] == true ||
            textValue(entry['type']).toLowerCase() == 'personal';
        if (!flagged ||
            entry['isRedirector'] == true ||
            entry['contentAvailable'] == false) {
          continue;
        }
        final host = _cleanHost(entry['domain'] ?? entry['host']);
        if (host != null) hosts.add(host);
      }
    }
    collectList(data['personalDomains'] ?? data['personal_domains']);
    final user = data['user'];
    if (user is Map) {
      collectList(
        user['personalDomains'] ?? user['personal_domains'] ?? user['domains'],
      );
    }
    final nested = data['data'];
    if (nested is Map) {
      collectList(nested['personalDomains'] ?? nested['personal_domains']);
    }
    return hosts;
  }

  static void _harvestDomains(
    Map<String, dynamic> data, {
    required bool replace,
    bool allowPersonal = false,
  }) {
    final hosts = extractDomains(data);
    if (hosts.isNotEmpty) {
      if (replace) {
        discoveredHosts
          ..clear()
          ..addAll(hosts);
      } else {
        discoveredHosts.addAll(hosts);
      }
    }
    if (allowPersonal) {
      final personal = extractPersonalDomains(data);
      if (personal.isNotEmpty) {
        personalHosts.addAll(personal);
      }
    }
  }

  /// Refresh the active mirror list provided by the trusted domains endpoint.
  /// A failed refresh leaves the built-in and saved custom routes available.
  Future<void> refreshDomains(String origin) async {
    final response = await transport.request(
      origin,
      '/eapi/info/domains',
      session: activeSession,
      timeout: const Duration(seconds: 6),
    );
    _harvestDomains(
      decode(response),
      replace: true,
      allowPersonal: activeSession?.valid == true,
    );
  }

  /// 登录后主动收割账号专属域名（不公开、直连抗封能力远强于公共域名）。
  Future<Set<String>> fetchPersonalDomains(
    String origin,
    Session session,
  ) async {
    final found = <String>{};
    try {
      final r = await transport.request(
        origin,
        '/eapi/info/domains',
        session: session,
        timeout: const Duration(seconds: 6),
      );
      final data = decode(r, requireSuccess: false);
      _harvestDomains(data, replace: false, allowPersonal: true);
      found.addAll(extractPersonalDomains(data));
    } catch (_) {}
    return found;
  }

  BookPage _resolveCovers(BookPage page, String origin) {
    final base = Uri.parse(origin);
    final books = page.books.map((book) {
      if (book.cover.isEmpty) return book;
      if (isPlaceholderCoverUrl(book.cover)) return book.withCover('');
      try {
        var uri = base.resolve(book.cover);
        if (uri.scheme == 'http') uri = uri.replace(scheme: 'https');
        // The history endpoint omits the collection segment. Search/detail
        // responses use `collections/userbooks/<hash>`, which is the valid
        // CDN path for the same cover.
        if (uri.path.contains('/collections//')) {
          uri = uri.replace(
            path: uri.path.replaceFirst(
              '/collections//',
              '/collections/userbooks/',
            ),
          );
        }
        return book.withCover(uri.toString());
      } catch (_) {
        return book;
      }
    }).toList();
    return BookPage(books, page.page, page.totalPages);
  }

  static Map<String, dynamic> decode(
    NetResponse response, {
    bool requireSuccess = true,
  }) {
    dynamic body;
    try {
      body = jsonDecode(response.body);
    } catch (_) {
      throw const ApiException('线路返回了网页而不是图书数据，请切换线路', retryable: true);
    }
    if (body is! Map)
      throw const ApiException('服务器数据格式异常，请稍后重试', retryable: true);
    final data = Map<String, dynamic>.from(body);
    if (requireSuccess && intValue(data['success']) != 1) {
      var message = plainText(data['error'] ?? data['message']);
      if (message.isEmpty) message = '服务器未完成请求，请稍后重试';
      final low = message.toLowerCase();
      if (low.contains('password') || low.contains('incorrect email')) {
        throw const ApiException('邮箱或密码不正确，请检查后重试');
      }
      final auth =
          low.contains('not authorized') ||
          low.contains('not logged') ||
          low.contains('unauthorized') ||
          low.contains('session expired');
      if (auth) throw const ApiException('登录已过期，请重新登录', needsLogin: true);
      if (low.contains('limit') || low.contains('quota')) {
        throw const ApiException('账户下载额度不足，请在「我的」查看今日额度');
      }
      final transient =
          low.contains('temporarily unavailable') ||
          low.contains('temporary unavailable') ||
          low.contains('too many requests') ||
          low.contains('rate limit') ||
          low.contains('bad gateway') ||
          low.contains('gateway timeout') ||
          low.contains('service unavailable');
      throw ApiException(
        message.length > 180 ? '${message.substring(0, 180)}…' : message,
        retryable: transient,
      );
    }
    return data;
  }

  Future<RouteInfo> probe(String origin) async {
    final result = RouteInfo(origin, status: RouteStatus.testing);
    final watch = Stopwatch()..start();
    try {
      final response = await transport.request(
        origin,
        '/eapi/info/domains',
        session: activeSession,
        timeout: const Duration(milliseconds: 3500),
      );
      final data = decode(response, requireSuccess: false);
      if (data['domains'] == null && data['data'] == null) {
        throw const ApiException('健康检测返回数据不完整');
      }
      _harvestDomains(
        data,
        replace: false,
        allowPersonal: activeSession?.valid == true,
      );
      result.status = RouteStatus.healthy;
      result.detail = '可连接';
      result.resolvedOrigin = response.uri.origin;
    } catch (e) {
      final message = '$e';
      result.status = message.contains('超时')
          ? RouteStatus.timeout
          : message.contains('拦截')
          ? RouteStatus.blocked
          : RouteStatus.failed;
      result.detail = message;
    } finally {
      watch.stop();
      result.milliseconds = watch.elapsedMilliseconds;
    }
    return result;
  }

  Future<Session> login(String origin, String email, String password) async {
    final result = await transport.request(
      origin,
      '/eapi/user/login',
      method: 'POST',
      form: {'email': email, 'password': password},
      timeout: const Duration(seconds: 45),
    );
    final data = decode(result, requireSuccess: false);
    final user = data['user'] is Map ? data['user'] as Map : {};
    if (intValue(data['success']) == 1) {
      final session = Session(
        textValue(user['id']),
        textValue(user['remix_userkey'] ?? user['remix_user_key']),
        email,
      );
      if (session.valid) return session;
    }
    if (textValue(data['error']).toLowerCase().contains('incorrect'))
      decode(result);
    final fallback = await transport.request(
      origin,
      '/rpc.php',
      method: 'POST',
      form: {
        'email': email,
        'password': password,
        'action': 'login',
        'isModal': 'true',
        'site_mode': 'books',
        'isSingleLogin': '1',
        'redirectUrl': '',
        'gg_json_mode': '1',
      },
      timeout: const Duration(seconds: 45),
    );
    final formResult = decode(fallback, requireSuccess: false);
    final errors = formResult['response'] is Map
        ? (formResult['response'] as Map)['validationError']
        : null;
    if (errors != null && '$errors'.isNotEmpty)
      throw ApiException(plainText(errors));
    final cookies = transport.cookies(fallback.uri.origin);
    final session = Session(
      cookies['remix_userid'] ?? '',
      cookies['remix_userkey'] ?? '',
      email,
    );
    if (!session.valid) throw const ApiException('当前线路暂时无法完成登录，请换线后重试');
    return session;
  }

  String _localizeAuthError(String raw) {
    final cleaned = plainText(raw);
    final lower = cleaned.toLowerCase();
    if (lower.contains('already exist') || lower.contains('already registered')) {
      return '该邮箱已注册，请直接登录或使用忘记密码';
    }
    if (lower.contains('email is incorrect') ||
        lower.contains('invalid email') ||
        lower.contains('incorrect email')) {
      return '邮箱格式不正确，请检查后重试';
    }
    if (lower.contains('password length') ||
        (lower.contains('password') && lower.contains('between'))) {
      return '密码长度需在 6–32 位之间';
    }
    if (lower.contains('required info')) {
      return '请填写完整的注册信息';
    }
    if (lower.contains('no user found')) {
      return '未找到该邮箱对应的账户，请核对邮箱地址';
    }
    if (lower.contains('too many') ||
        lower.contains('rate limit') ||
        lower.contains('#ipd')) {
      return '当前线路请求过于频繁，请稍后重试或改用应用内网页验证';
    }
    return cleaned.isEmpty ? '当前线路暂不可用，请换线后重试' : cleaned;
  }

  /// 软件内注册 Z-Library 账户（通过 `/rpc.php` `action=registration` 提交）。
  ///
  /// 若服务器直接签发 `remix_userid`/`remix_userkey` 会立即返回有效 [Session]；
  /// 若服务器要求邮箱验证码或人机校验，则返回 `needsVerification: true` 交由应用内注册页接力。
  Future<RegistrationResult> register(
    String origin,
    String email,
    String password, {
    String name = '',
  }) async {
    final trimmedEmail = email.trim();
    final nickname = name.trim().isNotEmpty
        ? name.trim()
        : trimmedEmail.split('@').first;
    final res = await transport.request(
      origin,
      '/rpc.php',
      method: 'POST',
      form: {
        'email': trimmedEmail,
        'password': password,
        'name': nickname,
        'action': 'registration',
        'isModal': 'true',
        'site_mode': 'books',
        'isSingleLogin': '1',
        'redirectUrl': '',
        'gg_json_mode': '1',
      },
      timeout: const Duration(seconds: 45),
    );
    final data = decode(res, requireSuccess: false);
    final response = data['response'] is Map
        ? Map<String, dynamic>.from(data['response'] as Map)
        : const <String, dynamic>{};

    final validationError = response['validationError'];
    if (validationError == true ||
        (validationError != null &&
            '$validationError'.isNotEmpty &&
            '$validationError' != 'false')) {
      final rawMsg = textValue(response['message']).isNotEmpty
          ? textValue(response['message'])
          : '$validationError';
      throw ApiException(_localizeAuthError(rawMsg));
    }

    final errors = data['errors'];
    if (errors is List && errors.isNotEmpty) {
      final first = errors.first;
      final rawMsg = first is Map
          ? textValue(first['message'] ?? first['error'] ?? first)
          : '$first';
      if (rawMsg.trim().isNotEmpty) {
        throw ApiException(_localizeAuthError(rawMsg));
      }
    }

    final user = data['user'] is Map
        ? Map<String, dynamic>.from(data['user'] as Map)
        : const <String, dynamic>{};
    final cookies = transport.cookies(res.uri.origin);
    final userId = textValue(
      cookies['remix_userid'] ??
          response['user_id'] ??
          response['userid'] ??
          user['id'],
    ).trim();
    final userKey = textValue(
      cookies['remix_userkey'] ??
          response['user_key'] ??
          response['userkey'] ??
          user['remix_userkey'] ??
          user['remix_user_key'],
    ).trim();
    if (userId.isNotEmpty && userId != '0' && userKey.isNotEmpty) {
      return RegistrationResult(
        session: Session(userId, userKey, trimmedEmail),
        message: '注册成功，已自动登录',
      );
    }

    final serverMsg = plainText(
      response['message'] ?? data['message'] ?? data['error'] ?? '',
    );
    return RegistrationResult(
      needsVerification: true,
      message: serverMsg.isNotEmpty
          ? serverMsg
          : '已提交注册，请在应用内完成邮箱验证码确认或安全验证',
      webUrl: '${res.uri.origin}/registration',
    );
  }

  /// 软件内发起 Z-Library 密码重置邮件（`/eapi/user/password-recovery`）。
  Future<String> recoverPassword(String origin, String email) async {
    final trimmed = email.trim();
    final res = await transport.request(
      origin,
      '/eapi/user/password-recovery',
      method: 'POST',
      form: {'email': trimmed},
      timeout: const Duration(seconds: 30),
    );
    final data = decode(res, requireSuccess: false);
    if (intValue(data['success']) == 1) {
      final msg = plainText(data['message'] ?? '');
      return msg.isNotEmpty ? msg : '重置密码邮件已发送，请查收邮箱（含垃圾邮件箱）';
    }
    throw ApiException(
      _localizeAuthError(textValue(data['error'] ?? data['message'])),
    );
  }

  /// 校验从应用内网页鉴权提取的 `remix_userid`/`remix_userkey` 并补齐邮箱。
  Future<Session> verifySession(String origin, Session session) async {
    final info = await profile(origin, session);
    final resolvedEmail = session.email.trim().isNotEmpty
        ? session.email.trim()
        : textValue(info['email']).trim();
    return Session(session.userId, session.userKey, resolvedEmail);
  }

  /// 获取相似图书推荐（`/eapi/book/{id}/{hash}/similar`，免登录可用）。
  Future<List<Book>> similarBooks(
    String origin,
    Session? session,
    Book book,
  ) async {
    if (!book.downloadable) return const [];
    final r = await transport.request(
      origin,
      '/eapi/book/${Uri.encodeComponent(book.id)}/${Uri.encodeComponent(book.hash)}/similar',
      session: session,
      timeout: const Duration(seconds: 15),
    );
    final data = decode(r, requireSuccess: false);
    if (intValue(data['success']) != 1) return const [];
    final rawList = (data['books'] as List? ?? const [])
        .whereType<Map>()
        .map((m) => Book.fromJson(Map<String, dynamic>.from(m)))
        .where((b) => b.downloadable && b.ref != book.ref)
        .take(16)
        .toList();
    if (rawList.isEmpty) return const [];
    return _resolveCovers(BookPage(rawList, 1, 1), origin).books;
  }

  /// 获取同书的其他格式/版本（`/eapi/book/{id}/{hash}/formats`）。
  Future<List<Book>> bookFormats(
    String origin,
    Session? session,
    Book book,
  ) async {
    if (!book.downloadable) return const [];
    final r = await transport.request(
      origin,
      '/eapi/book/${Uri.encodeComponent(book.id)}/${Uri.encodeComponent(book.hash)}/formats',
      session: session,
      timeout: const Duration(seconds: 15),
    );
    final data = decode(r, requireSuccess: false);
    if (intValue(data['success']) != 1) return const [];
    final rawList = (data['books'] as List? ?? const [])
        .whereType<Map>()
        .map((m) {
          final map = Map<String, dynamic>.from(m);
          map.putIfAbsent('title', () => book.title);
          map.putIfAbsent('author', () => book.author);
          map.putIfAbsent('cover', () => book.cover);
          return Book.fromJson(map);
        })
        .where((b) => b.downloadable && b.ref != book.ref)
        .take(12)
        .toList();
    if (rawList.isEmpty) return const [];
    return _resolveCovers(BookPage(rawList, 1, 1), origin).books;
  }

  Future<Book> details(String origin, Session? session, Book book) async {
    if (!book.downloadable) throw const ApiException('此记录缺少图书标识，请重新搜索书名');
    try {
      return await _fetchDetails(origin, session, book);
    } catch (error) {
      // 官方分类页是 HTML，里面只有 id / termshash，缺 EAPI 需要的短 hash。
      // 这里用书名回查一次，按 id 匹配补回正确 hash 再重试。
      if (error is ApiException && _isInvalidHash(error)) {
        final fixed = await _resolveBook(origin, session, book);
        if (fixed != null) return _fetchDetails(origin, session, fixed);
      }
      rethrow;
    }
  }

  Future<Book> _fetchDetails(String origin, Session? session, Book book) async {
    try {
      // 主路径：EAPI 详情。
      final r = await transport.request(
        origin,
        '/eapi/book/${Uri.encodeComponent(book.id)}/${Uri.encodeComponent(book.hash)}',
        session: session,
      );
      final data = decode(r);
      final raw = Map<String, dynamic>.from(data['book'] as Map? ?? {});
      raw.putIfAbsent('id', () => book.id);
      raw.putIfAbsent('hash', () => book.hash);
      final detailed = Book.fromJson({...book.toJson(), ...raw});
      final resolved = _resolveCovers(
        BookPage([detailed], 1, 1),
        origin,
      ).books.first;
      // EAPI 详情里没有文字评论和作者主页，补抓详情页 HTML 填上。
      final enriched = await _enrichFromHtml(origin, session, resolved);
      return enriched;
    } on ApiException catch (error) {
      // 降级：EAPI 被封 / hash 不被认 / 匿名模式部分镜像要求登录态时，改读网页详情页。
      final fallbackHtml =
          _isApiBlocked(error.message) ||
          (session == null && !error.retryable && !_isInvalidHash(error));
      if (!fallbackHtml) rethrow;
      return _fetchDetailsViaHtml(origin, session, book);
    }
  }

  /// 从详情页 HTML 补齐文字评论和作者主页（EAPI 详情里没有这两项）。
  static String? authorLinkFromHtml(String source) {
    for (final a in html.parse(source).querySelectorAll('a[href]')) {
      final uri = Uri.tryParse(a.attributes['href']!);
      if (uri != null &&
          uri.path.startsWith('/author/') &&
          uri.path.length > 8) {
        return uri.path;
      }
    }
    return null;
  }

  static int commentCountFromHtml(String source) {
    final doc = html.parse(source);
    final tab = doc.querySelector('[z-tab="comments"]');
    final count = RegExp(r'[0-9][0-9,]*').firstMatch(tab?.text ?? '');
    if (count != null) return intValue(count[0]!.replaceAll(',', ''));
    final match = RegExp(
      r'(?:Comments|评论)\s*[:：(（]?\s*([0-9][0-9,]*)',
      caseSensitive: false,
    ).firstMatch(doc.body?.text ?? '');
    return intValue(match?[1]?.replaceAll(',', ''));
  }

  Future<Book> _enrichFromHtml(
    String origin,
    Session? session,
    Book book,
  ) async {
    try {
      final r = await transport.request(
        origin,
        '/book/${Uri.encodeComponent(book.hash)}',
        session: session,
        timeout: const Duration(seconds: 20),
      );
      final body = r.body;
      final authorLink = authorLinkFromHtml(body);
      // 文字评论条数：官方页面 Comments N。
      final commentCount = commentCountFromHtml(body);
      final reviewRe = RegExp(
        r'"reviewBody"\s*:\s*"((?:[^"\\]|\\.)*)"'
        r'[\s\S]{0,400}?"name"\s*:\s*"([^"]*)"'
        r'[\s\S]{0,400}?"ratingValue"\s*:\s*"?([\d.]+)"?'
        r'[\s\S]{0,300}?"datePublished"\s*:\s*"([^"]*)"',
      );
      final reviewList = <Map<String, dynamic>>[];
      for (final m in reviewRe.allMatches(body)) {
        var text = m.group(1) ?? '';
        text = text
            .replaceAll('&lt;', '<')
            .replaceAll('&gt;', '>')
            .replaceAll('&quot;', '"')
            .replaceAll('&#39;', "'")
            .replaceAll('&amp;', '&')
            .replaceAll(RegExp(r'<[^>]+>'), ' ')
            .replaceAll(RegExp(r'\s+'), ' ')
            .trim();
        if (text.isEmpty) continue;
        reviewList.add({
          'body': text,
          'author': m.group(2) ?? '',
          'rating': m.group(3) ?? '',
          'date': m.group(4) ?? '',
        });
        if (reviewList.length >= 30) break;
      }
      return Book.fromJson({
        ...book.toJson(),
        if (authorLink != null) 'authorProfile': authorLink,
        if (commentCount > 0) 'commentCount': commentCount,
        if (reviewList.isNotEmpty) 'reviewJson': jsonEncode(reviewList),
      });
    } catch (_) {
      return book;
    }
  }

  /// 网页详情页 `/book/<hash>`，解析里面的书卡片。
  Future<Book> _fetchDetailsViaHtml(
    String origin,
    Session? session,
    Book book,
  ) async {
    final r = await transport.request(
      origin,
      '/book/${Uri.encodeComponent(book.hash)}',
      session: session,
      timeout: const Duration(seconds: 24),
    );
    // 详情页里的作者主页链接：/author/<urlencoded 作者名>（单引号 href）。
    final authorLink = authorLinkFromHtml(r.body);
    // 页面里的 JSON-LD 汇总评分：ratingValue / ratingCount。
    final ratingMatch = RegExp(r'"ratingValue"\s*:\s*"?([\d.]+)"?')
        .firstMatch(r.body);
    final countMatch = RegExp(r'"ratingCount"\s*:\s*"?(\d+)"?')
        .firstMatch(r.body);
    final rating = double.tryParse(ratingMatch?.group(1) ?? '') ?? 0.0;
    final ratingCount = int.tryParse(countMatch?.group(1) ?? '') ?? 0;
    // 文字评论条数（Comments N）。
    final commentCount = commentCountFromHtml(r.body);
    // 解析 JSON-LD 里的文字评论：每条 review 抓正文/作者/日期/评分。
    final reviewList = <Map<String, dynamic>>[];
    final reviewRe = RegExp(
      r'"reviewBody"\s*:\s*"((?:[^"\\]|\\.)*)"'
      r'[\s\S]{0,400}?"name"\s*:\s*"([^"]*)"'
      r'[\s\S]{0,400}?"ratingValue"\s*:\s*"?([\d.]+)"?'
      r'[\s\S]{0,300}?"datePublished"\s*:\s*"([^"]*)"',
    );
    for (final m in reviewRe.allMatches(r.body)) {
      var text = m.group(1) ?? '';
      // 反转义 &lt;p&gt; 等 HTML 实体与 \n
      text = text
          .replaceAll('&lt;', '<')
          .replaceAll('&gt;', '>')
          .replaceAll('&quot;', '"')
          .replaceAll('&#39;', "'")
          .replaceAll('&amp;', '&')
          .replaceAll(RegExp(r'<[^>]+>'), ' ')
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
      if (text.isEmpty) continue;
      reviewList.add({
        'body': text,
        'author': m.group(2) ?? '',
        'rating': m.group(3) ?? '',
        'date': m.group(4) ?? '',
      });
      if (reviewList.length >= 30) break;
    }
    final reviewJson = jsonEncode(reviewList);
    final parsed = _parseBookcards(r.body);
    // 详情页里往往还有「相关推荐」的书卡，不能直接取第一张，
    // 必须按 id / hash 找回当前这本书，否则会把推荐位当成正文。
    Book? matched;
    for (final b in parsed) {
      if (b.id == book.id || b.hash == book.hash) {
        matched = b;
        break;
      }
    }
    if (matched != null) {
      return Book.fromJson({
        ...book.toJson(),
        ...matched.toJson(),
        'id': book.id.isNotEmpty ? book.id : matched.id,
        'hash': book.hash.isNotEmpty ? book.hash : matched.hash,
        if (authorLink != null) 'authorProfile': authorLink,
        'rating': rating,
        'ratingCount': ratingCount,
        'commentCount': commentCount,
        if (reviewList.isNotEmpty) 'reviewJson': reviewJson,
      });
    }
    // 没匹配上时，只有一张卡才敢用（避免再次拿错书）。
    if (parsed.length == 1) {
      final only = parsed.first;
      return Book.fromJson({
        ...book.toJson(),
        ...only.toJson(),
        if (authorLink != null) 'authorProfile': authorLink,
        'rating': rating,
        'ratingCount': ratingCount,
        'commentCount': commentCount,
        if (reviewList.isNotEmpty) 'reviewJson': reviewJson,
      });
    }
    return Book.fromJson({
      ...book.toJson(),
      if (authorLink != null) 'authorProfile': authorLink,
      'rating': rating,
      'ratingCount': ratingCount,
      'commentCount': commentCount,
      if (reviewList.isNotEmpty) 'reviewJson': reviewJson,
    });
  }

  bool _isInvalidHash(ApiException error) =>
      error.message.toLowerCase().contains('invalid hash');

  /// 用书名搜索，按 id 优先匹配回一本带正确 hash 的书。
  Future<Book?> _resolveBook(String origin, Session? session, Book book) async {
    // 优先走网页搜索：EAPI 被全线封禁，网页版结果里带 downloadPath 和正确
    // 的网页 hash，能让下载/详情兜底都拿到有效数据。
    try {
      final page = await _searchViaHtml(origin, session, book.title, 1, '', '');
      for (final candidate in page.books) {
        if (candidate.id == book.id ||
            (candidate.title == book.title &&
                (book.author.isEmpty || candidate.author == book.author))) {
          return candidate;
        }
      }
    } catch (_) {
      // 网页回查失败再退回 EAPI 搜索。
    }
    try {
      final page = await search(origin, session, book.title, 1, '', '');
      for (final candidate in page.books) {
        if (candidate.id == book.id &&
            candidate.hash.isNotEmpty &&
            candidate.hash != book.hash) {
          return candidate;
        }
      }
    } catch (_) {
      // 回查失败就让原始错误抛出去。
    }
    return null;
  }

  Future<BookPage> history(String origin, Session session, int page) async {
    final r = await transport.request(
      origin,
      '/eapi/user/book/downloaded?page=$page&limit=30',
      session: session,
    );
    return _resolveCovers(BookPage.fromJson(decode(r), page), origin);
  }

  /// `/eapi/user/book/saved` — 云端收藏列表（跨设备可见）。
  Future<BookPage> savedBooks(String origin, Session session, int page) async {
    final r = await transport.request(
      origin,
      '/eapi/user/book/saved?page=$page&limit=30',
      session: session,
    );
    return _resolveCovers(BookPage.fromJson(decode(r), page), origin);
  }

  /// `/eapi/user/book/{id}/save` — 收藏一本书。
  /// 抓一本书的评论：返回官方评论总数 + 能解析到的评论内容。
  ///
  /// 评论总数在详情页 HTML 的 `Comments N` 里（准确）；
  /// 评论正文由网页 JS 动态加载，静态 HTML 通常只嵌入少量，
  /// 因此列表可能少于总数，界面需提示去看全部。
  Future<({int total, List<Map<String, dynamic>> items})> bookComments(
    String origin,
    Session? session,
    Book book,
  ) async {
    try {
      final r = await transport.request(
        origin,
        '/book/${Uri.encodeComponent(book.hash)}',
        session: session,
        timeout: const Duration(seconds: 20),
      );
      final body = r.body;
      final total = commentCountFromHtml(body);
      final items = <Map<String, dynamic>>[];
      final reviewRe = RegExp(
        r'"reviewBody"\s*:\s*"((?:[^"\\]|\\.)*)"'
        r'[\s\S]{0,400}?"name"\s*:\s*"([^"]*)"'
        r'[\s\S]{0,400}?"ratingValue"\s*:\s*"?([\d.]+)"?'
        r'[\s\S]{0,300}?"datePublished"\s*:\s*"([^"]*)"',
      );
      for (final m in reviewRe.allMatches(body)) {
        var text = m.group(1) ?? '';
        text = text
            .replaceAll('&lt;', '<')
            .replaceAll('&gt;', '>')
            .replaceAll('&quot;', '"')
            .replaceAll('&#39;', "'")
            .replaceAll('&amp;', '&')
            .replaceAll(RegExp(r'<[^>]+>'), ' ')
            .replaceAll(RegExp(r'\s+'), ' ')
            .trim();
        if (text.isEmpty) continue;
        items.add({
          'body': text,
          'author': m.group(2) ?? '',
          'rating': m.group(3) ?? '',
          'date': m.group(4) ?? '',
        });
        if (items.length >= 30) break;
      }
      return (total: total, items: items);
    } catch (_) {
      return (total: 0, items: const <Map<String, dynamic>>[]);
    }
  }

  /// 作者页：`/author/<urlencoded 作者名>`，解析页面里的书籍卡片。
  Future<List<Book>> authorBooks(
    String origin,
    Session? session,
    String authorProfile,
  ) async {
    final path = authorProfile.startsWith('/')
        ? authorProfile
        : '/author/${Uri.encodeComponent(authorProfile)}';
    final r = await transport.request(
      origin,
      path,
      session: session,
      timeout: const Duration(seconds: 24),
    );
    return _resolveCovers(
      BookPage(_parseBookcards(r.body), 1, 1),
      origin,
    ).books;
  }

  void _checkWriteResponse(NetResponse response, String action) {
    if (response.status >= 400) {
      throw ApiException('$action失败（${response.status}）');
    }
    final trimmed = response.body.trimLeft();
    if (!trimmed.startsWith('{')) return;
    dynamic decoded;
    try {
      decoded = jsonDecode(trimmed);
    } catch (_) {
      return;
    }
    if (decoded is! Map) return;
    if (decoded.containsKey('success') && intValue(decoded['success']) != 1) {
      decode(response);
      return;
    }
    final err = plainText(decoded['error']);
    if (err.isNotEmpty) {
      throw ApiException('$action失败：$err');
    }
  }

  /// 给书籍投票评分（zlib 官方的评价方式）。
  ///
  /// `PUT /papi/user/book/{id}/vote`，body 为 score（+1 推荐 / -1 不推荐）。
  Future<void> voteBook(
    String origin,
    Session session,
    String bookId,
    int score,
  ) async {
    final response = await transport.request(
      origin,
      '/papi/user/book/${Uri.encodeComponent(bookId)}/vote',
      method: 'PUT',
      form: {'score': '$score'},
      session: session,
    );
    _checkWriteResponse(response, '评价提交');
  }

  Future<void> saveBook(String origin, Session session, String bookId) async {
    final r = await transport.request(
      origin,
      '/eapi/user/book/${Uri.encodeComponent(bookId)}/save',
      session: session,
    );
    decode(r);
  }

  /// `/eapi/user/book/{id}/unsave` — 取消收藏。
  Future<void> unsaveBook(String origin, Session session, String bookId) async {
    final r = await transport.request(
      origin,
      '/eapi/user/book/${Uri.encodeComponent(bookId)}/unsave',
      session: session,
    );
    decode(r);
  }

  Future<Map<String, dynamic>> profile(String origin, Session session) async {
    final r = await transport.request(
      origin,
      '/eapi/user/profile',
      session: session,
    );
    return Map<String, dynamic>.from(decode(r)['user'] as Map? ?? {});
  }

  /// 提取 Z-Library 官方「在线阅读器」地址（`reader.<线路>/read/...`）。
  ///
  /// 走官方在线试读通道，不经过 `/dl/` 下载通道，**不消耗每日下载额度**，未登录也可试读。
  /// 经实测，LITERA Reader 的 `/api/auth/get-credentials` 强依赖 URL 中的
  /// `file_access_token` 参数；缺失该参数会直接返回 HTTP 422 权限受限错误。
  /// 因此严格优先取带 `file_access_token` 的 EAPI 链接，并在遇到网页长 hash 时自动回查 EAPI 短 hash。
  Future<String?> readUrl(String origin, Session? session, Book book) async {
    final base = Uri.parse(origin);
    String? normalizeReaderUrl(String raw) {
      final cleaned = raw.trim().replaceAll(r'\/', '/').replaceAll('&amp;', '&');
      if (cleaned.isEmpty) return null;
      try {
        var uri = base.resolve(cleaned);
        if (uri.scheme == 'http') uri = uri.replace(scheme: 'https');
        if (uri.scheme != 'https' || uri.host.isEmpty || uri.userInfo.isNotEmpty) {
          return null;
        }
        if (!uri.path.contains('/read/')) return null;
        return uri.toString();
      } catch (_) {
        return null;
      }
    }

    bool hasAccessToken(String url) {
      final params = Uri.tryParse(url)?.queryParameters;
      if (params == null || params.isEmpty) return false;
      final fat = (params['file_access_token'] ?? '').trim();
      final tok = (params['token'] ?? '').trim();
      return fat.isNotEmpty || tok.isNotEmpty;
    }

    String? bestWithQuery;
    String? fallbackBare;
    ApiException? retryableError;

    String? recordCandidate(String? url) {
      if (url == null) return null;
      if (hasAccessToken(url)) return url;
      if (url.contains('?')) {
        bestWithQuery ??= url;
      } else {
        fallbackBare ??= url;
      }
      return null;
    }

    Future<String?> fetchEapiReadUrl(Book target) async {
      if (!target.downloadable) return null;
      final r = await transport.request(
        origin,
        '/eapi/book/${Uri.encodeComponent(target.id)}/${Uri.encodeComponent(target.hash)}',
        session: session,
        timeout: const Duration(seconds: 15),
      );
      final data = decode(r, requireSuccess: false);
      final b = data['book'] is Map ? data['book'] as Map : data;
      for (final key in ['readOnlineUrl', 'onlineReaderUrl', 'read_online_url']) {
        final url = normalizeReaderUrl(textValue(b[key]));
        final hit = recordCandidate(url);
        if (hit != null) return hit;
      }
      return null;
    }

    String? extractFromHtml(String body) {
      for (final pattern in [
        RegExp(r'href="(https?://reader\.[^"]+/read/[^"]+)"'),
        RegExp(r'href="([^"]+/read/[^"]+)"'),
        RegExp(r'"readOnlineUrl"\s*:\s*"([^"]+)"'),
        RegExp(r'"onlineReaderUrl"\s*:\s*"([^"]+)"'),
      ]) {
        for (final match in pattern.allMatches(body)) {
          final url = normalizeReaderUrl(match.group(1) ?? '');
          final hit = recordCandidate(url);
          if (hit != null) return hit;
        }
      }
      return null;
    }

    // 1. 优先从 EAPI 获取带 file_access_token 的完整阅读器链接（不受网页 Cloudflare 503 影响）。
    try {
      final hit = await fetchEapiReadUrl(book);
      if (hit != null) return hit;
    } on ApiException catch (e) {
      if (e.retryable) retryableError ??= e;
    } catch (_) {}

    // 2. 若当前书的 hash 来自网页分类卡（长 hash），通过 EAPI 搜索按 id 回查正确短 hash 再试。
    if (book.title.trim().isNotEmpty) {
      try {
        final page = await search(origin, session, book.title, 1, '', '');
        Book? matched;
        for (final candidate in page.books) {
          if (book.id.isNotEmpty &&
              candidate.id == book.id &&
              candidate.hash.isNotEmpty &&
              candidate.hash != book.hash) {
            matched = candidate;
            break;
          }
        }
        if (matched != null) {
          final hit = await fetchEapiReadUrl(matched);
          if (hit != null) return hit;
        }
      } on ApiException catch (e) {
        if (e.retryable) retryableError ??= e;
      } catch (_) {}
    }

    // 3. 兜底解析网页详情页中的在线阅读入口（仍优先带 file_access_token 的链接）。
    final paths = <String>[
      if (book.id.isNotEmpty && book.hash.isNotEmpty)
        '/book/${Uri.encodeComponent(book.id)}/${Uri.encodeComponent(book.hash)}',
      if (book.hash.isNotEmpty) '/book/${Uri.encodeComponent(book.hash)}',
    ];
    for (final path in paths) {
      try {
        final r = await transport.request(
          origin,
          path,
          session: session,
          timeout: const Duration(seconds: 20),
        );
        final hit = extractFromHtml(r.body);
        if (hit != null) return hit;
      } on ApiException catch (e) {
        if (e.retryable) retryableError ??= e;
      } catch (_) {}
    }

    final best = bestWithQuery ?? fallbackBare;
    if (best != null) return best;
    if (retryableError != null) throw retryableError;
    return null;
  }

  Future<String> fileUrl(String origin, Session session, Book book) async {
    if (!book.downloadable) throw const ApiException('此记录缺少下载标识，请重新搜索');
    try {
      // 主路径：EAPI 换取下载链接。
      return await _fetchFileUrl(origin, session, book);
    } catch (error) {
      // EAPI 被封或 hash 不被认时，退到网页卡片里的直链（/dl/xxx）。
      final blocked = error is ApiException && _isApiBlocked(error.message);
      if (blocked) {
        final direct = book.downloadPath.trim();
        if (direct.isNotEmpty) {
          return direct.startsWith('http') ? direct : '$origin$direct';
        }
        // 兜底直链也没有：用网页详情页补全 downloadPath 后再取。
        final fixed = await _fetchDetailsViaHtml(origin, session, book);
        final path2 = fixed.downloadPath.trim();
        if (path2.isNotEmpty) {
          return path2.startsWith('http') ? path2 : '$origin$path2';
        }
      }
      if (error is ApiException && _isInvalidHash(error)) {
        final fixed = await _resolveBook(origin, session, book);
        if (fixed != null) {
          // 回查回来优先用网页直链；没有再退回 EAPI（可能 hash 已补正）。
          final dp = fixed.downloadPath.trim();
          if (dp.isNotEmpty) {
            return dp.startsWith('http') ? dp : '$origin$dp';
          }
          return _fetchFileUrl(origin, session, fixed);
        }
      }
      rethrow;
    }
  }

  Future<String> _fetchFileUrl(
    String origin,
    Session session,
    Book book,
  ) async {
    final r = await transport.request(
      origin,
      '/eapi/book/${Uri.encodeComponent(book.id)}/${Uri.encodeComponent(book.hash)}/file',
      session: session,
    );
    final data = decode(r);
    final file = data['file'] is Map ? data['file'] as Map : {};
    final raw = textValue(
      file['downloadLink'] ??
          data['downloadLink'] ??
          data['url'] ??
          data['link'],
    );
    if (raw.isEmpty) throw const ApiException('服务器没有返回下载地址，请稍后重试');
    final uri = Uri.parse(origin).resolve(raw);
    if (uri.scheme != 'https' || uri.host.isEmpty || uri.userInfo.isNotEmpty) {
      throw const ApiException('下载地址不是有效的安全链接');
    }
    return uri.toString();
  }

  /// `/eapi/user/book/{id}/delete` — 从账户的下载历史中移除一条记录。
  /// 只删云端的下载历史，不影响已经下载到本地的文件。
  Future<void> deleteDownloaded(
    String origin,
    Session session,
    String bookId,
  ) async {
    final r = await transport.request(
      origin,
      '/eapi/user/book/${Uri.encodeComponent(bookId)}/delete',
      session: session,
    );
    if (r.body.trim().isEmpty) return;
    final data = decode(r, requireSuccess: false);
    if (intValue(data['success']) == 1) return;
    final error = textValue(data['error'] ?? data['message']);
    if (error.isEmpty) return;
    final low = error.toLowerCase();
    if (low.contains('not authorized') ||
        low.contains('not logged') ||
        low.contains('unauthorized')) {
      throw const ApiException('登录已过期，请重新登录', needsLogin: true);
    }
    throw ApiException(
      error.length > 180 ? '${error.substring(0, 180)}…' : error,
    );
  }

  Map<String, String> downloadHeaders(String origin, Session session) => {
    'User-Agent': HttpTransport.userAgent,
    'Cookie': {
      ...transport.cookies(origin),
      'remix_userid': session.userId,
      'remix_userkey': session.userKey,
    }.entries.map((e) => '${e.key}=${e.value}').join('; '),
    'remix-userid': session.userId,
    'remix-userkey': session.userKey,
  };

  static String? _attr(String attrs, String name) =>
      RegExp('$name="([^"]*)"').firstMatch(attrs)?.group(1);

  static String _slot(String inner, String name) {
    final raw =
        RegExp(
          '<div slot="$name"[^>]*>(.*?)</div>',
          dotAll: true,
        ).firstMatch(inner)?.group(1) ??
        '';
    return plainText(raw);
  }

  /// `/category/{id}?page=N` — 官方分类书单。
  ///
  /// 分类页是服务端渲染的 HTML，书卡是 `<z-bookcard>` 自定义元素，
  /// 属性与插槽里带着完整元数据，所以能解析出和搜索接口一样的 Book。
  /// 线路没提供按分类过滤的接口（`categories[]` 实测无效）。
  Future<BookPage> search(
    String origin,
    Session? session,
    String query,
    int page,
    String format,
    String language, {
    int? yearFrom,
  }) => _searchCore(
    origin,
    session,
    query,
    page,
    format,
    language,
    yearFrom: yearFrom,
  );

  /// 带完整筛选条件（年份上限、排序方式）的搜索；未指定扩展筛选时委托给 [search]。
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
  }) {
    if (yearTo == null && order.isEmpty) {
      return search(
        origin,
        session,
        query,
        page,
        format,
        language,
        yearFrom: yearFrom,
      );
    }
    return _searchCore(
      origin,
      session,
      query,
      page,
      format,
      language,
      yearFrom: yearFrom,
      yearTo: yearTo,
      order: order,
    );
  }

  Future<BookPage> _searchCore(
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
    final form = {'message': query, 'page': '$page', 'limit': '30'};
    if (format.isNotEmpty) form['extensions[]'] = format.toLowerCase();
    if (language.isNotEmpty) form['languages[]'] = language;
    if (yearFrom != null) form['yearFrom'] = '$yearFrom';
    if (yearTo != null) form['yearTo'] = '$yearTo';
    if (order.isNotEmpty) form['order'] = order;
    try {
      final r = await transport.request(
        origin,
        '/eapi/book/search',
        method: 'POST',
        form: form,
        session: session,
      );
      return _resolveCovers(BookPage.fromJson(decode(r), page), origin);
    } on ApiException catch (error) {
      // 线路把 EAPI 封了（400 Access denied）时，降级走网页搜索页。
      if (!_isApiBlocked(error.message)) rethrow;
      return _searchViaHtml(
        origin,
        session,
        query,
        page,
        format,
        language,
        yearFrom: yearFrom,
        yearTo: yearTo,
        order: order,
      );
    }
  }

  /// 判断错误是不是「EAPI 被线路封禁」这类，需要降级到 HTML。
  bool _isApiBlocked(String message) {
    final text = message.toLowerCase();
    return text.contains('access denied') ||
        text.contains('invalid hash') ||
        text.contains('429') ||
        text.contains('502') ||
        text.contains('503') ||
        text.contains('504') ||
        text.contains('521') ||
        text.contains('522') ||
        text.contains('too many requests') ||
        text.contains('rate limit') ||
        text.contains('requested page not found') ||
        text.contains('requested book not found') ||
        text.contains('403') ||
        text.contains('404');
  }

  /// 网页搜索页 `/s/<关键词>?page=N`，EAPI 不可用时的兜底。
  Future<BookPage> _searchViaHtml(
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
    final params = <String>['page=$page'];
    if (format.isNotEmpty) params.add('extensions[]=${format.toLowerCase()}');
    if (language.isNotEmpty) params.add('languages[]=$language');
    if (yearFrom != null) params.add('yearFrom=$yearFrom');
    if (yearTo != null) params.add('yearTo=$yearTo');
    if (order.isNotEmpty) {
      params.add('order=${Uri.encodeQueryComponent(order)}');
    }
    final path = '/s/${Uri.encodeComponent(query)}?${params.join('&')}';
    final r = await transport.request(
      origin,
      path,
      session: session,
      timeout: const Duration(seconds: 24),
    );
    final books = _parseBookcards(r.body);
    var hasNext = false;
    for (final m in RegExp(r'/s/[^"?]+\?[^"]*page=(\d+)').allMatches(r.body)) {
      final v = int.tryParse(m.group(1) ?? '') ?? 0;
      if (v > page) {
        hasNext = true;
        break;
      }
    }
    return _resolveCovers(
      BookPage(books, page, hasNext ? page + 1 : page),
      origin,
    );
  }

  /// 分类页是服务端渲染的 HTML，书卡是 `<z-bookcard>` 自定义元素，
  /// 属性与插槽里带着完整元数据，所以能解析出和搜索接口一样的 Book。
  /// 线路没提供按分类过滤的接口（`categories[]` 实测无效）。
  Future<BookPage> categoryBooks(
    String origin,
    int categoryId,
    int page,
  ) async {
    final response = await transport.request(
      origin,
      '/category/$categoryId?page=$page',
      timeout: const Duration(seconds: 24),
    );
    final books = _parseBookcards(response.body);
    if (books.isEmpty) {
      throw const ApiException('这个分类暂时读不出书单，请稍后重试', retryable: true);
    }
    // 页面上只要出现比当前更大的页码链接，就说明还有下一页。
    // 不用数总页数，线路的分页控件经常只列相邻几页。
    var hasNext = false;
    for (final match in RegExp(
      r'/category/\d+\?page=(\d+)',
    ).allMatches(response.body)) {
      final value = int.tryParse(match.group(1) ?? '') ?? 0;
      if (value > page) {
        hasNext = true;
        break;
      }
    }
    return _resolveCovers(
      BookPage(books, page, hasNext ? page + 1 : page),
      origin,
    );
  }

  /// `/categories` — 官方分类清单。
  Future<List<ZlibCategory>> categories(String origin) async {
    final response = await transport.request(
      origin,
      '/categories',
      timeout: const Duration(seconds: 24),
    );
    final result = <ZlibCategory>[];
    final seen = <int>{};
    for (final match in RegExp(
      r'href="/category/(\d+)/([^"]+)"',
    ).allMatches(response.body)) {
      final id = int.tryParse(match.group(1) ?? '') ?? 0;
      if (id == 0 || !seen.add(id)) continue;
      result.add(ZlibCategory(id, Uri.decodeComponent(match.group(2) ?? '')));
    }
    if (result.isEmpty) {
      throw const ApiException('分类清单暂时读取不到，请稍后重试', retryable: true);
    }
    return result;
  }

  /// 我收藏的书单（`/booklists/favorite`，需要登录）。
  Future<BooklistPage> favoriteBooklists(String origin, Session session) =>
      _parseBooklistPage(origin, session, '/booklists/favorite');

  /// 我的书单（`/booklists/my`，需要登录）。
  Future<BooklistPage> myBooklists(String origin, Session session) =>
      _parseBooklistPage(origin, session, '/booklists/my');

  /// Find the newest xlib snapshot in the signed-in user's own lists.
  Future<Booklist?> latestRouteBackup(String origin, Session session) async {
    var page = 1;
    Booklist? latest;
    final visited = <int>{};
    while (visited.add(page)) {
      final response = await transport.request(
        origin,
        '/booklists/my?page=$page',
        session: session,
      );
      if (response.status != 200) throw const ApiException('无法读取账号中的线路备份');
      final doc = html.parse(response.body);
      for (final node in doc.querySelectorAll('z-booklist[topic]')) {
        final title = node.attributes['topic']!;
        if (!title.startsWith(routeBackupPrefix) ||
            int.tryParse(title.substring(routeBackupPrefix.length)) == null)
          continue;
        if (latest == null || title.compareTo(latest.title) > 0) {
          latest = Booklist(
            id: node.attributes['id'] ?? '',
            title: title,
            description: node.attributes['description'] ?? '',
          );
        }
      }
      final pages = <int>[];
      for (final link in doc.querySelectorAll('a[href]')) {
        final uri = response.uri.resolve(link.attributes['href']!);
        final next = int.tryParse(uri.queryParameters['page'] ?? '');
        if (uri.path == '/booklists/my' && next != null && next > page)
          pages.add(next);
      }
      if (pages.isEmpty) break;
      pages.sort();
      page = pages.first;
    }
    return latest;
  }

  /// 请求书单页并解析 `<z-booklist>` 卡片。
  Future<BooklistPage> _parseBooklistPage(
    String origin,
    Session session,
    String path,
  ) async {
    final response = await transport.request(
      origin,
      path,
      session: session,
      timeout: const Duration(seconds: 20),
    );
    final lists = <Booklist>[];
    final seen = <String>{};
    for (final match in RegExp(
      r'<z-booklist([^>]*)>([\s\S]*?)</z-booklist>',
      dotAll: true,
    ).allMatches(response.body)) {
      final attrs = match.group(1) ?? '';
      final inner = match.group(2) ?? '';
      final id = _attr(attrs, 'id') ?? '';
      final rawTopic = _attr(attrs, 'topic') ?? '';
      final href = _attr(attrs, 'href') ?? '';
      if (href.contains(r'${')) continue;
      final topic = _cleanTemplate(rawTopic);
      if (id.isEmpty || topic.isEmpty) continue;
      if (!seen.add(id)) continue;
      final desc = _cleanTemplate(_attr(attrs, 'description') ?? '')
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
      final qty = int.tryParse(_attr(attrs, 'quantity') ?? '') ?? 0;
      final isFav = RegExp(r'\bfavorite\b').hasMatch(attrs);
      final author = _cleanTemplate(_attr(attrs, 'author') ?? '');
      final authorProfile = _attr(attrs, 'authorProfile') ?? '';
      final views = _attr(attrs, 'views') ?? '';
      final comments = int.tryParse(_attr(attrs, 'comments') ?? '') ?? 0;
      final covers = RegExp(r'<img[^>]*data-src="([^"]+)"')
          .allMatches(inner)
          .map((m) => m.group(1)!)
          .where((u) => u.isNotEmpty)
          .take(16)
          .toList();
      lists.add(
        Booklist(
          id: id,
          title: topic,
          href: href,
          description: desc,
          quantity: qty,
          isFavorite: isFav,
          author: author,
          authorProfile: authorProfile,
          views: views,
          covers: covers,
          comments: comments,
        ),
      );
    }
    return BooklistPage(lists, 1, 1);
  }

  /// 收藏 / 取消收藏书单（`/papi/booklist/{id}/favorite/{add|remove}`）。
  Future<void> favoriteBooklist(
    String origin,
    Session session,
    String listId, {
    required bool favorite,
  }) async {
    final response = await transport.request(
      origin,
      '/papi/booklist/${Uri.encodeComponent(listId)}/favorite/${favorite ? 'add' : 'remove'}',
      method: favorite ? 'POST' : 'DELETE',
      session: session,
      timeout: const Duration(seconds: 20),
    );
    _checkWriteResponse(response, '收藏操作');
  }

  /// 把书加入已有书单（`/papi/booklist/{listId}/add-book/{bookId}`）。
  Future<void> addBookToBooklist(
    String origin,
    Session session,
    String bookId,
    String listId,
  ) async {
    final response = await transport.request(
      origin,
      '/papi/booklist/${Uri.encodeComponent(listId)}/add-book/${Uri.encodeComponent(bookId)}',
      session: session,
      timeout: const Duration(seconds: 20),
    );
    _checkWriteResponse(response, '加入书单');
  }

  /// 删除书单（`/papi/booklist/{listId}/delete`）。
  Future<void> deleteBooklist(
    String origin,
    Session session,
    String listId,
  ) async {
    final response = await transport.request(
      origin,
      '/papi/booklist/${Uri.encodeComponent(listId)}/delete',
      session: session,
      timeout: const Duration(seconds: 20),
    );
    _checkWriteResponse(response, '删除书单');
  }

  /// 创建书单（`/papi/booklist/create`，需要登录）。
  Future<void> createBooklist(
    String origin,
    Session session, {
    required String title,
    String description = '',
    bool isPrivate = false,
  }) async {
    final response = await transport.request(
      origin,
      '/papi/booklist/create',
      method: 'POST',
      json: {
        'title': title,
        'description': description,
        'color': '0',
        'private': isPrivate ? '1' : '0',
      },
      session: session,
      timeout: const Duration(seconds: 20),
    );
    dynamic data;
    try {
      data = jsonDecode(response.body);
    } catch (_) {
      throw const ApiException('创建书单失败：服务器返回数据格式异常', retryable: true);
    }
    // 官网成功时返回 {"readlist": {...}}，并没有 success 字段。
    final ok =
        response.status < 400 &&
        data is Map &&
        (data['readlist'] != null || data['success'] == 1);
    if (!ok) {
      throw ApiException(
        '创建书单失败：${(data is Map ? data['error'] : null) ?? '未知错误'}',
      );
    }
  }

  /// 清掉 JS 模板占位符（`${...}`），避免把模板当成真实数据。
  String _cleanTemplate(String value) =>
      value.replaceAll(RegExp(r'\$\{[^}]*\}'), '').trim();

  /// 把页面里的 `<z-bookcard>` 卡片解析成书籍列表（分类页和书单详情共用）。
  List<Book> _parseBookcards(String html) {
    final books = <Book>[];
    for (final card in RegExp(
      r'<z-bookcard([^>]*)>(.*?)</z-bookcard>',
      dotAll: true,
    ).allMatches(html)) {
      final attrs = card.group(1) ?? '';
      final inner = card.group(2) ?? '';
      final href = _attr(attrs, 'href') ?? '';
      final hash = RegExp(r'^/book/([^/]+)/').firstMatch(href)?.group(1) ?? '';
      final id = _attr(attrs, 'id') ?? '';
      if (hash.isEmpty || id.isEmpty) continue;
      var cover =
          RegExp(r'data-src="([^"]+)"').firstMatch(inner)?.group(1) ?? '';
      if (cover.startsWith('http://')) {
        cover = cover.replaceFirst('http://', 'https://');
      }
      books.add(
        Book.fromJson({
          'id': id,
          'hash': hash,
          'title': _slot(inner, 'title'),
          'author': _slot(inner, 'author'),
          'cover': cover,
          'downloadPath': _attr(attrs, 'download') ?? '',
          'extension': _attr(attrs, 'extension') ?? '',
          'filesizeString': _attr(attrs, 'filesize') ?? '',
          'year': _attr(attrs, 'year') ?? '',
          'language': _attr(attrs, 'language') ?? '',
          'publisher': _attr(attrs, 'publisher') ?? '',
          'isbn': _attr(attrs, 'isbn') ?? '',
        }),
      );
    }
    return books;
  }

  /// 社区书单列表 / 搜索（需要登录）。
  ///
  /// 新版 Z-Library 的 `/booklists` 页面由前端脚本请求
  /// `/papi/booklist/get-page/{page}` 取数据（HTML 里已经没有书单卡片），
  /// 这里优先调用这个 JSON 接口；旧线路若仍输出 HTML 卡片，
  /// 则退回解析 `<z-booklist>` / 链接卡片的逻辑。
  Future<BooklistPage> booklists(
    String origin,
    Session session,
    int page, {
    String query = '',
    String type = 'popular',
    String languages = '',
  }) async {
    final q = query.trim();
    final params = <String>[
      'access=public',
      'order=${Uri.encodeQueryComponent(type.isEmpty ? 'popular' : type)}',
      'searchQuery=${Uri.encodeQueryComponent(q)}',
      'color=all',
    ];
    if (languages.isNotEmpty) {
      for (final lang in languages.split(',')) {
        final value = lang.trim();
        if (value.isNotEmpty) {
          params.add('languages%5B%5D=${Uri.encodeQueryComponent(value)}');
        }
      }
    }
    String? serverNote;
    try {
      final r = await transport.request(
        origin,
        '/papi/booklist/get-page/$page?${params.join('&')}',
        session: session,
        timeout: const Duration(seconds: 24),
      );
      final decoded = jsonDecode(r.body);
      if (decoded is Map) {
        final data = Map<String, dynamic>.from(decoded);
        final note = plainText(data['error']);
        if (intValue(data['success']) == 1) {
          final lists = <Booklist>[];
          final readlists = data['readlists'];
          if (readlists is List) {
            for (final raw in readlists.whereType<Map>()) {
              final b = Map<String, dynamic>.from(raw);
              final id = textValue(b['id']);
              if (id.isEmpty) continue;
              final covers = <String>[];
              final books = b['books'];
              if (books is List) {
                for (final book in books.whereType<Map>()) {
                  final cover = textValue(book['coverUrl']);
                  if (cover.isNotEmpty) covers.add(cover);
                  if (covers.length >= 16) break;
                }
              }
              var title = _cleanTemplate(textValue(b['title'])).trim();
              if (title.isEmpty) title = '[未命名书单]';
              lists.add(
                Booklist(
                  id: id,
                  title: title,
                  href: textValue(b['href']),
                  description: _cleanTemplate(textValue(b['description']))
                      .trim(),
                  quantity: int.tryParse(textValue(b['quantity'])) ?? 0,
                  isFavorite: b['isFavorite'] == true,
                  author: _cleanTemplate(textValue(b['author'])),
                  authorProfile: textValue(b['authorProfile']),
                  views: textValue(b['views']),
                  comments: int.tryParse(textValue(b['comments'])) ?? 0,
                  covers: covers,
                ),
              );
            }
          }
          if (lists.isNotEmpty || note.isEmpty) {
            return BooklistPage(
              lists,
              page,
              data['nextPage'] == true ? page + 1 : page,
            );
          }
          serverNote = note;
        } else {
          serverNote = note;
        }
      }
    } catch (_) {
      // 线路可能仍返回 HTML（旧版本）或网络异常，下面走 HTML 兼容解析。
    }

    // 旧版页面：解析 `<z-booklist>` 组件或普通书单链接卡片。
    try {
      final fallbackParams = <String>[
        'page=$page',
        'searchQuery=${Uri.encodeQueryComponent(q)}',
        if (type.isNotEmpty) 'order=${Uri.encodeQueryComponent(type)}',
        for (final lang in languages.split(','))
          if (lang.trim().isNotEmpty)
            'languages%5B%5D=${Uri.encodeQueryComponent(lang.trim())}',
      ];
      final response = await transport.request(
        origin,
        '/booklists?${fallbackParams.join('&')}',
        session: session,
        timeout: const Duration(seconds: 24),
      );
      final parsed = _parseBooklistsHtml(response, page);
      if (parsed.lists.isNotEmpty) return parsed;
    } catch (_) {
      // 兜底也失败时，用前面记下的服务端提示报错。
    }

    if (serverNote != null && serverNote.isNotEmpty) {
      final low = serverNote.toLowerCase();
      if (low.contains('temporary unavailable')) {
        throw const ApiException('官方书单服务暂时不可用，请稍后再试', retryable: true);
      }
      if (low.contains('search query is incorrect')) {
        throw const ApiException('搜索关键词不正确，请换个词再试', retryable: true);
      }
      throw ApiException('书单加载失败：$serverNote', retryable: true);
    }
    throw const ApiException('暂时没有找到书单，请稍后重试', retryable: true);
  }

  /// 解析旧版书单页 HTML（`<z-booklist>` 卡片或普通书单链接卡片）。
  BooklistPage _parseBooklistsHtml(NetResponse response, int page) {
    final lists = <Booklist>[];
    final seen = <String>{};
    final doc = html.parse(response.body);
    // Older pages render custom <z-booklist> elements. The newer public page
    // renders ordinary cards/links, so support both the component and links.
    for (final node in doc.querySelectorAll('z-booklist[topic]')) {
      final attrs = node.attributes;
      final id = attrs['id'] ?? '';
      final title = _cleanTemplate(attrs['topic'] ?? '').trim();
      if (id.isEmpty || title.isEmpty || !seen.add(id)) continue;
      final href = attrs['href'] ?? '/booklist/$id';
      final covers = node
          .querySelectorAll('img')
          .map((e) => e.attributes['data-src'] ?? e.attributes['src'] ?? '')
          .where((e) => e.isNotEmpty)
          .take(16)
          .toList();
      lists.add(
        Booklist(
          id: id,
          title: title,
          href: href,
          description: _cleanTemplate(attrs['description'] ?? '').trim(),
          quantity: int.tryParse(attrs['quantity'] ?? '') ?? 0,
          isFavorite: attrs.containsKey('favorite'),
          author: _cleanTemplate(attrs['author'] ?? ''),
          authorProfile: attrs['authorprofile'] ?? '',
          views: attrs['views'] ?? '',
          comments: int.tryParse(attrs['comments'] ?? '') ?? 0,
          covers: covers,
        ),
      );
    }
    if (lists.isEmpty) {
      for (final link in doc.querySelectorAll('a[href]')) {
        final rawHref = link.attributes['href'] ?? '';
        final uri = response.uri.resolve(rawHref);
        final segments = uri.pathSegments;
        if (segments.length < 2 ||
            segments.first != 'booklist' ||
            const {'my', 'favorite', 'create'}.contains(segments[1]))
          continue;
        final id = segments[1];
        final title = link.text.replaceAll(RegExp(r'\s+'), ' ').trim();
        if (title.isEmpty || title.length > 180 || !seen.add(id)) continue;
        // Card data is usually attached to a nearby wrapper; walk a few levels
        // so minor layout changes do not invalidate the list parser again.
        var card = link;
        for (var i = 0; i < 4; i++) {
          if (card.parent == null) break;
          card = card.parent!;
          if (card.querySelectorAll('a[href*="/booklist/"]').length > 1) break;
        }
        final covers = card
            .querySelectorAll('img')
            .map((e) => e.attributes['data-src'] ?? e.attributes['src'] ?? '')
            .where((e) => e.startsWith('http'))
            .take(16)
            .toList();
        final text = card.text.replaceAll(RegExp(r'\s+'), ' ').trim();
        final qtyMatch = RegExp(
          r'(\d+)\s*(?:本书|books?)',
          caseSensitive: false,
        ).firstMatch(text);
        lists.add(
          Booklist(
            id: id,
            title: title,
            href: uri.path + (uri.hasQuery ? '?${uri.query}' : ''),
            description: text == title
                ? ''
                : text.replaceFirst(title, '').trim(),
            quantity: int.tryParse(qtyMatch?.group(1) ?? '') ?? 0,
            covers: covers,
          ),
        );
      }
    }
    if (lists.isEmpty) {
      final pageText = (doc.body?.text ?? '')
          .replaceAll(RegExp(r'\s+'), ' ')
          .replaceAll(RegExp(r'[\w.+-]+@[\w.-]+\.\w+'), '[account]')
          .trim();
      debugPrint(
        'Booklist response summary: status=${response.status}; '
        'title=${doc.querySelector('title')?.text.trim()}; '
        'body=${pageText.substring(0, pageText.length > 1200 ? 1200 : pageText.length)}',
      );
      throw const ApiException('暂时没有找到书单，请稍后重试', retryable: true);
    }
    var hasNext = false;
    for (final match in RegExp(
      r'/booklists?\?page=(\d+)',
    ).allMatches(response.body)) {
      final value = int.tryParse(match.group(1) ?? '') ?? 0;
      if (value > page) {
        hasNext = true;
        break;
      }
    }
    return BooklistPage(lists, page, hasNext ? page + 1 : page);
  }

  /// `/booklist/{id}/{hash}/...?page=N` — 某个书单里的书。
  Future<BookPage> booklistBooks(
    String origin,
    Session session,
    String href,
    int page,
  ) async {
    final uri = Uri.parse(href);
    final path = uri
        .replace(queryParameters: {...uri.queryParameters, 'page': '$page'})
        .toString();
    final response = await transport.request(
      origin,
      path,
      session: session,
      timeout: const Duration(seconds: 24),
    );
    final books = _parseBookcards(response.body);
    if (books.isEmpty && page == 1) {
      throw const ApiException('这个书单暂时读不出书，请稍后重试', retryable: true);
    }
    var hasNext = false;
    final doc = html.parse(response.body);
    for (final link in doc.querySelectorAll('a[href]')) {
      final target = Uri.tryParse(link.attributes['href'] ?? '');
      if (target == null) continue;
      final resolved = uri.resolveUri(target);
      if (resolved.path != uri.path) continue;
      final value = int.tryParse(target.queryParameters['page'] ?? '') ?? 0;
      if (value > page) {
        hasNext = true;
        break;
      }
    }
    return _resolveCovers(
      BookPage(books, page, hasNext ? page + 1 : page),
      origin,
    );
  }
}
