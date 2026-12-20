import 'dart:typed_data';

import 'package:bookisle/fonts.dart';
import 'package:flutter_test/flutter_test.dart';

/// 构造一个只含一个表的最小 TTC，供解析测试使用。
Uint8List _buildTtc() {
  // sfnt 起点：TTC 头 12 字节 + 4 字节字体偏移表 + 4 字节填充 = 20。
  const sfntOffset = 20;
  const numTables = 1;
  const tableData = [1, 2, 3, 4, 5];
  const tableLength = 5;
  const tableOffset = sfntOffset + 12 + numTables * 16;
  final total = tableOffset + ((tableLength + 3) & ~3);
  final bytes = Uint8List(total);
  final d = ByteData.sublistView(bytes);
  // TTC 头
  bytes.setRange(0, 4, 'ttcf'.codeUnits);
  d.setUint32(4, 0x00010000, Endian.big);
  d.setUint32(8, 1, Endian.big); // numFonts
  d.setUint32(12, sfntOffset, Endian.big);
  // sfnt 头
  d.setUint32(sfntOffset, 0x00010000, Endian.big);
  d.setUint16(sfntOffset + 4, numTables, Endian.big);
  // 表记录：tag / checksum / offset / length
  final rec = sfntOffset + 12;
  bytes.setRange(rec, rec + 4, 'cmap'.codeUnits);
  d.setUint32(rec + 4, 0, Endian.big);
  d.setUint32(rec + 8, tableOffset, Endian.big);
  d.setUint32(rec + 12, tableLength, Endian.big);
  bytes.setRange(tableOffset, tableOffset + tableLength, tableData);
  return bytes;
}

void main() {
  test('extractFirstFontFromTtc converts a collection to a single sfnt', () {
    final out = extractFirstFontFromTtc(_buildTtc());
    expect(out, isNotNull);
    final d = ByteData.sublistView(out!);
    expect(out.length, 36); // 12 + 16 + 8（5 字节表数据按 4 字节对齐）
    expect(d.getUint32(0, Endian.big), 0x00010000);
    expect(d.getUint16(4, Endian.big), 1);
    expect(String.fromCharCodes(out.sublist(12, 16)), 'cmap');
    // 表数据被搬到了新的偏移 28。
    expect(d.getUint32(12 + 8, Endian.big), 28);
    expect(out.sublist(28, 33), [1, 2, 3, 4, 5]);
  });

  test('extractFirstFontFromTtc rejects non-TTC and truncated input', () {
    expect(extractFirstFontFromTtc(Uint8List.fromList([0, 1, 0, 0])), isNull);
    final broken = _buildTtc().sublist(0, 24);
    expect(extractFirstFontFromTtc(broken), isNull);
  });
}
