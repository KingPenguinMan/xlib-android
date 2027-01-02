import 'package:bookisle/api.dart';
import 'package:bookisle/controller.dart';
import 'package:bookisle/domain.dart';
import 'package:bookisle/main.dart';
import 'package:bookisle/native.dart';
import 'package:bookisle/screens.dart';
import 'package:bookisle/weread/weread_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _MemNative extends NativeBridge {
  Map<String, dynamic> settings = {};

  @override
  Future<Map<String, dynamic>> loadSettings() async => settings;

  @override
  Future<void> saveSettings(Map<String, dynamic> data) async =>
      settings = Map<String, dynamic>.from(data);
}

class _PagedHistoryApi extends LibraryApi {
  final Map<int, BookPage> pages;
  final List<int> requestedPages = [];

  _PagedHistoryApi(this.pages);

  @override
  Future<BookPage> history(String origin, Session session, int page) async {
    requestedPages.add(page);
    return pages[page] ?? BookPage(const [], page, 0);
  }
}

void main() {
  test('BookPage.fromJson handles total_items/limit, next, and has_next', () {
    final fromItems = BookPage.fromJson({
      'books': [
        {'id': '1', 'hash': 'h1', 'title': 'A'},
      ],
      'pagination': {'current': 1, 'total_items': 45, 'limit': 20},
    }, 1);
    expect(fromItems.page, 1);
    expect(fromItems.totalPages, 3);

    final fromNext = BookPage.fromJson({
      'books': [
        {'id': '2', 'hash': 'h2', 'title': 'B'},
      ],
      'pagination': {'current': 2, 'next': 3},
    }, 2);
    expect(fromNext.page, 2);
    expect(fromNext.totalPages, 3);

    final fromHasNext = BookPage.fromJson({
      'books': [
        {'id': '3', 'hash': 'h3', 'title': 'C'},
      ],
      'pagination': {'current': 1, 'has_next': true},
    }, 1);
    expect(fromHasNext.totalPages, 2);
  });

  test(
    'loadHistory & loadAllHistory load all small pages when server omits total_pages and preserve distinct authors',
    () async {
      Book mk(int i, {String? title, String author = ''}) => Book(
        id: '$i',
        hash: 'h$i',
        title: title ?? 'Book $i',
        author: author,
        extension: 'EPUB',
        downloadedAt: '2027-01-01 10:${(59 - i).toString().padLeft(2, '0')}',
      );

      // Server returns only 10 items per page with totalPages = 0 (previously stuck at page 1!).
      final api = _PagedHistoryApi({
        1: BookPage(
          [
            mk(1, title: '经济学原理', author: '曼昆'),
            mk(2, title: '经济学原理', author: '马歇尔'),
            for (var i = 3; i <= 10; i++) mk(i),
          ],
          1,
          0,
        ),
        2: BookPage([for (var i = 11; i <= 20; i++) mk(i)], 2, 0),
        3: BookPage([for (var i = 21; i <= 25; i++) mk(i)], 3, 0),
        4: const BookPage([], 4, 0),
      });

      final c = ReaderController(api: api, native: _MemNative())
        ..session = const Session('u1', 'k1', 'test@example.com')
        ..activeOrigin = 'https://z-lib.by';
      addTearDown(c.dispose);

      await c.loadHistory(page: 1);
      expect(c.historyPage!.books.length, 10);
      expect(c.historyPage!.totalPages, 2);

      await c.loadAllHistory();
      expect(api.requestedPages, [1, 2, 3, 4]);
      expect(c.historyPage!.books.length, 25);
      expect(c.historyPage!.page, c.historyPage!.totalPages);
      // Both same-title books with different authors are preserved.
      expect(
        c.historyPage!.books.where((b) => b.title == '经济学原理').length,
        2,
      );
    },
  );

  testWidgets(
    'WeRead optional toggles control HomeScaffold tab, SearchPage scope bar, SettingsPage UI, and persist',
    (tester) async {
      final native = _MemNative();
      final c = ReaderController(native: native)
        ..ready = true
        ..hideGroupInvite = true
        ..hideUpdatePrompt = true
        ..version = '0.3.3';
      final weread = WereadController();
      addTearDown(c.dispose);

      // 1. Mount AppShell with WeRead visible, then disable live without tapping the bottom bar.
      await tester.pumpWidget(
        MaterialApp(
          home: AppShell(controller: c, weread: weread),
        ),
      );
      await tester.pump();
      expect(find.text('微信读书'), findsOneWidget);

      c.setTab(3);
      expect(c.tabNotifier.value, 3);
      await c.setShowWereadTab(false);
      await tester.pump();
      expect(c.tabNotifier.value, 0);
      expect(native.settings['showWereadTab'], false);
      expect(find.text('微信读书'), findsNothing);
      expect(find.text('首页'), findsOneWidget);
      expect(find.text('历史'), findsOneWidget);

      // Re-enabling restores the bottom tab immediately too.
      await c.setShowWereadTab(true);
      await tester.pump();
      expect(find.text('微信读书'), findsOneWidget);
      await c.setShowWereadTab(false);
      await tester.pump();
      expect(find.text('微信读书'), findsNothing);

      // 2. Disabling WeRead search hides source selector & unlogged WeRead notice in SearchPage.
      await c.setShowWereadSearch(false);
      await tester.pumpWidget(
        MaterialApp(
          home: SearchPage(controller: c, weread: weread),
        ),
      );
      await tester.pump();
      expect(find.text('微信读书 · 未登录'), findsNothing);
      expect(find.text('微信读书未登录，本次只在 xlib 中搜索'), findsNothing);
      expect(find.text('仅中文'), findsOneWidget);

      // 3. SettingsPage shows WeRead toggles and toggling master switch off hides sub-switches.
      await tester.pumpWidget(
        MaterialApp(home: SettingsPage(controller: c)),
      );
      await tester.pump();
      expect(find.text('启用微信读书'), findsOneWidget);
      expect(find.text('底栏显示「微信读书」'), findsOneWidget);
      expect(find.text('搜索页显示「微信读书」'), findsOneWidget);

      await tester.tap(find.text('启用微信读书'));
      await tester.pump();
      expect(c.wereadEnabled, isFalse);
      expect(native.settings['wereadEnabled'], false);
      expect(find.text('底栏显示「微信读书」'), findsNothing);
    },
  );
}
