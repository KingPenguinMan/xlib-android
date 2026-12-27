import 'package:bookisle/controller.dart';
import 'package:bookisle/main.dart';
import 'package:bookisle/native.dart';
import 'package:bookisle/weread/weread_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _PerfNative extends NativeBridge {
  @override
  Future<Map<String, dynamic>> loadSettings() async => {
        'hideGroupInvite': true,
        'hideUpdatePrompt': true,
      };
  @override
  Future<void> saveSettings(Map<String, dynamic> data) async {}
}

void main() {
  test('setTab updates tabNotifier without triggering global controller rebuilds', () {
    final c = ReaderController(native: _PerfNative());
    var globalNotifications = 0;
    var tabNotifications = 0;
    c.addListener(() => globalNotifications++);
    c.tabNotifier.addListener(() => tabNotifications++);

    c.setTab(1);
    c.setTab(2);
    c.setTab(2); // 重复切同一页不重复通知
    c.setTab(0);

    expect(globalNotifications, 0);
    expect(tabNotifications, 3);
    expect(c.selectedTab, 0);
    c.dispose();
  });

  testWidgets('ReaderApp switches tabs smoothly and keeps idle non-active tabs Offstage', (
    tester,
  ) async {
    final c = ReaderController(native: _PerfNative());
    c.ready = true;
    c.hideGroupInvite = true;
    c.hideUpdatePrompt = true;

    await tester.pumpWidget(
      ReaderApp(
        controller: c,
        weread: WereadController(),
        autoStart: false,
      ),
    );
    await tester.pumpAndSettle();

    // 初始在 tab 0，其他 3 个 tab 应处于 Offstage(offstage: true)
    final offstagesAtStart = tester
        .widgetList<Offstage>(find.byType(Offstage))
        .where((w) => w.offstage)
        .length;
    expect(offstagesAtStart, greaterThanOrEqualTo(3));

    // 切换到 tab 1（书单）并完成过渡动画
    c.setTab(1);
    await tester.pumpAndSettle();
    expect(c.selectedTab, 1);

    final offstagesAfterSwitch = tester
        .widgetList<Offstage>(find.byType(Offstage))
        .where((w) => w.offstage)
        .length;
    expect(offstagesAfterSwitch, greaterThanOrEqualTo(3));
  });
}
