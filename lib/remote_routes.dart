import 'dart:async' show Completer, unawaited;
import 'dart:convert' show jsonDecode, utf8;

import 'package:flutter/foundation.dart' show debugPrint;

import 'api.dart';
import 'native.dart';

/// 云端动态线路清单地址：多组国内直连友好的 jsDelivr 节点与 GitHub raw 并行竞速。
const remoteRoutesUrls = <String>[
  'https://fastly.jsdelivr.net/gh/KingPenguinMan/xlib-android@main/routes.json',
  'https://gcore.jsdelivr.net/gh/KingPenguinMan/xlib-android@main/routes.json',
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

/// 并发竞速拉取云端动态线路清单，首个返回合法非空清单的镜像立即胜出；
/// 全部源均不可达时返回 null。
Future<List<String>?> fetchRemoteRoutes(
  NativeBridge native, {
  List<String> urls = remoteRoutesUrls,
}) async {
  final validUrls = [
    for (final url in urls)
      if (Uri.tryParse(url)?.scheme == 'https') url,
  ];
  if (validUrls.isEmpty) return null;
  final winner = Completer<List<String>?>();
  var remaining = validUrls.length;
  for (final url in validUrls) {
    unawaited(() async {
      try {
        final bytes = await native.httpGetBytes(url);
        if (bytes != null && bytes.isNotEmpty) {
          final hosts = parseRemoteRoutes(
            utf8.decode(bytes, allowMalformed: true),
          );
          if (hosts.isNotEmpty && !winner.isCompleted) {
            winner.complete(hosts);
            return;
          }
        }
      } catch (e) {
        debugPrint('[routes] fetch remote fail $url: $e');
      } finally {
        remaining--;
        if (remaining == 0 && !winner.isCompleted) {
          winner.complete(null);
        }
      }
    }());
  }
  return winner.future;
}
