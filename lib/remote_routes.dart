import 'dart:convert' show jsonDecode, utf8;

import 'package:flutter/foundation.dart' show debugPrint;

import 'api.dart';
import 'native.dart';

/// 云端动态线路清单地址：优先国内直连可达的 Gitee 与 jsDelivr CDN，GitHub raw 兜底。
const remoteRoutesUrls = <String>[
  'https://gitee.com/Gjbone/zlib-android/raw/master/routes.json',
  'https://cdn.jsdelivr.net/gh/KingPenguinMan/xlib-android@main/routes.json',
  'https://raw.githubusercontent.com/KingPenguinMan/xlib-android/main/routes.json',
];

/// 解析云端 routes.json，仅保留合法域名并保持优先级顺序。
List<String> parseRemoteRoutes(String body) {
  try {
    final decoded = jsonDecode(body);
    if (decoded is! Map) return const [];
    final raw = decoded['hosts'];
    if (raw is! List) return const [];
    final out = <String>[];
    final seen = <String>{};
    for (final item in raw.whereType<String>()) {
      final host = item.trim().toLowerCase();
      if (LibraryApi.isValidDiscoveredHost(host) && seen.add(host)) {
        out.add(host);
      }
    }
    return out;
  } catch (_) {
    return const [];
  }
}

/// 通过 Android 原生网络栈（自动适配系统代理 / 自定义代理）拉取云端动态线路清单。
/// 全部源均不可达时返回 null。
Future<List<String>?> fetchRemoteRoutes(
  NativeBridge native, {
  List<String> urls = remoteRoutesUrls,
}) async {
  for (final url in urls) {
    final uri = Uri.tryParse(url);
    if (uri == null || uri.scheme != 'https') continue;
    try {
      final bytes = await native.httpGetBytes(url);
      if (bytes == null || bytes.isEmpty) continue;
      final hosts = parseRemoteRoutes(utf8.decode(bytes, allowMalformed: true));
      if (hosts.isNotEmpty) return hosts;
    } catch (e) {
      debugPrint('[routes] fetch remote fail $url: $e');
    }
  }
  return null;
}
