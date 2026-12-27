import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/services.dart';

import 'domain.dart';

class NativeBridge {
  static const channel = MethodChannel('dev.bookisle/native');
  Future<Map<String, dynamic>> loadSettings() async =>
      Map<String, dynamic>.from(
        jsonDecode(await channel.invokeMethod<String>('loadSettings') ?? '{}')
            as Map,
      );
  Future<void> saveSettings(Map<String, dynamic> data) =>
      channel.invokeMethod('saveSettings', jsonEncode(data));
  Future<Session?> loadSession() async {
    final raw = await channel.invokeMethod<String>('loadSession');
    if (raw == null || raw.isEmpty) return null;
    final s = Session.fromJson(
      Map<String, dynamic>.from(jsonDecode(raw) as Map),
    );
    return s.valid ? s : null;
  }

  Future<void> saveSession(Session? s) => channel.invokeMethod(
    'saveSession',
    s == null ? null : jsonEncode(s.toJson()),
  );
  Future<Map<String, dynamic>?> chooseDirectory() async {
    final result = await channel.invokeMapMethod<String, dynamic>(
      'chooseDirectory',
    );
    return result;
  }

  Future<void> resetDirectory() => channel.invokeMethod('resetDirectory');
  Future<String> directoryLabel() async =>
      await channel.invokeMethod<String>('directoryLabel') ?? 'Download/Books';
  Future<List<DownloadRecord>> downloads() async {
    final raw = await channel.invokeMethod<String>('listDownloads') ?? '[]';
    return (jsonDecode(raw) as List)
        .map(
          (x) => DownloadRecord.fromJson(Map<String, dynamic>.from(x as Map)),
        )
        .toList();
  }

  Future<void> download(
    Book book,
    String url,
    Map<String, String> headers,
    String origin,
  ) => channel.invokeMethod('download', {
    'url': url,
    'headers': headers,
    'origin': origin,
    'title': book.title,
    'fileName': safeFileName(book.title, book.extension),
    'book': jsonEncode(book.toJson()),
  });
  Future<void> cancelDownload(String id) =>
      channel.invokeMethod('cancelDownload', id);
  Future<void> pauseDownload(String id) =>
      channel.invokeMethod('pauseDownload', id);
  Future<void> resumeDownload(String id) =>
      channel.invokeMethod('resumeDownload', id);
  Future<bool> fileAvailable(String uri) async =>
      await channel.invokeMethod<bool>('fileAvailable', uri) ?? false;
  Future<void> openFile(DownloadRecord item) => channel.invokeMethod(
    'openFile',
    {'uri': item.uri, 'fileName': item.fileName},
  );
  Future<void> shareFile(DownloadRecord item) => channel.invokeMethod(
    'shareFile',
    {'uri': item.uri, 'fileName': item.fileName},
  );
  Future<void> removeRecord(String id, {bool deleteFile = false}) => channel
      .invokeMethod('removeRecord', {'id': id, 'deleteFile': deleteFile});
  Future<String> appVersion() async =>
      await channel.invokeMethod<String>('appVersion') ?? '';
  Future<List<String>> supportedAbis() async =>
      await channel.invokeListMethod<String>('supportedAbis') ?? [];

  /// 更新包下载目录（缓存目录，App 卸载后会被清掉）。
  Future<String> updateDir() async =>
      await channel.invokeMethod<String>('updateDir') ?? '';

  /// 封面磁盘缓存目录（缓存目录，系统空间紧张时可安全清理）。
  Future<String> coverCacheDir() async {
    try {
      return await channel.invokeMethod<String>('coverCacheDir') ?? '';
    } catch (_) {
      return '';
    }
  }

  /// 已下载字体的存放目录（应用私有 files 目录，卸载时清除）。
  Future<String> fontDir() async =>
      await channel.invokeMethod<String>('fontDir') ?? '';

  /// 应用私有 files 目录（用于缓存版本记录等）。
  Future<String> filesDir() async =>
      await channel.invokeMethod<String>('filesDir') ?? '';

  /// 用系统网络栈（HttpURLConnection）下载字节，规避 Dart HttpClient 对部分站点的 TLS 握手问题。
  /// 失败返回 null。
  Future<Uint8List?> httpGetBytes(String url) async =>
      await channel.invokeMethod<Uint8List>('httpGet', url);

  /// 读取 Android 当前 Wi-Fi / 模拟器的系统 HTTP 代理（形如 `10.0.2.2:7890`），未设置返回 null。
  Future<String?> systemProxy() async {
    try {
      final value = await channel.invokeMethod<String>('systemProxy');
      return (value == null || value.trim().isEmpty) ? null : value.trim();
    } catch (_) {
      return null;
    }
  }

  /// 同步自定义代理配置给原生层（`""` 跟随系统、`"DIRECT"` 强制直连、`"host:port"` 走指定代理）。
  Future<void> setCustomProxy(String spec) async {
    try {
      await channel.invokeMethod<void>('setCustomProxy', spec);
    } catch (_) {}
  }

  /// 调起系统安装界面。返回 false 表示需要先允许「安装未知应用」。
  Future<bool> installApk(String path) async =>
      await channel.invokeMethod<bool>('installApk', path) ?? false;

  Future<void> openUrl(String url) => channel.invokeMethod('openUrl', url);

  /// 尝试打开链接，返回是否成功。用于深链（例如 weread://），
  /// 没装对应 App 时原生会报 NO_APP，这里转成 false。
  Future<bool> tryOpenUrl(String url) async {
    try {
      await channel.invokeMethod('openUrl', url);
      return true;
    } catch (_) {
      return false;
    }
  }

  /// 直接用微信读书 App 打开深链，绕开系统选择器和浏览器。
  /// 返回是否成功（没装微信读书返回 false）。
  Future<bool> openWeread(String url) async {
    try {
      return await channel.invokeMethod<bool>('openWeread', url) ?? false;
    } catch (_) {
      return false;
    }
  }

  /// 将图片保存到系统相册（Pictures/xlib），返回是否成功。
  Future<bool> saveImageToGallery(Uint8List bytes, String fileName) async {
    try {
      return await channel.invokeMethod<bool>('saveImageToGallery', {
            'bytes': bytes,
            'fileName': fileName,
          }) ??
          false;
    } catch (_) {
      return false;
    }
  }

  /// 尝试直接唤起微信扫一扫（退回打开微信主界面），未安装微信时返回 false。
  Future<bool> openWechatScan() async {
    try {
      return await channel.invokeMethod<bool>('openWechatScan') ?? false;
    } catch (_) {
      return false;
    }
  }

  /// 让用户挑一个本地书籍文件，原生侧会先复制到缓存目录再返回路径。
  Future<BookFile?> pickBookFile() => _pickFile('pickBookFile', 'book.bin');

  /// 让用户挑一个本地字体文件（TTF/OTF），原生侧先复制到缓存目录再返回路径。
  Future<BookFile?> pickFontFile() => _pickFile('pickFontFile', 'font.ttf');

  Future<BookFile?> _pickFile(String method, String fallbackName) async {
    final result = await channel.invokeMapMethod<String, dynamic>(method);
    if (result == null) return null;
    final path = result['path'] as String? ?? '';
    if (path.isEmpty) return null;
    return BookFile(
      path: path,
      name: result['name'] as String? ?? fallbackName,
      size: (result['size'] as num?)?.toInt() ?? 0,
    );
  }
}

/// 选中的本地书籍文件。
class BookFile {
  final String path, name;
  final int size;
  const BookFile({required this.path, required this.name, required this.size});
}
