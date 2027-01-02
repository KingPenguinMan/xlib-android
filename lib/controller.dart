import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show FontLoader;

import 'api.dart';
import 'cover_cache.dart';
import 'domain.dart';
import 'fonts.dart';
import 'native.dart';
import 'patch.dart';
import 'proxy.dart';
import 'remote_routes.dart';
import 'update.dart';

/// 首页的一个分区。
///
/// 三种来源：
/// - [categoryId] 有值：走线路的官方分类页
/// - [yearFrom] 有值：按出版年过滤的检索
/// - 否则：按 [query] 关键词检索
class HomeSection {
  final String id;
  final String title;
  final String query;
  final int? yearFrom;
  final int? categoryId;

  /// 内置分区不能被删除（热门推荐、新书上架）。
  final bool builtin;

  const HomeSection(
    this.id,
    this.title,
    this.query, {
    this.yearFrom,
    this.categoryId,
    this.builtin = false,
  });

  bool get isCategory => categoryId != null;

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'query': query,
    if (yearFrom != null) 'yearFrom': yearFrom,
    if (categoryId != null) 'categoryId': categoryId,
    if (builtin) 'builtin': true,
  };

  factory HomeSection.fromJson(Map<String, dynamic> json) {
    int? asInt(Object? value) => value is int
        ? value
        : (value is num ? value.toInt() : int.tryParse('$value'));
    return HomeSection(
      textValue(json['id']),
      textValue(json['title']),
      textValue(json['query']),
      yearFrom: asInt(json['yearFrom']),
      categoryId: asInt(json['categoryId']),
      builtin: json['builtin'] == true,
    );
  }
}

class ReaderController extends ChangeNotifier {
  final LibraryApi api;
  final NativeBridge native;
  ReaderController({LibraryApi? api, NativeBridge? native})
    : api = api ?? LibraryApi(),
      native = native ?? NativeBridge();
  String version = '';
  bool hideGroupInvite = false;
  bool downloadBarHidden = false;
  Alignment downloadHandleAlignment = const Alignment(1, .58);
  Future<void> setDownloadHandleAlignment(Alignment alignment) async {
    downloadHandleAlignment = alignment;
    changed();
    await persist();
  }

  /// 把下载悬浮窗复位到右侧靠下，避免挡住页面内容。
  Future<void> resetDownloadHandleAlignment() async {
    downloadHandleAlignment = const Alignment(1, .58);
    changed();
    await persist();
  }

  Future<void> setDownloadBarHidden(bool value) async {
    downloadBarHidden = value;
    changed();
    await persist();
  }

  static Uri? parseRoute(String input) {
    final value = input.trim();
    final uri = Uri.tryParse(value.contains('://') ? value : 'https://$value');
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.authority.contains('@') ||
        (uri.path.isNotEmpty && uri.path != '/') ||
        uri.hasQuery ||
        uri.hasFragment ||
        !RegExp(r'^[a-z0-9.-]+$', caseSensitive: false).hasMatch(uri.host) ||
        uri.port < 1 ||
        uri.port > 65535)
      return null;
    return uri;
  }

  Future<void> addRoute(String input) async {
    final uri = parseRoute(input);
    if (uri == null) throw const ApiException('请输入 HTTPS 域名，可带端口，不含路径');
    final origin = uri.origin;
    if (knownHosts.any((h) => origin == 'https://$h') ||
        !api.customOrigins.add(origin)) {
      throw const ApiException('这条线路已经在列表中');
    }
    await persist();
    await _probeFuture;
    await probeRoutes();
  }

  /// 批量添加自定义线路（支持按换行、空格、逗号分隔），返回实际新增条数。
  Future<int> addRoutesBatch(String input) async {
    final tokens = input
        .split(RegExp(r'[\s,，;；]+'))
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();
    if (tokens.isEmpty) {
      throw const ApiException('请输入 HTTPS 域名，可每行一条，不含路径');
    }
    final validOrigins = <String>[];
    for (final token in tokens) {
      final uri = parseRoute(token);
      if (uri != null) validOrigins.add(uri.origin);
    }
    if (validOrigins.isEmpty) {
      throw const ApiException('未识别到有效的 HTTPS 域名，请检查格式（不含路径）');
    }
    var added = 0;
    for (final origin in validOrigins) {
      if (!knownHosts.any((h) => origin == 'https://$h') &&
          api.customOrigins.add(origin)) {
        added++;
      }
    }
    if (added == 0) {
      throw const ApiException('输入的线路均已在列表中');
    }
    await persist();
    await _probeFuture;
    await probeRoutes();
    return added;
  }

  Future<void> deleteCustomRoute(String origin) async {
    while (_probeFuture != null) {
      await _probeFuture;
    }
    if (!api.customOrigins.remove(origin)) return;
    routes.removeWhere(
      (r) => r.origin == origin || r.effectiveOrigin == origin,
    );
    if (activeOrigin == origin) {
      automatic = true;
      activeOrigin =
          routes.where((r) => r.usable).firstOrNull?.effectiveOrigin ??
          'https://${knownHosts.first}';
    }
    changed();
    await persist();
    await probeRoutes();
  }

  bool migratingRoutes = false;
  String routeTransferCode() {
    if (api.customOrigins.isEmpty) throw const ApiException('没有可导出的自定义线路');
    final sorted = api.customOrigins.toList()..sort();
    final bytes = utf8.encode(jsonEncode(sorted));
    return 'XLIB1.${sha256.convert(bytes)}.${base64Url.encode(bytes)}';
  }

  List<String> decodeRouteBackup(String payload) {
    try {
      final parts = payload.trim().split('.');
      if (parts.length != 3 || parts.first != 'XLIB1')
        throw const FormatException();
      final bytes = base64Url.decode(parts.last);
      if (sha256.convert(bytes).toString() != parts[1])
        throw const FormatException();
      final raw = jsonDecode(utf8.decode(bytes));
      if (raw is! List || raw.isEmpty) throw const FormatException();
      final origins = <String>{};
      for (final item in raw) {
        final uri = item is String ? parseRoute(item) : null;
        if (uri == null || item != uri.origin) throw const FormatException();
        if (!knownHosts.any((h) => item == 'https://$h'))
          origins.add(uri.origin);
      }
      return origins.toList()..sort();
    } catch (_) {
      throw const ApiException('线路备份不完整或格式不正确，请在旧设备重新备份');
    }
  }

  Future<List<String>> fetchRouteBackup() async {
    final account = session?.userId;
    final snapshot = await read((o, s) => api.latestRouteBackup(o, s));
    if (session?.userId != account) throw const ApiException('账号已切换，请重新读取备份');
    if (snapshot == null) throw const ApiException('这个账号还没有线路备份，请先在旧设备备份');
    return decodeRouteBackup(snapshot.description);
  }

  Future<void> backupCustomRoutes() async {
    if (migratingRoutes) throw const ApiException('已有线路备份正在进行');
    final account = session;
    if (account == null) throw const ApiException('请先登录账号');
    if (api.customOrigins.isEmpty) throw const ApiException('当前没有可备份的自定义线路');
    migratingRoutes = true;
    changed();
    try {
      final payload = routeTransferCode();
      await ensureRoute();
      final origin = activeOrigin;
      final current = await api.latestRouteBackup(origin, account);
      if (session?.userId != account.userId) throw const ApiException('账号已切换');
      if (current?.description == payload) return;
      final title =
          '$routeBackupPrefix${DateTime.now().toUtc().millisecondsSinceEpoch}';
      await api.createBooklist(
        origin,
        account,
        title: title,
        description: payload,
        isPrivate: true,
      );
      final saved = await api.latestRouteBackup(origin, account);
      if (saved?.description != payload)
        throw const ApiException('未能完整回读账号备份，请稍后检查后再迁移');
    } finally {
      migratingRoutes = false;
      changed();
    }
  }

  Future<int> importCustomRoutes(List<String> origins, String accountId) async {
    if (session?.userId != accountId) throw const ApiException('账号已切换，请重新读取备份');
    final before = api.customOrigins.length;
    api.customOrigins.addAll(origins);
    final count = api.customOrigins.length - before;
    if (count > 0) {
      changed();
      await persist();
      await _probeFuture;
      await probeRoutes();
    }
    return count;
  }

  static const int supportPromptThreshold = 5;
  bool hideUpdatePrompt = false;
  bool hideSupportPrompt = false;
  int completedDownloadsTotal = 0;
  bool pendingSupportPrompt = false;
  bool wereadEnabled = true;
  bool showWereadTab = true;
  bool showWereadSearch = true;
  bool get effectiveShowWereadTab => wereadEnabled && showWereadTab;
  bool get effectiveShowWereadSearch => wereadEnabled && showWereadSearch;
  bool historyLoadingAll = false;
  List<AppRelease> releases = [];
  bool releasesLoading = false;

  // ---- 版本补丁（数据补丁：线路域名 / 配色预设）----
  List<AppPatch> patches = const [];
  bool patchesLoading = false;
  String? patchBusy;
  String patchesError = '';

  /// 已安装补丁：id -> 补丁 JSON 原文（持久化到设置里）。
  final Map<String, String> installedPatches = {};
  List<PatchColorPreset> patchColorPresets = const [];

  /// 补丁下发的可用字体（选中后下载）。
  List<RemoteFont> patchFonts = const [];

  /// 补丁下发的液态玻璃纯色背景。
  List<PatchGlassTint> patchGlassTints = const [];

  /// 用户自行导入的本地字体（文件位于应用私有字体目录）。
  List<ImportedFont> importedFonts = [];
  bool updateDownloading = false;
  double updateProgress = 0;
  bool ready = false, probing = false, automatic = true, searching = false;
  bool historyLoading = false, profileLoading = false;
  ThemeMode theme = ThemeMode.system;
  String fontFamily = 'system';
  String themeStyle = 'classic';

  /// 自选配色主题的主题色（ARGB 整数）。
  int accentColor = 0xff435534;

  /// 液态玻璃背景纯色（0 = 不用纯色；非 0 = 纯色 ARGB）。
  int glassTint = 0;

  /// 液态玻璃背景渐变类型（0 = 默认多色渐变；1/2/3 = 预设渐变）。
  int glassGradient = 0;

  /// 全局字体缩放（0.85–1.35，界面调节用）。
  double fontScale = 1.0;

  /// 全局字体宽度（0.85–1.25，通过字距模拟字形的宽窄）。
  double fontWidth = 1.0;

  /// 全局字重倍率（0.7–1.4，100% 为原设计字重）。
  double fontWeightScale = 1.0;

  /// 已下载到本机的扩展字体 id（不在 APK 里，选中时下载）。
  final Set<String> installedRemoteFonts = <String>{};
  final Set<String> _loadedRemoteFonts = <String>{};
  String? fontBusy;
  String fontError = '';
  Session? session;
  String activeOrigin = '',
      directory = 'Download/Books',
      query = '',
      format = '',
      language = '',
      searchOrder = '';
  int? searchYearFrom, searchYearTo;
  String searchError = '', historyError = '', profileError = '';
  String booklistsError = '';
  bool booklistsLoading = false;
  bool myBooklistsLoading = false;
  String notice = '';
  int noticeId = 0, _searchGeneration = 0;
  final ValueNotifier<int> tabNotifier = ValueNotifier<int>(0);
  int get selectedTab => tabNotifier.value;
  set selectedTab(int value) => tabNotifier.value = value;
  /// 网络代理模式：'system'（跟随系统代理）、'custom'（手动 HTTP 代理）、'direct'（强制直连）。
  String proxyMode = 'system';
  String customProxy = '';
  String detectedSystemProxy = '';
  bool remoteRoutesSyncing = false;

  String get effectiveProxy => switch (proxyMode) {
    'direct' => '',
    'custom' => customProxy,
    _ => detectedSystemProxy,
  };

  String get proxySummary => switch (proxyMode) {
    'direct' => '强制直连',
    'custom' => customProxy.isEmpty ? '手动代理（未配置）' : '手动 $customProxy',
    _ =>
      detectedSystemProxy.isEmpty
          ? '跟随系统（未检测到代理）'
          : '跟随系统（$detectedSystemProxy）',
  };

  List<RouteInfo> routes = [
    for (final h in personalHosts) RouteInfo('https://$h'),
    for (final h in knownHosts) RouteInfo('https://$h'),
    for (final h in remoteHosts) RouteInfo('https://$h'),
    for (final h in patchHosts) RouteInfo('https://$h'),
  ];
  List<String> recent = [];
  List<Book> bookmarks = [];

  /// 本次会话里主动取消收藏的 id，刷新时不要被云端列表又加回来。
  final Set<String> _unmarkedIds = <String>{};
  bool bookmarksLoading = false;
  String bookmarksError = '';
  DateTime? bookmarksSyncedAt;
  List<DownloadRecord> downloads = [];
  final Map<String, String> _downloadLinkCache = {};
  final Set<String> selectedDownloadIds = {};
  final Set<String> _cachedOnlySections = {};

  /// 查找本机已完成下载的对应记录（用于列表徽标与防重复下载扣额度）。
  DownloadRecord? completedDownloadFor(Book book) {
    for (final d in downloads) {
      if (!d.complete) continue;
      if (book.id.isNotEmpty && d.book.id == book.id) return d;
      if (book.downloadable && d.book.ref == book.ref) return d;
    }
    return null;
  }

  bool isBookDownloaded(Book book) => completedDownloadFor(book) != null;
  BookPage? searchPage, historyPage;
  BooklistPage? booklistPage;
  BooklistPage? myBooklistPage;
  BooklistPage? favoriteBooklistPage;
  bool favoriteBooklistsLoading = false;
  List<Book> recommendationBooks = [];
  bool recommendationsLoading = false;
  bool homeBootstrapPending = false;
  bool _recommendationsCachedOnly = false;
  int recommendationPage = 0, recommendationTotalPages = 1;
  bool recommendationHasMore = true;

  /// 首页分类板块：按板块 id 存书单、错误和加载状态。
  final Map<String, List<Book>> sectionBooks = {};
  final Map<String, String> sectionErrors = {};
  final Set<String> sectionLoading = {};

  /// 每个分区当前加载到第几页，以及是否还有下一页。
  final Map<String, int> sectionPages = {};
  final Map<String, bool> sectionHasMore = {};

  /// 刷新代次：刷新会 +1，正在飞的「加载更多」回来后发现代次变了就丢弃结果，
  /// 避免它把刷新后的第一页又覆盖掉。
  final Map<String, int> sectionEpoch = {};
  final _hiddenHistory = <String, Set<String>>{};
  BookPage? get visibleHistoryPage {
    final page = historyPage;
    final hidden = _hiddenHistory[session?.userId];
    if (page == null || hidden == null || hidden.isEmpty) return page;
    return BookPage(
      page.books
          .where(
            (b) =>
                !hidden.contains(b.downloadable ? b.ref : _historyIdentity(b)),
          )
          .toList(),
      page.page,
      page.totalPages,
    );
  }

  Future<void> hideHistory(Book book) async {
    final user = session?.userId;
    if (user == null) return;
    final hidden = _hiddenHistory.putIfAbsent(user, () => <String>{});
    final key = book.downloadable ? book.ref : _historyIdentity(book);
    if (!hidden.add(key)) return;
    changed();
    try {
      await persist();
    } catch (_) {
      hidden.remove(key);
      changed();
      rethrow;
    }
  }

  /// 云端删除一条下载历史，并同步在本机隐藏。
  /// 只删记录，不删已经下载到本地的文件。
  Future<void> deleteHistoryRemote(Book book) async {
    await read((o, s) => api.deleteDownloaded(o, s, book.id));
    await hideHistory(book);
  }

  /// 批量删除历史记录：[cloud] 为 true 时同时从账户里删掉。
  Future<void> deleteHistoryBatch(
    List<Book> books, {
    required bool cloud,
  }) async {
    if (cloud) {
      for (final book in books) {
        await read((o, s) => api.deleteDownloaded(o, s, book.id));
      }
    }
    for (final book in books) {
      await hideHistory(book);
    }
  }

  Map<String, dynamic> _historyCache = {};
  Map<String, dynamic>? profileData;
  Timer? _timer;
  Future<void>? _probeFuture;
  Completer<void>? _firstRoute;
  bool _disposed = false, _refreshingDownloads = false;
  final Set<String> resolvingDownloads = {};
  bool get loggedIn => session?.valid ?? false;
  String get host =>
      activeOrigin.isEmpty ? '尚未选择线路' : Uri.parse(activeOrigin).host;
  int get healthyCount => routes
      .where((r) => r.usable)
      .map((r) => r.effectiveOrigin)
      .toSet()
      .length;
  int get activeDownloads => downloads.where((d) => d.active).length;
  bool get selectingDownloads => selectedDownloadIds.isNotEmpty;
  void changed() {
    if (!_disposed) notifyListeners();
  }

  void say(String message) {
    notice = message;
    noticeId++;
    changed();
  }

  Future<void> init() async {
    try {
      final settings = await native.loadSettings();
      downloadBarHidden = settings['downloadBarHidden'] == true;
      final x = settings['downloadHandleX'];
      final y = settings['downloadHandleY'];
      if (x is num && x.isFinite && y is num && y.isFinite) {
        downloadHandleAlignment = Alignment(
          x.clamp(-1, 1).toDouble(),
          y.clamp(-1, 1).toDouble(),
        );
      }
      final savedProxyMode = textValue(settings['proxyMode']);
      proxyMode = const {'system', 'custom', 'direct'}.contains(savedProxyMode)
          ? savedProxyMode
          : 'system';
      customProxy = normalizeProxySpec(textValue(settings['customProxy'])) ?? '';
      if (proxyMode == 'custom' && customProxy.isEmpty) {
        proxyMode = 'system';
      }
      await refreshProxy();

      for (final value
          in (settings['customOrigins'] as List? ?? []).whereType<String>()) {
        final uri = parseRoute(value);
        if (uri != null) api.customOrigins.add(uri.origin);
      }
      for (final value
          in (settings['discoveredHosts'] as List? ?? []).whereType<String>()) {
        final host = value.trim().toLowerCase();
        if (LibraryApi.isValidDiscoveredHost(host)) {
          discoveredHosts.add(host);
        }
      }
      for (final value
          in (settings['remoteHosts'] as List? ?? []).whereType<String>()) {
        final host = value.trim().toLowerCase();
        if (LibraryApi.isValidDiscoveredHost(host)) {
          remoteHosts.add(host);
        }
      }
      hideGroupInvite = settings['hideGroupInvite'] == true;
      hideUpdatePrompt = settings['hideUpdatePrompt'] == true;
      hideSupportPrompt = settings['hideSupportPrompt'] == true;
      completedDownloadsTotal = intValue(settings['completedDownloadsTotal']);
      wereadEnabled = settings['wereadEnabled'] != false;
      showWereadTab = settings['showWereadTab'] != false;
      showWereadSearch = settings['showWereadSearch'] != false;
      version = await native.appVersion();
      automatic = settings['automatic'] != false;
      theme = ThemeMode.values.firstWhere(
        (t) => t.name == settings['theme'],
        orElse: () => ThemeMode.system,
      );
      session = await native.loadSession();
      api.activeSession = session;
      personalHosts.clear();
      if (session != null &&
          textValue(settings['personalHostsUserId']) == session!.userId) {
        for (final value in (settings['personalHosts'] as List? ?? [])
            .whereType<String>()) {
          final host = value.trim().toLowerCase();
          if (LibraryApi.isValidDiscoveredHost(host)) {
            personalHosts.add(host);
          }
        }
      }
      // 先恢复已安装补丁（含线路补丁和字体补丁）和云端/专属域名，再校验上次保存的线路。
      final installed = settings['installedPatches'];
      if (installed is Map) {
        for (final entry in installed.entries) {
          if (entry.key is String && entry.value is String) {
            installedPatches[entry.key as String] = entry.value as String;
          }
        }
      }
      _applyPatchEffects();
      final savedOrigin = textValue(settings['origin']);
      final savedUri = Uri.tryParse(savedOrigin);
      if (savedUri != null &&
          savedOrigin.isNotEmpty &&
          trustedOrigin(savedUri, api.customOrigins)) {
        activeOrigin = savedOrigin;
      }
      // 恢复用户导入的本地字体元数据（文件在字体目录里，后续统一校验）。
      final imported = settings['importedFonts'];
      if (imported is List) {
        importedFonts = imported
            .map(ImportedFont.fromJson)
            .whereType<ImportedFont>()
            .toList();
      }
      final fontFamilies = {
        'system',
        'sans-serif',
        'serif',
        kBuiltinRecommendedFontId,
        for (final font in kRemoteFonts) font.id,
        for (final font in patchFonts) font.id,
        for (final font in importedFonts) font.id,
      };
      final savedFontFamily = textValue(settings['fontFamily']);
      fontFamily = fontFamilies.contains(savedFontFamily)
          ? savedFontFamily
          : 'system';
      final savedScale = double.tryParse('${settings['fontScale'] ?? ''}');
      fontScale =
          (savedScale != null && savedScale >= .85 && savedScale <= 1.35)
          ? savedScale
          : 1.0;
      final savedWidth = double.tryParse('${settings['fontWidth'] ?? ''}');
      fontWidth =
          (savedWidth != null && savedWidth >= .85 && savedWidth <= 1.25)
          ? savedWidth
          : 1.0;
      final savedWeight = double.tryParse(
        '${settings['fontWeightScale'] ?? ''}',
      );
      fontWeightScale =
          (savedWeight != null && savedWeight >= .7 && savedWeight <= 1.4)
          ? savedWeight
          : 1.0;
      await _restoreRemoteFonts();
      const themeStyles = {'classic', 'glass', 'eink', 'custom'};
      // 旧版「只是换颜色」的主题：合并进自选配色，并沿用它们原来的主色。
      const legacyThemeSeeds = <String, int>{
        'modern': 0xff56699e,
        'qq': 0xff7a5af8,
        'cute': 0xffe386a8,
        'lavender': 0xff8063a9,
        'mint': 0xff07c160,
        'business': 0xff8a6a34,
      };
      final savedThemeStyle = textValue(settings['themeStyle']);
      final savedAccent = int.tryParse('${settings['accentColor'] ?? ''}') ?? 0;
      if (themeStyles.contains(savedThemeStyle)) {
        themeStyle = savedThemeStyle;
      } else if (legacyThemeSeeds.containsKey(savedThemeStyle)) {
        themeStyle = 'custom';
      } else {
        themeStyle = 'classic';
      }
      accentColor = savedAccent != 0
          ? savedAccent
          : themeStyle == 'custom'
          ? (legacyThemeSeeds[savedThemeStyle] ?? 0xff435534)
          : 0xff435534;
      glassTint = int.tryParse('${settings['glassTint'] ?? ''}') ?? 0;
      glassGradient = int.tryParse('${settings['glassGradient'] ?? ''}') ?? 0;
      recent = (settings['recent'] as List? ?? [])
          .map(textValue)
          .take(10)
          .toList();
      bookmarks = (settings['bookmarks'] as List? ?? [])
          .whereType<Map>()
          .map((b) => Book.fromJson(Map<String, dynamic>.from(b)))
          .toList();
      final savedSections = settings['sections'];
      sections.clear();
      if (savedSections is List) {
        sections.addAll(
          savedSections
              .whereType<Map>()
              .map((s) => HomeSection.fromJson(Map<String, dynamic>.from(s)))
              .where((s) => s.id.isNotEmpty),
        );
      }
      if (sections.isEmpty) sections.addAll(defaultSections());
      downloadedApkPath = textValue(settings['downloadedApkPath']);
      downloadedApkVersion = textValue(settings['downloadedApkVersion']);
      directory = await native.directoryLabel();
      final hidden = settings['hiddenHistory'];
      if (hidden is Map) {
        for (final entry in hidden.entries) {
          if (entry.key is String && entry.value is List)
            _hiddenHistory[entry.key as String] = (entry.value as List)
                .whereType<String>()
                .toSet();
        }
      }
      final cached = settings['historyCache'];
      if (cached is Map) {
        _historyCache = Map<String, dynamic>.from(cached);
        _restoreHistoryCache();
      }
      // 初始化封面磁盘缓存并优先恢复首页分区缓存，实现冷启动秒出书单。
      try {
        final coverDir = await native.coverCacheDir();
        if (coverDir.isNotEmpty) {
          await CoverDiskCache.instance.configure(coverDir);
        }
      } catch (_) {}
      await _restoreHomeSectionsCache();
      // 先恢复缓存的版本记录，进历史版本页立即可见，再由网络刷新。
      if (releases.isEmpty) releases = await loadCachedReleases();
      await refreshDownloads();
    } catch (_) {
      say('部分本地信息无法恢复，请重新登录或选择下载目录');
    }
    homeBootstrapPending = recommendationBooks.isEmpty;
    ready = true;
    changed();
    _timer = Timer.periodic(const Duration(seconds: 2), (_) {
      if (activeDownloads > 0) unawaited(refreshDownloads());
    });
    final scan = probeRoutes();
    await (_firstRoute?.future ?? scan);
    if (healthyCount > 0) {
      unawaited(loadRecommendations(refresh: _recommendationsCachedOnly));
      unawaited(_refreshCachedHomeSections());
    } else {
      await scan;
      if (healthyCount == 0 && !recommendationsLoading) {
        homeBootstrapPending = false;
        changed();
      }
    }
    if (loggedIn && healthyCount > 0) unawaited(refreshPersonalDomains());
    if (loggedIn && healthyCount > 0) unawaited(loadProfile());
    if (loggedIn && healthyCount > 0) unawaited(loadBookmarks(pushLocal: true));
    if (loggedIn && historyPage != null && healthyCount > 0) {
      unawaited(_hydrateHistoryCovers());
    }
  }

  Future<void> persist() => native.saveSettings({
    'downloadBarHidden': downloadBarHidden,
    'downloadHandleX': downloadHandleAlignment.x,
    'downloadHandleY': downloadHandleAlignment.y,
    'proxyMode': proxyMode,
    'customProxy': customProxy,
    'customOrigins': api.customOrigins.toList(),
    'discoveredHosts': discoveredHosts.toList(),
    'remoteHosts': remoteHosts.toList(),
    'personalHosts': personalHosts.toList(),
    'personalHostsUserId': session?.userId ?? '',
    'hideGroupInvite': hideGroupInvite,
    'hideUpdatePrompt': hideUpdatePrompt,
    'hideSupportPrompt': hideSupportPrompt,
    'completedDownloadsTotal': completedDownloadsTotal,
    'wereadEnabled': wereadEnabled,
    'showWereadTab': showWereadTab,
    'showWereadSearch': showWereadSearch,
    'automatic': automatic,
    'origin': activeOrigin,
    'theme': theme.name,
    'themeStyle': themeStyle,
    'accentColor': accentColor,
    'glassTint': glassTint,
    'glassGradient': glassGradient,
    'installedPatches': installedPatches,
    'importedFonts': importedFonts.map((f) => f.toJson()).toList(),
    'fontFamily': fontFamily,
    'fontScale': fontScale,
    'fontWidth': fontWidth,
    'fontWeightScale': fontWeightScale,
    'recent': recent,
    'bookmarks': bookmarks.map((b) => b.toJson()).toList(),
    'hiddenHistory': _hiddenHistory.map((k, v) => MapEntry(k, v.toList())),
    'historyCache': _historyCache,
    'sections': sections.map((s) => s.toJson()).toList(),
    'downloadedApkPath': downloadedApkPath,
    'downloadedApkVersion': downloadedApkVersion,
  });
  Future<void> setTheme(ThemeMode value) async {
    theme = value;
    changed();
    await persist();
  }

  Future<void> setThemeStyle(String value) async {
    if (!{'classic', 'glass', 'eink', 'custom'}.contains(value)) return;
    themeStyle = value;
    changed();
    await persist();
  }

  /// 选择自选配色的主题色（会同时切到「自选配色」风格）。
  Future<void> setAccentColor(int value) async {
    accentColor = value;
    themeStyle = 'custom';
    changed();
    await persist();
  }

  /// 选择纯色背景（不改变主题风格）。传入 0 表示切回渐变。
  Future<void> setGlassTint(int value) async {
    glassTint = value;
    if (value != 0) glassGradient = 0;
    changed();
    await persist();
  }

  /// 选择渐变背景（0 = 默认，1/2/3 = 预设渐变）。
  Future<void> setGlassGradient(int value) async {
    glassGradient = value;
    if (value != 0) glassTint = 0;
    changed();
    await persist();
  }

  Future<void> setFontFamily(String value) async {
    if (!{
      'system',
      'sans-serif',
      'serif',
      kBuiltinRecommendedFontId,
      for (final font in kRemoteFonts) font.id,
      for (final font in patchFonts) font.id,
      for (final font in importedFonts) font.id,
    }.contains(value)) {
      return;
    }
    fontFamily = value;
    changed();
    await persist();
  }

  /// 调节全局字体大小（0.85–1.35 倍；拖动时即时生效，松手再持久化）。
  void setFontScale(double value) {
    final next = value.clamp(.85, 1.35).toDouble();
    if ((next - fontScale).abs() < .001) return;
    fontScale = next;
    changed();
  }

  /// 调节全局字体宽度（0.85–1.25 倍；拖动时即时生效，松手再持久化）。
  void setFontWidth(double value) {
    final next = value.clamp(.85, 1.25).toDouble();
    if ((next - fontWidth).abs() < .001) return;
    fontWidth = next;
    changed();
  }

  /// 调节全局字重（0.7–1.4 倍；拖动时即时生效，松手再持久化）。
  void setFontWeightScale(double value) {
    final next = value.clamp(.7, 1.4).toDouble();
    if ((next - fontWeightScale).abs() < .001) return;
    fontWeightScale = next;
    changed();
  }

  /// 选择字体：内置/系统直接切；下载字体缺失时先下载并注册。
  /// 在导入字体、补丁字体与内置远程字体里找字体。
  RemoteFont? _findRemoteFont(String id) {
    for (final font in allRemoteFonts) {
      if (font.id == id) return font;
    }
    return null;
  }

  /// 所有可选字体：内置 + 补丁下发 + 用户导入。
  List<RemoteFont> get allRemoteFonts => [
    ...kRemoteFonts,
    ...patchFonts,
    for (final f in importedFonts)
      RemoteFont(
        id: f.id,
        title: f.title,
        description: '本地导入',
        urls: const [],
        sizeBytes: 0,
        license: '本地导入',
      ),
  ];

  Future<void> selectFontFamily(String value) async {
    final remote = _findRemoteFont(value);
    if (remote == null) {
      await setFontFamily(value);
      return;
    }
    fontError = '';
    try {
      if (!await _fontFileExists(remote.id)) {
        installedRemoteFonts.remove(remote.id);
        _loadedRemoteFonts.remove(remote.id);
        // 用户导入的字体不能联网下载，文件丢失时提示重新导入。
        if (remote.urls.isEmpty) {
          throw const ApiException('本地字体文件已丢失，请移除后重新导入');
        }
        fontBusy = remote.id;
        changed();
        final bytes = await fetchFontBytes(remote.urls);
        if (bytes == null || bytes.isEmpty) {
          throw const ApiException('字体下载失败，请检查网络后重试');
        }
        // 补丁字体带 sha256 时强制校验，防止下载内容被篡改。
        if (remote.sha256.isNotEmpty &&
            sha256.convert(bytes).toString() != remote.sha256) {
          throw const ApiException('字体校验未通过，已停止安装');
        }
        final dir = await native.fontDir();
        if (dir.isEmpty) throw const ApiException('没有可用的字体缓存目录');
        final folder = Directory(dir);
        if (!await folder.exists()) await folder.create(recursive: true);
        await File('${folder.path}/${remote.id}.ttf')
            .writeAsBytes(bytes, flush: true);
        installedRemoteFonts.add(remote.id);
      }
      await _loadRemoteFont(remote);
    } catch (e) {
      fontBusy = null;
      fontError = e is ApiException ? e.message : '字体下载失败，请稍后再试';
      changed();
      say(fontError);
      return;
    }
    fontBusy = null;
    await setFontFamily(value);
  }

  /// 删除已下载字体；如果正在用它就切回系统默认。
  Future<void> removeRemoteFont(String id) async {
    final remote = _findRemoteFont(id);
    if (remote == null) return;
    try {
      final dir = await native.fontDir();
      if (dir.isNotEmpty) {
        final file = File('$dir/${remote.id}.ttf');
        if (await file.exists()) await file.delete();
      }
    } catch (_) {}
    installedRemoteFonts.remove(id);
    _loadedRemoteFonts.remove(id);
    final before = importedFonts.length;
    importedFonts.removeWhere((f) => f.id == id);
    final removedImported = importedFonts.length != before;
    if (fontFamily == id) {
      fontFamily = 'system';
      await persist();
    } else if (removedImported) {
      await persist();
    }
    changed();
  }

  /// 导入本地字体文件（TTF / OTF），复制到应用私有字体目录后立即可选。
  Future<void> importFont() async {
    fontError = '';
    try {
      final picked = await native.pickFontFile();
      if (picked == null) return;
      final lower = picked.name.toLowerCase();
      if (!lower.endsWith('.ttf') &&
          !lower.endsWith('.otf') &&
          !lower.endsWith('.ttc')) {
        throw const ApiException('仅支持 TTF / OTF / TTC 格式的字体文件');
      }
      var bytes = await File(picked.path).readAsBytes();
      if (bytes.isEmpty) throw const ApiException('字体文件为空');
      if (bytes.length > 40 * 1024 * 1024) {
        throw const ApiException('字体文件过大（最大 40MB）');
      }
      if (!_looksLikeFont(bytes)) {
        throw const ApiException('不是有效的字体文件，请确认选择了正确的字体文件');
      }
      // TTC 是字体集合：取里面的第一个字体转成独立 TTF/OTF 再加载。
      if (lower.endsWith('.ttc')) {
        final single = extractFirstFontFromTtc(bytes);
        if (single == null) {
          throw const ApiException('这个 TTC 字体集合无法解析，请换其他字体文件');
        }
        bytes = single;
      }
      final title = picked.name
          .replaceAll(RegExp(r'\.(ttf|otf|ttc)$', caseSensitive: false), '')
          .trim();
      final safeTitle = title.isEmpty ? '本地字体' : title;
      final dir = await native.fontDir();
      if (dir.isEmpty) throw const ApiException('没有可用的字体目录');
      final folder = Directory(dir);
      if (!await folder.exists()) await folder.create(recursive: true);
      // 同名再次导入视为更新，复用同一个 id，避免列表里出现重复项。
      final existing = importedFonts.where((f) => f.title == safeTitle);
      final id = existing.isNotEmpty
          ? existing.first.id
          : 'Imported_${DateTime.now().millisecondsSinceEpoch}';
      await File('${folder.path}/$id.ttf').writeAsBytes(bytes, flush: true);
      if (existing.isEmpty) {
        importedFonts.add(ImportedFont(id: id, title: safeTitle));
      }
      installedRemoteFonts.add(id);
      _loadedRemoteFonts.remove(id);
      await persist();
      final font = _findRemoteFont(id);
      if (font != null) await _loadRemoteFont(font);
      await setFontFamily(id);
    } catch (e) {
      fontError = e is ApiException ? e.message : '导入字体失败，请重试';
      changed();
      say(fontError);
    }
  }

  /// 校验文件头：TrueType / OpenType / TTC（Apple 集合字体）常见魔数。
  bool _looksLikeFont(Uint8List b) {
    if (b.length < 4) return false;
    final b0 = b[0], b1 = b[1], b2 = b[2], b3 = b[3];
    // 00 01 00 00 (TrueType)
    if (b0 == 0 && b1 == 1 && b2 == 0 && b3 == 0) return true;
    // 'true' / 'typ1'
    if (b0 == 0x74 && b1 == 0x72 && b2 == 0x75 && b3 == 0x65) return true;
    // 'OTTO' (OpenType CFF)
    if (b0 == 0x4F && b1 == 0x54 && b2 == 0x54 && b3 == 0x4F) return true;
    // 'ttcf' (TrueType Collection)
    if (b0 == 0x74 && b1 == 0x74 && b2 == 0x63 && b3 == 0x66) return true;
    return false;
  }

  Future<void> _restoreRemoteFonts() async {
    try {
      final dir = await native.fontDir();
      final folder = dir.isEmpty ? null : Directory(dir);
      if (folder != null && await folder.exists()) {
        for (final font in allRemoteFonts) {
          if (await File('${folder.path}/${font.id}.ttf').exists()) {
            installedRemoteFonts.add(font.id);
          }
        }
      }
      // 导入字体的文件已不存在的，清掉记录，避免列表里留下点不开的项。
      final missingImported = importedFonts
          .where((f) => !installedRemoteFonts.contains(f.id))
          .map((f) => f.id)
          .toSet();
      if (missingImported.isNotEmpty) {
        importedFonts.removeWhere((f) => missingImported.contains(f.id));
        if (missingImported.contains(fontFamily)) fontFamily = 'system';
      }
      final current = _findRemoteFont(fontFamily);
      if (current != null && installedRemoteFonts.contains(current.id)) {
        await _loadRemoteFont(current);
      }
    } catch (_) {}
  }

  Future<bool> _fontFileExists(String id) async {
    try {
      final dir = await native.fontDir();
      if (dir.isEmpty) return false;
      return await File('$dir/$id.ttf').exists();
    } catch (_) {
      return false;
    }
  }

  Future<void> _loadRemoteFont(RemoteFont font) async {
    if (_loadedRemoteFonts.contains(font.id)) return;
    final dir = await native.fontDir();
    if (dir.isEmpty) return;
    final file = File('$dir/${font.id}.ttf');
    if (!await file.exists()) return;
    final bytes = await file.readAsBytes();
    final loader = FontLoader(font.id);
    loader.addFont(Future.value(ByteData.sublistView(bytes)));
    await loader.load();
    _loadedRemoteFonts.add(font.id);
  }

  Future<void> setWereadEnabled(bool enabled) async {
    if (wereadEnabled == enabled) return;
    wereadEnabled = enabled;
    if (!effectiveShowWereadTab && tabNotifier.value == 3) {
      tabNotifier.value = 0;
    }
    changed();
    await persist();
  }

  Future<void> setShowWereadTab(bool show) async {
    if (showWereadTab == show) return;
    showWereadTab = show;
    if (!effectiveShowWereadTab && tabNotifier.value == 3) {
      tabNotifier.value = 0;
    }
    changed();
    await persist();
  }

  Future<void> setShowWereadSearch(bool show) async {
    if (showWereadSearch == show) return;
    showWereadSearch = show;
    changed();
    await persist();
  }

  void setTab(int tab) {
    final target = (tab == 3 && !effectiveShowWereadTab) ? 0 : tab;
    if (tabNotifier.value != target) {
      tabNotifier.value = target;
    }
    // 0 首页 / 1 书单 / 2 历史 / 3 微信读书
    if (target == 1 && loggedIn && booklistPage == null) {
      unawaited(loadBooklists());
    }
    if (target == 2 && loggedIn && historyPage == null) unawaited(loadHistory());
  }

  Future<void> cancelDownload(String id) async {
    await native.cancelDownload(id);
    await refreshDownloads();
  }

  Future<void> pauseDownload(String id) async {
    await native.pauseDownload(id);
    await refreshDownloads();
  }

  Future<void> resumeDownload(String id) async {
    await native.resumeDownload(id);
    await refreshDownloads();
  }

  void toggleDownloadSelection(String id) {
    if (!selectedDownloadIds.add(id)) selectedDownloadIds.remove(id);
    changed();
  }

  void selectAllDownloads() {
    selectedDownloadIds
      ..clear()
      ..addAll(downloads.map((d) => d.id));
    changed();
  }

  void clearDownloadSelection() {
    selectedDownloadIds.clear();
    changed();
  }

  Future<void> deleteSelectedDownloads({bool deleteFiles = false}) async {
    final ids = [...selectedDownloadIds];
    selectedDownloadIds.clear();
    for (final id in ids) {
      await native.removeRecord(id, deleteFile: deleteFiles);
    }
    await refreshDownloads();
  }

  /// 一键清空所有「已完成」的下载记录（保留本地文件）。
  Future<int> clearCompletedDownloads() async {
    final completed = downloads
        .where((d) => d.complete)
        .map((d) => d.id)
        .toList();
    if (completed.isEmpty) return 0;
    selectedDownloadIds.removeAll(completed);
    for (final id in completed) {
      await native.removeRecord(id, deleteFile: false);
    }
    await refreshDownloads();
    return completed.length;
  }

  /// 收藏 / 取消收藏。先乐观更新本地，再同步到 zlib 云端收藏，
  /// 这样同一账号在其他设备登录也能看到。云端失败会回滚本地并抛错。
  Future<List<Book>> authorBooks(String authorProfile) => loggedIn
      ? read((o, ss) => api.authorBooks(o, ss, authorProfile))
      : readAnon((o) => api.authorBooks(o, null, authorProfile));

  Future<List<Book>> similarBooks(Book book) => loggedIn
      ? read((o, s) => api.similarBooks(o, s, book))
      : readAnon((o) => api.similarBooks(o, null, book));

  Future<List<Book>> bookFormats(Book book) => loggedIn
      ? read((o, s) => api.bookFormats(o, s, book))
      : readAnon((o) => api.bookFormats(o, null, book));

  Future<({int total, List<Map<String, dynamic>> items})> bookComments(
    Book book,
  ) => loggedIn
      ? read((o, ss) => api.bookComments(o, ss, book))
      : readAnon((o) => api.bookComments(o, null, book));

  /// 给书籍评分（推荐 +1 / 不推荐 -1）。
  Future<void> voteBook(Book book, int score) async {
    await read((o, ss) => api.voteBook(o, ss, book.id, score));
  }

  Future<void> toggleBookmark(Book book) async {
    final wasBookmarked = bookmarked(book);
    if (wasBookmarked) {
      bookmarks.removeWhere((b) => b.id == book.id || b.ref == book.ref);
      _unmarkedIds.add(book.id);
    } else {
      _unmarkedIds.remove(book.id);
      bookmarks.insert(0, book);
    }
    changed();
    await persist();
    if (!loggedIn) return;
    try {
      await read(
        (o, s) => wasBookmarked
            ? api.unsaveBook(o, s, book.id)
            : api.saveBook(o, s, book.id),
      );
      bookmarksSyncedAt = DateTime.now();
      changed();
    } catch (_) {
      // 云端没同步成，回滚本地，避免本地和云端不一致。
      if (wasBookmarked) {
        _unmarkedIds.remove(book.id);
        bookmarks.insert(0, book);
      } else {
        bookmarks.removeWhere((b) => b.id == book.id || b.ref == book.ref);
      }
      changed();
      await persist();
      rethrow;
    }
  }

  /// 双向同步 zlib 云端收藏：
  /// - [pushLocal] 为 true 时（登录后首次同步），把本机未同步的收藏补推到账号云端；
  /// - 拉取云端全部收藏页并与本机合并保存。
  Future<void> loadBookmarks({bool pushLocal = false}) async {
    if (bookmarksLoading || !loggedIn) return;
    bookmarksLoading = true;
    bookmarksError = '';
    changed();
    try {
      final all = <Book>[];
      var page = 1;
      while (page <= 20) {
        final result = await read((o, s) => api.savedBooks(o, s, page));
        all.addAll(result.books);
        if (result.books.isEmpty ||
            (result.totalPages > 0 && result.page >= result.totalPages) ||
            (result.totalPages <= 0 && result.books.length < 30)) {
          break;
        }
        page++;
      }
      final cloudIds = all.map((b) => b.id).where((id) => id.isNotEmpty).toSet();
      if (pushLocal) {
        for (final localBook in [...bookmarks]) {
          if (localBook.id.isEmpty ||
              _unmarkedIds.contains(localBook.id) ||
              cloudIds.contains(localBook.id)) {
            continue;
          }
          try {
            await read((o, s) => api.saveBook(o, s, localBook.id));
            cloudIds.add(localBook.id);
          } catch (_) {
            // 单本补推失败不阻塞其余云端收藏同步。
          }
        }
      }
      // 合并而不是覆盖：把本地「刚收藏、云端还没返回」的书保留下来，
      // 否则一次刷新就会把用户刚收藏的书刷掉（这是收藏丢失的根因）。
      // 本地列表在前：刚收藏的书要保持在最上面，否则会被云端那批挤到末尾，
      // 用户翻不到就会以为「收藏没生效」。
      final merged = <Book>[];
      final seenIds = <String>{};
      for (final b in bookmarks) {
        if (_unmarkedIds.contains(b.id)) continue;
        if (seenIds.add(b.id)) merged.add(b);
      }
      for (final b in all) {
        if (_unmarkedIds.contains(b.id)) continue;
        if (seenIds.add(b.id)) merged.add(b);
      }
      bookmarks = merged;
      bookmarksSyncedAt = DateTime.now();
      await persist();
    } catch (e) {
      bookmarksError = '$e';
    } finally {
      bookmarksLoading = false;
      changed();
    }
  }

  /// 收藏判断同时认 id 和 id:hash。
  ///
  /// 网页来的书和 EAPI 来的书 id 一致但 hash 可能是两套，
  /// 只用 ref 会比不出来；只用 id 又怕个别情况 id 缺失。
  /// 两者任一相等就算同一本，这样 EAPI 和 HTML 两条路都稳。
  bool bookmarked(Book book) =>
      bookmarks.any((b) => b.id == book.id || b.ref == book.ref);

  /// 拉取版本历史（供「历史版本」页和更新检查用），防止滞后 CDN 将已有新版覆盖回旧版。
  Future<void> loadReleases() async {
    if (releasesLoading) return;
    releasesLoading = true;
    changed();
    try {
      final fetched = await fetchReleases();
      if (fetched.isNotEmpty) {
        final currentBest = latestStableReleaseVersion(releases);
        final fetchedBest = latestStableReleaseVersion(fetched);
        if (currentBest.isEmpty || !isNewerVersion(currentBest, fetchedBest)) {
          releases = fetched;
        }
      }
    } finally {
      releasesLoading = false;
      changed();
    }
  }

  // ---------------- 版本补丁 ----------------

  /// 重新计算已安装补丁的运行时效果：线路域名 + 配色预设。
  void _applyPatchEffects() {
    patchHosts.clear();
    final presets = <PatchColorPreset>[];
    final fonts = <RemoteFont>[];
    final glassTints = <PatchGlassTint>[];
    for (final body in installedPatches.values) {
      final effect = parsePatchEffect(body);
      patchHosts.addAll(effect.addHosts);
      presets.addAll(effect.presets);
      fonts.addAll(effect.fonts);
      glassTints.addAll(effect.glassTints);
    }
    patchColorPresets = presets;
    patchFonts = fonts;
    patchGlassTints = glassTints;
  }

  /// 拉取补丁清单，标记手机里缺少/已安装的补丁（历史版本页调用）。
  Future<void> checkPatches() async {
    if (patchesLoading) return;
    patchesLoading = true;
    patchesError = '';
    changed();
    try {
      final manifest = await fetchPatchManifest();
      if (manifest == null) {
        patchesError = '补丁清单暂时无法获取，请稍后再试';
      } else {
        patches = manifest.where((p) => p.appliesTo(version)).toList();
        // 远程已下架的补丁（不在清单里），自动移除并撤销其效果。
        final manifestIds = manifest.map((p) => p.id).toSet();
        final removed = installedPatches.keys
            .where((id) => !manifestIds.contains(id))
            .toList();
        if (removed.isNotEmpty) {
          for (final id in removed) {
            installedPatches.remove(id);
          }
          _applyPatchEffects();
          await persist();
        }
      }
    } catch (_) {
      patchesError = '补丁清单解析失败，请稍后再试';
    } finally {
      patchesLoading = false;
      changed();
    }
  }

  /// 下载并安装一个补丁：sha256 校验通过才保存和应用。
  Future<void> installPatch(AppPatch patch) async {
    if (patchBusy != null) return;
    patchBusy = patch.id;
    patchesError = '';
    changed();
    try {
      final body = await fetchPatchBody(patch.url);
      if (body == null) throw const ApiException('补丁下载失败，请稍后再试');
      if (patch.sha256.isNotEmpty && sha256Hex(body) != patch.sha256) {
        throw const ApiException('补丁校验未通过，已停止安装');
      }
      final decoded = jsonDecode(body);
      if (decoded is! Map) throw const ApiException('补丁内容格式不正确');
      installedPatches[patch.id] = body;
      final effect = parsePatchEffect(body);
      _applyPatchEffects();
      await persist();
      say('已安装补丁：${patch.title}');
      // 线路类补丁装好后立刻重新检测一次线路，新域名才好马上生效。
      if (effect.addHosts.isNotEmpty) unawaited(probeRoutes());
    } on ApiException catch (e) {
      patchesError = e.message;
    } catch (_) {
      patchesError = '补丁安装失败，请稍后再试';
    } finally {
      patchBusy = null;
      changed();
    }
  }

  /// 移除已安装的补丁（立即撤销它带来的效果）。
  Future<void> removePatch(String id) async {
    if (installedPatches.remove(id) == null) return;
    _applyPatchEffects();
    changed();
    await persist();
    say('已移除补丁');
  }

  /// 找出比当前安装版本更新的最新 release，找不到返回 null。
  AppRelease? latestUpdate() {
    for (final release in releases) {
      if (release.draft || release.prerelease) continue;
      if (isNewerVersion(release.version, version)) return release;
    }
    return null;
  }

  /// 后台下载并安装更新：支持 HTTP Range 断点续传与 SHA-256 完整性校验，可暂停 / 继续 / 取消。
  StreamSubscription<List<int>>? _updateSub;
  IOSink? _updateSink;
  HttpClient? _updateClient;
  File? _updateFile;
  String? _updateUrl;
  String? _updateVersion;
  String? _updateExpectedSha256;
  int _updateToken = 0;
  bool updatePaused = false;
  String? downloadedApkPath;
  String? downloadedApkVersion;

  Future<void> _cleanupUpdateResources({bool deletePartial = false}) async {
    final sub = _updateSub;
    final sink = _updateSink;
    final client = _updateClient;
    final file = _updateFile;
    _updateSub = null;
    _updateSink = null;
    _updateClient = null;
    if (deletePartial) _updateFile = null;
    try {
      await sub?.cancel();
    } catch (_) {}
    try {
      await sink?.flush();
    } catch (_) {}
    try {
      await sink?.close();
    } catch (_) {}
    try {
      client?.close(force: true);
    } catch (_) {}
    if (deletePartial && file != null) {
      try {
        if (await file.exists()) await file.delete();
      } catch (_) {}
    }
  }

  Future<void> startUpdateDownload(
    String url, {
    String? version,
    String? expectedSha256,
  }) async {
    if (updateDownloading) {
      if (updatePaused) {
        resumeUpdate();
      } else {
        say('正在下载更新，请看下方的进度条');
      }
      return;
    }
    final normalizedSha = (expectedSha256 ?? '').trim().toLowerCase();
    // 已经下载过这个版本，校验通过（或无校验值）则直接安装，不重复下载。
    if (version != null &&
        downloadedApkVersion == version &&
        downloadedApkPath != null) {
      final existingApk = File(downloadedApkPath!);
      if (existingApk.existsSync()) {
        var intact = true;
        if (normalizedSha.isNotEmpty) {
          try {
            final actual = await computeFileSha256(existingApk);
            intact = actual == normalizedSha;
          } catch (_) {
            intact = false;
          }
        }
        if (intact) {
          say('安装包已就绪，正在打开安装界面');
          final ok = await native.installApk(downloadedApkPath!);
          if (!ok) say('请在系统设置里允许本应用安装，然后重新点「立即安装」（无需重新下载）');
          return;
        }
        try {
          await existingApk.delete();
        } catch (_) {}
      }
    }
    downloadedApkPath = null;
    downloadedApkVersion = null;
    _updateUrl = url;
    _updateVersion = version;
    _updateExpectedSha256 = normalizedSha.isEmpty ? null : normalizedSha;
    updateDownloading = true;
    updatePaused = false;
    updateProgress = 0;
    changed();
    await _runUpdateDownload(
      url: url,
      version: version,
      expectedSha256: _updateExpectedSha256,
      allowResetOn416: true,
    );
  }

  Future<void> _runUpdateDownload({
    required String url,
    required String? version,
    required String? expectedSha256,
    required bool allowResetOn416,
  }) async {
    final token = ++_updateToken;
    try {
      final dir = await native.updateDir();
      if (dir.isEmpty) throw Exception('无法获取下载目录');
      final baseDir = dir.replaceAll('\\', '/');
      final slug = (version ?? 'latest')
          .replaceAll(RegExp(r'[^0-9A-Za-z._-]'), '_');
      final finalFile = File('$baseDir/update-$slug.apk');
      final partFile = File('$baseDir/update-$slug.apk.part');
      _updateFile = partFile;

      // 清理其他版本的遗留临时分片，避免占用存储。
      try {
        final parent = Directory(baseDir);
        if (await parent.exists()) {
          await for (final entity in parent.list()) {
            if (entity is File &&
                entity.path.endsWith('.apk.part') &&
                entity.path != partFile.path) {
              try {
                await entity.delete();
              } catch (_) {}
            }
          }
        }
      } catch (_) {}

      var existingBytes = 0;
      if (await partFile.exists()) {
        existingBytes = await partFile.length();
      }

      final client = HttpClient()
        ..connectionTimeout = const Duration(seconds: 15);
      _updateClient = client;
      final request = await client.getUrl(Uri.parse(url));
      request.headers.set(HttpHeaders.userAgentHeader, 'z-lib-android');
      if (existingBytes > 0) {
        request.headers.set(HttpHeaders.rangeHeader, 'bytes=$existingBytes-');
      }
      final response = await request.close();
      if (token != _updateToken) {
        client.close(force: true);
        return;
      }

      if (response.statusCode == HttpStatus.requestedRangeNotSatisfiable &&
          existingBytes > 0 &&
          allowResetOn416) {
        await _cleanupUpdateResources(deletePartial: true);
        await _runUpdateDownload(
          url: url,
          version: version,
          expectedSha256: expectedSha256,
          allowResetOn416: false,
        );
        return;
      }

      final isPartial = response.statusCode == HttpStatus.partialContent;
      if (response.statusCode != HttpStatus.ok && !isPartial) {
        await _cleanupUpdateResources();
        throw Exception('下载失败（HTTP ${response.statusCode}）');
      }

      var received = isPartial ? existingBytes : 0;
      var total = -1;
      if (isPartial) {
        final rangeHeader = response.headers.value(
          HttpHeaders.contentRangeHeader,
        );
        total = parseContentRangeTotal(rangeHeader) ??
            (response.contentLength > 0
                ? existingBytes + response.contentLength
                : -1);
      } else {
        total = response.contentLength;
      }

      if (total > 0 && received > 0) {
        updateProgress = (received / total).clamp(0.0, 1.0);
        changed();
      }

      final sink = partFile.openWrite(
        mode: isPartial ? FileMode.append : FileMode.write,
      );
      _updateSink = sink;
      var lastNotifiedProgress = updateProgress;

      _updateSub = response.listen(
        (chunk) {
          if (token != _updateToken) return;
          sink.add(chunk);
          received += chunk.length;
          if (total > 0) {
            final next = (received / total).clamp(0.0, 1.0);
            if (next - lastNotifiedProgress >= 0.01 || next >= 1.0) {
              lastNotifiedProgress = next;
              updateProgress = next;
              changed();
            }
          }
        },
        onDone: () async {
          if (token != _updateToken) return;
          _updateSub = null;
          _updateSink = null;
          _updateClient = null;
          await sink.flush();
          await sink.close();
          client.close(force: true);

          if (total > 0 && received != total) {
            // 保留已下载分片，方便用户再次点击直接断点续传。
            updateDownloading = false;
            updatePaused = false;
            changed();
            say('更新下载未完成，再次点击可断点续传');
            return;
          }

          if (expectedSha256 != null && expectedSha256.isNotEmpty) {
            final actualSha = await computeFileSha256(partFile);
            if (token != _updateToken) return;
            if (actualSha != expectedSha256.toLowerCase()) {
              try {
                if (await partFile.exists()) await partFile.delete();
              } catch (_) {}
              _updateFile = null;
              updateDownloading = false;
              updatePaused = false;
              updateProgress = 0;
              changed();
              say('安装包校验未通过，文件可能已损坏，请重新下载');
              return;
            }
          }

          try {
            if (await finalFile.exists()) await finalFile.delete();
            await partFile.rename(finalFile.path);
          } catch (_) {
            // 某些文件系统不支持直接 rename 覆盖，退回 copy + delete。
            await partFile.copy(finalFile.path);
            try {
              await partFile.delete();
            } catch (_) {}
          }
          _updateFile = null;
          updateDownloading = false;
          updatePaused = false;
          updateProgress = 1;
          changed();
          downloadedApkPath = finalFile.path;
          if (version != null) downloadedApkVersion = version;
          unawaited(persist());
          say('安装包已下载完成，正在打开安装界面');
          final ok = await native.installApk(finalFile.path);
          if (!ok) {
            say('请在系统设置里允许本应用安装，然后重新点「立即安装」（无需重新下载）');
          }
        },
        onError: (Object error) async {
          if (token != _updateToken) return;
          await _cleanupUpdateResources(deletePartial: false);
          updateDownloading = false;
          updatePaused = false;
          changed();
          say('更新下载中断，再次点击可断点续传：$error');
        },
        cancelOnError: true,
      );
    } catch (error) {
      if (token != _updateToken) return;
      await _cleanupUpdateResources(deletePartial: false);
      updateDownloading = false;
      updatePaused = false;
      changed();
      say('更新下载中断，再次点击可断点续传：$error');
    }
  }

  /// 暂停当前更新下载（关闭连接但保留已下载分片，继续时通过 HTTP Range 续传）。
  void pauseUpdate() {
    if (!updateDownloading || updatePaused) return;
    _updateToken++;
    updatePaused = true;
    changed();
    unawaited(_cleanupUpdateResources(deletePartial: false));
  }

  /// 继续被暂停的更新下载（从已保存的 `.part` 偏移继续拉取）。
  void resumeUpdate() {
    if (!updateDownloading || !updatePaused) return;
    final url = _updateUrl;
    if (url == null || url.isEmpty) {
      cancelUpdate();
      return;
    }
    updatePaused = false;
    changed();
    unawaited(
      _runUpdateDownload(
        url: url,
        version: _updateVersion,
        expectedSha256: _updateExpectedSha256,
        allowResetOn416: true,
      ),
    );
  }

  /// 取消当前更新下载并清理未完成分片。
  void cancelUpdate() {
    if (!updateDownloading) return;
    _updateToken++;
    updateDownloading = false;
    updatePaused = false;
    updateProgress = 0;
    _updateUrl = null;
    _updateVersion = null;
    _updateExpectedSha256 = null;
    changed();
    unawaited(_cleanupUpdateResources(deletePartial: true));
  }

  Future<void> removeRecent(String keyword) async {
    recent.remove(keyword);
    changed();
    await persist();
  }

  Future<void> clearRecent() async {
    recent.clear();
    changed();
    await persist();
  }

  DateTime? _lastAutoReprobeAt;

  /// 当前真正可用且不在熔断冷却期的线路数。
  int get availableRouteCount => routes
      .where((r) => r.availableNow)
      .map((r) => r.effectiveOrigin)
      .toSet()
      .length;

  RouteInfo? _findRoute(String origin) {
    for (final r in routes) {
      if (r.effectiveOrigin == origin || r.origin == origin) return r;
    }
    return null;
  }

  void _recordRouteSuccess(String origin, int elapsedMs) {
    final route = _findRoute(origin);
    if (route != null) {
      route.markSuccess(elapsedMs);
    }
  }

  void _recordRouteFailure(String origin, String reason) {
    final route = _findRoute(origin);
    if (route != null) {
      route.markFailure(reason);
      changed();
    }
  }

  /// 读取 Android 系统代理并同步到 Dart 全局 HttpOverrides 与原生下载器。
  /// 返回 true 表示实际生效代理发生了变化。
  Future<bool> refreshProxy() async {
    final prevDirect = AppHttpOverrides.forceDirect;
    final prevProxy = AppHttpOverrides.activeProxy;
    final prevDetected = detectedSystemProxy;
    final sys = await native.systemProxy();
    final normalizedSys =
        sys == null ? '' : (normalizeProxySpec(sys) ?? sys.trim());
    detectedSystemProxy = normalizedSys;
    final nextDirect = proxyMode == 'direct';
    final nextProxy = effectiveProxy;
    AppHttpOverrides.forceDirect = nextDirect;
    AppHttpOverrides.activeProxy = nextProxy;
    final nativeSpec = nextDirect
        ? 'DIRECT'
        : (proxyMode == 'custom' ? customProxy : '');
    await native.setCustomProxy(nativeSpec);
    final effectiveChanged = prevDirect != nextDirect || prevProxy != nextProxy;
    if (effectiveChanged) {
      api.resetConnections();
    }
    if (effectiveChanged || prevDetected != detectedSystemProxy) {
      changed();
    }
    return effectiveChanged;
  }

  /// 更新网络代理模式与手动 HTTP 代理地址，立即生效并重新探测线路。
  Future<void> setProxySettings({required String mode, String? custom}) async {
    if (!const {'system', 'custom', 'direct'}.contains(mode)) return;
    if (mode == 'custom') {
      final spec = normalizeProxySpec(custom ?? '');
      if (spec == null) {
        throw const ApiException('请输入有效的 HTTP 代理地址，例如 10.0.2.2:7890');
      }
      customProxy = spec;
    } else if (custom != null) {
      final trimmed = custom.trim();
      if (trimmed.isEmpty) {
        customProxy = '';
      } else {
        final spec = normalizeProxySpec(trimmed);
        if (spec != null) customProxy = spec;
      }
    }
    proxyMode = mode;
    await refreshProxy();
    changed();
    await persist();
    await _probeFuture;
    await probeRoutes();
  }

  /// 从云端 routes.json 拉取最新活跃线路清单；失败返回 0 且不影响已有线路。
  Future<int> syncRemoteRoutes({bool silent = true}) async {
    if (remoteRoutesSyncing) return 0;
    remoteRoutesSyncing = true;
    if (!silent) changed();
    try {
      final hosts = await fetchRemoteRoutes(native);
      if (hosts == null || hosts.isEmpty) return 0;
      final prev = Set<String>.from(remoteHosts);
      remoteHosts
        ..clear()
        ..addAll(hosts);
      if (remoteHosts.length != prev.length || !remoteHosts.containsAll(prev)) {
        unawaited(persist());
      }
      return hosts.length;
    } catch (_) {
      return 0;
    } finally {
      remoteRoutesSyncing = false;
      if (!silent) changed();
    }
  }

  /// 登录后收割当前账号的个人专属抗封域名（personal domains）。
  Future<int> refreshPersonalDomains() async {
    final s = session;
    if (s == null || !s.valid || activeOrigin.isEmpty) return 0;
    final before = personalHosts.length;
    try {
      await api.fetchPersonalDomains(activeOrigin, s);
    } catch (_) {}
    final profile = profileData;
    if (profile != null) {
      personalHosts.addAll(
        LibraryApi.extractPersonalDomains({'user': profile}),
      );
    }
    final added = personalHosts.length - before;
    if (added > 0) {
      changed();
      await persist();
    }
    return added;
  }

  bool _isPersonalRoute(RouteInfo r) =>
      personalHosts.contains(r.host) ||
      (r.resolvedOrigin != null &&
          personalHosts.contains(Uri.parse(r.resolvedOrigin!).host));

  Future<void> probeRoutes() =>
      _probeFuture ??= _probeAll().whenComplete(() => _probeFuture = null);
  Future<void> _probeAll() async {
    probing = true;
    final first = _firstRoute = Completer<void>();
    final previous = activeOrigin;
    await refreshProxy();
    // 清理旧连接池，避免网络切换后继续复用已失效的 Keep-Alive 套接字。
    api.resetConnections();
    // 与首轮探测并行拉取云端 routes.json，不阻塞首条可用线路命中。
    final remoteFuture = syncRemoteRoutes(silent: true);
    final seenOrigins = <String>{};
    final hosts = <String>[];
    void addOrigin(String o) {
      if (o.isNotEmpty && seenOrigins.add(o)) hosts.add(o);
    }

    if (previous.isNotEmpty) addOrigin(previous);
    for (final h in personalHosts) {
      addOrigin('https://$h');
    }
    for (final o in api.customOrigins) {
      addOrigin(o);
    }
    for (final h in patchHosts) {
      addOrigin('https://$h');
    }
    for (final h in remoteHosts) {
      addOrigin('https://$h');
    }
    for (final h in discoveredHosts) {
      addOrigin('https://$h');
    }
    for (final h in knownHosts) {
      addOrigin('https://$h');
    }

    routes = hosts.map((origin) => RouteInfo(origin)).toList();
    changed();

    Future<void> runPool(int startIndex) async {
      var cursor = startIndex;
      Future<void> worker() async {
        while (cursor < routes.length) {
          final index = cursor++;
          routes[index].status = RouteStatus.testing;
          routes[index].detail = '正在检测';
          changed();
          routes[index] = await api.probe(routes[index].origin);
          if (!first.isCompleted &&
              routes[index].usable &&
              (automatic ||
                  routes[index].effectiveOrigin == activeOrigin ||
                  routes[index].origin == activeOrigin)) {
            if (automatic) activeOrigin = routes[index].effectiveOrigin;
            first.complete();
          }
          changed();
        }
      }

      final remaining = routes.length - startIndex;
      if (remaining <= 0) return;
      final concurrency = remaining < 10 ? remaining : 10;
      await Future.wait(List.generate(concurrency, (_) => worker()));
    }

    try {
      await runPool(0);
      await remoteFuture.timeout(const Duration(seconds: 4), onTimeout: () => 0);
      // 若本轮探测从云端清单、个人专属域名或健康镜像发现了新域名，顺手补测并纳入可用池。
      final extraStart = routes.length;
      for (final h in [
        ...personalHosts,
        ...remoteHosts,
        ...discoveredHosts,
      ]) {
        final origin = 'https://$h';
        if (seenOrigins.add(origin)) {
          routes.add(RouteInfo(origin));
        }
      }
      if (routes.length > extraStart) {
        changed();
        await runPool(extraStart);
      }

      final usable = routes.where((r) => r.usable).toList()
        ..sort((a, b) {
          final personalOrder = (_isPersonalRoute(a) ? 0 : 1).compareTo(
            _isPersonalRoute(b) ? 0 : 1,
          );
          if (personalOrder != 0) return personalOrder;
          return a.milliseconds.compareTo(b.milliseconds);
        });
      if (automatic && usable.isNotEmpty) {
        // 粘性切线：原线路仍然健康且延迟没有明显落后时保留原线路，
        // 避免频繁跳线丢失已暖好的 Cookie / 防护验证令牌；
        // 若发现健康的个人专属抗封域名，则优先切过去。
        final prevRoute = usable
            .where((r) => r.origin == previous || r.effectiveOrigin == previous)
            .firstOrNull;
        final fastest = usable.first;
        final preferPersonalSwitch =
            prevRoute != null &&
            !_isPersonalRoute(prevRoute) &&
            _isPersonalRoute(fastest);
        if (prevRoute == null ||
            preferPersonalSwitch ||
            (prevRoute.milliseconds > fastest.milliseconds + 400 &&
                prevRoute.milliseconds > fastest.milliseconds * 1.5)) {
          activeOrigin = fastest.effectiveOrigin;
        } else {
          activeOrigin = prevRoute.effectiveOrigin;
        }
      }
      if (!automatic) {
        for (final route in usable) {
          if (route.origin == activeOrigin) {
            activeOrigin = route.effectiveOrigin;
          }
        }
      }
      final destinations = <String>{};
      // Keep the fastest working entry for each final HTTPS origin.
      routes = [
        for (final route in usable)
          if (destinations.add(route.effectiveOrigin) ||
              api.customOrigins.contains(route.origin))
            route,
        ...routes.where((route) => !route.usable),
      ];
      if (usable.isEmpty) say('暂未发现可用线路，请检查网络后重新检测');
      await persist();
    } catch (_) {
      say('线路检测未完成，请重新检测');
    } finally {
      if (!first.isCompleted) first.complete();
      probing = false;
      if (ready &&
          healthyCount > 0 &&
          (recommendationBooks.isEmpty || _recommendationsCachedOnly) &&
          !recommendationsLoading) {
        unawaited(loadRecommendations(refresh: true));
      } else if (healthyCount == 0 &&
          recommendationBooks.isEmpty &&
          !recommendationsLoading) {
        homeBootstrapPending = false;
      }
      changed();
    }
  }

  Future<void> setAutomatic(bool enabled) async {
    automatic = enabled;
    if (enabled) {
      final good = _rankedUsableRoutes();
      if (good.isNotEmpty) activeOrigin = good.first.effectiveOrigin;
    }
    changed();
    await persist();
  }

  Future<void> selectRoute(RouteInfo route) async {
    automatic = false;
    route.failureCount = 0;
    route.cooldownUntil = null;
    activeOrigin = route.effectiveOrigin;
    changed();
    await persist();
  }

  /// 一键切换到下一条可用线路（当前线路发卡时快速换线，不必等超时）。
  Future<bool> switchToNextRoute() async {
    final others = _rankedUsableRoutes()
        .where((r) => r.effectiveOrigin != activeOrigin)
        .toList();
    if (others.isEmpty) {
      say('当前没有其他备用可用线路，请先重新检测');
      return false;
    }
    if (activeOrigin.isNotEmpty) {
      _recordRouteFailure(activeOrigin, '手动跳过');
    }
    final next = others.first;
    activeOrigin = next.effectiveOrigin;
    changed();
    await persist();
    say('已切换到 ${Uri.parse(activeOrigin).host}');
    return true;
  }

  /// 应用从后台切回前台且离开一段时间后调用：同步最新代理、清理旧连接池并静默检查当前线路。
  Future<void> onAppResumed({bool checkRoute = false}) async {
    unawaited(refreshDownloads());
    if (!checkRoute) return;
    final proxyChanged = await refreshProxy();
    api.resetConnections();
    if (probing) return;
    if (activeOrigin.isEmpty || (proxyChanged && healthyCount == 0)) {
      unawaited(probeRoutes());
      return;
    }
    final current = activeOrigin;
    try {
      final result = await api.probe(current);
      if (_disposed || activeOrigin != current) return;
      if (result.usable) {
        _recordRouteSuccess(current, result.milliseconds);
      } else {
        _recordRouteFailure(current, result.detail);
        if (!probing) unawaited(probeRoutes());
      }
    } catch (_) {
      if (!_disposed && !probing) unawaited(probeRoutes());
    }
  }

  List<RouteInfo> _rankedUsableRoutes() {
    final list = routes.where((r) => r.usable).toList();
    list.sort((a, b) {
      final cool = (a.coolingDown ? 1 : 0).compareTo(b.coolingDown ? 1 : 0);
      if (cool != 0) return cool;
      final fails = a.failureCount.compareTo(b.failureCount);
      if (fails != 0) return fails;
      final personalOrder = (_isPersonalRoute(a) ? 0 : 1).compareTo(
        _isPersonalRoute(b) ? 0 : 1,
      );
      if (personalOrder != 0) return personalOrder;
      return a.milliseconds.compareTo(b.milliseconds);
    });
    return list;
  }

  List<String> _candidateOrigins({Set<String> exclude = const {}}) {
    final ordered = <String>[];
    void add(String origin) {
      if (origin.isNotEmpty && !exclude.contains(origin) && !ordered.contains(origin)) {
        ordered.add(origin);
      }
    }

    final activeRoute = _findRoute(activeOrigin);
    if (activeOrigin.isNotEmpty && !(activeRoute?.coolingDown ?? false)) {
      add(activeOrigin);
    }
    final ranked = _rankedUsableRoutes();
    for (final r in ranked) {
      if (!r.coolingDown) add(r.effectiveOrigin);
    }
    // 兜底：若所有可用线路都暂时在冷却期，仍把原线路与冷却中的线路附在末尾尽力尝试。
    if (activeOrigin.isNotEmpty) add(activeOrigin);
    for (final r in ranked) {
      if (r.coolingDown) add(r.effectiveOrigin);
    }
    return ordered.take(5).toList();
  }

  Future<void> ensureRoute() async {
    if (probing && automatic && !(_firstRoute?.isCompleted ?? true)) {
      await _firstRoute?.future;
    }
    if (activeOrigin.isEmpty && ready && !probing) {
      await probeRoutes();
    }
    if (activeOrigin.isEmpty) throw const ApiException('请先检测并选择一条可用线路');
  }

  Future<T> _executeWithFailover<T>(
    Future<T> Function(String origin) run, {
    bool clearSessionOnNeedsLogin = false,
  }) async {
    await ensureRoute();
    final tried = <String>{};
    ApiException? last;

    Future<({T value})?> tryOrigins(List<String> candidates) async {
      for (final origin in candidates) {
        tried.add(origin);
        final watch = Stopwatch()..start();
        try {
          final value = await run(origin);
          watch.stop();
          _recordRouteSuccess(origin, watch.elapsedMilliseconds);
          if (origin != activeOrigin) {
            activeOrigin = origin;
            await persist();
            say('已自动切换到 ${Uri.parse(origin).host}');
          }
          return (value: value);
        } on ApiException catch (e) {
          watch.stop();
          if (e.needsLogin && clearSessionOnNeedsLogin) {
            session = null;
            api.activeSession = null;
            personalHosts.clear();
            profileData = null;
            historyPage = null;
            await native.saveSession(null);
            changed();
            rethrow;
          }
          if (!e.retryable) rethrow;
          _recordRouteFailure(origin, e.message);
          last = e;
        }
      }
      return null;
    }

    final firstResult = await tryOrigins(_candidateOrigins());
    if (firstResult != null) return firstResult.value;

    // 自动自愈：所有候选线路均失败时，若距离上次自动重测已超 20 秒，
    // 自动重测一次最新可用线路并再尝试一次（切 Wi-Fi / 开代理后无需手动测速）。
    final now = DateTime.now();
    final canReprobe =
        ready &&
        !probing &&
        (_lastAutoReprobeAt == null ||
            now.difference(_lastAutoReprobeAt!) > const Duration(seconds: 20));
    if (canReprobe) {
      _lastAutoReprobeAt = now;
      await probeRoutes();
      final fresh = _candidateOrigins(exclude: tried);
      if (fresh.isNotEmpty) {
        final recovered = await tryOrigins(fresh.take(2).toList());
        if (recovered != null) return recovered.value;
      }
    }

    throw last ?? const ApiException('没有可用线路，请重新检测', retryable: true);
  }

  Future<T> read<T>(
    Future<T> Function(String origin, Session session) request,
  ) async {
    final savedSession = session;
    if (savedSession == null) {
      throw const ApiException('请先登录账户', needsLogin: true);
    }
    return _executeWithFailover(
      (origin) => request(origin, savedSession),
      clearSessionOnNeedsLogin: true,
    );
  }

  /// 不需要登录态的请求：未登录也能搜索、浏览官方分类。
  Future<T> readAnon<T>(Future<T> Function(String origin) request) =>
      _executeWithFailover(request);

  Future<void> _applySession(Session s) async {
    await native.saveSession(s);
    session = s;
    api.activeSession = s;
    historyPage = null;
    historyError = '';
    _restoreHistoryCache();
    changed();
    unawaited(refreshPersonalDomains());
    unawaited(loadProfile());
    unawaited(loadRecommendations());
    unawaited(loadBookmarks(pushLocal: true));
  }

  Future<void> login(String email, String password) async {
    final trimmed = email.trim();
    final s = await _executeWithFailover(
      (origin) => api.login(origin, trimmed, password),
    );
    await _applySession(s);
  }

  /// 软件内注册新账号。若直接返回登录凭据则立即完成登录与数据同步。
  Future<RegistrationResult> register(
    String email,
    String password, {
    String name = '',
  }) async {
    final trimmed = email.trim();
    final result = await _executeWithFailover(
      (origin) => api.register(origin, trimmed, password, name: name),
    );
    if (result.signedIn) {
      await _applySession(result.session!);
    }
    return result;
  }

  /// 接管应用内网页注册/登录捕获到的 `remix_userid`/`remix_userkey` 会话。
  Future<void> adoptSession(Session raw) async {
    if (!raw.valid) throw const ApiException('登录凭据无效，请重试');
    var verified = raw;
    try {
      verified = await _executeWithFailover(
        (origin) => api.verifySession(origin, raw),
      );
    } catch (_) {
      // 网络波动时保留已捕获凭据，后续拉取 profile 会继续校验。
    }
    await _applySession(verified);
  }

  /// 软件内找回密码（向邮箱发送重置链接）。
  Future<String> recoverPassword(String email) => _executeWithFailover(
    (origin) => api.recoverPassword(origin, email.trim()),
  );

  bool get hasActiveSearchFilters =>
      language.isNotEmpty ||
      format.isNotEmpty ||
      searchYearFrom != null ||
      searchYearTo != null ||
      searchOrder.isNotEmpty;

  void resetSearchFilters() {
    language = '';
    format = '';
    searchYearFrom = null;
    searchYearTo = null;
    searchOrder = '';
    changed();
  }

  /// 统计应用可清理缓存（封面磁盘缓存 + 首页书单缓存）。
  Future<({int files, int bytes})> cacheStats() async {
    final cover = await CoverDiskCache.instance.stats();
    var files = cover.files;
    var bytes = cover.bytes;
    try {
      final homeCache = await _homeSectionsCacheFile();
      if (homeCache != null && await homeCache.exists()) {
        files++;
        bytes += await homeCache.length();
      }
    } catch (_) {}
    return (files: files, bytes: bytes);
  }

  /// 一键清理应用缓存（封面磁盘缓存 + 内存图片缓存 + 首页缓存，不删除已下载图书与账号）。
  Future<int> clearCaches() async {
    var freed = await CoverDiskCache.instance.clear();
    try {
      final homeCache = await _homeSectionsCacheFile();
      if (homeCache != null && await homeCache.exists()) {
        freed += await homeCache.length();
        await homeCache.delete();
      }
    } catch (_) {}
    try {
      PaintingBinding.instance.imageCache.clear();
      PaintingBinding.instance.imageCache.clearLiveImages();
    } catch (_) {}
    changed();
    return freed;
  }

  Future<void> logout() async {
    await native.saveSession(null);
    session = null;
    api.activeSession = null;
    final clearedPersonal = Set<String>.from(personalHosts);
    personalHosts.clear();
    if (clearedPersonal.isNotEmpty && activeOrigin.isNotEmpty) {
      final activeHost = Uri.tryParse(activeOrigin)?.host ?? '';
      if (clearedPersonal.contains(activeHost)) {
        final fallback = _rankedUsableRoutes()
            .where((r) => !clearedPersonal.contains(r.host))
            .firstOrNull;
        activeOrigin = fallback?.effectiveOrigin ?? '';
      }
    }
    profileData = null;
    historyPage = null;
    historyError = '';
    searchPage = null;
    bookmarks = [];
    _unmarkedIds.clear();
    bookmarksError = '';
    bookmarksSyncedAt = null;
    booklistPage = null;
    myBooklistPage = null;
    favoriteBooklistPage = null;
    booklistsError = '';
    _downloadLinkCache.clear();
    api.clearCookies();
    changed();
    await persist();
  }

  void returnToRecommendations() {
    ++_searchGeneration;
    query = '';
    searchPage = null;
    searchError = '';
    searching = false;
    changed();
  }

  /// 获取官方在线试读链接（不经过 `/dl/` 下载通道，不消耗每日下载额度，未登录也可试读）。
  Future<String?> onlineReadUrl(Book book) => loggedIn
      ? read<String?>((o, s) => api.readUrl(o, s, book))
      : readAnon<String?>((o) => api.readUrl(o, null, book));

  Future<void> search(
    String value, {
    int page = 1,
    String? fileFormat,
    String? lang,
    int? yearFrom,
    int? yearTo,
    String? order,
    bool clearYear = false,
  }) async {
    final input = value.trim();
    if (input.isEmpty) return;
    final nextFormat = fileFormat ?? format;
    final nextLang = lang ?? language;
    final nextOrder = order ?? searchOrder;
    final nextYearFrom = clearYear ? null : (yearFrom ?? searchYearFrom);
    final nextYearTo = clearYear ? null : (yearTo ?? searchYearTo);
    final append =
        page > 1 &&
        query == input &&
        nextFormat == format &&
        nextLang == language &&
        nextOrder == searchOrder &&
        nextYearFrom == searchYearFrom &&
        nextYearTo == searchYearTo;
    if (!append) searchPage = null;
    final previous = searchPage;
    query = input;
    format = nextFormat;
    language = nextLang;
    searchOrder = nextOrder;
    searchYearFrom = nextYearFrom;
    searchYearTo = nextYearTo;
    final generation = ++_searchGeneration;
    searching = true;
    searchError = '';
    selectedTab = 0;
    changed();
    try {
      // 未登录也能搜索：zlib 的搜索接口不需要账号。
      final result = loggedIn
          ? await read(
              (o, s) => api.searchFiltered(
                o,
                s,
                input,
                page,
                format,
                language,
                yearFrom: searchYearFrom,
                yearTo: searchYearTo,
                order: searchOrder,
              ),
            )
          : await readAnon(
              (o) => api.searchFiltered(
                o,
                null,
                input,
                page,
                format,
                language,
                yearFrom: searchYearFrom,
                yearTo: searchYearTo,
                order: searchOrder,
              ),
            );
      if (generation != _searchGeneration) return;
      final seen = <String>{...?previous?.books.map((book) => book.ref)};
      searchPage = append && previous != null
          ? BookPage(
              [
                ...previous.books,
                ...result.books.where((book) => seen.add(book.ref)),
              ],
              result.page,
              result.totalPages,
            )
          : result;
      recent.remove(input);
      recent.insert(0, input);
      recent = recent.take(10).toList();
      await persist();
    } catch (e) {
      if (generation == _searchGeneration) searchError = '$e';
    } finally {
      if (generation == _searchGeneration) {
        searching = false;
        changed();
      }
    }
  }

  Future<Book> details(Book book) => loggedIn
      ? read((o, s) => api.details(o, s, book))
      : readAnon((o) => api.details(o, null, book));

  Future<void> loadRecommendations({bool refresh = false}) async {
    // 未登录也能看「热门」：走匿名搜索，首页不再是空的。
    if (recommendationsLoading) return;
    if (!refresh && !recommendationHasMore) return;
    recommendationsLoading = true;
    changed();
    try {
      if (healthyCount == 0 && !probing) {
        await probeRoutes();
      }
      final requestedPage = refresh ? 1 : recommendationPage + 1;
      BookPage? result;
      Object? lastError;
      final maxAttempts = recommendationBooks.isEmpty ? 2 : 1;
      for (var attempt = 0; attempt < maxAttempts; attempt++) {
        try {
          final fetched = loggedIn
              ? await read(
                  (o, s) => api.search(o, s, '热门', requestedPage, '', ''),
                )
              : await readAnon(
                  (o) => api.search(o, null, '热门', requestedPage, '', ''),
                );
          result = fetched;
          if (fetched.books.isNotEmpty) break;
        } catch (e) {
          lastError = e;
        }
        if (attempt + 1 < maxAttempts && !_disposed) {
          await Future<void>.delayed(const Duration(milliseconds: 900));
        }
      }
      if (result == null) {
        if (lastError != null) throw lastError;
        return;
      }
      if (refresh) {
        if (result.books.isNotEmpty) {
          final seen = <String>{};
          final next = result.books
              .where((book) => seen.add(_historyIdentity(book)))
              .toList();
          // 下拉刷新时打乱第一页，刷新完能看到新顺序。
          next.shuffle();
          recommendationBooks = next;
          recommendationPage = result.page > 0 ? result.page : 1;
          recommendationTotalPages = result.totalPages > 0
              ? result.totalPages
              : (result.books.length >= 30 ? 2 : 1);
          recommendationHasMore = recommendationPage < recommendationTotalPages;
          _recommendationsCachedOnly = false;
          unawaited(_saveHomeSectionsCache());
        }
      } else {
        final previousCount = recommendationBooks.length;
        final seen = <String>{};
        seen.addAll(recommendationBooks.map(_historyIdentity));
        recommendationBooks = [
          ...recommendationBooks,
          ...result.books.where((book) => seen.add(_historyIdentity(book))),
        ];
        recommendationPage = result.page > recommendationPage
            ? result.page
            : requestedPage;
        recommendationTotalPages = result.totalPages > 0
            ? result.totalPages
            : recommendationPage + (result.books.length >= 30 ? 1 : 0);
        recommendationHasMore =
            recommendationPage < recommendationTotalPages &&
            result.books.isNotEmpty &&
            recommendationBooks.length > previousCount;
        if (recommendationBooks.isNotEmpty) {
          _recommendationsCachedOnly = false;
          unawaited(_saveHomeSectionsCache());
        }
      }
    } catch (_) {
      // 网络波动时保留已恢复的缓存书单，避免页面突然变空。
      if (recommendationBooks.isEmpty) recommendationHasMore = false;
    } finally {
      homeBootstrapPending = false;
      recommendationsLoading = false;
      changed();
    }
  }

  /// 首页分区列表，用户可增删和拖动排序，保存在设置里。
  /// 给默认初值，保证连 init() 都还没跑时页面也有内容可渲染。
  final List<HomeSection> sections = defaultSections();

  /// 线路官方分类缓存，第一次打开「添加分区」时才拉。
  List<ZlibCategory> zlibCategories = [];
  bool categoriesLoading = false;
  String categoriesError = '';

  static List<HomeSection> defaultSections() => [
    const HomeSection('popular', '热门推荐', '热门', builtin: true),
    HomeSection(
      'new',
      '新书上架',
      '',
      yearFrom: DateTime.now().year - 1,
      builtin: true,
    ),
  ];

  /// 增加一个分区（追加到末尾）。
  void addSection(HomeSection section) {
    if (sections.any((s) => s.id == section.id)) return;
    sections.add(section);
    changed();
    unawaited(persist());
    unawaited(loadSection(section));
  }

  /// 恢复首次安装时的分区顺序：热门推荐第一、新书上架第二。
  void resetSections() {
    sections
      ..clear()
      ..addAll(defaultSections());
    changed();
    unawaited(persist());
  }

  /// 删除一个分区，内置的不能删。
  void removeSection(String id) {
    final index = sections.indexWhere((s) => s.id == id);
    if (index < 0 || sections[index].builtin) return;
    sections.removeAt(index);
    sectionBooks.remove(id);
    sectionErrors.remove(id);
    sectionPages.remove(id);
    sectionHasMore.remove(id);
    sectionEpoch.remove(id);
    changed();
    unawaited(persist());
  }

  /// 拖动排序。
  void reorderSections(int oldIndex, int newIndex) {
    if (oldIndex < 0 || oldIndex >= sections.length) return;
    var target = newIndex;
    if (target > oldIndex) target -= 1;
    if (target < 0 || target >= sections.length) return;
    final item = sections.removeAt(oldIndex);
    sections.insert(target, item);
    changed();
    unawaited(persist());
  }

  /// 拉取线路官方分类清单。
  Future<void> loadCategories() async {
    if (categoriesLoading || zlibCategories.isNotEmpty) return;
    categoriesLoading = true;
    categoriesError = '';
    changed();
    try {
      zlibCategories = await readAnon((o) => api.categories(o));
    } catch (error) {
      categoriesError = '$error';
    } finally {
      categoriesLoading = false;
      changed();
    }
  }

  /// 顺序加载各板块，避免一次打太多请求触发线路限流。
  /// 下拉刷新时重新拉取已经打开过的分类。
  ///
  /// 没打开过的分类不预先请求：线路对短时间内的连续检索比较敏感，
  /// 一次打五个很容易握手失败。
  Future<void> refreshLoadedSections() async {
    if (healthyCount == 0) return;
    for (final spec in sections) {
      if (!sectionBooks.containsKey(spec.id)) continue;
      await loadSection(spec);
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
  }

  /// 打乱热门推荐当前书单，纯本地、立即生效。
  void shuffleRecommendations() {
    if (recommendationBooks.length < 2) return;
    recommendationBooks = [...recommendationBooks]..shuffle();
    changed();
  }

  /// 加载（或下拉刷新）分区的第一页，会替换现有列表。
  /// 刷新可以抢占正在进行的「加载更多」，不会被加载状态挡住。
  Future<void> loadSection(HomeSection spec) {
    final epoch = (sectionEpoch[spec.id] ?? 0) + 1;
    sectionEpoch[spec.id] = epoch;
    return _loadSectionPage(spec, 1, append: false, epoch: epoch, force: true);
  }

  /// 往下滑到底时追加下一页，书单可以一直往下延伸。
  Future<void> loadMoreSection(HomeSection spec) async {
    if (sectionLoading.contains(spec.id)) return;
    if (sectionHasMore[spec.id] != true) return;
    final epoch = sectionEpoch[spec.id] ?? 0;
    final next = (sectionPages[spec.id] ?? 1) + 1;
    await _loadSectionPage(spec, next, append: true, epoch: epoch);
  }

  /// 打乱某个分区当前已加载图书的顺序。
  ///
  /// 这是纯本地操作，不走网络、不受正在进行的加载影响，
  /// 所以在任何滚动位置点「换一批」都能立刻看到变化。
  void shuffleSection(HomeSection spec) {
    final books = sectionBooks[spec.id];
    if (books == null || books.length < 2) return;
    sectionBooks[spec.id] = [...books]..shuffle();
    changed();
  }

  bool _epochStillValid(String id, int epoch) =>
      (sectionEpoch[id] ?? 0) == epoch;

  Future<void> _loadSectionPage(
    HomeSection spec,
    int page, {
    required bool append,
    required int epoch,
    bool force = false,
  }) async {
    if (!force && sectionLoading.contains(spec.id)) return;
    sectionLoading.add(spec.id);
    if (force) sectionErrors.remove(spec.id);
    changed();
    try {
      // 分区浏览不需要登录：官方分类页和搜索接口都可以匿名访问。
      Future<BookPage> load(String origin, Session? session) {
        if (spec.isCategory) {
          return api.categoryBooks(origin, spec.categoryId!, page);
        }
        return api.search(
          origin,
          session,
          spec.query,
          page,
          '',
          'chinese',
          yearFrom: spec.yearFrom,
        );
      }

      final result = loggedIn
          ? await read((o, s) => load(o, s))
          : await readAnon((o) => load(o, null));
      // 期间发生过刷新，这次「加载更多」的结果直接作废。
      if (!_epochStillValid(spec.id, epoch)) return;
      final existing = append
          ? (sectionBooks[spec.id] ?? const <Book>[])
          : const <Book>[];
      final seen = existing.map(_historyIdentity).toSet();
      final merged = <Book>[
        ...existing,
        ...result.books.where((book) => seen.add(_historyIdentity(book))),
      ];
      // 下拉刷新（重新拉第一页）时打乱顺序，保证刷新有肉眼可见的变化。
      sectionBooks[spec.id] = append ? merged : (merged..shuffle());
      sectionPages[spec.id] = result.page;
      _cachedOnlySections.remove(spec.id);
      if (!append && merged.isNotEmpty) {
        unawaited(_saveHomeSectionsCache());
      }
      // 分类页会明确给出「还有下一页」；搜索接口偶尔不给总页数，
      // 这时按是否返回了满页来兜底，避免只能看一页。
      final total = result.totalPages > 0
          ? result.totalPages
          : result.page + (result.books.length >= 20 ? 1 : 0);
      sectionHasMore[spec.id] = result.page < total && result.books.isNotEmpty;
    } catch (error) {
      if (!_epochStillValid(spec.id, epoch)) return;
      // 如果当前已有本地缓存书单，静默刷新失败时保留缓存不把界面覆盖成报错。
      if ((sectionBooks[spec.id]?.isEmpty ?? true)) {
        sectionErrors[spec.id] = '$error';
      }
    } finally {
      // 只有当前代次能清加载状态，避免并发请求互相把状态踩掉。
      if (_epochStillValid(spec.id, epoch)) {
        sectionLoading.remove(spec.id);
        changed();
      }
    }
  }

  Future<File?> _homeSectionsCacheFile() async {
    try {
      final dir = await native.filesDir();
      if (dir.isEmpty) return null;
      return File('$dir/home_sections_cache.json');
    } catch (_) {
      return null;
    }
  }

  /// 冷启动先恢复上次缓存的首页分区与热门推荐书单，实现 0 等待首屏展示。
  Future<void> _restoreHomeSectionsCache() async {
    try {
      final file = await _homeSectionsCacheFile();
      if (file == null || !await file.exists()) return;
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map) return;
      final rawPopular = decoded['popular'];
      if (rawPopular is List && recommendationBooks.isEmpty) {
        final popular = rawPopular
            .whereType<Map>()
            .map((m) => Book.fromJson(Map<String, dynamic>.from(m)))
            .where((b) => b.title.isNotEmpty)
            .take(24)
            .toList();
        if (popular.isNotEmpty) {
          recommendationBooks = popular;
          recommendationPage = 1;
          recommendationHasMore = true;
          _recommendationsCachedOnly = true;
        }
      }
      final validIds = sections.map((s) => s.id).toSet();
      for (final entry in decoded.entries) {
        final id = '${entry.key}';
        if (!validIds.contains(id) || entry.value is! List) continue;
        final books = (entry.value as List)
            .whereType<Map>()
            .map((m) => Book.fromJson(Map<String, dynamic>.from(m)))
            .where((b) => b.title.isNotEmpty)
            .take(24)
            .toList();
        if (books.isNotEmpty) {
          sectionBooks[id] = books;
          sectionPages[id] = 1;
          sectionHasMore[id] = true;
          _cachedOnlySections.add(id);
        }
      }
    } catch (_) {}
  }

  Future<void> _saveHomeSectionsCache() async {
    try {
      final file = await _homeSectionsCacheFile();
      if (file == null) return;
      final payload = <String, dynamic>{};
      if (recommendationBooks.isNotEmpty) {
        payload['popular'] = recommendationBooks
            .take(24)
            .map((b) => b.toJson())
            .toList();
      }
      for (final entry in sectionBooks.entries) {
        if (entry.value.isEmpty) continue;
        payload[entry.key] = entry.value.take(24).map((b) => b.toJson()).toList();
      }
      if (payload.isEmpty) return;
      await file.writeAsString(jsonEncode(payload), flush: true);
    } catch (_) {}
  }

  /// 线路就绪后，在后台静默刷新首屏已用本地缓存展示的分区。
  Future<void> _refreshCachedHomeSections() async {
    if (healthyCount == 0 || _cachedOnlySections.isEmpty) return;
    final first = sections.where((s) => _cachedOnlySections.contains(s.id)).firstOrNull;
    if (first == null || sectionLoading.contains(first.id)) return;
    await loadSection(first);
  }

  /// 加载"我的书单"（需要登录）。
  Future<void> loadMyBooklists() async {
    if (myBooklistsLoading || !loggedIn) return;
    myBooklistsLoading = true;
    changed();
    try {
      myBooklistPage = await read((o, s) => api.myBooklists(o, s));
    } catch (error) {
      booklistsError = '$error';
    } finally {
      myBooklistsLoading = false;
      changed();
    }
  }

  /// 新建书单（会同步到 zlib 官网账号）。
  Future<void> createBooklist({
    required String title,
    String description = '',
    bool isPrivate = false,
  }) async {
    await read(
      (o, s) => api.createBooklist(
        o,
        s,
        title: title,
        description: description,
        isPrivate: isPrivate,
      ),
    );
    await loadMyBooklists();
  }

  /// 把书加入已有书单。
  Future<void> addBookToBooklist(Book book, Booklist list) async {
    await read((o, s) => api.addBookToBooklist(o, s, book.id, list.id));
    say('已加入「${list.title}」');
    await loadMyBooklists();
  }

  /// 删除书单。
  Future<void> deleteBooklist(Booklist list) async {
    await read((o, s) => api.deleteBooklist(o, s, list.id));
    say('已删除「${list.title}」');
    await loadMyBooklists();
    await loadFavoriteBooklists();
  }

  /// 收藏 / 取消收藏书单。
  Future<void> toggleFavorite(Booklist list) async {
    final want = !list.isFavorite;
    await read((o, s) => api.favoriteBooklist(o, s, list.id, favorite: want));
    say(want ? '已收藏「${list.title}」' : '已取消收藏「${list.title}」');
    await loadFavoriteBooklists();
  }

  /// 加载我收藏的书单（需要登录）。
  Future<void> loadFavoriteBooklists() async {
    if (favoriteBooklistsLoading || !loggedIn) return;
    favoriteBooklistsLoading = true;
    changed();
    try {
      favoriteBooklistPage = await read((o, s) => api.favoriteBooklists(o, s));
    } catch (_) {
      favoriteBooklistPage = const BooklistPage([], 1, 1);
    } finally {
      favoriteBooklistsLoading = false;
      changed();
    }
  }

  /// 加载某个书单里的书（需要登录）。
  Future<BookPage> booklistBooks(String href, {int page = 1}) =>
      read((o, s) => api.booklistBooks(o, s, href, page));

  /// 加载社区书单列表 / 搜索（需要登录）。
  Future<void> loadBooklists({
    String query = '',
    String type = 'popular',
    String languages = '',
    int page = 1,
    bool append = false,
  }) async {
    if (booklistsLoading || !loggedIn) return;
    booklistsLoading = true;
    booklistsError = '';
    changed();
    try {
      final result = await read(
        (o, s) => api.booklists(
          o,
          s,
          page,
          query: query,
          type: type,
          languages: languages,
        ),
      );
      if (append && booklistPage != null) {
        final existing = booklistPage!.lists.map((b) => b.id).toSet();
        final merged = <Booklist>[
          ...booklistPage!.lists,
          ...result.lists.where((b) => !existing.contains(b.id)),
        ];
        booklistPage = BooklistPage(merged, result.page, result.totalPages);
      } else {
        booklistPage = result;
      }
    } catch (error) {
      booklistsError = '$error';
    } finally {
      booklistsLoading = false;
      changed();
    }
  }

  bool _historyRefreshPending = false;
  void refreshDownloadAccount() {
    unawaited(loadProfile());
    if (historyLoading) {
      _historyRefreshPending = true;
    } else {
      unawaited(loadHistory());
    }
  }

  Future<void> loadHistory({int page = 1}) async {
    if (historyLoading || !loggedIn) return;
    final historyUser = session?.userId;
    historyLoading = true;
    historyError = '';
    changed();
    try {
      final result = await read((o, s) => api.history(o, s, page));
      if (session?.userId != historyUser) return;
      final previous = page > 1
          ? (historyPage?.books ?? const <Book>[])
          : const <Book>[];
      final byId = <String, Book>{};
      for (final book in previous) {
        byId[_historyIdentity(book)] = book;
      }
      var newBooks = 0;
      for (final book in result.books) {
        final key = _historyIdentity(book);
        final existing = byId[key];
        if (existing == null) {
          byId[key] = book;
          newBooks++;
        } else {
          // Keep the original download timestamp stable across overlapping
          // pages; later pages often repeat an item with incomplete metadata.
          byId[key] = _mergeHistoryBook(existing, book);
        }
      }
      final ordered = byId.values.toList().asMap().entries.toList()
        ..sort((a, b) {
          final timeA = _historyTime(a.value);
          final timeB = _historyTime(b.value);
          if (timeA != timeB) return timeB.compareTo(timeA);
          return a.key.compareTo(b.key);
        });
      final books = ordered.map((entry) => entry.value).toList();
      final currentPage = page > result.page ? page : result.page;
      final noNewPage = result.books.isEmpty || (page > 1 && newBooks == 0);
      final totalPages = noNewPage
          ? currentPage
          : result.totalPages > currentPage
          ? result.totalPages
          : (result.totalPages == 0 && result.books.isNotEmpty)
          ? currentPage + 1
          : currentPage;
      historyPage = BookPage(books, currentPage, totalPages);
      _saveHistoryCache();
      unawaited(_hydrateHistoryCovers());
    } catch (e) {
      historyError = '$e';
    } finally {
      historyLoading = false;
      changed();
      if (_historyRefreshPending) {
        _historyRefreshPending = false;
        unawaited(loadHistory());
      }
    }
  }

  /// 连续拉取剩余全部下载历史页（最多 [maxPages] 页），解决历史记录多页时手动翻页繁琐或加载不全的问题。
  Future<void> loadAllHistory({int maxPages = 50}) async {
    if (!loggedIn || historyLoadingAll) return;
    historyLoadingAll = true;
    changed();
    try {
      if (historyPage == null) {
        await loadHistory(page: 1);
      }
      var fetched = 0;
      while (!_disposed && loggedIn && fetched < maxPages) {
        final current = historyPage;
        if (current == null || current.page >= current.totalPages) break;
        final nextPage = current.page + 1;
        await loadHistory(page: nextPage);
        fetched++;
        if (historyError.isNotEmpty) break;
        final after = historyPage;
        if (after == null || after.page < nextPage) break;
      }
    } finally {
      historyLoadingAll = false;
      changed();
    }
  }

  Book _mergeHistoryBook(Book existing, Book incoming) => Book(
    id: existing.id.isNotEmpty ? existing.id : incoming.id,
    hash: existing.hash.isNotEmpty ? existing.hash : incoming.hash,
    title: existing.title.isNotEmpty ? existing.title : incoming.title,
    author: existing.author.isNotEmpty ? existing.author : incoming.author,
    cover: existing.cover.isNotEmpty ? existing.cover : incoming.cover,
    extension: existing.extension.isNotEmpty
        ? existing.extension
        : incoming.extension,
    size: existing.size.isNotEmpty ? existing.size : incoming.size,
    year: existing.year.isNotEmpty ? existing.year : incoming.year,
    language: existing.language.isNotEmpty
        ? existing.language
        : incoming.language,
    publisher: existing.publisher.isNotEmpty
        ? existing.publisher
        : incoming.publisher,
    isbn: existing.isbn.isNotEmpty ? existing.isbn : incoming.isbn,
    description: existing.description.isNotEmpty
        ? existing.description
        : incoming.description,
    date: existing.date.isNotEmpty ? existing.date : incoming.date,
    downloadedAt: existing.downloadedAt.isNotEmpty
        ? existing.downloadedAt
        : incoming.downloadedAt,
  );

  int _historyTime(Book book) =>
      book.localDownloadTime?.millisecondsSinceEpoch ?? 0;

  String _historyIdentity(Book book) {
    final normalizedTitle = book.title
        .toLowerCase()
        .replaceAll(RegExp(r'\s+'), ' ')
        .replaceAll(RegExp(r'[·:：,，;；.!?！？()（）\[\]【】]'), '')
        .trim();
    if (normalizedTitle.isNotEmpty) {
      final ext = book.extension.trim().toLowerCase();
      final author = book.author
          .toLowerCase()
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
      final base = ext.isEmpty
          ? 'title:$normalizedTitle'
          : 'title:$normalizedTitle|$ext';
      return author.isEmpty ? base : '$base|$author';
    }
    return book.id.isNotEmpty ? 'id:${book.id}' : 'ref:${book.ref}';
  }

  bool _profileRefreshPending = false;

  Future<void> loadProfile() async {
    if (!loggedIn) return;
    if (profileLoading) {
      _profileRefreshPending = true;
      return;
    }
    profileLoading = true;
    profileError = '';
    changed();
    try {
      profileData = await read((o, s) => api.profile(o, s));
      final profile = profileData;
      if (profile != null) {
        final extracted = LibraryApi.extractPersonalDomains({'user': profile});
        if (extracted.isNotEmpty) {
          final before = personalHosts.length;
          personalHosts.addAll(extracted);
          if (personalHosts.length > before) {
            unawaited(persist());
          }
        }
      }
    } catch (e) {
      profileError = '$e';
    } finally {
      profileLoading = false;
      changed();
      if (_profileRefreshPending) {
        _profileRefreshPending = false;
        unawaited(loadProfile());
      }
    }
  }

  Future<void> chooseDirectory() async {
    final result = await native.chooseDirectory();
    if (result != null) {
      directory = textValue(result['label']);
      changed();
    }
  }

  Future<void> resetDirectory() async {
    await native.resetDirectory();
    directory = await native.directoryLabel();
    changed();
  }

  Future<bool> startDownload(
    Book book, {
    required Future<void> Function(DownloadRecord) onExistingFile,
    bool refreshLink = false,
  }) async {
    if (resolvingDownloads.contains(book.id) ||
        downloads.any((d) => d.active && d.book.id == book.id)) {
      say('这本书已经在下载队列中');
      return false;
    }
    if (!loggedIn) throw const ApiException('请先登录账户', needsLogin: true);
    resolvingDownloads.add(book.id);
    changed();
    try {
      final records = await native.downloads();
      for (final item in records.where((d) => d.book.id == book.id)) {
        if (item.active || item.status == 'paused') {
          say('已有下载任务，可从侧边栏查看或继续');
          return false;
        }
      }
      for (final item in records.reversed.where(
        (d) => d.book.id == book.id && d.complete,
      )) {
        if (await native.fileAvailable(item.uri)) {
          await onExistingFile(item);
          return false;
        }
      }
      // 复用本次会话内拿到的链接，避免「失败重试」重复消耗下载额度；
      // 只有明确要求刷新（refreshLink）才重新向服务器要链接。
      final cached = refreshLink ? null : _downloadLinkCache[book.ref];
      final link =
          cached ?? await read<String>((o, s) => api.fileUrl(o, s, book));
      await ensureRoute();
      final s = session;
      if (s == null) throw const ApiException('请先登录账户', needsLogin: true);
      final origin = activeOrigin;
      _downloadLinkCache[book.ref] = link;
      if (cached == null) refreshDownloadAccount();
      await native.download(book, link, api.downloadHeaders(origin, s), origin);
      await refreshDownloads();
      say('已加入下载队列，可在侧边栏「下载任务」查看');
      return true;
    } finally {
      resolvingDownloads.remove(book.id);
      changed();
    }
  }

  bool _downloadsRefreshPending = false;
  Future<void> refreshDownloads() async {
    if (_refreshingDownloads) {
      _downloadsRefreshPending = true;
      return;
    }
    _refreshingDownloads = true;
    try {
      final completed = downloads
          .where((d) => d.complete)
          .map((d) => d.id)
          .toSet();
      downloads = await native.downloads();
      final newlyCompleted = downloads
          .where((d) => ready && d.complete && !completed.contains(d.id))
          .length;
      if (newlyCompleted > 0) {
        refreshDownloadAccount();
        completedDownloadsTotal += newlyCompleted;
        if (!hideSupportPrompt &&
            completedDownloadsTotal >= supportPromptThreshold) {
          pendingSupportPrompt = true;
        }
        unawaited(persist());
      }
      downloads.sort((a, b) => b.created.compareTo(a.created));
      selectedDownloadIds.removeWhere(
        (id) => !downloads.any((d) => d.id == id),
      );
      changed();
    } catch (_) {
      /* transient channel unavailability is retried on resume */
    } finally {
      _refreshingDownloads = false;
      if (_downloadsRefreshPending) {
        _downloadsRefreshPending = false;
        unawaited(refreshDownloads());
      }
    }
  }

  /// 标记里程碑支持弹窗已展示，永久不再重复弹出。
  Future<void> dismissSupportPrompt() async {
    pendingSupportPrompt = false;
    if (!hideSupportPrompt) {
      hideSupportPrompt = true;
      changed();
      await persist();
    } else {
      changed();
    }
  }

  void _restoreHistoryCache() {
    final key = session?.userId;
    final raw = key == null ? null : _historyCache[key];
    if (raw is! Map) return;
    try {
      // Older caches used the wrong order and treated distinct hashes as
      // separate entries. Fetch a clean first page once after upgrade.
      if (intValue(raw['sortVersion']) < 9) {
        if (key != null) {
          _historyCache.remove(key);
          unawaited(persist());
        }
        historyPage = null;
        return;
      }
      final books = (raw['books'] as List? ?? [])
          .whereType<Map>()
          .map((b) => Book.fromJson(Map<String, dynamic>.from(b)))
          .toList();
      historyPage = BookPage(
        books,
        intValue(raw['page'], 1),
        intValue(raw['totalPages'], 1),
      );
    } catch (_) {
      historyPage = null;
    }
  }

  void _saveHistoryCache() {
    final key = session?.userId;
    final page = historyPage;
    if (key == null || page == null) return;
    _historyCache[key] = {
      'sortVersion': 9,
      'page': page.page,
      'totalPages': page.totalPages,
      'books': page.books.take(100).map((b) => b.toJson()).toList(),
    };
    unawaited(persist());
  }

  Future<void> _hydrateHistoryCovers() async {
    final page = historyPage;
    if (!loggedIn || page == null) return;
    final books = [...page.books];
    var changedAny = false;
    final indexes = [
      for (var i = 0; i < books.length && i < 200; i++)
        if (books[i].cover.isEmpty && books[i].downloadable) i,
    ];
    if (indexes.isEmpty) return;
    final detailed = <(int, Book)>[];
    var cursor = 0;
    Future<void> worker() async {
      while (cursor < indexes.length) {
        if (_disposed || !identical(historyPage, page)) return;
        final i = indexes[cursor++];
        try {
          detailed.add((i, await details(books[i])));
        } catch (_) {
          detailed.add((i, books[i]));
        }
      }
    }

    final workerCount = indexes.length < 3 ? indexes.length : 3;
    await Future.wait(List.generate(workerCount, (_) => worker()));
    if (_disposed || !identical(historyPage, page)) return;
    for (final item in detailed) {
      final (i, book) = item;
      if (book.cover.isNotEmpty) {
        books[i] = books[i].withCover(book.cover);
        changedAny = true;
      }
    }
    if (changedAny) {
      historyPage = BookPage(books, page.page, page.totalPages);
      changed();
    }
    if (changedAny) _saveHistoryCache();
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    unawaited(_cleanupUpdateResources());
    api.close();
    tabNotifier.dispose();
    super.dispose();
  }
}
