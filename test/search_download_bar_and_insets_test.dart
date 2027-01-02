import 'package:bookisle/controller.dart';
import 'package:bookisle/domain.dart';
import 'package:bookisle/native.dart';
import 'package:bookisle/screens.dart';
import 'package:bookisle/weread/weread_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _TestNativeBridge extends NativeBridge {
  Map<String, dynamic> _settings = {};
  List<DownloadRecord> records = [];

  @override
  Future<Map<String, dynamic>> loadSettings() async => _settings;

  @override
  Future<void> saveSettings(Map<String, dynamic> data) async =>
      _settings = Map<String, dynamic>.from(data);

  @override
  Future<List<DownloadRecord>> downloads() async => records;
}

Book _sampleBook(String id, String title) => Book(
  id: id,
  hash: 'hash_$id',
  title: title,
  author: '测试作者',
  extension: 'epub',
  size: '1.2 MB',
);

DownloadRecord _activeDownload(String id, String title) => DownloadRecord(
  id: id,
  title: title,
  fileName: '$title.epub',
  uri: 'content://books/$id',
  status: 'running',
  received: 45,
  total: 100,
  error: '',
  created: DateTime(2027, 1, 2).millisecondsSinceEpoch,
  book: _sampleBook(id, title),
);

void main() {
  testWidgets(
    'SearchPage shows DownloadProgressBar, switches between 搜索结果 and 下载任务, and respects 3-button nav bar inset',
    (tester) async {
      final bridge = _TestNativeBridge();
      final controller = ReaderController(native: bridge);
      final weread = WereadController();
      final book = _sampleBook('101', '如何拥抱一只刺猬');
      controller.searchPage = BookPage([book], 1, 1);
      controller.downloads = [_activeDownload('d1', '如何拥抱一只刺猬')];

      const navBarInset = 48.0;
      const screenSize = Size(390, 844);

      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(
              size: screenSize,
              padding: EdgeInsets.only(top: 24, bottom: navBarInset),
            ),
            child: SearchPage(controller: controller, weread: weread),
          ),
        ),
      );
      await tester.pump();

      // 1. Download progress banner & 2-tab bottom switcher are visible on SearchPage.
      expect(find.byType(DownloadProgressBar), findsOneWidget);
      expect(find.textContaining('1 个下载中 · 45%'), findsOneWidget);
      expect(find.text('搜索结果'), findsWidgets);
      expect(find.text('下载任务'), findsOneWidget);

      // 2. Bottom bar interactive destinations stay strictly above the 48px 3-button nav bar.
      final navLabelBottom = tester.getBottomLeft(find.text('下载任务')).dy;
      expect(navLabelBottom, lessThanOrEqualTo(screenSize.height - navBarInset));

      // 3. Tapping 查看 on DownloadProgressBar switches to the 下载任务 tab directly.
      await tester.tap(find.text('查看'));
      await tester.pump();
      expect(find.byType(DownloadsScreen), findsOneWidget);
      expect(find.text('进行中 (1)'), findsOneWidget);

      // 4. Switching back to 搜索结果 preserves search results without reloading.
      await tester.tap(find.text('搜索结果').last);
      await tester.pump();
      expect(find.text('如何拥抱一只刺猬'), findsWidgets);
    },
  );

  testWidgets(
    'SearchPage hides bottom bar while keyboard is open and glass DownloadProgressBar respects bottom safe area',
    (tester) async {
      final bridge = _TestNativeBridge();
      final controller = ReaderController(native: bridge);
      final weread = WereadController();
      controller.downloads = [_activeDownload('d2', '局外人')];

      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(
              size: Size(390, 844),
              padding: EdgeInsets.only(top: 24, bottom: 48),
              viewInsets: EdgeInsets.only(bottom: 300),
            ),
            child: SearchPage(controller: controller, weread: weread),
          ),
        ),
      );
      await tester.pump();

      // Bottom navigation bar and download bar stay hidden while typing with keyboard open.
      expect(find.byType(NavigationBar), findsNothing);
      expect(find.byType(DownloadProgressBar), findsNothing);

      // Standalone glass DownloadProgressBar clears a 48px 3-button system nav bar.
      await controller.setThemeStyle('glass');
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(
              size: Size(390, 844),
              padding: EdgeInsets.only(bottom: 48),
            ),
            child: Scaffold(
              body: const SizedBox.expand(),
              bottomNavigationBar: DownloadProgressBar(controller: controller),
            ),
          ),
        ),
      );
      await tester.pump();

      final barBottom = tester.getBottomLeft(find.text('查看')).dy;
      expect(barBottom, lessThanOrEqualTo(844 - 48));
    },
  );
}
