import 'package:bookisle/controller.dart';
import 'package:bookisle/domain.dart';
import 'package:bookisle/screens.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'revision_9001_test.dart' show SettingsBridge;

void main() {
  test('history timestamps with different encodings resolve to the same local time', () {
    final utc = DateTime.utc(2026, 11, 29, 23, 40, 15);
    final local = utc.toLocal();
    for (final raw in [
      '2026-11-29 23:40:15',
      '2026/11/29 23:40:15',
      '2026-11-29T23:40:15Z',
      '2026-11-30T07:40:15+08:00',
      '${utc.millisecondsSinceEpoch ~/ 1000}',
      '${utc.millisecondsSinceEpoch}',
    ]) {
      final book = Book.fromJson({'date': raw});
      expect(book.localDownloadTime, local, reason: raw);
      expect(Book.fromJson(book.toJson()).localDownloadTime, local);
    }
    expect(
      Book.fromJson({'date': '2026-11-29'}).localDownloadTime,
      DateTime(2026, 11, 29),
    );
    expect(Book.fromJson({'date': 'unknown'}).localDownloadTime, isNull);
  });

  testWidgets(
    'long press moves the collapsed handle, persists on release and allows a later tap',
    (tester) async {
      final native = SettingsBridge();
      final c = ReaderController(native: native)
        ..downloadBarHidden = true
        ..resolvingDownloads.add('1');
      addTearDown(c.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: ListenableBuilder(
            listenable: c,
            builder: (_, _) => Scaffold(
              body: Stack(
                fit: StackFit.expand,
                children: [DownloadEdgeHandle(controller: c)],
              ),
              bottomNavigationBar: const SizedBox(
                height: 56,
                child: Text('导航'),
              ),
            ),
          ),
        ),
      );
      final handle = find.byTooltip('展开下载进度');
      final gesture = await tester.startGesture(tester.getCenter(handle));
      await tester.pump(const Duration(milliseconds: 550));
      const middle = Offset(188, 150);
      await gesture.moveTo(middle);
      await tester.pump();
      expect((tester.getCenter(handle) - middle).distance, lessThan(.01));
      await gesture.moveTo(const Offset(-40, 900));
      await tester.pump();
      await gesture.up();
      await tester.pump();
      expect(c.downloadBarHidden, true);
      expect(native.saved['downloadHandleX'], -1.0);
      expect(native.saved['downloadHandleY'], 1.0);
      expect(tester.getRect(handle).left, 0);
      expect(
        tester.getRect(handle).bottom,
        tester.getTopLeft(find.text('导航')).dy,
      );
      await tester.tap(handle);
      await tester.pump();
      expect(c.downloadBarHidden, false);
      await c.setDownloadBarHidden(true);
      await tester.pump();
      expect(tester.getRect(handle).left, 0);
    },
  );
}
