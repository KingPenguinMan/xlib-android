import 'dart:async' show Completer, unawaited;
import 'dart:convert' show jsonDecode, utf8;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show debugPrint;

import 'package:crypto/crypto.dart' as crypto;

import 'fonts.dart';
import 'native.dart';
import 'update.dart' show expandGithubRawMirrors;

/// 补丁清单地址：3 路国内友好的 jsDelivr 节点 + GitHub raw + Gitee 并发竞速。
const patchManifestUrls = <String>[
  'https://fastly.jsdelivr.net/gh/KingPenguinMan/xlib-android@main/patches/manifest.json',
  'https://gcore.jsdelivr.net/gh/KingPenguinMan/xlib-android@main/patches/manifest.json',
  'https://cdn.jsdelivr.net/gh/KingPenguinMan/xlib-android@main/patches/manifest.json',
  'https://raw.githubusercontent.com/KingPenguinMan/xlib-android/main/patches/manifest.json',
  'https://gitee.com/Gjbone/zlib-android/raw/master/patches/manifest.json',
];

/// 一个可用补丁（manifest 里的一条）。
///
/// 补丁只改「数据」：线路域名（route）、配色预设（theme）等，
/// 不改 Dart 代码，也不需要重新发版。
class AppPatch {
  final String id, title, description, url, sha256, kind;
  final int size;
  final String minVersion, maxVersion;

  const AppPatch({
    required this.id,
    required this.title,
    this.description = '',
    this.url = '',
    this.sha256 = '',
    this.kind = '',
    this.size = 0,
    this.minVersion = '',
    this.maxVersion = '',
  });

  factory AppPatch.fromJson(Map<String, dynamic> json) => AppPatch(
    id: '${json['id'] ?? ''}'.trim(),
    title: '${json['title'] ?? ''}'.trim(),
    description: '${json['description'] ?? ''}'.trim(),
    url: '${json['url'] ?? ''}'.trim(),
    sha256: '${json['sha256'] ?? ''}'.trim().toLowerCase(),
    kind: '${json['kind'] ?? ''}'.trim(),
    size: int.tryParse('${json['size'] ?? ''}') ?? 0,
    minVersion: '${json['minVersion'] ?? ''}'.trim(),
    maxVersion: '${json['maxVersion'] ?? ''}'.trim(),
  );

  /// 补丁适用版本区间（空 = 不限制）。
  bool appliesTo(String appVersion) {
    if (appVersion.isEmpty) return true;
    if (minVersion.isNotEmpty && _compareVersions(appVersion, minVersion) < 0) {
      return false;
    }
    if (maxVersion.isNotEmpty && _compareVersions(appVersion, maxVersion) > 0) {
      return false;
    }
    return true;
  }

  String get kindLabel => switch (kind) {
    'route' => '线路',
    'theme' => '配色',
    'font' => '字体',
    _ => '数据',
  };
}

int _compareVersions(String a, String b) {
  final pa = a.split('.').map((e) => int.tryParse(e) ?? 0).toList();
  final pb = b.split('.').map((e) => int.tryParse(e) ?? 0).toList();
  for (var i = 0; i < 3; i++) {
    final x = i < pa.length ? pa[i] : 0;
    final y = i < pb.length ? pb[i] : 0;
    if (x != y) return x.compareTo(y);
  }
  return 0;
}

/// 补丁正文的 sha256（与 manifest 里的 `sha256` 对比）。
String sha256Hex(String text) =>
    crypto.sha256.convert(utf8.encode(text)).toString();

/// 已安装的补丁内容是否与清单里这条一致。
bool isPatchInstalled(AppPatch patch, Map<String, String> installed) {
  final body = installed[patch.id];
  return body != null && sha256Hex(body) == patch.sha256;
}

List<AppPatch>? _parsePatchManifest(String body) {
  try {
    final data = jsonDecode(body);
    if (data is! Map) return null;
    final raw = data['patches'];
    if (raw is! List) return null;
    final list = <AppPatch>[];
    for (final item in raw.whereType<Map>()) {
      final patch = AppPatch.fromJson(Map<String, dynamic>.from(item));
      if (patch.id.isEmpty || patch.title.isEmpty || patch.url.isEmpty) {
        continue;
      }
      list.add(patch);
    }
    return list;
  } catch (_) {
    return null;
  }
}

/// 并发竞速拉取补丁清单，首个返回合法 JSON 的节点胜出；全部失败时返回 null。
Future<List<AppPatch>?> fetchPatchManifest({
  Future<Uint8List?> Function(String url)? httpGetBytes,
  List<String> urls = patchManifestUrls,
}) async {
  final getBytes = httpGetBytes ?? (url) => NativeBridge().httpGetBytes(url);
  return _raceTextFetch<List<AppPatch>>(urls, _parsePatchManifest, getBytes);
}

/// 下载补丁原文；若是 GitHub raw 地址会自动扩展 jsDelivr 镜像并发竞速，失败返回 null。
Future<String?> fetchPatchBody(
  String url, {
  Future<Uint8List?> Function(String url)? httpGetBytes,
}) async {
  final getBytes = httpGetBytes ?? (url) => NativeBridge().httpGetBytes(url);
  final candidates = expandGithubRawMirrors(url);
  for (var attempt = 0; attempt < 2; attempt++) {
    final result = await _raceTextFetch<String>(
      candidates,
      (body) => body.isEmpty ? null : body,
      getBytes,
    );
    if (result != null) return result;
    if (attempt == 0) {
      await Future<void>.delayed(const Duration(milliseconds: 600));
    }
  }
  return null;
}

Future<T?> _raceTextFetch<T>(
  List<String> urls,
  T? Function(String body) parser,
  Future<Uint8List?> Function(String url) getBytes,
) async {
  final valid = [
    for (final url in urls)
      if (Uri.tryParse(url)?.scheme == 'https') url,
  ];
  if (valid.isEmpty) return null;
  final winner = Completer<T?>();
  var remaining = valid.length;
  for (final url in valid) {
    unawaited(() async {
      try {
        final bytes = await getBytes(url);
        if (bytes != null && bytes.isNotEmpty) {
          final parsed = parser(utf8.decode(bytes));
          if (parsed != null && !winner.isCompleted) {
            winner.complete(parsed);
            return;
          }
        }
      } catch (e) {
        debugPrint('[patch] http get fail $url: $e');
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

/// 一条配色预设（由 theme 补丁下发）。
class PatchColorPreset {
  final String name;
  final int color;
  const PatchColorPreset(this.name, this.color);
}

/// 一条液态玻璃纯色背景（由 theme 补丁下发）。
class PatchGlassTint {
  final String name;
  final int color;
  const PatchGlassTint(this.name, this.color);
}

/// 从补丁正文里解析出可应用的字段。
class PatchEffect {
  final List<String> addHosts;
  final List<PatchColorPreset> presets;
  final List<RemoteFont> fonts;
  final List<PatchGlassTint> glassTints;
  const PatchEffect({
    this.addHosts = const [],
    this.presets = const [],
    this.fonts = const [],
    this.glassTints = const [],
  });
}

PatchEffect parsePatchEffect(String body) {
  try {
    final map = jsonDecode(body);
    if (map is! Map) return const PatchEffect();
    final hosts = <String>[];
    final presets = <PatchColorPreset>[];
    final fonts = <RemoteFont>[];
    final glassTints = <PatchGlassTint>[];
    final type = '${map['type'] ?? ''}';
    if (type == 'route') {
      for (final item in (map['addHosts'] as List? ?? []).whereType<String>()) {
        final host = item.trim().toLowerCase();
        if (RegExp(r'^[a-z0-9.-]+$').hasMatch(host) && host.contains('.')) {
          hosts.add(host);
        }
      }
    } else if (type == 'theme') {
      for (final item in (map['presets'] as List? ?? []).whereType<Map>()) {
        final color = parseHexColor('${item['color'] ?? ''}');
        if (color != null) {
          presets.add(PatchColorPreset('${item['name'] ?? ''}', color));
        }
      }
      // 液态玻璃纯色背景：可追加纯黑等特殊背景色，无需发新版本。
      for (final item in (map['glassTints'] as List? ?? []).whereType<Map>()) {
        final color = parseHexColor('${item['color'] ?? ''}');
        if (color != null) {
          glassTints.add(PatchGlassTint('${item['name'] ?? ''}'.trim(), color));
        }
      }
    } else if (type == 'font') {
      for (final item in (map['fonts'] as List? ?? []).whereType<Map>()) {
        final id = '${item['id'] ?? ''}'.trim();
        final title = '${item['title'] ?? ''}'.trim();
        final url = '${item['url'] ?? ''}'.trim();
        if (id.isEmpty || title.isEmpty || url.isEmpty) continue;
        fonts.add(
          RemoteFont(
            id: id,
            title: title,
            description: '${item['description'] ?? ''}'.trim(),
            urls: [url],
            sizeBytes: int.tryParse('${item['size'] ?? ''}') ?? 0,
            license: '${item['license'] ?? ''}'.trim(),
            sha256: '${item['sha256'] ?? ''}'.trim().toLowerCase(),
          ),
        );
      }
    }
    return PatchEffect(
      addHosts: hosts,
      presets: presets,
      fonts: fonts,
      glassTints: glassTints,
    );
  } catch (_) {
    return const PatchEffect();
  }
}

/// `#RRGGBB` / `#AARRGGBB` → 0xAARRGGBB；格式不对返回 null。
int? parseHexColor(String raw) {
  var value = raw.trim();
  if (value.startsWith('#')) value = value.substring(1);
  if (value.length == 6) value = 'ff$value';
  if (value.length != 8) return null;
  final parsed = int.tryParse(value, radix: 16);
  return parsed == null ? null : 0xff000000 | (parsed & 0xffffff);
}
