import 'package:bookisle/api.dart';
import 'package:bookisle/controller.dart';
import 'package:bookisle/domain.dart';
import 'package:bookisle/screens.dart';
import 'package:bookisle/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'revision_9001_test.dart' show RevisionApi, SettingsBridge;

class AccountLists extends RevisionApi {
  final snapshots = <String, Booklist>{};
  bool? requestedPrivate;
  @override
  Future<Booklist?> latestRouteBackup(String origin, Session session) async =>
      snapshots[session.userId];
  @override
  Future<void> createBooklist(
    String origin,
    Session session, {
    required String title,
    String description = '',
    bool isPrivate = false,
  }) async {
    requestedPrivate = isPrivate;
    snapshots[session.userId] = Booklist(
      id: '1',
      title: title,
      description: description,
    );
  }
}

class PagedBooklistController extends ReaderController {
  final requests = <int>[];
  @override
  Future<BookPage> booklistBooks(String href, {int page = 1}) async {
    requests.add(page);
    final books = List.generate(12, (i) {
      final id = '${(page - 1) * 12 + i + 1}';
      return Book(id: id, hash: id, title: '书籍 $id');
    });
    return BookPage(books, page, 2);
  }
}

void main() {
  testWidgets('书单加载更多后可以一键返回顶部并保留两页书籍', (tester) async {
    final controller = PagedBooklistController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: BooklistBooksPage(
          controller: controller,
          list: const Booklist(id: 'example', title: '测试书单', quantity: 24),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final top = find.byTooltip('回到顶部').hitTestable();
    expect(top, findsNothing);
    final more = find.text('显示更多');
    await tester.scrollUntilVisible(more, 350);
    await tester.pumpAndSettle();
    expect(top, findsOneWidget);
    await tester.tap(more);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byWidgetPredicate((w) => w is BookTile && w.book.id == '24'),
      350,
    );
    await tester.pumpAndSettle();
    await tester.tap(top);
    await tester.pumpAndSettle();
    expect(find.text('已显示 24 本 / 共 24 本').hitTestable(), findsOneWidget);
    expect(top, findsNothing);
    expect(controller.requests, [1, 2]);
  });

  const account = Session('a', 'test', '');
  test('two devices merge a verified private account backup; another account cannot restore it', () async {
    final source = AccountLists();
    final deviceA = ReaderController(api: source, native: SettingsBridge())
      ..session = account
      ..activeOrigin = 'https://z-lib.by';
    addTearDown(deviceA.dispose);
    await deviceA.addRoute('a.example');
    await deviceA.addRoute('b.example:8443');
    await deviceA.backupCustomRoutes();
    expect(source.requestedPrivate, true);
    final dest = AccountLists()..snapshots.addAll(source.snapshots);
    final deviceB = ReaderController(api: dest, native: SettingsBridge())
      ..session = account
      ..activeOrigin = 'https://z-lib.by';
    addTearDown(deviceB.dispose);
    await deviceB.addRoute('c.example');
    final origins = await deviceB.fetchRouteBackup();
    expect(await deviceB.importCustomRoutes(origins, 'a'), 2);
    expect(await deviceB.importCustomRoutes(origins, 'a'), 0);
    expect(
      dest.customOrigins,
      containsAll([
        'https://a.example',
        'https://b.example:8443',
        'https://c.example',
      ]),
    );
    final code = deviceA.routeTransferCode();
    expect(deviceB.decodeRouteBackup(code), origins);
    expect(
      () => deviceB.decodeRouteBackup(code.substring(0, code.length - 5)),
      throwsA(isA<ApiException>()),
    );
    deviceB.session = const Session('b', 'test', '');
    await expectLater(deviceB.fetchRouteBackup(), throwsA(isA<ApiException>()));
    await expectLater(
      deviceB.importCustomRoutes(origins, 'a'),
      throwsA(isA<ApiException>()),
    );
  });

  test('deleting the selected custom route persists removal and chooses a built-in route', () async {
    final api = RevisionApi();
    final storage = SettingsBridge();
    final c = ReaderController(api: api, native: storage);
    addTearDown(c.dispose);
    await c.addRoute('a.example');
    await c.selectRoute(
      c.routes.firstWhere((r) => r.origin == 'https://a.example'),
    );
    await c.deleteCustomRoute('https://a.example');
    expect(c.automatic, true);
    expect(api.customOrigins, isEmpty);
    expect(c.activeOrigin, isNot('https://a.example'));
    expect(storage.saved['customOrigins'], isEmpty);
    expect(c.routes.any((r) => r.origin == 'https://a.example'), false);
  });

  testWidgets(
    'eye collapses and edge arrow restores without occupying the navigation bar',
    (tester) async {
      final c = ReaderController(native: SettingsBridge())
        ..resolvingDownloads.add('1');
      addTearDown(c.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: ListenableBuilder(
            listenable: c,
            builder: (_, _) => Scaffold(
              body: Stack(
                fit: StackFit.expand,
                children: [
                  const SizedBox.expand(),
                  DownloadEdgeHandle(controller: c),
                ],
              ),
              bottomNavigationBar: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  DownloadProgressBar(controller: c),
                  const SizedBox(height: 52, child: Text('底部导航')),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.byTooltip('收起到屏幕边缘'));
      await tester.pump();
      expect(find.byTooltip('展开下载进度'), findsOneWidget);
      expect(
        tester.getRect(find.byType(InkWell).first).bottom,
        lessThan(tester.getRect(find.text('底部导航')).top),
      );
      await tester.tap(find.byTooltip('展开下载进度'));
      await tester.pump();
      expect(find.byTooltip('收起到屏幕边缘'), findsOneWidget);
    },
  );
}
