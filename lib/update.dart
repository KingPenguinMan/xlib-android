import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter/foundation.dart' show debugPrint;

import 'eink.dart';
import 'native.dart';

/// Gitee 仓库信息（仓库已公开，可匿名访问）。
const giteeRepo = 'Gjbone/zlib-android';
const giteeReleasesUrl = 'https://gitee.com/api/v5/repos/$giteeRepo/releases';

/// GitHub 静态版本清单镜像组（国内优先走 jsDelivr 节点并发竞速，raw 兜底）。
const releasesManifestGithubUrls = <String>[
  'https://fastly.jsdelivr.net/gh/KingPenguinMan/xlib-android@main/releases.json',
  'https://gcore.jsdelivr.net/gh/KingPenguinMan/xlib-android@main/releases.json',
  'https://cdn.jsdelivr.net/gh/KingPenguinMan/xlib-android@main/releases.json',
  'https://raw.githubusercontent.com/KingPenguinMan/xlib-android/main/releases.json',
];

/// Gitee 静态版本清单。
const releasesManifestGiteeUrl =
    'https://gitee.com/Gjbone/zlib-android/raw/master/releases.json';

/// 静态版本清单全部候选地址。
const releasesManifestUrls = <String>[
  ...releasesManifestGithubUrls,
  releasesManifestGiteeUrl,
];
const githubReleasesUrl =
    'https://api.github.com/repos/KingPenguinMan/xlib-android/releases';
const giteeReleasesPage = 'https://gitee.com/$giteeRepo/releases';

/// GitHub 仓库的发行页入口。
const githubReleasesPage =
    'https://github.com/KingPenguinMan/xlib-android/releases';

/// 蓝奏云网盘下载入口（固定地址 + 密码）。
const netdiskUrl = 'https://wward.lanzouw.com/b01i60kfsf';
const netdiskPassword = 'xlib';

final _sha256HexRe = RegExp(r'^[0-9a-f]{64}$');

/// 把 GitHub raw 链接扩展成国内直连友好的 jsDelivr 镜像列表（原链接兜底）。
List<String> expandGithubRawMirrors(String url) {
  final match = RegExp(
    r'^https://raw\.githubusercontent\.com/([^/]+)/([^/]+)/([^/]+)/(.+)$',
  ).firstMatch(url.trim());
  if (match == null) return [url];
  final owner = match.group(1)!;
  final repo = match.group(2)!;
  final ref = match.group(3)!;
  final path = match.group(4)!;
  return [
    'https://fastly.jsdelivr.net/gh/$owner/$repo@$ref/$path',
    'https://gcore.jsdelivr.net/gh/$owner/$repo@$ref/$path',
    'https://cdn.jsdelivr.net/gh/$owner/$repo@$ref/$path',
    url,
  ];
}

/// 一个应用版本，对应 GitHub / Gitee 上的一个 release（发行版）。
class AppRelease {
  final String version; // 去掉 v 前缀，如 0.1.2
  final String tag; // 原始 tag，如 v0.1.2
  final String name; // 发行版标题
  final String body; // 更新说明（Markdown）
  final String publishedAt; // 发布时间，ISO 8601
  final bool prerelease;
  final bool draft;
  final Map<String, String> apks; // 架构 -> 附件下载链接
  final Map<String, String> apkNames; // 架构 -> 附件文件名（用于匹配 SHA256SUMS.txt）
  final Map<String, String> apkSha256s; // 架构 -> 清单内联的 sha256（可选）
  final String? sha256SumsUrl; // 发行版附带的 SHA256SUMS.txt 下载链接（可选）

  const AppRelease({
    required this.version,
    required this.tag,
    required this.name,
    required this.body,
    required this.publishedAt,
    required this.prerelease,
    required this.draft,
    required this.apks,
    this.apkNames = const {},
    this.apkSha256s = const {},
    this.sha256SumsUrl,
  });

  factory AppRelease.fromJson(Map<String, dynamic> json) {
    final tag = '${json['tag_name'] ?? ''}';
    // 从发行版附件里找各架构的 APK（文件名形如 xxx-arm64-v8a.apk）。
    // 普通版与墨水屏版是两套包，文件名只差 `-kindle-`，
    // 架构后缀完全相同，因此必须按当前构建类型挑选，
    // 否则两套包会互相覆盖，普通版会下载到墨水屏包。
    final apks = <String, String>{};
    final apkNames = <String, String>{};
    final apkSha256s = <String, String>{};
    final fallback = <String, String>{};
    final fallbackNames = <String, String>{};
    final fallbackSha256s = <String, String>{};
    String? sha256SumsUrl;
    for (final asset in (json['assets'] as List? ?? []).whereType<Map>()) {
      final name = '${asset['name'] ?? ''}'.trim();
      final url = '${asset['browser_download_url'] ?? ''}'.trim();
      if (url.isEmpty) continue;
      if (name.toLowerCase() == 'sha256sums.txt') {
        sha256SumsUrl ??= url;
        continue;
      }
      final match = RegExp(
        r'-(arm64-v8a|armeabi-v7a|x86_64)\.apk$',
      ).firstMatch(name);
      if (match == null) continue;
      final abi = match.group(1)!;
      final isKindle = name.contains('-kindle-');
      final rawSha = '${asset['sha256'] ?? ''}'.trim().toLowerCase();
      final validSha = _sha256HexRe.hasMatch(rawSha) ? rawSha : '';
      if (isKindle == einkMode) {
        apks[abi] = url;
        apkNames[abi] = name;
        if (validSha.isNotEmpty) apkSha256s[abi] = validSha;
      } else {
        // 另一种类型的包只作兜底（早期版本没有墨水屏包）。
        fallback.putIfAbsent(abi, () => url);
        fallbackNames.putIfAbsent(abi, () => name);
        if (validSha.isNotEmpty) fallbackSha256s.putIfAbsent(abi, () => validSha);
      }
    }
    for (final entry in fallback.entries) {
      if (!apks.containsKey(entry.key)) {
        apks[entry.key] = entry.value;
        final fname = fallbackNames[entry.key];
        if (fname != null) apkNames[entry.key] = fname;
        final fsha = fallbackSha256s[entry.key];
        if (fsha != null) apkSha256s[entry.key] = fsha;
      }
    }
    return AppRelease(
      version: tag.replaceFirst(RegExp('^v'), ''),
      tag: tag,
      name: '${json['name'] ?? ''}',
      body: '${json['body'] ?? ''}',
      publishedAt: '${json['created_at'] ?? ''}',
      prerelease: json['prerelease'] == true,
      draft: json['draft'] == true,
      apks: apks,
      apkNames: apkNames,
      apkSha256s: apkSha256s,
      sha256SumsUrl: sha256SumsUrl,
    );
  }

  /// 在给定架构列表里挑一个可用的 APK 下载链接（按优先级）。
  String? apkFor(List<String> abis) {
    for (final abi in abis) {
      final url = apks[abi];
      if (url != null && url.isNotEmpty) return url;
    }
    return null;
  }

  /// 与 [apkFor] 对应的附件文件名。
  String? apkNameFor(List<String> abis) {
    for (final abi in abis) {
      final url = apks[abi];
      if (url != null && url.isNotEmpty) return apkNames[abi];
    }
    return null;
  }

  /// 与 [apkFor] 对应的内联 SHA-256（如果清单里直接给了）。
  String? sha256For(List<String> abis) {
    for (final abi in abis) {
      final url = apks[abi];
      if (url != null && url.isNotEmpty) return apkSha256s[abi];
    }
    return null;
  }

  /// 与 [apkFor] 对应的架构名，用于界面提示「适配 arm64-v8a」。
  String? abiFor(List<String> abis) {
    for (final abi in abis) {
      if (apks.containsKey(abi)) return abi;
    }
    return null;
  }

  /// Gitee releases 页面上精准跳到这个版本的锚点链接。
  /// 每次发新版 tag 会变，链接也会跟着变（#release-v{tag}）。
  String get giteeUrl => '$giteeReleasesPage#release-$tag';
}

/// 解析标准 `sha256sum` 文本（`<64位hex>  <文件名>` 或 `<64位hex> *<文件名>`）。
Map<String, String> parseSha256Sums(String text) {
  final out = <String, String>{};
  for (final rawLine in text.split(RegExp(r'\r?\n'))) {
    final line = rawLine.trim();
    if (line.isEmpty || line.startsWith('#')) continue;
    final match = RegExp(r'^([0-9a-fA-F]{64})\s+\*?(.+)$').firstMatch(line);
    if (match == null) continue;
    final hash = match.group(1)!.toLowerCase();
    final filename = match.group(2)!.trim().split('/').last;
    if (filename.isNotEmpty) out[filename] = hash;
  }
  return out;
}

/// 流式计算本地文件的 SHA-256（不整文件读入内存，适合几十 MB 的 APK）。
Future<String> computeFileSha256(File file) async {
  final digest = await crypto.sha256.bind(file.openRead()).first;
  return digest.toString().toLowerCase();
}

/// 解析 HTTP `Content-Range` 头中的总字节数（例如 `bytes 100-199/500` -> `500`）。
int? parseContentRangeTotal(String? header) {
  if (header == null || header.isEmpty) return null;
  final match = RegExp(r'/(\d+)\s*$').firstMatch(header.trim());
  if (match == null) return null;
  final parsed = int.tryParse(match.group(1)!);
  return (parsed != null && parsed > 0) ? parsed : null;
}

/// 查找某个版本对应当前设备 ABI 的预期 APK SHA-256（先读清单内联字段，再拉 SHA256SUMS.txt）。
Future<String?> fetchExpectedApkSha256(
  AppRelease release,
  List<String> abis, {
  Future<Uint8List?> Function(String url)? httpGetBytes,
}) async {
  final inline = release.sha256For(abis);
  if (inline != null && _sha256HexRe.hasMatch(inline)) return inline;
  final sumsUrl = release.sha256SumsUrl;
  final apkName = release.apkNameFor(abis);
  if (sumsUrl == null || sumsUrl.isEmpty || apkName == null || apkName.isEmpty) {
    return null;
  }
  final getBytes = httpGetBytes ?? (url) => NativeBridge().httpGetBytes(url);
  final candidates = expandGithubRawMirrors(sumsUrl);
  final result = await _raceFetch<String>(candidates, (bytes) {
    final map = parseSha256Sums(utf8.decode(bytes, allowMalformed: true));
    return map[apkName];
  }, getBytes);
  return result;
}

/// 三段式版本号比较：candidate 是否严格比 installed 新。
bool isNewerVersion(String candidate, String installed) {
  final pattern = RegExp(r'^(\d+)\.(\d+)\.(\d+)$');
  final a = pattern.firstMatch(candidate);
  final b = pattern.firstMatch(installed);
  if (a == null || b == null) return false;
  for (var i = 1; i <= 3; i++) {
    final diff = int.parse(a[i]!).compareTo(int.parse(b[i]!));
    if (diff != 0) return diff > 0;
  }
  return false;
}

/// 版本记录缓存路径（应用私有目录，网络失败时兜底显示）。
Future<String> _releasesCacheFile() async {
  final dir = await NativeBridge().filesDir();
  return '$dir/releases_cache.json';
}

/// 从本地缓存恢复版本记录（App 启动时调用，避免首次进历史版本空白）。
Future<List<AppRelease>> loadCachedReleases() async {
  try {
    final file = await _releasesCacheFile();
    final cached = await File(file).readAsString();
    if (cached.isNotEmpty) {
      final list = _parseReleases(cached);
      debugPrint('[releases] cache loaded: ${list.length}');
      return list;
    }
  } catch (_) {}
  return const [];
}

List<AppRelease> _parseReleases(String text) {
  final decoded = jsonDecode(text);
  if (decoded is! List) return const [];
  return decoded
      .whereType<Map>()
      .map((e) => AppRelease.fromJson(Map<String, dynamic>.from(e)))
      .where((r) => r.tag.isNotEmpty)
      .toList();
}

/// 找出版本列表里的最新稳定版版本号（跳过草稿和预发布）。
String latestStableReleaseVersion(List<AppRelease> list) {
  var best = '';
  for (final r in list) {
    if (r.draft || r.prerelease) continue;
    if (best.isEmpty || isNewerVersion(r.version, best)) {
      best = r.version;
    }
  }
  return best;
}

int _releaseFeedPriority(String url) {
  if (url.contains('raw.githubusercontent.com')) return 5;
  if (url.contains('fastly.jsdelivr.net')) return 4;
  if (url.contains('cdn.jsdelivr.net')) return 3;
  if (url.contains('gitee.com')) return 2;
  return 1; // gcore 等边缘缓存节点优先级最低
}

bool _isBetterReleaseFeed(
  ({String url, String text, List<AppRelease> list}) candidate,
  ({String url, String text, List<AppRelease> list}) current,
) {
  final candVer = latestStableReleaseVersion(candidate.list);
  final currVer = latestStableReleaseVersion(current.list);
  if (isNewerVersion(candVer, currVer)) return true;
  if (isNewerVersion(currVer, candVer)) return false;
  if (candidate.list.length != current.list.length) {
    return candidate.list.length > current.list.length;
  }
  return _releaseFeedPriority(candidate.url) >
      _releaseFeedPriority(current.url);
}

Future<T?> _raceFetch<T>(
  List<String> urls,
  T? Function(Uint8List bytes) parser,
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
          final parsed = parser(bytes);
          if (parsed != null && !winner.isCompleted) {
            winner.complete(parsed);
            return;
          }
        }
      } catch (e) {
        debugPrint('[releases] fetch fail $url: $e');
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

/// 并发拉取多路版本源，首个合法响应到达后等待最多 [grace] 让其他镜像收尾，
/// 在收到的全部合法清单里选「最新版本最高」的那份（避免滞后的 CDN 节点抢跑覆盖新版）。
Future<({String url, String text, List<AppRelease> list})?>
_collectFreshestReleaseFeed(
  List<String> urls,
  Future<Uint8List?> Function(String url) getBytes, {
  required Duration grace,
}) async {
  final valid = [
    for (final url in urls)
      if (Uri.tryParse(url)?.scheme == 'https') url,
  ];
  if (valid.isEmpty) return null;

  ({String url, String text, List<AppRelease> list})? best;
  final done = Completer<void>();
  Timer? graceTimer;
  var remaining = valid.length;

  void finish() {
    graceTimer?.cancel();
    if (!done.isCompleted) done.complete();
  }

  for (final url in valid) {
    unawaited(() async {
      try {
        final bytes = await getBytes(url);
        if (bytes != null && bytes.isNotEmpty) {
          final text = utf8.decode(bytes);
          final list = _parseReleases(text);
          if (list.isNotEmpty) {
            final entry = (url: url, text: text, list: list);
            if (best == null || _isBetterReleaseFeed(entry, best!)) {
              best = entry;
            }
            graceTimer ??= Timer(grace, finish);
          }
        }
      } catch (e) {
        debugPrint('[releases] fetch fail $url: $e');
      } finally {
        remaining--;
        if (remaining == 0) finish();
      }
    }());
  }

  await done.future;
  return best;
}

/// 并发拉取版本列表：
/// 1. 全部静态清单（3 路 jsDelivr CDN + GitHub raw + Gitee）并行拉取，
///    首个结果到达后最多等待 [secondaryGrace] 汇总其余镜像，始终取最新版本最高的那份；
/// 2. 全部静态清单失败时并发拉取 GitHub / Gitee Releases API；
/// 3. 离线或全部失败时回退本地缓存，且绝不让滞后 CDN 把更新的本地缓存覆写回旧版。
Future<List<AppRelease>> fetchReleases({
  Future<Uint8List?> Function(String url)? httpGetBytes,
  bool writeCache = true,
  Duration secondaryGrace = const Duration(milliseconds: 1200),
}) async {
  final getBytes = httpGetBytes ?? (url) => NativeBridge().httpGetBytes(url);

  Future<void> saveCache(String text) async {
    if (!writeCache) return;
    try {
      final file = await _releasesCacheFile();
      await File(file).writeAsString(text);
    } catch (_) {}
  }

  var chosen = await _collectFreshestReleaseFeed(
    releasesManifestUrls,
    getBytes,
    grace: secondaryGrace,
  );

  // 静态清单全挂：并发兜底官方 API。
  chosen ??= await _collectFreshestReleaseFeed(
    const [
      '$giteeReleasesUrl?per_page=100&direction=desc',
      '$githubReleasesUrl?per_page=100',
    ],
    getBytes,
    grace: secondaryGrace,
  );

  if (chosen != null) {
    if (writeCache) {
      final cached = await loadCachedReleases();
      final cachedVer = latestStableReleaseVersion(cached);
      final chosenVer = latestStableReleaseVersion(chosen.list);
      if (cachedVer.isNotEmpty && isNewerVersion(cachedVer, chosenVer)) {
        return cached;
      }
    }
    unawaited(saveCache(chosen.text));
    return chosen.list;
  }

  // 网络不可用/被限流：读缓存兜底。
  return writeCache ? loadCachedReleases() : const [];
}

/// 把 Markdown 更新说明转成可读的纯文本（去掉链接、强调、标题、列表符号）。
/// 取更新说明里「## 下载」之前的内容，避免在弹窗/卡片里显示 APK 文件名。
String releaseNotes(String body) {
  final idx = body.indexOf('## 下载');
  return markdownToPlain(idx >= 0 ? body.substring(0, idx) : body);
}

String markdownToPlain(String markdown) {
  final out = <String>[];
  final lines = markdown.split('\n');
  for (var i = 0; i < lines.length; i++) {
    var text = lines[i].trimRight();
    // 首行通常是「# 版本标题」，与卡片标题重复，跳过。
    if (i == 0 && RegExp(r'^#{1,6}\s').hasMatch(text)) continue;
    // [text](url) -> text（Dart 的 replaceAll 不支持 $1 捕获组，用 Mapped）。
    text = text.replaceAllMapped(
      RegExp(r'\[([^\]]*)\]\([^)]*\)'),
      (m) => m.group(1) ?? '',
    );
    // 去掉加粗/行内代码标记，保留下划线（x86_64 这类名字里有下划线）。
    text = text.replaceAll(RegExp(r'[*`]'), '');
    text = text.replaceAll(RegExp(r'^#{1,6}\s*'), '');
    if (text.startsWith('- ')) text = '• ${text.substring(2)}';
    out.add(text);
  }
  return out.join('\n').trim();
}
