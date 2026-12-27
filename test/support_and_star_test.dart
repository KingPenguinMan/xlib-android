import 'dart:typed_data';

import 'package:bookisle/controller.dart';
import 'package:bookisle/domain.dart';
import 'package:bookisle/native.dart';
import 'package:bookisle/screens.dart';
import 'package:bookisle/tip_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _SupportBridge extends NativeBridge {
  Map<String, dynamic> settings = {};
  List<DownloadRecord> mockDownloads = [];
  final List<String> openedUrls = [];
  final List<String> savedImages = [];
  int wechatScanCalls = 0;

  @override
  Future<Map<String, dynamic>> loadSettings() async => settings;

  @override
  Future<void> saveSettings(Map<String, dynamic> data) async =>
      settings = Map<String, dynamic>.from(data);

  @override
  Future<List<DownloadRecord>> downloads() async => mockDownloads;

  @override
  Future<void> openUrl(String url) async => openedUrls.add(url);

  @override
  Future<bool> saveImageToGallery(Uint8List bytes, String fileName) async {
    savedImages.add(fileName);
    return bytes.isNotEmpty;
  }

  @override
  Future<bool> openWechatScan() async {
    wechatScanCalls++;
    return true;
  }
}

DownloadRecord _doneDownload(String id) => DownloadRecord(
      id: id,
      title: 'Book $id',
      fileName: 'book_$id.epub',
      uri: 'content://books/$id',
      status: 'complete',
      received: 100,
      total: 100,
      error: '',
      created: DateTime(2026, 12, 27).millisecondsSinceEpoch,
      book: Book(
        id: 'b$id',
        hash: 'h$id',
        title: 'Book $id',
        author: 'Author',
        extension: 'epub',
        size: '1 MB',
      ),
    );

void main() {
  testWidgets(
    'TipPage orders QR above Star above Z-Library official card and wires QR save + WeChat + Star',
    (tester) async {
      final bridge = _SupportBridge();
      final controller = ReaderController(native: bridge);
      controller.activeOrigin = 'https://z-lib.gd';

      await tester.pumpWidget(
        MaterialApp(home: TipPage(controller: controller)),
      );
      await tester.pumpAndSettle();

      final qrY = tester.getTopLeft(find.text('微信扫码赞赏开发者 · 金额随意')).dy;
      final starY = tester.getTopLeft(find.text('前往 GitHub 点 Star')).dy;
      final officialY = tester.getTopLeft(find.text('Z-Library 官方捐款')).dy;
      expect(qrY, lessThan(starY));
      expect(starY, lessThan(officialY));

      await tester.tap(find.text('保存码并打开微信'));
      await tester.pumpAndSettle();
      expect(bridge.savedImages, ['xlib_donate_qr.png']);
      expect(bridge.wechatScanCalls, 1);

      await tester.ensureVisible(find.text('前往 GitHub 点 Star'));
      await tester.tap(find.text('前往 GitHub 点 Star'));
      await tester.pumpAndSettle();
      expect(bridge.openedUrls, [kGithubRepoUrl]);
    },
  );

  testWidgets('SettingsPage shows GitHub Star tile and opens repository URL', (
    tester,
  ) async {
    final bridge = _SupportBridge();
    final controller = ReaderController(native: bridge);
    controller.version = '0.3.2';

    await tester.pumpWidget(
      MaterialApp(home: SettingsPage(controller: controller)),
    );
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(find.text('给项目点 Star'), 200);
    await tester.ensureVisible(find.text('给项目点 Star'));
    await tester.pumpAndSettle();
    expect(find.text('给项目点 Star'), findsOneWidget);
    await tester.tap(find.text('给项目点 Star'));
    await tester.pumpAndSettle();
    expect(bridge.openedUrls, [kGithubRepoUrl]);
  });

  test(
    'support milestone prompt triggers once at threshold and never repeats after dismiss',
    () async {
      final bridge = _SupportBridge();
      final controller = ReaderController(native: bridge);
      controller.ready = true;
      controller.completedDownloadsTotal =
          ReaderController.supportPromptThreshold - 1;

      bridge.mockDownloads = [_doneDownload('d1')];
      await controller.refreshDownloads();

      expect(
        controller.completedDownloadsTotal,
        ReaderController.supportPromptThreshold,
      );
      expect(controller.pendingSupportPrompt, isTrue);

      await controller.dismissSupportPrompt();
      expect(controller.pendingSupportPrompt, isFalse);
      expect(controller.hideSupportPrompt, isTrue);
      expect(bridge.settings['hideSupportPrompt'], isTrue);

      // 后续再下载完成，不再重复弹出
      bridge.mockDownloads = [_doneDownload('d1'), _doneDownload('d2')];
      await controller.refreshDownloads();
      expect(controller.pendingSupportPrompt, isFalse);
      expect(
        controller.completedDownloadsTotal,
        ReaderController.supportPromptThreshold + 1,
      );
    },
  );

  testWidgets('SupportMilestoneSheet returns star/donate/dismiss actions', (
    tester,
  ) async {
    SupportMilestoneAction? picked;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () async {
                  picked = await showModalBottomSheet<SupportMilestoneAction>(
                    context: context,
                    builder: (_) =>
                        const SupportMilestoneSheet(downloadedCount: 5),
                  );
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('已帮你顺利下完 5 本书啦'), findsOneWidget);

    await tester.tap(find.text('去 GitHub 点颗免费的 Star'));
    await tester.pumpAndSettle();
    expect(picked, SupportMilestoneAction.star);
  });
}
