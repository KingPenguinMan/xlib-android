import 'package:bookisle/patch.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('补丁清单条目解析并按版本区间过滤', () {
    final p = AppPatch.fromJson({
      'id': 'theme-presets-202612',
      'title': '新增配色预设',
      'url': 'https://example.com/p.json',
      'sha256': '8E9CD061',
      'kind': 'theme',
      'size': 279,
      'minVersion': '0.3.2',
      'maxVersion': '0.3.4',
    });
    expect(p.sha256, '8e9cd061');
    expect(p.kindLabel, '配色');
    expect(p.appliesTo('0.3.1'), false);
    expect(p.appliesTo('0.3.2'), true);
    expect(p.appliesTo('0.3.4'), true);
    expect(p.appliesTo('0.3.5'), false);
  });

  test('sha256 校验与已安装状态判断', () {
    const body = '{"type":"theme","presets":[{"name":"x","color":"#112233"}]}';
    final sha = sha256Hex(body);
    final patch = AppPatch(
      id: 'p1',
      title: 't',
      url: 'https://example.com/p.json',
      sha256: sha,
    );
    expect(isPatchInstalled(patch, {'p1': body}), true);
    expect(isPatchInstalled(patch, {'p1': '${body}x'}), false);
    expect(isPatchInstalled(patch, {}), false);
    expect(sha256Hex('${body}x'), isNot(sha));
  });

  test('线路补丁只接受合法域名，配色补丁解析颜色', () {
    final route = parsePatchEffect(
      '{"type":"route","addHosts":["New-Mirror.Example","bad host","ok.example.org"]}',
    );
    expect(route.addHosts, ['new-mirror.example', 'ok.example.org']);

    final theme = parsePatchEffect(
      '{"type":"theme","presets":['
      '{"name":"a","color":"#112233"},'
      '{"name":"b","color":"#AABBCCDD"},'
      '{"name":"bad","color":"123"}]}',
    );
    expect(theme.presets.length, 2);
    expect(theme.presets.first.name, 'a');
    expect(theme.presets.first.color, 0xff112233);
    // 8 位色会去掉 alpha，强制不透明。
    expect(theme.presets.last.color, 0xffbbccdd);
    expect(parseHexColor('#112233'), 0xff112233);
    expect(parseHexColor('not-a-color'), null);
  });

  test('未知类型的补丁不会产生效果', () {
    final effect = parsePatchEffect('{"type":"hack","addHosts":["a.example"]}');
    expect(effect.addHosts, isEmpty);
    expect(effect.presets, isEmpty);
  });

  test('主题补丁可追加液态玻璃纯色背景（如纯黑）', () {
    final effect = parsePatchEffect(
      '{"type":"theme","glassTints":['
      '{"name":"纯黑","color":"#000000"},'
      '{"name":"bad","color":"xyz"}]}',
    );
    expect(effect.glassTints.length, 1);
    expect(effect.glassTints.first.name, '纯黑');
    expect(effect.glassTints.first.color, 0xff000000);
  });
}
