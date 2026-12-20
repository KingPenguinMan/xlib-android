import 'dart:typed_data';

import 'native.dart';

/// 可按需下载的字体（不打包进安装包，用户选中时才下载并缓存）。
class RemoteFont {
  final String id; // 与 fontFamily 同名
  final String title;
  final String description;
  final List<String> urls; // 依次尝试：Gitee raw 优先，公共源兜底
  final int sizeBytes;
  final String license;
  final String sha256; // 下载后校验（补丁字体下发时必填；内置远程字体为空）

  const RemoteFont({
    required this.id,
    required this.title,
    required this.description,
    required this.urls,
    required this.sizeBytes,
    required this.license,
    this.sha256 = '',
  });
}

/// 用户自行导入的本地字体（文件存放在应用私有字体目录，元数据持久化到设置）。
class ImportedFont {
  final String id;
  final String title;
  const ImportedFont({required this.id, required this.title});

  Map<String, dynamic> toJson() => {'id': id, 'title': title};

  static ImportedFont? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'];
    final title = raw['title'];
    if (id is! String || id.isEmpty) return null;
    return ImportedFont(
      id: id,
      title: title is String && title.isNotEmpty ? title : id,
    );
  }
}

/// 霞鹜文楷已内置在安装包里（推荐字体），无需下载。
const kBuiltinRecommendedFontId = 'LXGWWenKai';

const kRemoteFonts = <RemoteFont>[
  RemoteFont(
    id: 'MaShanZheng',
    title: '马善政',
    description: '书法手写，舒展大气',
    urls: [
      'https://gitee.com/Gjbone/zlib-android/raw/master/fonts/MaShanZheng-Regular.ttf',
      'https://raw.githubusercontent.com/google/fonts/main/ofl/mashanzheng/MaShanZheng-Regular.ttf',
    ],
    sizeBytes: 5857936,
    license: 'SIL OFL 1.1',
  ),
  RemoteFont(
    id: 'LongCang',
    title: '龙藏',
    description: '行草风格，飘逸灵动',
    urls: [
      'https://gitee.com/Gjbone/zlib-android/raw/master/fonts/LongCang-Regular.ttf',
      'https://raw.githubusercontent.com/google/fonts/main/ofl/longcang/LongCang-Regular.ttf',
    ],
    sizeBytes: 5162508,
    license: 'SIL OFL 1.1',
  ),
  RemoteFont(
    id: 'ZCOOLKuaiLe',
    title: '站酷快乐体',
    description: '可爱圆体，轻松活泼',
    urls: [
      'https://gitee.com/Gjbone/zlib-android/raw/master/fonts/ZCOOLKuaiLe-Regular.ttf',
      'https://raw.githubusercontent.com/google/fonts/main/ofl/zcoolkuaile/ZCOOLKuaiLe-Regular.ttf',
    ],
    sizeBytes: 1514968,
    license: 'SIL OFL 1.1',
  ),
  RemoteFont(
    id: 'ZhiMangXing',
    title: '志莽行书',
    description: '洒脱行书，适合标题和短句',
    urls: [
      'https://gitee.com/Gjbone/zlib-android/raw/master/fonts/ZhiMangXing-Regular.ttf',
      'https://raw.githubusercontent.com/google/fonts/main/ofl/zhimangxing/ZhiMangXing-Regular.ttf',
    ],
    sizeBytes: 3984588,
    license: 'SIL OFL 1.1',
  ),
  RemoteFont(
    id: 'LiuJianMaoCao',
    title: '刘建毛草',
    description: '狂草笔意，个性鲜明',
    urls: [
      'https://gitee.com/Gjbone/zlib-android/raw/master/fonts/LiuJianMaoCao-Regular.ttf',
      'https://raw.githubusercontent.com/google/fonts/main/ofl/liujianmaocao/LiuJianMaoCao-Regular.ttf',
    ],
    sizeBytes: 4928307,
    license: 'SIL OFL 1.1',
  ),
  RemoteFont(
    id: 'ZCOOLXiaoWei',
    title: '站酷小薇',
    description: '清秀宋楷，文艺安静',
    urls: [
      'https://gitee.com/Gjbone/zlib-android/raw/master/fonts/ZCOOLXiaoWei-Regular.ttf',
      'https://raw.githubusercontent.com/google/fonts/main/ofl/zcoolxiaowei/ZCOOLXiaoWei-Regular.ttf',
    ],
    sizeBytes: 3879731,
    license: 'SIL OFL 1.1',
  ),
];

RemoteFont? remoteFontById(String id) {
  for (final font in kRemoteFonts) {
    if (font.id == id) return font;
  }
  return null;
}

/// 从 TTC（TrueType Collection）字节中提取第一个字体，重新拼成独立的
/// TTF/OTF 数据（Flutter 只能加载单个 sfnt）。不是 TTC 或解析失败返回 null。
Uint8List? extractFirstFontFromTtc(Uint8List bytes) {
  if (bytes.length < 16) return null;
  final data = ByteData.sublistView(bytes);
  // 'ttcf'
  if (data.getUint8(0) != 0x74 ||
      data.getUint8(1) != 0x74 ||
      data.getUint8(2) != 0x63 ||
      data.getUint8(3) != 0x66) {
    return null;
  }
  final numFonts = data.getUint32(8, Endian.big);
  if (numFonts == 0) return null;
  final offset = data.getUint32(12, Endian.big);
  if (offset + 12 > bytes.length) return null;
  final numTables = data.getUint16(offset + 4, Endian.big);
  if (numTables == 0 || numTables > 512) return null;
  final recordsStart = offset + 12;
  if (recordsStart + numTables * 16 > bytes.length) return null;

  // 先算新文件大小（表数据 4 字节对齐）。
  var dataStart = 12 + numTables * 16;
  var total = dataStart;
  for (var i = 0; i < numTables; i++) {
    final rec = recordsStart + i * 16;
    final len = data.getUint32(rec + 12, Endian.big);
    total += (len + 3) & ~3;
  }
  final out = Uint8List(total);
  final outData = ByteData.sublistView(out);
  // 拷贝 sfnt 头（版本号 / numTables / searchRange 等 12 字节）。
  out.setRange(0, 12, bytes, offset);
  var cursor = dataStart;
  for (var i = 0; i < numTables; i++) {
    final rec = recordsStart + i * 16;
    final tableOffset = data.getUint32(rec + 8, Endian.big);
    final tableLength = data.getUint32(rec + 12, Endian.big);
    if (tableOffset + tableLength > bytes.length) return null;
    final outRec = 12 + i * 16;
    out.setRange(outRec, outRec + 8, bytes, rec);
    outData.setUint32(outRec + 8, cursor, Endian.big);
    outData.setUint32(outRec + 12, tableLength, Endian.big);
    out.setRange(cursor, cursor + tableLength, bytes, tableOffset);
    cursor += (tableLength + 3) & ~3;
  }
  return out;
}

/// 依次尝试多个 HTTPS 地址，返回字体文件字节；全部失败返回 null。
Future<Uint8List?> fetchFontBytes(List<String> urls) async {
  for (final url in urls) {
    final bytes = await _httpGetBytes(url);
    if (bytes != null && bytes.isNotEmpty) return bytes;
  }
  return null;
}

Future<Uint8List?> _httpGetBytes(String url) async {
  // TLS 握手在部分网络下会瞬时失败，重试几次；补丁字体有 sha256 校验兜底。
  for (var attempt = 0; attempt < 3; attempt++) {
    final result = await _httpGetBytesOnce(url);
    if (result != null) return result;
    if (attempt < 2) {
      await Future<void>.delayed(const Duration(milliseconds: 700));
    }
  }
  return null;
}

Future<Uint8List?> _httpGetBytesOnce(String url) async {
  // 用系统网络栈下载，规避 Dart HttpClient 对部分站点的 TLS 握手问题。
  final uri = Uri.tryParse(url);
  if (uri == null || uri.scheme != 'https') return null;
  try {
    final bytes = await NativeBridge().httpGetBytes(url);
    if (bytes == null || bytes.length > 24 * 1024 * 1024) return null;
    return bytes;
  } catch (_) {
    return null;
  }
}
