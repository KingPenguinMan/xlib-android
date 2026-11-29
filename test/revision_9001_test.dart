import 'dart:async';

import 'package:bookisle/api.dart';
import 'package:bookisle/controller.dart';
import 'package:bookisle/domain.dart';
import 'package:bookisle/native.dart';
import 'package:flutter_test/flutter_test.dart';

class SettingsBridge extends NativeBridge {
  Map<String, dynamic> saved = {};
  @override
  Future<void> saveSettings(Map<String, dynamic> data) async => saved = data;
}

class RevisionApi extends LibraryApi {
  final requests = <Completer<BookPage>>[];
  @override
  Future<BookPage> history(String origin, Session session, int page) {
    final result = Completer<BookPage>();
    requests.add(result);
    return result.future;
  }

  @override
  Future<Map<String, dynamic>> profile(String origin, Session session) async =>
      {};

  @override
  Future<RouteInfo> probe(String origin) async =>
      RouteInfo(origin, status: RouteStatus.healthy);
}

void main() {
  test('detail metadata survives cache and HTML tab markup', () {
    const source =
        '<a href="/author/Alice">Alice</a><span z-tab="comments">Comments <b>16</b></span>';
    final book = Book.fromJson({
      'authorProfile': LibraryApi.authorLinkFromHtml(source),
      'commentCount': LibraryApi.commentCountFromHtml(source),
      'reviewJson': '[{"body":"hello"}]',
    });
    final restored = Book.fromJson(book.withCover('cover').toJson());
    expect(restored.authorProfile, '/author/Alice');
    expect(restored.commentCount, 16);
    expect(restored.reviewJson, book.reviewJson);
  });

  test(
    'user route is saved, probed and trusted only on its HTTPS origin',
    () async {
      final api = RevisionApi();
      final bridge = SettingsBridge();
      final c = ReaderController(native: bridge, api: api);
      addTearDown(c.dispose);
      await c.addRoute('mirror.example:8443/');
      expect(bridge.saved['customOrigins'], ['https://mirror.example:8443']);
      expect(
        c.routes.any(
          (r) => r.origin == 'https://mirror.example:8443' && r.usable,
        ),
        isTrue,
      );
      expect(
        trustedOrigin(
          Uri.parse('https://mirror.example:8443/book'),
          api.customOrigins,
        ),
        isTrue,
      );
      expect(
        trustedOrigin(
          Uri.parse('https://sub.mirror.example:8443'),
          api.customOrigins,
        ),
        isFalse,
      );
      expect(ReaderController.parseRoute('http://mirror.example'), isNull);
      expect(
        ReaderController.parseRoute('https://user@mirror.example'),
        isNull,
      );
      await c.setDownloadBarHidden(true);
      expect(bridge.saved['downloadBarHidden'], true);
      await c.setDownloadBarHidden(false);
      expect(bridge.saved['downloadBarHidden'], false);
    },
  );

  test('download during history load schedules a fresh head request', () async {
    final api = RevisionApi();
    final c = ReaderController(native: SettingsBridge(), api: api)
      ..session = const Session('test', 'key', '')
      ..activeOrigin = 'https://z-lib.by';
    addTearDown(c.dispose);
    final previous = c.loadHistory(page: 2);
    await Future<void>.delayed(Duration.zero);
    c.refreshDownloadAccount();
    api.requests.first.complete(const BookPage([], 2, 2));
    await previous;
    await Future<void>.delayed(Duration.zero);
    expect(api.requests.length, 2);
    api.requests.last.complete(
      const BookPage(
        [Book(title: 'Fresh download', id: '1', hash: 'h', cover: 'cover')],
        1,
        1,
      ),
    );
    await Future<void>.delayed(Duration.zero);
    expect(c.historyPage!.books.single.title, 'Fresh download');
  });
}
