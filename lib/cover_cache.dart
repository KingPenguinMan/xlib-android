import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data' show BytesBuilder;

import 'package:crypto/crypto.dart';

/// 轻量级封面本地磁盘缓存（纯 Dart 实现，自动遵循全局 AppHttpOverrides 代理）。
///
/// - 按 URL 的 SHA-256 存放在应用缓存目录 `cover_cache/`；
/// - 同步 [peek] 让冷启动首帧直接从磁盘出图，无闪烁、不走弱网；
/// - 自动并发限流 + 相同 URL 请求去重 + 原子写入 + 容量上限 LRU 清理。
class CoverDiskCache {
  CoverDiskCache._();
  static final CoverDiskCache instance = CoverDiskCache._();

  static const int _maxConcurrent = 6;
  static const int _maxFiles = 1200;
  static const int _maxBytes = 80 * 1024 * 1024;
  static const int _minImageBytes = 256;
  static const int _maxImageBytes = 5 * 1024 * 1024;

  Directory? _dir;
  final Map<String, Future<File?>> _inFlight = {};
  final Queue<Completer<void>> _waiters = Queue<Completer<void>>();
  int _activeDownloads = 0;
  int _writesSincePrune = 0;

  bool get configured => _dir != null;

  Future<void> configure(String path) async {
    final trimmed = path.trim();
    if (trimmed.isEmpty) {
      _dir = null;
      return;
    }
    final folder = Directory(trimmed);
    if (!await folder.exists()) {
      await folder.create(recursive: true);
    }
    _dir = folder;
  }

  /// 仅测试用：重置缓存目录。
  void resetForTest() {
    _dir = null;
    _inFlight.clear();
  }

  String _keyFor(String url) => sha256.convert(utf8.encode(url)).toString();

  File? _fileFor(String url) {
    final dir = _dir;
    if (dir == null) return null;
    return File('${dir.path}/${_keyFor(url)}.img');
  }

  /// 同步检查封面是否已在本地磁盘缓存中，命中即可首帧直接渲染。
  File? peek(String url) {
    final file = _fileFor(url);
    if (file == null) return null;
    try {
      if (file.existsSync() && file.lengthSync() >= _minImageBytes) {
        return file;
      }
    } catch (_) {}
    return null;
  }

  /// 获取封面文件：先读磁盘，未命中时下载并原子落盘。失败返回 null。
  Future<File?> getOrFetch(String url) {
    final existing = peek(url);
    if (existing != null) return Future.value(existing);
    if (_dir == null) return Future.value(null);
    final uri = Uri.tryParse(url);
    if (uri == null ||
        (uri.scheme != 'https' && uri.scheme != 'http') ||
        uri.host.isEmpty) {
      return Future.value(null);
    }
    return _inFlight.putIfAbsent(url, () async {
      try {
        return await _download(uri, url);
      } finally {
        _inFlight.remove(url);
      }
    });
  }

  Future<void> _acquireSlot() async {
    if (_activeDownloads < _maxConcurrent) {
      _activeDownloads++;
      return;
    }
    final gate = Completer<void>();
    _waiters.addLast(gate);
    await gate.future;
  }

  void _releaseSlot() {
    if (_waiters.isNotEmpty) {
      _waiters.removeFirst().complete();
    } else if (_activeDownloads > 0) {
      _activeDownloads--;
    }
  }

  Future<File?> _download(Uri uri, String url) async {
    await _acquireSlot();
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    File? tmp;
    try {
      final request = await client.getUrl(uri).timeout(const Duration(seconds: 8));
      request.headers.set(HttpHeaders.userAgentHeader, 'Mozilla/5.0 z-lib-android');
      final response = await request.close().timeout(const Duration(seconds: 15));
      if (response.statusCode != 200) {
        await response.drain<void>();
        return null;
      }
      final contentType = (response.headers.contentType?.mimeType ?? '').toLowerCase();
      if (contentType.isNotEmpty &&
          !contentType.startsWith('image/') &&
          contentType != 'application/octet-stream') {
        await response.drain<void>();
        return null;
      }
      final builder = BytesBuilder(copy: false);
      await for (final chunk in response.timeout(const Duration(seconds: 15))) {
        builder.add(chunk);
        if (builder.length > _maxImageBytes) return null;
      }
      final bytes = builder.takeBytes();
      if (bytes.length < _minImageBytes) return null;
      final target = _fileFor(url);
      if (target == null) return null;
      tmp = File('${target.path}.tmp.${DateTime.now().microsecondsSinceEpoch}');
      await tmp.writeAsBytes(bytes, flush: true);
      final saved = await tmp.rename(target.path);
      tmp = null;
      _writesSincePrune++;
      if (_writesSincePrune >= 50) {
        _writesSincePrune = 0;
        unawaited(_pruneIfNeeded());
      }
      return saved;
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
      _releaseSlot();
      if (tmp != null) {
        try {
          if (await tmp.exists()) await tmp.delete();
        } catch (_) {}
      }
    }
  }

  Future<void> _pruneIfNeeded() async {
    final dir = _dir;
    if (dir == null) return;
    try {
      final entries = <(File, DateTime, int)>[];
      var totalBytes = 0;
      await for (final entity in dir.list()) {
        if (entity is! File || !entity.path.endsWith('.img')) continue;
        final stat = await entity.stat();
        totalBytes += stat.size;
        entries.add((entity, stat.modified, stat.size));
      }
      if (entries.length <= _maxFiles && totalBytes <= _maxBytes) return;
      entries.sort((a, b) => a.$2.compareTo(b.$2));
      final targetBytes = (_maxBytes * 3) ~/ 4;
      final targetFiles = (_maxFiles * 3) ~/ 4;
      var count = entries.length;
      for (final item in entries) {
        if (count <= targetFiles && totalBytes <= targetBytes) break;
        try {
          await item.$1.delete();
          totalBytes -= item.$3;
          count--;
        } catch (_) {}
      }
    } catch (_) {}
  }

  /// 统计封面磁盘缓存当前文件数与占用字节数。
  Future<({int files, int bytes})> stats() async {
    final dir = _dir;
    if (dir == null) return (files: 0, bytes: 0);
    var files = 0;
    var bytes = 0;
    try {
      if (!await dir.exists()) return (files: 0, bytes: 0);
      await for (final entity in dir.list()) {
        if (entity is! File) continue;
        try {
          final stat = await entity.stat();
          files++;
          bytes += stat.size;
        } catch (_) {}
      }
    } catch (_) {}
    return (files: files, bytes: bytes);
  }

  /// 清空所有封面磁盘缓存（不影响已下载图书）。
  Future<int> clear() async {
    final dir = _dir;
    if (dir == null) return 0;
    var freed = 0;
    try {
      if (!await dir.exists()) return 0;
      await for (final entity in dir.list()) {
        if (entity is! File) continue;
        try {
          final size = await entity.length();
          await entity.delete();
          freed += size;
        } catch (_) {}
      }
    } catch (_) {}
    return freed;
  }
}
