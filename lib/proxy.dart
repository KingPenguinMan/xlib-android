import 'dart:io';

/// 规范化代理地址（支持 `127.0.0.1:7890` / `http://10.0.2.2:7890`）。
/// 不合法或为空返回 null。
String? normalizeProxySpec(String input) {
  final raw = input.trim();
  if (raw.isEmpty) return null;
  final withScheme = raw.contains('://') ? raw : 'http://$raw';
  final uri = Uri.tryParse(withScheme);
  if (uri == null ||
      (uri.scheme != 'http' && uri.scheme != 'https') ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      uri.hasQuery ||
      uri.hasFragment ||
      (uri.path.isNotEmpty && uri.path != '/') ||
      !uri.hasPort ||
      uri.port < 1 ||
      uri.port > 65535) {
    return null;
  }
  final host = uri.host.contains(':') ? '[${uri.host}]' : uri.host;
  return '$host:${uri.port}';
}

/// 全局 HttpOverrides：让 Dart 侧所有 HttpClient（含路由请求、封面图、试读、更新下载）
/// 自动遵循 Android 系统代理或用户在 App 内配置的自定义代理。
class AppHttpOverrides extends HttpOverrides {
  static String activeProxy = '';
  static bool forceDirect = false;

  static void apply(HttpClient client) {
    if (forceDirect) {
      client.findProxy = (_) => 'DIRECT';
    } else if (activeProxy.isNotEmpty) {
      final proxy = activeProxy;
      client.findProxy = (_) => 'PROXY $proxy; DIRECT';
    } else {
      client.findProxy = HttpClient.findProxyFromEnvironment;
    }
  }

  @override
  HttpClient createHttpClient(SecurityContext? context) {
    final client = super.createHttpClient(context);
    apply(client);
    return client;
  }
}
