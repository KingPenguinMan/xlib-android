import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'controller.dart';
import 'eink.dart';
import 'widgets.dart';
import 'screens.dart';
import 'reading_invite.dart';
import 'weread/weread_controller.dart';
import 'weread/weread_screens.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(ReaderApp(controller: ReaderController(), weread: WereadController()));
}

/// 墨水屏主题：只用黑、白、灰，圆角压小，卡片用描边代替阴影。
ThemeData einkTheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final ink = dark ? const Color(0xfff2f2f2) : const Color(0xff101010);
  final paper = dark ? const Color(0xff101010) : const Color(0xffffffff);
  final line = dark ? const Color(0xff3a3a3a) : const Color(0xffd0d0d0);
  final fill = dark ? const Color(0xff1c1c1c) : const Color(0xfff2f2f2);
  final scheme = ColorScheme(
    brightness: brightness,
    primary: ink,
    onPrimary: paper,
    secondary: ink,
    onSecondary: paper,
    error: ink,
    onError: paper,
    surface: paper,
    onSurface: ink,
    surfaceContainerHighest: fill,
    outlineVariant: line,
  );
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    brightness: brightness,
    scaffoldBackgroundColor: paper,
    // 墨水屏整屏刷新很慢，页面切换不做任何动画。
    pageTransitionsTheme: const PageTransitionsTheme(
      builders: {TargetPlatform.android: _NoTransitionsBuilder()},
    ),
    navigationBarTheme: const NavigationBarThemeData(
      iconTheme: WidgetStatePropertyAll(IconThemeData(size: 19)),
      labelTextStyle: WidgetStatePropertyAll(
        TextStyle(fontSize: 11, fontWeight: FontWeight.w500),
      ),
    ),
    drawerTheme: DrawerThemeData(
      backgroundColor: paper,
      shape: const RoundedRectangleBorder(),
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: paper,
      shape: Border(bottom: BorderSide(color: line, width: 1)),
      surfaceTintColor: Colors.transparent,
      systemOverlayStyle: dark
          ? SystemUiOverlayStyle.light
          : SystemUiOverlayStyle.dark,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: fill,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(4),
        borderSide: BorderSide(color: line),
      ),
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(48, 50),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(48, 48),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
      ),
    ),
    cardTheme: CardThemeData(
      elevation: 0,
      margin: EdgeInsets.zero,
      color: paper,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(4),
        side: BorderSide(color: line),
      ),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: paper,
      showDragHandle: true,
    ),
    dividerTheme: DividerThemeData(color: line, space: 1),
    textTheme: const TextTheme(
      headlineLarge: TextStyle(
        fontFamily: 'serif',
        fontSize: 22,
        fontWeight: FontWeight.w800,
        height: 1.35,
      ),
      headlineSmall: TextStyle(
        fontFamily: 'serif',
        fontSize: 20,
        fontWeight: FontWeight.w700,
        height: 1.35,
      ),
      titleLarge: TextStyle(
        fontFamily: 'serif',
        fontSize: 17,
        fontWeight: FontWeight.w700,
      ),
      titleMedium: TextStyle(
        fontFamily: 'serif',
        fontSize: 15,
        fontWeight: FontWeight.w600,
        height: 1.5,
      ),
      bodyMedium: TextStyle(fontSize: 14, height: 1.6),
      bodySmall: TextStyle(fontSize: 12, height: 1.5),
    ),
  );
}

/// 不做任何转场动画，直接显示目标页。
class _NoTransitionsBuilder extends PageTransitionsBuilder {
  const _NoTransitionsBuilder();

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) => child;
}

ThemeData readerTheme(Brightness brightness) {
  if (einkMode) return einkTheme(brightness);
  final dark = brightness == Brightness.dark;
  final scheme = ColorScheme.fromSeed(
    seedColor: const Color(0xff435534),
    brightness: brightness,
    surface: dark ? const Color(0xff1e221b) : const Color(0xfffaf6ec),
  );
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    brightness: brightness,
    scaffoldBackgroundColor: scheme.surface,
    navigationBarTheme: const NavigationBarThemeData(
      iconTheme: WidgetStatePropertyAll(IconThemeData(size: 19)),
      labelTextStyle: WidgetStatePropertyAll(
        TextStyle(fontSize: 11, fontWeight: FontWeight.w500),
      ),
    ),
    drawerTheme: DrawerThemeData(
      backgroundColor: scheme.surface,
      shape: const RoundedRectangleBorder(),
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: scheme.surface,
      shape: Border(
        bottom: BorderSide(color: scheme.outlineVariant, width: .6),
      ),
      surfaceTintColor: Colors.transparent,
      systemOverlayStyle: dark
          ? SystemUiOverlayStyle.light
          : SystemUiOverlayStyle.dark,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: scheme.surfaceContainerHighest.withValues(alpha: .48),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: BorderSide.none,
      ),
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(48, 50),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(48, 48),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),
    ),
    cardTheme: CardThemeData(
      elevation: 0,
      margin: EdgeInsets.zero,
      color: dark ? const Color(0xff272d23) : const Color(0xfff6f1e6),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: scheme.surface,
      showDragHandle: true,
    ),
    dividerTheme: DividerThemeData(
      color: scheme.outlineVariant.withValues(alpha: .5),
      space: 1,
    ),
    textTheme: const TextTheme(
      headlineLarge: TextStyle(
        fontFamily: 'serif',
        fontSize: 22,
        fontWeight: FontWeight.w800,
        height: 1.35,
        letterSpacing: -.8,
      ),
      headlineSmall: TextStyle(
        fontFamily: 'serif',
        fontSize: 20,
        fontWeight: FontWeight.w700,
        height: 1.35,
      ),
      titleLarge: TextStyle(
        fontFamily: 'serif',
        fontSize: 17,
        fontWeight: FontWeight.w700,
      ),
      titleMedium: TextStyle(
        fontFamily: 'serif',
        fontSize: 15,
        fontWeight: FontWeight.w600,
        height: 1.5,
      ),
      bodyMedium: TextStyle(fontSize: 14, height: 1.6),
      bodySmall: TextStyle(fontSize: 12, height: 1.5),
    ),
  );
}

class ReaderApp extends StatefulWidget {
  final ReaderController controller;
  final WereadController weread;
  final bool autoStart;
  const ReaderApp({
    super.key,
    required this.controller,
    required this.weread,
    this.autoStart = true,
  });
  @override
  State<ReaderApp> createState() => _ReaderAppState();
}

class _ReaderAppState extends State<ReaderApp> {
  @override
  void initState() {
    super.initState();
    if (widget.autoStart) unawaited(widget.controller.init());
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: widget.controller,
    builder: (context, _) => MaterialApp(
      title: 'xlib',
      debugShowCheckedModeBanner: false,
      locale: const Locale('zh', 'CN'),
      supportedLocales: const [Locale('zh', 'CN'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: readerTheme(Brightness.light),
      darkTheme: readerTheme(Brightness.dark),
      themeMode: widget.controller.theme,
      // 墨水屏下切主题也别做渐变，省一次全屏刷新。
      themeAnimationDuration: einkMode
          ? Duration.zero
          : kThemeAnimationDuration,
      home: AppShell(controller: widget.controller, weread: widget.weread),
      builder: (context, child) => Stack(
        children: [
          if (child != null) child,
          Positioned(
            left: 12,
            right: 12,
            bottom: 56,
            child: _GlobalUpdateBar(c: widget.controller),
          ),
        ],
      ),
    ),
  );
}

class AppShell extends StatefulWidget {
  final ReaderController controller;
  final WereadController weread;
  const AppShell({super.key, required this.controller, required this.weread});
  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> with WidgetsBindingObserver {
  bool _promptsStarted = false;

  /// IndexedStack 会预构建所有子页，微信读书页改为首次访问后再创建，
  /// 免得每次启动都去读密钥库和微信接口。
  bool _wereadVisited = false;
  Future<void> _startupPrompts() async {
    if (!mounted) return;
    if (!c.hideGroupInvite) {
      final choice = await showDialog<InviteChoice>(
        context: context,
        barrierDismissible: false,
        builder: (_) => const ReadingInvite(),
      );
      if (choice?.hide == true) {
        c.hideGroupInvite = true;
        try {
          await c.persist();
          if (mounted) c.say('以后可以从侧边栏「一起读书」加入群聊');
        } catch (_) {
          c.hideGroupInvite = false;
          if (mounted) c.say('未能保存邀请偏好，请稍后重试');
        }
      }
      if (choice?.join == true) await _open(kReadingClubUrl);
    }
    await _maybePromptUpdate();
  }

  /// 检查 Gitee 上有没有新版本，有则弹更新提醒（可勾选以后不再弹出）。
  Future<void> _maybePromptUpdate() async {
    if (c.hideUpdatePrompt) return;
    await c.loadReleases();
    if (!mounted) return;
    final update = c.latestUpdate();
    if (update == null) return;
    final result = await showDialog<({bool hide, bool install})>(
      context: context,
      builder: (_) => UpdatePrompt(release: update, controller: c),
    );
    if (result?.hide == true) {
      c.hideUpdatePrompt = true;
      try {
        await c.persist();
      } catch (_) {
        c.hideUpdatePrompt = false;
      }
    }
    if (result?.install == true && mounted) {
      await installReleaseUpdate(context, c, update);
    }
  }

  Future<void> _open(String url) async {
    try {
      await c.native.openUrl(url);
    } catch (_) {
      c.say('无法打开链接，请检查设备是否已安装浏览器');
    }
  }

  int _noticeId = 0;
  ReaderController get c => widget.controller;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    c.addListener(_notice);
  }

  void _notice() {
    if (!mounted) return;
    // 搜索页里点「去连接」也会切到这个 tab，同样要按需构建。
    if (c.selectedTab == 2 && !_wereadVisited) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_wereadVisited) {
          setState(() => _wereadVisited = true);
        }
      });
    }
    if (c.noticeId == _noticeId) return;
    _noticeId = c.noticeId;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(c.notice),
            behavior: SnackBarBehavior.floating,
          ),
        );
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(c.refreshDownloads());
  }

  @override
  void dispose() {
    c.removeListener(_notice);
    widget.weread.dispose();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    if (!c.ready)
      return const Scaffold(
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              BrandMark(size: 64),
              SizedBox(height: 24),
              Text('xlib · 把好书带在身边'),
              SizedBox(height: 24),
              CircularProgressIndicator(),
            ],
          ),
        ),
      );
    if (!_promptsStarted) {
      _promptsStarted = true;
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => unawaited(_startupPrompts()),
      );
    }
    return Scaffold(
      appBar: AppBar(
        toolbarHeight: 48,
        titleSpacing: 0,
        title: const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'xlib',
              style: TextStyle(
                fontSize: 22,
                fontFamily: 'serif',
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
        actions: [
          if (c.selectedTab == 2 && c.loggedIn)
            IconButton(
              tooltip: '刷新历史',
              icon: const Icon(Icons.refresh),
              onPressed: c.historyLoading ? null : c.loadHistory,
            ),
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: TextButton.icon(
              onPressed: () => showRoutes(context, c),
              icon: c.probing
                  ? const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Icon(
                      Icons.lan_outlined,
                      size: 18,
                      color: c.healthyCount > 0 ? colors.primary : colors.error,
                    ),
              label: Text(
                c.probing
                    ? '检测线路'
                    : c.healthyCount == 0
                    ? '选择线路'
                    : '${c.automatic ? '自动' : '手动'} · ${c.host}',
                style: const TextStyle(fontSize: 12),
              ),
              style: TextButton.styleFrom(maximumSize: const Size(220, 48)),
            ),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Stack(
          fit: StackFit.expand,
          children: [
            IndexedStack(
              index: c.selectedTab,
              children: [
                SearchScreen(controller: c, weread: widget.weread),
                BooklistsScreen(controller: c),
                HistoryScreen(controller: c),
                _wereadVisited
                    ? WereadScreen(controller: widget.weread)
                    : const SizedBox.shrink(),
              ],
            ),
            DownloadEdgeHandle(controller: c),
          ],
        ),
      ),
      drawer: Drawer(
        width: (MediaQuery.sizeOf(context).width * .82)
            .clamp(280.0, 320.0)
            .toDouble(),
        child: SafeArea(child: ProfileScreen(controller: c)),
      ),
      bottomNavigationBar: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          MediaQuery.removePadding(
            context: context,
            removeBottom: true,
            child: DownloadProgressBar(controller: c),
          ),
          NavigationBar(
            height: 52,
            backgroundColor: colors.surface,
            indicatorColor: colors.primary.withValues(alpha: .10),
            labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
            selectedIndex: c.selectedTab,
            onDestinationSelected: (index) {
              if (index == 3 && !_wereadVisited) {
                setState(() => _wereadVisited = true);
              }
              c.setTab(index);
            },
            destinations: [
              const NavigationDestination(
                icon: Icon(Icons.menu_book_outlined),
                selectedIcon: Icon(Icons.menu_book_rounded),
                label: '首页',
              ),
              const NavigationDestination(
                icon: Icon(Icons.collections_bookmark_outlined),
                selectedIcon: Icon(Icons.collections_bookmark_rounded),
                label: '书单',
              ),
              const NavigationDestination(
                icon: Icon(Icons.history_outlined),
                selectedIcon: Icon(Icons.history_rounded),
                label: '历史',
              ),
              const NavigationDestination(
                icon: Icon(Icons.auto_stories_outlined),
                selectedIcon: Icon(Icons.auto_stories_rounded),
                label: '微信读书',
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// 全局更新下载进度条：悬浮卡片，所有页面（含详情、搜索、历史版本等）都能看到。
class _GlobalUpdateBar extends StatelessWidget {
  final ReaderController c;
  const _GlobalUpdateBar({required this.c});

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return AnimatedBuilder(
      animation: c,
      builder: (context, _) {
        if (!c.updateDownloading) return const SizedBox.shrink();
        return Material(
          elevation: 8,
          color: colors.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(14),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 4, 6),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        c.updatePaused
                            ? '更新已暂停'
                            : '正在下载更新… ${(c.updateProgress * 100).toStringAsFixed(0)}%',
                        style: const TextStyle(fontSize: 12),
                      ),
                      const SizedBox(height: 4),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(3),
                        child: LinearProgressIndicator(
                          value: c.updateProgress,
                          minHeight: 5,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: c.updatePaused ? '继续下载' : '暂停下载',
                  icon: Icon(c.updatePaused ? Icons.play_arrow : Icons.pause),
                  onPressed: c.updatePaused ? c.resumeUpdate : c.pauseUpdate,
                ),
                IconButton(
                  tooltip: '取消下载',
                  icon: const Icon(Icons.close),
                  onPressed: c.cancelUpdate,
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
