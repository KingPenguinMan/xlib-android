import 'dart:convert' show jsonDecode, utf8;

import 'package:flutter/foundation.dart' show debugPrint;

import 'package:crypto/crypto.dart' as crypto;

import 'fonts.dart';
import 'native.dart';

/// 补丁清单地址：Gitee 仓库 master 的 patches/manifest.json，GitHub 镜像兜底。
const patchManifestUrls = <String>[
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

/// 拉取补丁清单。全部地址失败时返回 null（区分“没有补丁”和“取不到清单”）。
Future<List<AppPatch>?> fetchPatchManifest() async {
  for (final url in patchManifestUrls) {
    final body = await _httpGetText(url);
    if (body == null) continue;
    try {
      final data = jsonDecode(body);
      if (data is! Map) continue;
      final raw = data['patches'];
      if (raw is! List) continue;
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
      continue;
    }
  }
  return null;
}

/// 下载补丁原文；失败返回 null。
Future<String?> fetchPatchBody(String url) => _httpGetText(url);

/// 单个 URL 的 HTTP GET（返回文本，失败返回 null）。
/// TLS 握手在部分网络下会瞬时失败，所以外层再做重试。
Future<String?> _httpGetText(String url) async {
  for (var attempt = 0; attempt < 3; attempt++) {
    final result = await _httpGetTextOnce(url);
    if (result != null) return result;
    if (attempt < 2) {
      await Future<void>.delayed(const Duration(milliseconds: 700));
    }
  }
  return null;
}

Future<String?> _httpGetTextOnce(String url) async {
  // 用系统网络栈（HttpURLConnection）下载，规避 Dart HttpClient 对部分站点的 TLS 握手问题。
  final uri = Uri.tryParse(url);
  if (uri == null || uri.scheme != 'https') return null;
  try {
    final bytes = await NativeBridge().httpGetBytes(url);
    if (bytes == null || bytes.isEmpty) return null;
    return utf8.decode(bytes);
  } catch (e) {
    debugPrint('[patch] http get fail $url: $e');
    return null;
  }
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
