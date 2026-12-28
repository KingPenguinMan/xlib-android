import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:bookisle/api.dart';
import 'package:bookisle/controller.dart';
import 'package:bookisle/domain.dart';
import 'package:bookisle/native.dart';
import 'package:bookisle/patch.dart';
import 'package:bookisle/update.dart';
import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter_test/flutter_test.dart';

class _FakeNative extends NativeBridge {
  final String dir;
  Map<String, dynamic> settings = {};
  Session? storedSession;
  final List<String> installedPaths = [];

  _FakeNative(this.dir);

  @override
  Future<Map<String, dynamic>> loadSettings() async => settings;

  @override
  Future<void> saveSettings(Map<String, dynamic> data) async =>
      settings = Map<String, dynamic>.from(data);

  @override
  Future<Session?> loadSession() async => storedSession;

  @override
  Future<void> saveSession(Session? s) async => storedSession = s;

  @override
  Future<String> updateDir() async => dir;

  @override
  Future<String> filesDir() async => dir;

  @override
  Future<bool> installApk(String path) async {
    installedPaths.add(path);
    return true;
  }

  @override
  Future<List<String>> supportedAbis() async => const ['arm64-v8a'];
}

class _StubTransport extends HttpTransport {
  final Future<NetResponse> Function(
    String origin,
    String path,
    Session? session,
  ) handler;

  _StubTransport(this.handler);

  @override
  Future<NetResponse> request(
    String origin,
    String path, {
    String method = 'GET',
    Map<String, String>? form,
    Map<String, dynamic>? json,
    Session? session,
    Duration timeout = const Duration(seconds: 25),
  }) =>
      handler(origin, path, session);
}

String _releaseJson(String tag, {String? sha256, String? sumsUrl}) => jsonEncode([
      {
        'tag_name': tag,
        'name': 'xlib ${tag.replaceFirst('v', '')}',
        'body': '- 更新说明',
        'created_at': '2026-12-27T12:00:00+08:00',
        'prerelease': false,
        'draft': false,
        'assets': [
          {
            'name': 'xlib-android-$tag-arm64-v8a.apk',
            'browser_download_url':
                'https://example.com/xlib-android-$tag-arm64-v8a.apk',
            'sha256': ?sha256,
          },
          {
            'name': 'xlib-kindle-$tag-arm64-v8a.apk',
            'browser_download_url':
                'https://example.com/xlib-kindle-$tag-arm64-v8a.apk',
          },
          if (sumsUrl != null)
            {
              'name': 'SHA256SUMS.txt',
              'browser_download_url': sumsUrl,
            },
        ],
      },
    ]);

void main() {
  test('expandGithubRawMirrors expands raw URLs to 3 jsDelivr mirrors + raw', () {
    final mirrors = expandGithubRawMirrors(
      'https://raw.githubusercontent.com/KingPenguinMan/xlib-android/main/patches/route.json',
    );
    expect(mirrors, [
      'https://fastly.jsdelivr.net/gh/KingPenguinMan/xlib-android@main/patches/route.json',
      'https://gcore.jsdelivr.net/gh/KingPenguinMan/xlib-android@main/patches/route.json',
      'https://cdn.jsdelivr.net/gh/KingPenguinMan/xlib-android@main/patches/route.json',
      'https://raw.githubusercontent.com/KingPenguinMan/xlib-android/main/patches/route.json',
    ]);
    expect(
      expandGithubRawMirrors(
        'https://gitee.com/Gjbone/zlib-android/raw/master/a.json',
      ),
      ['https://gitee.com/Gjbone/zlib-android/raw/master/a.json'],
    );
  });

  test(
    'fetchReleases races CDN mirrors and picks newer version between GitHub and Gitee',
    () async {
      final requested = <String>[];
      final releases = await fetchReleases(
        writeCache: false,
        secondaryGrace: const Duration(milliseconds: 300),
        httpGetBytes: (url) async {
          requested.add(url);
          if (url.contains('fastly.jsdelivr.net')) {
            return Uint8List.fromList(utf8.encode(_releaseJson('v0.3.3')));
          }
          if (url.contains('gitee.com')) {
            return Uint8List.fromList(utf8.encode(_releaseJson('v0.3.2')));
          }
          // raw.githubusercontent.com 模拟国内超时/失败
          return null;
        },
      );
      expect(releases, hasLength(1));
      expect(releases.first.version, '0.3.3');
      expect(requested.any((u) => u.contains('fastly.jsdelivr.net')), isTrue);
      expect(requested.any((u) => u.contains('gcore.jsdelivr.net')), isTrue);
    },
  );

  test(
    'fetchReleases ignores faster stale gcore CDN cache when fresher mirror arrives within grace window',
    () async {
      final releases = await fetchReleases(
        writeCache: false,
        secondaryGrace: const Duration(milliseconds: 300),
        httpGetBytes: (url) async {
          if (url.contains('gcore.jsdelivr.net')) {
            // 模拟 gcore 边缘节点秒回滞后的 0.3.2 缓存
            return Uint8List.fromList(utf8.encode(_releaseJson('v0.3.2')));
          }
          if (url.contains('fastly.jsdelivr.net')) {
            // 模拟 fastly 慢 40ms 但返回最新 0.3.3
            await Future<void>.delayed(const Duration(milliseconds: 40));
            return Uint8List.fromList(utf8.encode(_releaseJson('v0.3.3')));
          }
          return null;
        },
      );
      expect(releases, hasLength(1));
      expect(releases.first.version, '0.3.3');
    },
  );

  test(
    'fetchPatchManifest and fetchPatchBody succeed via jsDelivr mirror when raw fails',
    () async {
      final manifestJson = jsonEncode({
        'patches': [
          {
            'id': 'route-1',
            'title': '线路更新',
            'kind': 'route',
            'url':
                'https://raw.githubusercontent.com/KingPenguinMan/xlib-android/main/patches/r.json',
            'sha256': sha256Hex('{"type":"route","addHosts":["z-lib.gd"]}'),
          },
        ],
      });
      final list = await fetchPatchManifest(
        httpGetBytes: (url) async {
          if (url.contains('gcore.jsdelivr.net')) {
            return Uint8List.fromList(utf8.encode(manifestJson));
          }
          return null;
        },
      );
      expect(list, isNotNull);
      expect(list!.single.id, 'route-1');

      final body = await fetchPatchBody(
        list.single.url,
        httpGetBytes: (url) async {
          if (url.contains('fastly.jsdelivr.net')) {
            return Uint8List.fromList(
              utf8.encode('{"type":"route","addHosts":["z-lib.gd"]}'),
            );
          }
          return null;
        },
      );
      expect(body, '{"type":"route","addHosts":["z-lib.gd"]}');
    },
  );

  test(
    'parseSha256Sums and fetchExpectedApkSha256 resolve checksums from SHA256SUMS.txt',
    () async {
      const expectedHash =
          '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef';
      final decoded = jsonDecode(
        _releaseJson(
          'v0.3.3',
          sumsUrl: 'https://example.com/releases/v0.3.3/SHA256SUMS.txt',
        ),
      ) as List;
      final release = AppRelease.fromJson(
        Map<String, dynamic>.from(decoded.first as Map),
      );
      expect(
        release.apkNameFor(const ['arm64-v8a']),
        'xlib-android-v0.3.3-arm64-v8a.apk',
      );
      expect(
        release.sha256SumsUrl,
        'https://example.com/releases/v0.3.3/SHA256SUMS.txt',
      );

      final resolved = await fetchExpectedApkSha256(
        release,
        const ['arm64-v8a'],
        httpGetBytes: (_) async => Uint8List.fromList(
          utf8.encode(
            '$expectedHash  xlib-android-v0.3.3-arm64-v8a.apk\n'
            'ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff *xlib-kindle-v0.3.3-arm64-v8a.apk\n',
          ),
        ),
      );
      expect(resolved, expectedHash);
      expect(parseContentRangeTotal('bytes 100-199/500'), 500);
      expect(parseContentRangeTotal('bytes 0-99/*'), isNull);
    },
  );

  test(
    'startUpdateDownload supports HTTP Range resume, 416 reset, and SHA-256 verification',
    () async {
      final tempDir = await Directory.systemTemp.createTemp('xlib_upd_test_');
      final payload = Uint8List.fromList(
        List<int>.generate(16384, (i) => i % 251),
      );
      final expectedSha = crypto.sha256.convert(payload).toString();
      final rangeHeaders = <String?>[];

      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((req) async {
        final range = req.headers.value(HttpHeaders.rangeHeader);
        rangeHeaders.add(range);
        if (req.uri.path == '/apk') {
          if (range != null && range.startsWith('bytes=')) {
            final start = int.parse(range.substring(6).split('-').first);
            if (start >= payload.length) {
              req.response.statusCode =
                  HttpStatus.requestedRangeNotSatisfiable;
              await req.response.close();
              return;
            }
            final slice = payload.sublist(start);
            req.response.statusCode = HttpStatus.partialContent;
            req.response.headers.set(
              HttpHeaders.contentRangeHeader,
              'bytes $start-${payload.length - 1}/${payload.length}',
            );
            req.response.contentLength = slice.length;
            req.response.add(slice);
            await req.response.close();
          } else {
            req.response.statusCode = HttpStatus.ok;
            req.response.contentLength = payload.length;
            req.response.add(payload);
            await req.response.close();
          }
        }
      });

      try {
        final native = _FakeNative(tempDir.path);
        final controller = ReaderController(native: native);

        // 1) 预写入前半段 .part 模拟中断后的断点续传
        final partFile = File('${tempDir.path}/update-0.3.3.apk.part');
        await partFile.writeAsBytes(payload.sublist(0, 4096));

        await controller.startUpdateDownload(
          'http://127.0.0.1:${server.port}/apk',
          version: '0.3.3',
          expectedSha256: expectedSha,
        );

        for (var i = 0; i < 60 && controller.updateDownloading; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }

        expect(rangeHeaders, contains('bytes=4096-'));
        expect(controller.updateDownloading, isFalse);
        expect(controller.downloadedApkVersion, '0.3.3');
        expect(controller.downloadedApkPath, isNotNull);
        expect(native.installedPaths, [controller.downloadedApkPath]);
        expect(
          await computeFileSha256(File(controller.downloadedApkPath!)),
          expectedSha,
        );
        expect(partFile.existsSync(), isFalse);

        // 2) SHA-256 不匹配时拦截安装并删除损坏文件
        final controllerBad = ReaderController(native: native);
        await controllerBad.startUpdateDownload(
          'http://127.0.0.1:${server.port}/apk',
          version: '0.3.4',
          expectedSha256: '0' * 64,
        );
        for (var i = 0; i < 60 && controllerBad.updateDownloading; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
        expect(controllerBad.downloadedApkPath, isNull);
        expect(controllerBad.notice, contains('校验未通过'));
        expect(File('${tempDir.path}/update-0.3.4.apk').existsSync(), isFalse);
        expect(
          File('${tempDir.path}/update-0.3.4.apk.part').existsSync(),
          isFalse,
        );

        // 3) 416 Range Not Satisfiable 自动删除脏 .part 并重下成功
        final stalePart = File('${tempDir.path}/update-0.3.5.apk.part');
        await stalePart.writeAsBytes(
          Uint8List(payload.length + 512),
        );
        final controller416 = ReaderController(native: native);
        await controller416.startUpdateDownload(
          'http://127.0.0.1:${server.port}/apk',
          version: '0.3.5',
          expectedSha256: expectedSha,
        );
        for (var i = 0; i < 60 && controller416.updateDownloading; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
        expect(controller416.downloadedApkVersion, '0.3.5');
        expect(
          await computeFileSha256(File(controller416.downloadedApkPath!)),
          expectedSha,
        );
      } finally {
        await server.close(force: true);
        await tempDir.delete(recursive: true);
      }
    },
  );

  test(
    'anonymous details, bookComments, and authorBooks work without login',
    () async {
      final seenSessions = <Session?>[];
      final transport = _StubTransport((origin, path, session) async {
        seenSessions.add(session);
        final uri = Uri.parse('$origin$path');
        if (path.startsWith('/eapi/book/')) {
          // 模拟某镜像匿名 EAPI 拒绝，触发 HTML 详情兜底
          return NetResponse(
            401,
            '{"success":0,"error":"Unauthorized"}',
            uri,
          );
        }
        if (path.startsWith('/book/')) {
          return NetResponse(
            200,
            '<html><body>'
            '<a href="/author/Camus">Camus</a>'
            '<div z-tab="comments">Comments 3</div>'
            '<z-bookcard id="42" href="/book/42/abc123" extension="EPUB" filesize="1.2 MB">'
            '<div slot="title">The Stranger</div>'
            '<div slot="author">Albert Camus</div>'
            '</z-bookcard>'
            '</body></html>',
            uri,
          );
        }
        if (path.startsWith('/author/')) {
          return NetResponse(
            200,
            '<html><body>'
            '<z-bookcard id="43" href="/book/43/def456" extension="PDF" filesize="2 MB">'
            '<div slot="title">The Plague</div>'
            '<div slot="author">Albert Camus</div>'
            '</z-bookcard>'
            '</body></html>',
            uri,
          );
        }
        return NetResponse(404, '', uri);
      });

      final controller = ReaderController(
        native: _FakeNative(''),
        api: LibraryApi(transport: transport),
      );
      controller.activeOrigin = 'https://z-lib.gd';
      controller.routes = [
        RouteInfo(
          'https://z-lib.gd',
          status: RouteStatus.healthy,
          milliseconds: 30,
          resolvedOrigin: 'https://z-lib.gd',
        ),
      ];

      expect(controller.loggedIn, isFalse);
      const seed = Book(
        id: '42',
        hash: 'abc123',
        title: 'The Stranger',
        author: 'Albert Camus',
        year: '1942',
        language: 'Chinese',
        extension: 'epub',
        size: '1.2 MB',
        cover: '',
        description: '',
      );

      final detailed = await controller.details(seed);
      expect(detailed.authorProfile, '/author/Camus');
      expect(detailed.commentCount, 3);

      final comments = await controller.bookComments(seed);
      expect(comments.total, 3);

      final byAuthor = await controller.authorBooks('/author/Camus');
      expect(byAuthor, hasLength(1));
      expect(byAuthor.first.title, 'The Plague');
      expect(seenSessions.every((s) => s == null), isTrue);
    },
  );
}
