import 'dart:async';
import 'dart:ui' show FragmentProgram, ImageFilter;

import 'package:flutter/material.dart';

import 'controller.dart';
import 'domain.dart';
import 'eink.dart';
import 'fonts.dart';
import 'native.dart';
import 'patch.dart';
import 'author_page.dart';
import 'tip_page.dart';
import 'reviews_page.dart';
import 'update.dart';
import 'weread/weread_controller.dart';
import 'weread/weread_screens.dart';
import 'webview_page.dart';
import 'widgets.dart';

const String kReadingClubUrl = 'https://qm.qq.com/q/lGu49c8YDY';

/// 搜索范围。
enum SearchScope { all, zlib, weread }

class SearchScreen extends StatefulWidget {
  final ReaderController controller;
  final WereadController weread;
  const SearchScreen({
    super.key,
    required this.controller,
    required this.weread,
  });
  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen>
    with TickerProviderStateMixin {
  final _scroll = ScrollController();
  final Map<String, ScrollController> _sectionScrolls = {};
  late TabController _tab;
  int _sectionCount = 0;
  bool _showActions = false;
  bool _recommendRefreshing = false;

  List<HomeSection> get _sections => widget.controller.sections;

  @override
  void initState() {
    super.initState();
    _sectionCount = _sections.length;
    _tab = TabController(length: _sectionCount, vsync: this)
      ..addListener(_onTabChanged);
    _scroll.addListener(_onScroll);
    widget.controller.addListener(_onSectionsChanged);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onSectionsChanged);
    _tab.removeListener(_onTabChanged);
    _tab.dispose();
    _scroll.removeListener(_onScroll);
    _scroll.dispose();
    for (final controller in _sectionScrolls.values) {
      controller.removeListener(_onScroll);
      controller.dispose();
    }
    super.dispose();
  }

  /// 增删分区后 TabController 的 length 必须重建，否则下标会错位。
  void _onSectionsChanged() {
    final count = _sections.length;
    if (count == _sectionCount || count == 0) return;
    final index = _tab.index.clamp(0, count - 1);
    _tab.removeListener(_onTabChanged);
    _tab.dispose();
    _sectionCount = count;
    _tab = TabController(length: count, vsync: this, initialIndex: index)
      ..addListener(_onTabChanged);
    if (mounted) setState(() {});
  }

  ScrollController _sectionScroll(String id) =>
      _sectionScrolls.putIfAbsent(id, () {
        return ScrollController()..addListener(_onScroll);
      });

  /// 当前页对应的滚动控制器，悬浮按钮跟着当前页走。
  ScrollController? get _activeScroll {
    final index = _tab.index;
    if (index < 0 || index >= _sections.length) return null;
    final spec = _sections[index];
    if (spec.id == 'popular') return _scroll;
    return _sectionScrolls[spec.id];
  }

  void _onTabChanged() {
    if (_tab.indexIsChanging) return;
    final controller = _activeScroll;
    final show =
        controller != null && controller.hasClients && controller.offset > 280;
    if (show != _showActions) setState(() => _showActions = show);
  }

  void _onScroll() {
    final controller = _activeScroll;
    if (controller == null || !controller.hasClients) return;
    final show = controller.offset > 280;
    if (show != _showActions) setState(() => _showActions = show);
  }

  void _toTop() {
    final controller = _activeScroll;
    if (controller == null || !controller.hasClients) return;
    controller.animateTo(
      0,
      duration: const Duration(milliseconds: 320),
      curve: Curves.easeOutCubic,
    );
  }

  /// 热门推荐的刷新：短暂停顿显示转圈，然后换成新顺序并回到顶部。
  Future<void> _refreshRecommendations() async {
    if (_recommendRefreshing) return;
    setState(() => _recommendRefreshing = true);
    await Future<void>.delayed(const Duration(milliseconds: 320));
    if (!mounted) return;
    widget.controller.shuffleRecommendations();
    if (_scroll.hasClients) _scroll.jumpTo(0);
    if (mounted) setState(() => _recommendRefreshing = false);
  }

  Future<void> _openSearch() async {
    final c = widget.controller;
    c.returnToRecommendations();
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => SearchPage(controller: c, weread: widget.weread),
      ),
    );
    c.returnToRecommendations();
  }

  Widget recommendationTile(
    BuildContext context,
    ReaderController controller,
    Book book,
    double width,
  ) {
    final downloaded = controller.isBookDownloaded(book);
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: InkWell(
        onTap: () => showBookDetails(context, controller, book),
        borderRadius: BorderRadius.circular(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Stack(
              children: [
                BookCover(book, width: width, height: width * 1.42),
                if (downloaded)
                  Positioned(
                    top: 4,
                    right: 4,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 5,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: scheme.primaryContainer.withValues(alpha: .94),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        '已下载',
                        style: TextStyle(
                          fontSize: 9,
                          fontWeight: FontWeight.w700,
                          color: scheme.onPrimaryContainer,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              book.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 13,
                height: 1.35,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: widget.controller,
    builder: (context, _) => _buildContent(context),
  );

  Widget _buildContent(BuildContext context) {
    final c = widget.controller;
    return Stack(
      children: [
        Column(
          children: [
            Row(
              children: [
                Expanded(
                  child: GestureDetector(
                    // TabBar 不支持长按拖动，长按标签栏打开管理面板，
                    // 那里可以拖动排序、删除和新增分区。
                    onLongPress: _openManager,
                    child: TabBar(
                      controller: _tab,
                      isScrollable: true,
                      tabAlignment: TabAlignment.start,
                      labelStyle: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                      labelPadding: const EdgeInsets.symmetric(horizontal: 14),
                      tabs: [
                        for (final spec in c.sections)
                          Tab(height: 38, text: spec.title),
                      ],
                    ),
                  ),
                ),
                IconButton(
                  tooltip: '管理分区',
                  icon: const Icon(Icons.add, size: 20),
                  onPressed: _openManager,
                ),
              ],
            ),
            Expanded(
              child: TabBarView(
                controller: _tab,
                children: [
                  for (final spec in c.sections)
                    spec.id == 'popular'
                        ? _recommendationTab(c)
                        : SectionGridTab(
                            spec: spec,
                            controller: c,
                            scrollController: _sectionScroll(spec.id),
                            onSearch: _openSearch,
                          ),
                ],
              ),
            ),
          ],
        ),
        Positioned(
          right: 16,
          bottom: 16,
          child: ScrollQuickActions(
            visible: _showActions,
            tag: 'home',
            onTop: _toTop,
            onSearch: _openSearch,
          ),
        ),
      ],
    );
  }

  Future<void> _openManager() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      // 与列表项同色，拖动让位时不会露出一块灰色空隙。
      backgroundColor: Theme.of(context).colorScheme.surface,
      builder: (_) => SectionManagerSheet(controller: widget.controller),
    );
    if (mounted) setState(() {});
  }

  /// 热门推荐这一页：搜索框 + 瀑布流。
  Widget _recommendationTab(ReaderController c) {
    return NotificationListener<ScrollNotification>(
      onNotification: (notification) {
        if (notification.metrics.axis == Axis.vertical &&
            notification.metrics.extentAfter < 420 &&
            c.recommendationHasMore &&
            !c.recommendationsLoading) {
          unawaited(c.loadRecommendations());
        }
        return false;
      },
      child: RefreshIndicator(
        onRefresh: () async {
          await c.probeRoutes();
          await c.loadRecommendations(refresh: true);
          await c.refreshLoadedSections();
        },
        child: CustomScrollView(
          controller: _scroll,
          slivers: [
            // 搜索框放在滚动内容里，往下滑会跟着滚走，和历史页一致。
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 2),
              sliver: SliverToBoxAdapter(
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    alignment: Alignment.centerLeft,
                  ),
                  icon: const Icon(Icons.search),
                  label: const Text('搜书名、作者或关键词'),
                  onPressed: _openSearch,
                ),
              ),
            ),
            ...[
              if (c.recommendationBooks.isEmpty &&
                  (c.recommendationsLoading ||
                      c.probing ||
                      c.homeBootstrapPending))
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const CircularProgressIndicator(),
                        const SizedBox(height: 14),
                        Text(
                          c.probing ? '正在连接线路…' : '正在加载热门书籍…',
                          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: Theme.of(context).colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                )
              else if (c.recommendationBooks.isEmpty)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: EmptyState(
                    icon: Icons.auto_awesome_outlined,
                    title: c.loggedIn ? '暂时没有推荐书籍' : '暂时没有热门书籍',
                    message: c.loggedIn
                        ? '网络恢复后可以重新加载。'
                        : '网络恢复后可以重新加载，也可以直接搜索或浏览分类。',
                    action: '重新加载',
                    onAction: () => c.loadRecommendations(refresh: true),
                  ),
                )
              else ...[
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(12, 0, 8, 2),
                  sliver: SliverToBoxAdapter(
                    child: Row(
                      children: [
                        const Icon(
                          Icons.bookmark,
                          color: Color(0xffaa4934),
                          size: 18,
                        ),
                        const SizedBox(width: 5),
                        Text(
                          '热门推荐',
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                        const SizedBox(width: 12),
                        const Expanded(child: Divider()),
                        IconButton(
                          tooltip: '刷新',
                          onPressed: _refreshRecommendations,
                          icon: _recommendRefreshing
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(Icons.refresh_rounded),
                        ),
                      ],
                    ),
                  ),
                ),
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(
                    14,
                    0,
                    14,
                    20 +
                        MediaQuery.paddingOf(context).bottom +
                        _floatingNavClearance(c),
                  ),
                  sliver: SliverToBoxAdapter(
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        const gap = 10.0;
                        final columnCount = (constraints.maxWidth / 96)
                            .floor()
                            .clamp(2, 8)
                            .toInt();
                        final coverWidth =
                            (constraints.maxWidth - gap * (columnCount - 1)) /
                            columnCount;
                        return Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: List.generate(columnCount, (column) {
                            return Padding(
                              padding: EdgeInsets.only(
                                right: column == columnCount - 1 ? 0 : gap,
                              ),
                              child: SizedBox(
                                width: coverWidth,
                                child: Column(
                                  children: [
                                    for (
                                      var i = column;
                                      i < c.recommendationBooks.length;
                                      i += columnCount
                                    )
                                      recommendationTile(
                                        context,
                                        c,
                                        c.recommendationBooks[i],
                                        coverWidth,
                                      ),
                                  ],
                                ),
                              ),
                            );
                          }),
                        );
                      },
                    ),
                  ),
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }
}

double _floatingNavClearance(ReaderController c) =>
    !einkMode &&
        (c.themeStyle == 'glass' ||
            c.themeStyle == 'qq' ||
            c.themeStyle == 'cute')
    ? 76.0
    : 0.0;

class SearchPage extends StatefulWidget {
  final ReaderController controller;
  final WereadController weread;
  const SearchPage({super.key, required this.controller, required this.weread});
  @override
  State<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends State<SearchPage> {
  final input = TextEditingController();
  final focus = FocusNode();
  final _scroll = ScrollController();
  bool _showActions = false;
  int _tab = 0; // 0: 搜索结果, 1: 下载任务
  SearchScope scope = SearchScope.all;
  WereadController get weread => widget.weread;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
  }

  @override
  void dispose() {
    input.dispose();
    focus.dispose();
    _scroll.removeListener(_onScroll);
    _scroll.dispose();
    super.dispose();
  }

  void _onScroll() {
    final show = _scroll.hasClients && _scroll.offset > 280;
    if (show != _showActions) setState(() => _showActions = show);
  }

  void _toTop() {
    if (!_scroll.hasClients) return;
    _scroll.animateTo(
      0,
      duration: const Duration(milliseconds: 320),
      curve: Curves.easeOutCubic,
    );
  }

  void _selectTab(int index) {
    if (index == 1) focus.unfocus();
    if (_tab == index) return;
    setState(() => _tab = index);
  }

  /// 按选中的来源发起搜索。选「全部」时两个源并行，互不阻塞。
  Future<void> submit() async {
    focus.unfocus();
    if (_tab != 0) setState(() => _tab = 0);
    final text = input.text.trim();
    if (text.isEmpty) return;
    final wereadSearchEnabled = widget.controller.effectiveShowWereadSearch;
    final effectiveScope = wereadSearchEnabled ? scope : SearchScope.zlib;
    if (effectiveScope == SearchScope.weread && !weread.connected) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('微信读书还没有登录，暂时不可用。请先到「微信读书」页扫码连接。')),
      );
      return;
    }
    final tasks = <Future<void>>[];
    if (effectiveScope != SearchScope.weread) {
      tasks.add(widget.controller.search(text));
    }
    // 「全部」但微信读书未连接时静默跳过，顶部已有说明，不再报错。
    if (effectiveScope != SearchScope.zlib && weread.connected) {
      tasks.add(weread.search(text));
    }
    _toTop();
    await Future.wait(tasks);
  }

  /// 搜索来源选择栏。微信读书未连接时给出明确提示，不让人白点。
  Widget _scopeBar() {
    final wereadSearchEnabled = widget.controller.effectiveShowWereadSearch;
    final effectiveScope = wereadSearchEnabled ? scope : SearchScope.zlib;
    final connected = weread.connected;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (wereadSearchEnabled)
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 8, 14, 0),
            child: Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                ChoiceChip(
                  label: const Text('全部'),
                  selected: scope == SearchScope.all,
                  onSelected: (_) => setState(() => scope = SearchScope.all),
                ),
                ChoiceChip(
                  label: const Text('xlib'),
                  selected: scope == SearchScope.zlib,
                  onSelected: (_) => setState(() => scope = SearchScope.zlib),
                ),
                ChoiceChip(
                  label: Text(connected ? '微信读书' : '微信读书 · 未登录'),
                  selected: scope == SearchScope.weread,
                  onSelected: (_) {
                    if (!connected) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text('微信读书还没有登录，暂时不可用。请先到「微信读书」页扫码连接。'),
                        ),
                      );
                      return;
                    }
                    setState(() => scope = SearchScope.weread);
                  },
                ),
              ],
            ),
          ),
        if (effectiveScope != SearchScope.weread)
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 8, 14, 4),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  FilterChip(
                    label: const Text('仅中文'),
                    selected: widget.controller.language == 'chinese',
                    onSelected: (on) {
                      setState(() {
                        widget.controller.language = on ? 'chinese' : '';
                      });
                      if (input.text.trim().isNotEmpty) submit();
                    },
                  ),
                  const SizedBox(width: 6),
                  for (final fmt in const ['epub', 'pdf', 'mobi']) ...[
                    ChoiceChip(
                      label: Text(fmt.toUpperCase()),
                      selected: widget.controller.format == fmt,
                      onSelected: (on) {
                        setState(() {
                          widget.controller.format = on ? fmt : '';
                        });
                        if (input.text.trim().isNotEmpty) submit();
                      },
                    ),
                    const SizedBox(width: 6),
                  ],
                  PopupMenuButton<String>(
                    tooltip: '更多格式',
                    onSelected: (val) {
                      setState(() => widget.controller.format = val);
                      if (input.text.trim().isNotEmpty) submit();
                    },
                    itemBuilder: (_) => const [
                      PopupMenuItem(value: '', child: Text('全部格式')),
                      PopupMenuItem(value: 'epub', child: Text('EPUB')),
                      PopupMenuItem(value: 'pdf', child: Text('PDF')),
                      PopupMenuItem(value: 'mobi', child: Text('MOBI')),
                      PopupMenuItem(value: 'azw3', child: Text('AZW3')),
                      PopupMenuItem(value: 'txt', child: Text('TXT')),
                      PopupMenuItem(value: 'fb2', child: Text('FB2')),
                      PopupMenuItem(value: 'djvu', child: Text('DJVU')),
                    ],
                    child: Chip(
                      avatar: const Icon(Icons.filter_alt_outlined, size: 16),
                      label: Text(
                        const {'', 'epub', 'pdf', 'mobi'}
                                .contains(widget.controller.format)
                            ? '更多格式'
                            : widget.controller.format.toUpperCase(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  PopupMenuButton<int?>(
                    tooltip: '按出版年份筛选',
                    onSelected: (years) {
                      setState(() {
                        if (years == null || years <= 0) {
                          widget.controller.searchYearFrom = null;
                          widget.controller.searchYearTo = null;
                        } else {
                          widget.controller.searchYearFrom =
                              DateTime.now().year - years + 1;
                          widget.controller.searchYearTo = null;
                        }
                      });
                      if (input.text.trim().isNotEmpty) submit();
                    },
                    itemBuilder: (_) => const [
                      PopupMenuItem(value: 0, child: Text('全部年份')),
                      PopupMenuItem(value: 3, child: Text('近 3 年')),
                      PopupMenuItem(value: 5, child: Text('近 5 年')),
                      PopupMenuItem(value: 10, child: Text('近 10 年')),
                    ],
                    child: Chip(
                      avatar: const Icon(Icons.calendar_today_outlined, size: 15),
                      label: Text(
                        widget.controller.searchYearFrom == null
                            ? '年份'
                            : '${widget.controller.searchYearFrom}+',
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  PopupMenuButton<String>(
                    tooltip: '排序方式',
                    onSelected: (order) {
                      setState(() => widget.controller.searchOrder = order);
                      if (input.text.trim().isNotEmpty) submit();
                    },
                    itemBuilder: (_) => const [
                      PopupMenuItem(value: '', child: Text('默认相关性')),
                      PopupMenuItem(value: 'popular', child: Text('最热门')),
                      PopupMenuItem(value: 'year', child: Text('最新出版')),
                      PopupMenuItem(value: 'date', child: Text('最新入库')),
                      PopupMenuItem(value: 'title', child: Text('按书名排序')),
                    ],
                    child: Chip(
                      avatar: const Icon(Icons.sort_rounded, size: 16),
                      label: Text(
                        switch (widget.controller.searchOrder) {
                          'popular' => '最热门',
                          'year' => '最新出版',
                          'date' => '最新入库',
                          'title' => '按书名',
                          _ => '排序',
                        },
                      ),
                    ),
                  ),
                  if (widget.controller.hasActiveSearchFilters) ...[
                    const SizedBox(width: 6),
                    ActionChip(
                      avatar: const Icon(Icons.restart_alt_rounded, size: 16),
                      label: const Text('重置'),
                      onPressed: () {
                        setState(() => widget.controller.resetSearchFilters());
                        if (input.text.trim().isNotEmpty) submit();
                      },
                    ),
                  ],
                ],
              ),
            ),
          ),
        if (wereadSearchEnabled && effectiveScope != SearchScope.zlib && !connected)
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 4, 6, 0),
            child: Row(
              children: [
                Icon(
                  Icons.info_outline,
                  size: 15,
                  color: colors.onSurfaceVariant,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    '微信读书未登录，本次只在 xlib 中搜索',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ),
                TextButton(onPressed: _goWeread, child: const Text('去连接')),
              ],
            ),
          ),
      ],
    );
  }

  void _goWeread() {
    if (widget.controller.effectiveShowWereadTab) {
      Navigator.of(context).pop();
      widget.controller.setTab(3);
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => Scaffold(
          appBar: AppBar(title: const Text('微信读书')),
          body: SafeArea(
            top: false,
            child: WereadScreen(controller: weread),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    return AnimatedBuilder(
      animation: Listenable.merge([c, weread]),
      builder: (context, _) {
        final wereadSearchEnabled = c.effectiveShowWereadSearch;
        final effectiveScope = wereadSearchEnabled ? scope : SearchScope.zlib;
        final keyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 0;
        final activeDownloads =
            c.downloads.where((d) => d.active).length +
            c.resolvingDownloads.length;
        final colors = Theme.of(context).colorScheme;
        final searchResultsView = Stack(
          children: [
            CustomScrollView(
              controller: _scroll,
              slivers: [
                SliverToBoxAdapter(child: _scopeBar()),
                if (c.recent.isNotEmpty && c.searchPage == null)
                  SliverPadding(
                    padding: const EdgeInsets.all(14),
                    sliver: SliverToBoxAdapter(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              const Expanded(child: Text('搜索历史')),
                              TextButton(
                                onPressed: c.clearRecent,
                                child: const Text('清空'),
                              ),
                            ],
                          ),
                          Wrap(
                            spacing: 8,
                            children: [
                              for (final q in c.recent)
                                InputChip(
                                  label: Text(q),
                                  deleteButtonTooltipMessage: '删除搜索记录',
                                  onDeleted: () => c.removeRecent(q),
                                  onPressed: () {
                                    input.text = q;
                                    submit();
                                  },
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                if (effectiveScope != SearchScope.weread && c.searching)
                  const SliverToBoxAdapter(child: LinearProgressIndicator()),
                if (effectiveScope != SearchScope.weread &&
                    c.searchError.isNotEmpty)
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
                    sliver: SliverToBoxAdapter(
                      child: ErrorPanel(
                        message: c.searchError,
                        onRetry: () => c.search(input.text),
                      ),
                    ),
                  ),
                if (effectiveScope != SearchScope.weread &&
                    c.searchPage != null) ...[
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(14, 6, 10, 0),
                    sliver: SliverToBoxAdapter(
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              '搜索结果',
                              style: Theme.of(context).textTheme.titleLarge,
                            ),
                          ),
                          Text(
                            '${c.searchPage!.books.length} 本',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (c.searchPage!.books.isEmpty)
                    const SliverFillRemaining(
                      hasScrollBody: false,
                      child: EmptyState(
                        icon: Icons.search_off_rounded,
                        title: '没有找到相关图书',
                        message: '换个关键词再试试。',
                      ),
                    ),
                  SliverPadding(
                    padding: EdgeInsets.fromLTRB(
                      16,
                      0,
                      16,
                      c.searchPage!.totalPages > c.searchPage!.page
                          ? 16
                          : 28 + MediaQuery.paddingOf(context).bottom,
                    ),
                    sliver: SliverList.separated(
                      itemCount: c.searchPage!.books.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 10),
                      itemBuilder: (context, index) {
                        final book = c.searchPage!.books[index];
                        return BookTile(
                          book,
                          downloaded: c.isBookDownloaded(book),
                          onTap: () => showBookDetails(context, c, book),
                          trailing: BookAction(book: book, controller: c),
                        );
                      },
                    ),
                  ),
                  if (c.searchPage!.totalPages > c.searchPage!.page)
                    SliverPadding(
                      padding: EdgeInsets.only(
                        bottom: 28 + MediaQuery.paddingOf(context).bottom,
                      ),
                      sliver: SliverToBoxAdapter(
                        child: Center(
                          child: OutlinedButton.icon(
                            onPressed: c.searching
                                ? null
                                : () => c.search(
                                    c.query,
                                    page: c.searchPage!.page + 1,
                                  ),
                            icon: const Icon(Icons.arrow_downward_rounded),
                            label: Text('加载第 ${c.searchPage!.page + 1} 页'),
                          ),
                        ),
                      ),
                    ),
                ],
                if (wereadSearchEnabled &&
                    effectiveScope != SearchScope.zlib &&
                    (weread.searchBooks.isNotEmpty ||
                        weread.searching ||
                        weread.searchError.isNotEmpty)) ...[
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(14, 20, 10, 0),
                    sliver: SliverToBoxAdapter(
                      child: Row(
                        children: [
                          const Icon(
                            Icons.auto_stories_outlined,
                            size: 17,
                            color: Color(0xff2f7d4f),
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              '微信读书',
                              style: Theme.of(context).textTheme.titleLarge,
                            ),
                          ),
                          if (weread.searching)
                            const Padding(
                              padding: EdgeInsets.only(right: 6),
                              child: SizedBox(
                                width: 14,
                                height: 14,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              ),
                            )
                          else
                            Text(
                              '${weread.searchBooks.length} 本',
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                        ],
                      ),
                    ),
                  ),
                  if (weread.searchError.isNotEmpty)
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
                      sliver: SliverToBoxAdapter(
                        child: ErrorPanel(
                          message: weread.searchError,
                          onRetry: () => weread.search(input.text),
                        ),
                      ),
                    )
                  else
                    SliverPadding(
                      padding: EdgeInsets.fromLTRB(
                        12,
                        0,
                        12,
                        28 + MediaQuery.paddingOf(context).bottom,
                      ),
                      sliver: SliverList.separated(
                        itemCount:
                            weread.searchBooks.length +
                            (weread.searchHasMore ? 1 : 0),
                        separatorBuilder: (_, _) => const SizedBox(height: 2),
                        itemBuilder: (context, index) {
                          if (index >= weread.searchBooks.length) {
                            return Padding(
                              padding: const EdgeInsets.symmetric(
                                vertical: 16,
                              ),
                              child: Center(
                                child: OutlinedButton.icon(
                                  onPressed: weread.loadMoreSearch,
                                  icon: const Icon(
                                    Icons.arrow_downward_rounded,
                                    size: 18,
                                  ),
                                  label: const Text('加载更多'),
                                ),
                              ),
                            );
                          }
                          final book = weread.searchBooks[index];
                          return WereadResultTile(
                            book: book,
                            onTap: () => openWereadBook(
                              context,
                              weread,
                              book.bookInfo.bookId,
                              initial: book.bookInfo,
                            ),
                          );
                        },
                      ),
                    ),
                ],
              ],
            ),
            DownloadEdgeHandle(controller: c),
            Positioned(
              right: 16,
              bottom: 16,
              child: ScrollQuickActions(
                visible: _showActions,
                tag: 'search',
                onTop: _toTop,
              ),
            ),
          ],
        );

        return PopScope(
          canPop: _tab == 0,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop && _tab != 0) _selectTab(0);
          },
          child: Scaffold(
            appBar: AppBar(
              titleSpacing: 0,
              title: TextField(
                controller: input,
                focusNode: focus,
                autofocus: true,
                textInputAction: TextInputAction.search,
                onTap: () {
                  if (_tab != 0) _selectTab(0);
                },
                onSubmitted: (_) => submit(),
                decoration: const InputDecoration(
                  hintText: '搜书名、作者或关键词',
                  isDense: true,
                ),
              ),
              actions: [
                IconButton(
                  tooltip: '搜索',
                  icon: const Icon(Icons.search),
                  onPressed: submit,
                ),
              ],
            ),
            body: SafeArea(
              top: false,
              bottom: keyboardOpen,
              child: IndexedStack(
                index: _tab,
                children: [
                  searchResultsView,
                  DownloadsScreen(
                    controller: c,
                    onGoFindBooks: () {
                      _selectTab(0);
                      focus.requestFocus();
                    },
                  ),
                ],
              ),
            ),
            bottomNavigationBar: keyboardOpen
                ? null
                : Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (_tab == 0)
                        MediaQuery.removePadding(
                          context: context,
                          removeBottom: true,
                          child: DownloadProgressBar(
                            controller: c,
                            onView: () => _selectTab(1),
                          ),
                        ),
                      NavigationBar(
                        height: 52,
                        backgroundColor: colors.surface,
                        indicatorColor: colors.primary.withValues(alpha: .12),
                        labelBehavior:
                            NavigationDestinationLabelBehavior.alwaysShow,
                        selectedIndex: _tab,
                        onDestinationSelected: _selectTab,
                        destinations: [
                          const NavigationDestination(
                            icon: Icon(Icons.search_outlined),
                            selectedIcon: Icon(Icons.search_rounded),
                            label: '搜索结果',
                          ),
                          NavigationDestination(
                            icon: Badge.count(
                              count: activeDownloads,
                              isLabelVisible: activeDownloads > 0,
                              child: const Icon(Icons.download_outlined),
                            ),
                            selectedIcon: Badge.count(
                              count: activeDownloads,
                              isLabelVisible: activeDownloads > 0,
                              child: const Icon(Icons.download_rounded),
                            ),
                            label: '下载任务',
                          ),
                        ],
                      ),
                    ],
                  ),
          ),
        );
      },
    );
  }
}

Future<bool> requestBookDownload(
  BuildContext context,
  ReaderController c,
  Book book, {
  bool refreshLink = false,
}) => c.startDownload(
  book,
  refreshLink: refreshLink,
  onExistingFile: (file) async {
    if (!context.mounted) return;
    final result = await showDialog<String>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('这本书已下载'),
        content: Text(file.fileName),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(d),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(d, 'open'),
            child: const Text('打开已有文件'),
          ),
        ],
      ),
    );
    if (result == 'open') await c.native.openFile(file);
  },
);

class BookAction extends StatelessWidget {
  final Book book;
  final ReaderController controller;
  const BookAction({super.key, required this.book, required this.controller});
  @override
  Widget build(BuildContext context) {
    final existing = controller.completedDownloadFor(book);
    final busy =
        controller.resolvingDownloads.contains(book.id) ||
        controller.downloads.any((d) => d.active && d.book.id == book.id);
    if (existing != null && !busy) {
      return IconButton(
        tooltip: '已下载 · 直接打开',
        onPressed: () => guarded(context, () async {
          if (await controller.native.fileAvailable(existing.uri)) {
            await controller.native.openFile(existing);
          } else {
            if (!context.mounted) return;
            await requestBookDownload(context, controller, book);
          }
        }),
        icon: Icon(
          Icons.file_open_outlined,
          color: Theme.of(context).colorScheme.primary,
        ),
      );
    }
    return IconButton(
      tooltip: busy ? '下载中' : '下载',
      onPressed: busy
          ? null
          : () => guarded(context, () async {
              await requestBookDownload(context, controller, book);
            }),
      icon: Icon(
        busy ? Icons.downloading_rounded : Icons.download_for_offline_outlined,
      ),
    );
  }
}

/// 点击展开下载进度，长按可在内容区拖动。
///
/// 收起后只显示一个带进度环的小按钮：下载中是进度环，完成后变成对勾。
class DownloadEdgeHandle extends StatefulWidget {
  const DownloadEdgeHandle({super.key, required this.controller});
  final ReaderController controller;
  @override
  State<DownloadEdgeHandle> createState() => _DownloadEdgeHandleState();
}

class _DownloadEdgeHandleState extends State<DownloadEdgeHandle> {
  static const double _size = 48;
  Alignment? _dragAlignment;
  Offset _dragDelta = Offset.zero;
  final GlobalKey _lensKey = GlobalKey();
  Offset? _lensCenterPx;

  @override
  void initState() {
    super.initState();
    // 预加载折射 shader，加载完成后重建启用连续透镜。
    if (!_lensProgramTried) {
      unawaited(
        _ensureLensProgram().then((_) {
          if (mounted) setState(() {});
        }),
      );
    }
  }

  void _updateLensCenter() {
    final ctx = _lensKey.currentContext;
    if (ctx == null || !mounted) return;
    final box = ctx.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return;
    final dpr = MediaQuery.devicePixelRatioOf(ctx);
    final center = (box.localToGlobal(box.size.center(Offset.zero))) * dpr;
    if (center != _lensCenterPx) {
      setState(() => _lensCenterPx = center);
    }
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: widget.controller,
    builder: (context, _) => _buildContent(context),
  );

  Widget _buildContent(BuildContext context) {
    final c = widget.controller;
    if (!c.downloadBarHidden ||
        (c.downloads.isEmpty && c.resolvingDownloads.isEmpty)) {
      return const SizedBox.shrink();
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => _updateLensCenter());
    final active = c.downloads.where((d) => d.active).toList();
    final item = active.isNotEmpty ? active.first : c.downloads.firstOrNull;
    final resolving = c.resolvingDownloads.isNotEmpty;
    final progress = resolving ? null : item?.progress;
    final done = item != null && item.complete && active.isEmpty && !resolving;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    // 液态玻璃主题下悬浮窗做成透明玻璃，不遮挡下方文字。
    final glass = c.themeStyle == 'glass' && !einkMode;
    final radius = BorderRadius.circular(16);

    final icon = AnimatedSwitcher(
      duration: einkMode ? Duration.zero : const Duration(milliseconds: 220),
      transitionBuilder: (child, anim) => ScaleTransition(
        scale: anim,
        child: FadeTransition(opacity: anim, child: child),
      ),
      child: done
          ? Icon(
              Icons.check_rounded,
              key: const ValueKey('done'),
              size: 22,
              color: colors.primary,
            )
          : SizedBox(
              key: const ValueKey('progress'),
              width: 30,
              height: 30,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  CircularProgressIndicator(
                    value: progress,
                    strokeWidth: 3,
                    backgroundColor: colors.primary.withValues(alpha: .16),
                    color: colors.primary,
                  ),
                  Icon(Icons.download_rounded, size: 15, color: colors.primary),
                ],
              ),
            ),
    );

    Widget handle;
    if (glass) {
      // 液态玻璃主题：透明磨砂玻璃球，背景透过玻璃轻微模糊，对勾融入玻璃。
      final dark = theme.brightness == Brightness.dark;
      handle = GestureDetector(
        onTap: () => c.setDownloadBarHidden(false),
        child: SizedBox(
          key: _lensKey,
          width: _size,
          height: _size,
          child: Stack(
            alignment: Alignment.center,
            children: [
              // 透明玻璃透镜：中心原样、边缘向内折射（shader 连续无接缝）。
              ClipOval(
                child: BackdropFilter(
                  filter: _lensFilter(
                    _lensCenterPx,
                    _size * MediaQuery.devicePixelRatioOf(context) / 2,
                  ),
                  child: SizedBox(
                    width: _size,
                    height: _size,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: colors.surface.withValues(alpha: .05),
                        border: Border.all(
                          color: Colors.white.withValues(
                            alpha: dark ? .18 : .35,
                          ),
                          width: 1,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              // 顶部柔和反光，暗示玻璃曲面。
              Positioned(
                top: _size * .11,
                child: Container(
                  width: _size * .52,
                  height: _size * .15,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(20),
                    color: Colors.white.withValues(alpha: dark ? .12 : .22),
                  ),
                ),
              ),
              // 对勾/进度图标半透明融入玻璃。
              Center(
                child: Opacity(
                  opacity: .9,
                  child: AnimatedScale(
                    scale: _dragAlignment != null ? 1.10 : 1.0,
                    duration: const Duration(milliseconds: 140),
                    child: icon,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    } else {
      handle = Material(
        color: colors.surface,
        elevation: 5,
        shadowColor: Colors.black.withValues(alpha: .22),
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: BorderSide(color: colors.outlineVariant.withValues(alpha: .45)),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => c.setDownloadBarHidden(false),
          child: SizedBox(
            width: _size,
            height: _size,
            child: Center(
              child: AnimatedScale(
                scale: _dragAlignment != null ? 1.10 : 1.0,
                duration: const Duration(milliseconds: 140),
                child: icon,
              ),
            ),
          ),
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final alignment = _dragAlignment ?? c.downloadHandleAlignment;
        double move(double start, double delta, double extent) =>
            extent <= _size
            ? start
            : (start + 2 * delta / (extent - _size))
                  .clamp(-1.0, 1.0)
                  .toDouble();
        return Align(
          alignment: alignment,
          child: GestureDetector(
            // 长按或直接拖动都能移动（青音手感：按住后拖动）。
            onLongPressStart: (_) {
              _dragDelta = Offset.zero;
              setState(() => _dragAlignment = c.downloadHandleAlignment);
            },
            onLongPressMoveUpdate: (details) {
              final start = c.downloadHandleAlignment;
              final delta = details.offsetFromOrigin;
              setState(
                () => _dragAlignment = Alignment(
                  move(start.x, delta.dx, constraints.maxWidth),
                  move(start.y, delta.dy, constraints.maxHeight),
                ),
              );
            },
            onLongPressEnd: (_) {
              final position = _dragAlignment;
              setState(() => _dragAlignment = null);
              if (position != null)
                unawaited(c.setDownloadHandleAlignment(position));
            },
            onLongPressCancel: () {
              if (_dragAlignment != null) setState(() => _dragAlignment = null);
            },
            onPanStart: (_) {
              _dragDelta = Offset.zero;
              setState(() => _dragAlignment = c.downloadHandleAlignment);
            },
            onPanUpdate: (details) {
              _dragDelta += details.delta;
              final start = c.downloadHandleAlignment;
              final delta = _dragDelta;
              setState(
                () => _dragAlignment = Alignment(
                  move(start.x, delta.dx, constraints.maxWidth),
                  move(start.y, delta.dy, constraints.maxHeight),
                ),
              );
            },
            onPanEnd: (_) {
              final position = _dragAlignment;
              setState(() => _dragAlignment = null);
              if (position != null)
                unawaited(c.setDownloadHandleAlignment(position));
            },
            onPanCancel: () {
              if (_dragAlignment != null) setState(() => _dragAlignment = null);
            },
            child: Tooltip(
              message: '展开下载进度',
              triggerMode: TooltipTriggerMode.manual,
              child: handle,
            ),
          ),
        );
      },
    );
  }
}

class DownloadProgressBar extends StatelessWidget {
  final ReaderController controller;
  final VoidCallback? onView;
  const DownloadProgressBar({
    super.key,
    required this.controller,
    this.onView,
  });
  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: controller,
    builder: (context, _) => _buildContent(context),
  );

  Widget _buildContent(BuildContext context) {
    final c = controller;
    if (c.downloadBarHidden) return const SizedBox.shrink();
    final active = c.downloads.where((d) => d.active).toList();
    final item = active.isNotEmpty ? active.first : c.downloads.firstOrNull;
    final resolving = c.resolvingDownloads.isNotEmpty;
    if (item == null && !resolving) return const SizedBox.shrink();
    final status = resolving
        ? '正在获取下载链接…'
        : item!.active
        ? '${active.length} 个下载中 · ${item.progress == null ? '接收中' : '${(item.progress! * 100).toStringAsFixed(0)}%'}'
        : item.complete
        ? '下载完成'
        : item.status == 'paused'
        ? '下载已暂停'
        : '下载未完成';
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final glass = c.themeStyle == 'glass' && !einkMode;

    final content = Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
      child: Row(
        children: [
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  resolving ? status : item!.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                if (!resolving) Text(status, style: theme.textTheme.bodySmall),
                const SizedBox(height: 6),
                LinearProgressIndicator(
                  value: resolving ? null : item!.progress,
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: '收起到屏幕边缘',
            icon: const Icon(Icons.visibility_off_outlined),
            onPressed: () => c.setDownloadBarHidden(true),
          ),
          TextButton(
            onPressed:
                onView ??
                () => showModalBottomSheet<void>(
                  context: context,
                  isScrollControlled: true,
                  useSafeArea: true,
                  builder: (_) => FractionallySizedBox(
                    heightFactor: .92,
                    child: DownloadsScreen(controller: c),
                  ),
                ),
            child: const Text('查看'),
          ),
        ],
      ),
    );

    if (glass) {
      // 液态玻璃主题：下载条做成一枚悬浮的透明玻璃胶囊，并避让底部系统导航栏。
      return SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(22),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: dark ? .30 : .10),
                  blurRadius: 20,
                  offset: const Offset(0, 6),
                ),
              ],
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(22),
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(22),
                    color: colors.surface.withValues(alpha: .12),
                    border: Border.all(
                      color: Colors.white.withValues(alpha: dark ? .20 : .45),
                    ),
                  ),
                  child: content,
                ),
              ),
            ),
          ),
        ),
      );
    }
    return SafeArea(top: false, child: Material(elevation: 8, child: content));
  }
}

enum _DownloadFilter { all, active, completed }

class DownloadsScreen extends StatefulWidget {
  final ReaderController controller;
  final VoidCallback? onGoFindBooks;
  const DownloadsScreen({
    super.key,
    required this.controller,
    this.onGoFindBooks,
  });
  @override
  State<DownloadsScreen> createState() => _DownloadsScreenState();
}

class _DownloadsScreenState extends State<DownloadsScreen> {
  _DownloadFilter _filter = _DownloadFilter.all;

  List<DownloadRecord> _filtered(List<DownloadRecord> items) => switch (_filter) {
    _DownloadFilter.all => items,
    _DownloadFilter.active => items.where((d) => !d.complete).toList(),
    _DownloadFilter.completed => items.where((d) => d.complete).toList(),
  };

  Future<void> _confirmClearCompleted(BuildContext context) async {
    final completedCount = widget.controller.downloads
        .where((d) => d.complete)
        .length;
    if (completedCount == 0) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        title: Text('清空 $completedCount 条已完成记录？'),
        content: const Text('仅清理下载任务列表中的记录，不会删除已保存到手机的电子书文件。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogCtx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogCtx, true),
            child: const Text('清空记录'),
          ),
        ],
      ),
    );
    if (ok == true && context.mounted) {
      await guarded(context, () async {
        final cleared = await widget.controller.clearCompletedDownloads();
        if (cleared > 0) widget.controller.say('已清空 $cleared 条已完成记录');
      });
    }
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: widget.controller,
    builder: (context, _) {
      final controller = widget.controller;
      final selecting = controller.selectingDownloads;
      final all = controller.downloads;
      final activeCount = all.where((d) => !d.complete).length;
      final completedCount = all.length - activeCount;
      final visible = _filtered(all);
      final list = all.isEmpty
          ? ListView(
              children: [
                const SizedBox(height: 80),
                EmptyState(
                  icon: Icons.download_outlined,
                  title: '还没有下载',
                  message: '搜索图书后点击下载，文件会保存到你设置的目录。',
                  action: '去找书',
                  onAction: widget.onGoFindBooks ?? () => controller.setTab(0),
                ),
              ],
            )
          : visible.isEmpty
          ? ListView(
              children: [
                const SizedBox(height: 80),
                EmptyState(
                  icon: Icons.filter_list_off_rounded,
                  title: _filter == _DownloadFilter.active
                      ? '暂无进行中的任务'
                      : '暂无已完成记录',
                  message: '切换上方筛选标签即可查看全部下载任务。',
                ),
              ],
            )
          : ListView.separated(
              padding: EdgeInsets.fromLTRB(
                12,
                8,
                12,
                20 + MediaQuery.paddingOf(context).bottom,
              ),
              itemCount: visible.length,
              separatorBuilder: (_, __) => const SizedBox(height: 6),
              itemBuilder: (context, index) {
                final item = visible[index];
                return DownloadTile(
                  item: item,
                  controller: controller,
                  selected: controller.selectedDownloadIds.contains(item.id),
                  onTap: controller.selectingDownloads
                      ? () => controller.toggleDownloadSelection(item.id)
                      : null,
                  onLongPress: () =>
                      controller.toggleDownloadSelection(item.id),
                );
              },
            );
      return Column(
        children: [
          if (selecting)
            Material(
              color: Theme.of(context).colorScheme.surfaceContainerHighest,
              child: SizedBox(
                height: 46,
                child: Row(
                  children: [
                    IconButton(
                      onPressed: controller.clearDownloadSelection,
                      icon: const Icon(Icons.close_rounded),
                    ),
                    Text('已选 ${controller.selectedDownloadIds.length} 项'),
                    const Spacer(),
                    TextButton(
                      onPressed: controller.selectAllDownloads,
                      child: const Text('全选'),
                    ),
                    IconButton(
                      tooltip: '删除所选',
                      onPressed: () =>
                          confirmDeleteDownloads(context, controller),
                      icon: const Icon(Icons.delete_outline_rounded),
                    ),
                  ],
                ),
              ),
            )
          else if (all.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 8, 4),
              child: Row(
                children: [
                  Expanded(
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          ChoiceChip(
                            label: Text('全部 (${all.length})'),
                            selected: _filter == _DownloadFilter.all,
                            onSelected: (_) =>
                                setState(() => _filter = _DownloadFilter.all),
                          ),
                          const SizedBox(width: 6),
                          ChoiceChip(
                            label: Text('进行中 ($activeCount)'),
                            selected: _filter == _DownloadFilter.active,
                            onSelected: (_) => setState(
                              () => _filter = _DownloadFilter.active,
                            ),
                          ),
                          const SizedBox(width: 6),
                          ChoiceChip(
                            label: Text('已完成 ($completedCount)'),
                            selected: _filter == _DownloadFilter.completed,
                            onSelected: (_) => setState(
                              () => _filter = _DownloadFilter.completed,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (completedCount > 0)
                    TextButton.icon(
                      onPressed: () => _confirmClearCompleted(context),
                      icon: const Icon(Icons.cleaning_services_outlined, size: 16),
                      label: const Text('清空已完成'),
                    ),
                ],
              ),
            ),
          Expanded(
            child: RefreshIndicator(
              onRefresh: controller.refreshDownloads,
              child: list,
            ),
          ),
        ],
      );
    },
  );
}

Future<void> confirmDeleteDownloads(
  BuildContext context,
  ReaderController c,
) async {
  var deleteFiles = false;
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => StatefulBuilder(
      builder: (context, setState) => AlertDialog(
        title: Text('删除 ${c.selectedDownloadIds.length} 条记录？'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('默认只删除应用中的下载记录。'),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              value: deleteFiles,
              onChanged: (value) =>
                  setState(() => deleteFiles = value ?? false),
              title: const Text('同时删除本地文件'),
              subtitle: const Text('勾选后无法恢复已下载的文件'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('删除'),
          ),
        ],
      ),
    ),
  );
  if (confirmed == true && context.mounted) {
    await guarded(
      context,
      () => c.deleteSelectedDownloads(deleteFiles: deleteFiles),
    );
  }
}

/// 云端账户下载记录，作为独立主页面展示。
class HistoryScreen extends StatefulWidget {
  final ReaderController controller;
  const HistoryScreen({super.key, required this.controller});

  @override
  State<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends State<HistoryScreen> {
  final _scroll = ScrollController();
  final Set<String> _selected = {};
  bool _showActions = false;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
  }

  @override
  void dispose() {
    _scroll.removeListener(_onScroll);
    _scroll.dispose();
    super.dispose();
  }

  void _onScroll() {
    final show = _scroll.hasClients && _scroll.offset > 280;
    if (show != _showActions) setState(() => _showActions = show);
  }

  void _toTop() {
    if (!_scroll.hasClients) return;
    _scroll.animateTo(
      0,
      duration: const Duration(milliseconds: 320),
      curve: Curves.easeOutCubic,
    );
  }

  Future<void> _openSearch() => Navigator.of(context).push<void>(
    MaterialPageRoute(
      builder: (_) => HistorySearchPage(controller: widget.controller),
    ),
  );

  /// 批量删除选中的历史记录：可选只删本地，或同时删云端。
  Future<void> _deleteSelected(ReaderController c) async {
    final books = (c.visibleHistoryPage?.books ?? const <Book>[])
        .where((b) => _selected.contains(b.ref))
        .toList();
    if (books.isEmpty) return;
    final choice = await showDialog<String>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text('删除 ${books.length} 条历史记录？'),
        content: const Text(
          '本地删除：只在本机隐藏，账户里的下载历史仍保留。\n'
          '云端删除：同时从账户的下载历史中移除（已下载的文件不受影响）。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(d),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(d, 'local'),
            child: const Text('本地删除'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(d, 'cloud'),
            child: const Text('云端删除'),
          ),
        ],
      ),
    );
    if (choice == null || !mounted) return;
    await guarded(
      context,
      () => c.deleteHistoryBatch(books, cloud: choice == 'cloud'),
    );
    if (mounted) setState(() => _selected.clear());
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: widget.controller,
    builder: (context, _) => _buildContent(context),
  );

  Widget _buildContent(BuildContext context) {
    final c = widget.controller;
    if (!c.loggedIn) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(14, 14, 14, 20),
        children: [
          EmptyState(
            icon: Icons.lock_outline_rounded,
            title: '请先登录',
            message: '登录后即可同步并查看历史记录。',
            action: '去登录',
            onAction: () => showLogin(context, c),
          ),
        ],
      );
    }
    final page = c.visibleHistoryPage;
    if (page != null &&
        page.page < page.totalPages &&
        !c.historyLoading &&
        !c.historyLoadingAll) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_scroll.hasClients) return;
        final current = c.historyPage;
        if (current != null &&
            current.page < current.totalPages &&
            !c.historyLoading &&
            _scroll.position.maxScrollExtent <= 0) {
          unawaited(c.loadHistory(page: current.page + 1));
        }
      });
    }
    return Stack(
      children: [
        NotificationListener<ScrollNotification>(
          onNotification: (notification) {
            final current = c.historyPage;
            if (notification.metrics.axis == Axis.vertical &&
                notification.metrics.extentAfter < 350 &&
                current != null &&
                current.page < current.totalPages &&
                !c.historyLoading) {
              unawaited(c.loadHistory(page: current.page + 1));
            }
            return false;
          },
          child: RefreshIndicator(
            onRefresh: () => c.loadHistory(page: 1),
            child: CustomScrollView(
              controller: _scroll,
              slivers: [
                if (page != null)
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(14, 10, 14, 2),
                    sliver: SliverToBoxAdapter(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              alignment: Alignment.centerLeft,
                            ),
                            icon: const Icon(Icons.search),
                            label: const Text('在历史记录中搜索'),
                            onPressed: _openSearch,
                          ),
                          if (page.books.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.fromLTRB(4, 6, 0, 2),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      page.page < page.totalPages
                                          ? '已加载 ${page.books.length} 条记录（还有更多）'
                                          : '共 ${page.books.length} 条下载记录',
                                      style: Theme.of(context)
                                          .textTheme
                                          .bodySmall
                                          ?.copyWith(
                                            color: Theme.of(
                                              context,
                                            ).colorScheme.onSurfaceVariant,
                                          ),
                                    ),
                                  ),
                                  if (page.page < page.totalPages)
                                    TextButton(
                                      onPressed:
                                          c.historyLoading ||
                                              c.historyLoadingAll
                                          ? null
                                          : () => c.loadAllHistory(),
                                      child: Text(
                                        c.historyLoadingAll
                                            ? '正在加载全部…'
                                            : '加载全部',
                                      ),
                                    ),
                                ],
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                if (c.historyError.isNotEmpty)
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                    sliver: SliverToBoxAdapter(
                      child: ErrorPanel(
                        message: c.historyError,
                        onRetry: c.loadHistory,
                      ),
                    ),
                  ),
                if (page == null && c.historyLoading)
                  const SliverFillRemaining(
                    hasScrollBody: false,
                    child: Center(child: CircularProgressIndicator()),
                  )
                else if (page == null)
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: EmptyState(
                      icon: Icons.history_rounded,
                      title: '加载历史记录',
                      message: '从账户中同步已经下载过的图书。',
                      action: '加载',
                      onAction: c.loadHistory,
                    ),
                  )
                else if (page.books.isEmpty && page.page >= page.totalPages)
                  const SliverFillRemaining(
                    hasScrollBody: false,
                    child: EmptyState(
                      icon: Icons.history_rounded,
                      title: '暂无下载记录',
                      message: '完成下载后，账户历史会在这里显示。',
                    ),
                  )
                else
                  SliverMainAxisGroup(
                    slivers: [
                      SliverPadding(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                        sliver: SliverList.separated(
                          itemCount: page.books.length,
                          separatorBuilder: (_, __) => const Divider(),
                          itemBuilder: (context, i) {
                            final book = page.books[i];
                            final date = book.localDownloadTime;
                            final day = date == null
                                ? null
                                : DateUtils.dateOnly(date);
                            final previous = i == 0
                                ? null
                                : page.books[i - 1].localDownloadTime;
                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                if (i == 0 ||
                                    !DateUtils.isSameDay(day, previous))
                                  Padding(
                                    padding: const EdgeInsets.only(
                                      top: 10,
                                      bottom: 4,
                                    ),
                                    child: Text(
                                      day == null
                                          ? '日期未知'
                                          : '${day.year}年${day.month}月${day.day}日',
                                      style: TextStyle(
                                        fontSize: 13,
                                        color: Theme.of(context)
                                            .colorScheme
                                            .primary,
                                      ),
                                    ),
                                  ),
                                InkWell(
                                  onLongPress: () =>
                                      setState(() => _selected.add(book.ref)),
                                  onTap: () {
                                    if (_selected.isNotEmpty) {
                                      setState(() {
                                        if (!_selected.remove(book.ref)) {
                                          _selected.add(book.ref);
                                        }
                                      });
                                      return;
                                    }
                                    showBookDetails(context, c, book);
                                  },
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 6,
                                    ),
                                    child: Row(
                                      children: [
                                        if (_selected.contains(book.ref)) ...[
                                          Icon(
                                            Icons.check_circle,
                                            size: 20,
                                            color: Theme.of(context)
                                                .colorScheme
                                                .primary,
                                          ),
                                          const SizedBox(width: 6),
                                        ],
                                        BookCover(book, width: 40, height: 56),
                                        const SizedBox(width: 10),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                book.title,
                                                maxLines: 2,
                                                overflow: TextOverflow.ellipsis,
                                                style: Theme.of(context)
                                                    .textTheme
                                                    .titleMedium,
                                              ),
                                              if (book.author.isNotEmpty)
                                                Text(
                                                  book.author,
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: Theme.of(context)
                                                      .textTheme
                                                      .bodySmall,
                                                ),
                                              Text(
                                                [
                                                      book.extension,
                                                      book.size,
                                                      if (date != null)
                                                        TimeOfDay.fromDateTime(
                                                          date,
                                                        ).format(context)
                                                      else
                                                        book.downloadedAt,
                                                    ]
                                                    .where((v) => v.isNotEmpty)
                                                    .join(' · '),
                                                style: Theme.of(context)
                                                    .textTheme
                                                    .bodySmall,
                                              ),
                                            ],
                                          ),
                                        ),
                                        BookAction(book: book, controller: c),
                                        IconButton(
                                          tooltip: '删除历史记录',
                                          icon: const Icon(
                                            Icons.delete_outline,
                                            size: 19,
                                          ),
                                          onPressed: () => confirmDeleteHistory(
                                            context,
                                            c,
                                            book,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ],
                            );
                          },
                        ),
                      ),
                      if (page.page < page.totalPages)
                        SliverPadding(
                          padding: EdgeInsets.only(
                            bottom:
                                28 +
                                MediaQuery.paddingOf(context).bottom +
                                _floatingNavClearance(c),
                          ),
                          sliver: SliverToBoxAdapter(
                            child: Center(
                              child: OutlinedButton.icon(
                                onPressed: c.historyLoading
                                    ? null
                                    : () => c.loadHistory(page: page.page + 1),
                                icon: const Icon(Icons.expand_more_rounded),
                                label: Text(
                                  c.historyLoading ? '加载中…' : '加载更多历史记录',
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
              ],
            ),
          ),
        ),
        Positioned(
          right: 16,
          bottom: 16,
          child: ScrollQuickActions(
            visible: _showActions,
            tag: 'history',
            onTop: _toTop,
            onSearch: _openSearch,
          ),
        ),
        if (_selected.isNotEmpty)
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: Material(
              elevation: 4,
              color: Theme.of(context).colorScheme.surfaceContainerHighest,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
                child: Row(
                  children: [
                    Text('已选 ${_selected.length} 条'),
                    const Spacer(),
                    TextButton(
                      onPressed: () => setState(() => _selected.clear()),
                      child: const Text('取消'),
                    ),
                    FilledButton(
                      onPressed: () => _deleteSelected(c),
                      child: const Text('删除'),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// 社区书单：公共 / 最喜欢的 / 我的，三栏分开。
class BooklistsScreen extends StatefulWidget {
  final ReaderController controller;
  const BooklistsScreen({super.key, required this.controller});
  @override
  State<BooklistsScreen> createState() => _BooklistsScreenState();
}

class _BooklistsScreenState extends State<BooklistsScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(length: 3, vsync: this);
  final _searchInput = TextEditingController();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      widget.controller.loadBooklists();
      widget.controller.loadMyBooklists();
      widget.controller.loadFavoriteBooklists();
    });
  }

  @override
  void dispose() {
    _tabs.dispose();
    _searchInput.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    return AnimatedBuilder(
      animation: c,
      builder: (context, _) {
        if (!c.loggedIn) {
          return ListView(
            padding: const EdgeInsets.all(14),
            children: [
              EmptyState(
                icon: Icons.collections_bookmark_outlined,
                title: '请先登录',
                message: '登录后可浏览社区书单。',
                action: '去登录',
                onAction: () => showLogin(context, c),
              ),
            ],
          );
        }
        final scheme = Theme.of(context).colorScheme;
        final glass = c.themeStyle == 'glass';
        return Column(
          children: [
            DecoratedBox(
              decoration: BoxDecoration(
                color: glass
                    ? scheme.surface.withValues(alpha: .10)
                    : scheme.surface,
                border: Border(
                  bottom: BorderSide(
                    color: scheme.outlineVariant.withValues(alpha: .45),
                    width: .6,
                  ),
                ),
              ),
              child: TabBar(
                controller: _tabs,
                tabs: const [
                  Tab(text: '公共书单'),
                  Tab(text: '最喜欢的'),
                  Tab(text: '我的书单'),
                ],
              ),
            ),
            Expanded(
              child: TabBarView(
                controller: _tabs,
                children: [
                  _PublicBooklists(controller: c, searchInput: _searchInput),
                  _FavoriteBooklists(controller: c),
                  _MyBooklists(controller: c),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

/// 公共书单：搜索框 + 排序/语言吸顶，下面按列表展示。
class _PublicBooklists extends StatefulWidget {
  final ReaderController controller;
  final TextEditingController searchInput;
  const _PublicBooklists({required this.controller, required this.searchInput});

  @override
  State<_PublicBooklists> createState() => _PublicBooklistsState();
}

class _PublicBooklistsState extends State<_PublicBooklists> {
  String _sort = 'popular';
  String _lang = '';
  final _scroll = ScrollController();
  bool _showTop = false;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
  }

  @override
  void dispose() {
    _scroll.removeListener(_onScroll);
    _scroll.dispose();
    super.dispose();
  }

  void _onScroll() {
    final show = _scroll.hasClients && _scroll.offset > 280;
    if (show != _showTop) setState(() => _showTop = show);
  }

  void _toTop() {
    if (!_scroll.hasClients) return;
    _scroll.animateTo(
      0,
      duration: const Duration(milliseconds: 320),
      curve: Curves.easeOutCubic,
    );
  }

  Future<void> _reload({String? query}) {
    return widget.controller.loadBooklists(
      query: query ?? widget.searchInput.text,
      type: _sort,
      languages: _lang,
    );
  }

  Future<void> _more() async {
    final page = widget.controller.booklistPage;
    if (page == null) return;
    final before = page.lists.length;
    await widget.controller.loadBooklists(
      query: widget.searchInput.text,
      type: _sort,
      languages: _lang,
      page: page.page + 1,
      append: true,
    );
    final after = widget.controller.booklistPage?.lists.length ?? before;
    if (after == before) widget.controller.say('没有更多书单了');
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final page = c.booklistPage;
    return Stack(
      children: [
        RefreshIndicator(
          onRefresh: _reload,
          child: CustomScrollView(
            controller: _scroll,
            slivers: [
              SliverPersistentHeader(
                pinned: true,
                delegate: _PinnedHeader(
                  height: 104,
                  glass: c.themeStyle == 'glass' && !einkMode,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(14, 6, 14, 4),
                    child: Column(
                      children: [
                        TextField(
                          controller: widget.searchInput,
                          textInputAction: TextInputAction.search,
                          decoration: InputDecoration(
                            hintText: '搜索书单名称、标题或描述',
                            prefixIcon: const Icon(Icons.search, size: 20),
                            suffixIcon: widget.searchInput.text.isEmpty
                                ? null
                                : IconButton(
                                    icon: const Icon(Icons.close, size: 18),
                                    onPressed: () {
                                      widget.searchInput.clear();
                                      _reload(query: '');
                                    },
                                  ),
                            isDense: true,
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(24),
                            ),
                          ),
                          onSubmitted: (value) => _reload(query: value),
                        ),
                        const SizedBox(height: 6),
                        Row(
                          children: [
                            _BooklistDropdown(
                              value: _sort,
                              hint: '最受欢迎',
                              items: const [
                                ('popular', '最受欢迎'),
                                ('date_created', '最新'),
                                ('date_updated', '最近更新'),
                                ('', '默认排序'),
                              ],
                              onChanged: (value) {
                                setState(() => _sort = value);
                                _reload();
                              },
                            ),
                            const SizedBox(width: 10),
                            _BooklistDropdown(
                              value: _lang,
                              hint: '选择语言',
                              items: const [
                                ('', '全部语言'),
                                ('english', '英文'),
                                ('chinese', '中文'),
                                ('japanese', '日语'),
                              ],
                              onChanged: (value) {
                                setState(() => _lang = value);
                                _reload();
                              },
                            ),
                            const Spacer(),
                            if (c.booklistsLoading)
                              const SizedBox(
                                width: 14,
                                height: 14,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              if (c.booklistsError.isNotEmpty)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: ErrorPanel(
                      message: c.booklistsError,
                      onRetry: _reload,
                    ),
                  ),
                )
              else if (page == null && c.booklistsLoading)
                const SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.symmetric(vertical: 60),
                    child: Center(child: CircularProgressIndicator()),
                  ),
                )
              else if (page == null || page.lists.isEmpty)
                const SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.all(14),
                    child: EmptyState(
                      icon: Icons.collections_bookmark_outlined,
                      title: '没有找到书单',
                      message: '换个关键词试试，或者下拉刷新。',
                    ),
                  ),
                )
              else ...[
                SliverList(
                  delegate: SliverChildBuilderDelegate(
                    (context, index) => Padding(
                      padding: const EdgeInsets.fromLTRB(14, 6, 14, 0),
                      child: _BooklistCard(
                        list: page.lists[index],
                        controller: c,
                      ),
                    ),
                    childCount: page.lists.length,
                  ),
                ),
                SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(
                      14,
                      8,
                      14,
                      20 +
                          MediaQuery.paddingOf(context).bottom +
                          _floatingNavClearance(c),
                    ),
                    child: OutlinedButton(
                      onPressed: c.booklistsLoading ? null : _more,
                      child: Text(c.booklistsLoading ? '加载中…' : '显示更多'),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        Positioned(
          right: 16,
          bottom: 16,
          child: ScrollQuickActions(
            visible: _showTop,
            tag: 'booklists-public',
            onTop: _toTop,
          ),
        ),
      ],
    );
  }
}

/// 书单页的小下拉（排序 / 语言）。
class _BooklistDropdown extends StatelessWidget {
  final String value;
  final String hint;
  final List<(String, String)> items;
  final void Function(String) onChanged;
  const _BooklistDropdown({
    required this.value,
    required this.hint,
    required this.items,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return DropdownButton<String>(
      value: value,
      hint: Text(hint, style: const TextStyle(fontSize: 12)),
      isDense: true,
      underline: const SizedBox.shrink(),
      style: theme.textTheme.bodySmall,
      items: items
          .map(
            (item) => DropdownMenuItem(
              value: item.$1,
              child: Text(item.$2, style: const TextStyle(fontSize: 12)),
            ),
          )
          .toList(),
      onChanged: (v) => onChanged(v ?? ''),
    );
  }
}

/// 吸顶的搜索栏。
class _PinnedHeader extends SliverPersistentHeaderDelegate {
  final double height;
  final Widget child;
  final bool glass;
  const _PinnedHeader({
    required this.height,
    required this.child,
    this.glass = false,
  });

  @override
  double get minExtent => height;
  @override
  double get maxExtent => height;

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) {
    final colors = Theme.of(context).colorScheme;
    if (!glass) return Material(color: colors.surface, child: child);
    final dark = Theme.of(context).brightness == Brightness.dark;
    return ClipRect(
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: colors.surface.withValues(alpha: .14),
            border: Border(
              bottom: BorderSide(
                color: Colors.white.withValues(alpha: dark ? .16 : .42),
                width: .6,
              ),
            ),
          ),
          child: child,
        ),
      ),
    );
  }

  @override
  bool shouldRebuild(covariant _PinnedHeader oldDelegate) => true;
}

/// 最喜欢的书单（收藏）。
class _FavoriteBooklists extends StatefulWidget {
  final ReaderController controller;
  const _FavoriteBooklists({required this.controller});

  @override
  State<_FavoriteBooklists> createState() => _FavoriteBooklistsState();
}

class _FavoriteBooklistsState extends State<_FavoriteBooklists> {
  final _scroll = ScrollController();
  bool _showTop = false;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
  }

  @override
  void dispose() {
    _scroll.removeListener(_onScroll);
    _scroll.dispose();
    super.dispose();
  }

  void _onScroll() {
    final show = _scroll.hasClients && _scroll.offset > 280;
    if (show != _showTop) setState(() => _showTop = show);
  }

  void _toTop() {
    if (!_scroll.hasClients) return;
    _scroll.animateTo(
      0,
      duration: const Duration(milliseconds: 320),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final page = c.favoriteBooklistPage;
    return Stack(
      children: [
        RefreshIndicator(
          onRefresh: c.loadFavoriteBooklists,
          child: ListView(
            controller: _scroll,
            padding: EdgeInsets.fromLTRB(
              14,
              8,
              14,
              20 +
                  MediaQuery.paddingOf(context).bottom +
                  _floatingNavClearance(c),
            ),
            children: [
              if (c.favoriteBooklistsLoading && page == null)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 40),
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (page == null || page.lists.isEmpty)
                const EmptyState(
                  icon: Icons.favorite_border,
                  title: '还没有喜欢的书单',
                  message: '在公共书单里点卡片上的爱心，收藏的书单会出现在这里。',
                )
              else
                ...page.lists.map(
                  (list) => Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: _BooklistCard(list: list, controller: c),
                  ),
                ),
            ],
          ),
        ),
        Positioned(
          right: 16,
          bottom: 16,
          child: ScrollQuickActions(
            visible: _showTop,
            tag: 'booklists-fav',
            onTop: _toTop,
          ),
        ),
      ],
    );
  }
}

/// 我的书单。
class _MyBooklists extends StatefulWidget {
  final ReaderController controller;
  const _MyBooklists({required this.controller});

  @override
  State<_MyBooklists> createState() => _MyBooklistsState();
}

class _MyBooklistsState extends State<_MyBooklists> {
  final _scroll = ScrollController();
  bool _showTop = false;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
  }

  @override
  void dispose() {
    _scroll.removeListener(_onScroll);
    _scroll.dispose();
    super.dispose();
  }

  void _onScroll() {
    final show = _scroll.hasClients && _scroll.offset > 280;
    if (show != _showTop) setState(() => _showTop = show);
  }

  void _toTop() {
    if (!_scroll.hasClients) return;
    _scroll.animateTo(
      0,
      duration: const Duration(milliseconds: 320),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final theme = Theme.of(context);
    return Stack(
      children: [
        RefreshIndicator(
          onRefresh: c.loadMyBooklists,
          child: ListView(
            controller: _scroll,
            padding: EdgeInsets.fromLTRB(
              14,
              8,
              14,
              20 +
                  MediaQuery.paddingOf(context).bottom +
                  _floatingNavClearance(c),
            ),
            children: [
              Row(
                children: [
                  Text(
                    '我的书单',
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const Spacer(),
                  TextButton.icon(
                    onPressed: () => _createBooklist(context, c),
                    icon: const Icon(Icons.add, size: 18),
                    label: const Text('新建'),
                  ),
                ],
              ),
              if (c.myBooklistsLoading && c.myBooklistPage == null)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 12),
                  child: Text('加载中…'),
                )
              else if (c.myBooklistPage == null)
                const Padding(
                  padding: EdgeInsets.only(bottom: 6),
                  child: Text('暂时读不到，下拉刷新试试。'),
                )
              else if (c.myBooklistPage!.lists.isEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    '还没有自己的书单。点右上角「新建」，或在官网个人主页创建，这里会自动同步。',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                      height: 1.5,
                    ),
                  ),
                )
              else
                ...c.myBooklistPage!.lists.map(
                  (list) => Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: _BooklistCard(
                      list: list,
                      controller: c,
                      onDelete: () => _confirmDelete(context, c, list),
                    ),
                  ),
                ),
            ],
          ),
        ),
        Positioned(
          right: 16,
          bottom: 16,
          child: ScrollQuickActions(
            visible: _showTop,
            tag: 'booklists-mine',
            onTop: _toTop,
          ),
        ),
      ],
    );
  }

  Future<void> _confirmDelete(
    BuildContext context,
    ReaderController c,
    Booklist list,
  ) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('删除书单'),
        content: Text('确定删除「${list.title}」？删除后无法恢复。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(d, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(d, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await c.deleteBooklist(list);
    } catch (error) {
      c.say('$error');
    }
  }

  Future<void> _createBooklist(BuildContext context, ReaderController c) async {
    final title = TextEditingController();
    final desc = TextEditingController();
    var isPrivate = false;
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => StatefulBuilder(
        builder: (d, setDialogState) => AlertDialog(
          title: const Text('新建书单'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: title,
                autofocus: true,
                maxLength: 120,
                decoration: const InputDecoration(labelText: '标题'),
              ),
              TextField(
                controller: desc,
                maxLines: 3,
                decoration: const InputDecoration(labelText: '描述（可选）'),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('私有书单'),
                subtitle: const Text('只有自己可见'),
                value: isPrivate,
                onChanged: (v) => setDialogState(() => isPrivate = v),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(d, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(d, true),
              child: const Text('创建'),
            ),
          ],
        ),
      ),
    );
    final name = title.text.trim();
    final text = desc.text.trim();
    title.dispose();
    desc.dispose();
    if (ok != true || name.isEmpty) return;
    try {
      await c.createBooklist(
        title: name,
        description: text,
        isPrivate: isPrivate,
      );
      c.say('书单「$name」已创建');
    } catch (error) {
      c.say('创建失败：$error');
    }
  }
}

class _BooklistCard extends StatelessWidget {
  final Booklist list;
  final ReaderController controller;
  final VoidCallback? onDelete;
  const _BooklistCard({
    required this.list,
    required this.controller,
    this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: InkWell(
        borderRadius: BorderRadius.circular(22),
        onTap: () => Navigator.push<void>(
          context,
          MaterialPageRoute(
            builder: (_) =>
                BooklistBooksPage(controller: controller, list: list),
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                list.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              if (list.description.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(
                  list.description,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                    height: 1.5,
                  ),
                ),
              ],
              const SizedBox(height: 8),
              if (list.covers.isNotEmpty) ...[
                const SizedBox(height: 8),
                SizedBox(
                  height: 104,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: list.covers.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 6),
                    itemBuilder: (context, i) => ClipRRect(
                      borderRadius: BorderRadius.circular(5),
                      child: Image.network(
                        list.covers[i],
                        width: 70,
                        height: 104,
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) => Container(
                          width: 70,
                          height: 104,
                          color: theme.colorScheme.surfaceContainerHighest,
                          child: Icon(
                            Icons.menu_book_outlined,
                            size: 20,
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
              if (list.author.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 2),
                  child: InkWell(
                    onTap: list.authorProfile.isEmpty
                        ? null
                        : () => Navigator.push<void>(
                            context,
                            MaterialPageRoute(
                              builder: (_) => WebViewPage(
                                url: list.authorProfile.startsWith('http')
                                    ? list.authorProfile
                                    : '${controller.activeOrigin}${list.authorProfile}',
                                title: list.author,
                                session: controller.session,
                              ),
                            ),
                          ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.person_outline,
                          size: 13,
                          color: theme.colorScheme.primary,
                        ),
                        const SizedBox(width: 3),
                        Flexible(
                          child: Text(
                            list.author,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.primary,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              Row(
                children: [
                  Icon(
                    Icons.menu_book_outlined,
                    size: 14,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 3),
                  Text('${list.quantity}', style: theme.textTheme.bodySmall),
                  if (list.views.isNotEmpty) ...[
                    const SizedBox(width: 8),
                    Icon(
                      Icons.visibility_outlined,
                      size: 14,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                    const SizedBox(width: 3),
                    Text('${list.views}', style: theme.textTheme.bodySmall),
                  ],
                  if (list.comments > 0) ...[
                    const SizedBox(width: 8),
                    GestureDetector(
                      onTap: () => Navigator.push<void>(
                        context,
                        MaterialPageRoute(
                          builder: (_) => WebViewPage(
                            url: '${controller.activeOrigin}${list.href}',
                            title: list.title,
                            session: controller.session,
                          ),
                        ),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Icons.chat_bubble_outline,
                            size: 14,
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                          const SizedBox(width: 3),
                          Text(
                            '${list.comments}',
                            style: theme.textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                  ],
                  const Spacer(),
                  if (onDelete != null)
                    IconButton(
                      tooltip: '删除书单',
                      icon: const Icon(Icons.delete_outline, size: 18),
                      onPressed: onDelete,
                    ),
                  IconButton(
                    tooltip: '喜欢',
                    icon: Icon(
                      list.isFavorite ? Icons.favorite : Icons.favorite_border,
                      size: 18,
                      color: list.isFavorite
                          ? Colors.redAccent
                          : theme.colorScheme.onSurfaceVariant,
                    ),
                    onPressed: () async {
                      try {
                        await controller.toggleFavorite(list);
                      } catch (error) {
                        controller.say('$error');
                      }
                    },
                  ),
                  Icon(
                    Icons.chevron_right,
                    size: 18,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 某个书单里的书。
class BooklistBooksPage extends StatefulWidget {
  final ReaderController controller;
  final Booklist list;
  const BooklistBooksPage({
    super.key,
    required this.controller,
    required this.list,
  });
  @override
  State<BooklistBooksPage> createState() => _BooklistBooksPageState();
}

class _BooklistBooksPageState extends State<BooklistBooksPage> {
  final _scroll = ScrollController();
  bool _showTop = false;
  BookPage? _page;
  bool _loading = false;
  String _error = '';
  bool _hasMore = true;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    _load();
  }

  void _onScroll() {
    final show = _scroll.offset > 280;
    if (_showTop != show) setState(() => _showTop = show);
  }

  void _toTop() {
    if (!_scroll.hasClients) return;
    if (einkMode) {
      _scroll.jumpTo(0);
    } else {
      _scroll.animateTo(
        0,
        duration: const Duration(milliseconds: 320),
        curve: Curves.easeOutCubic,
      );
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (_loading || !_hasMore) return;
    setState(() {
      _loading = true;
      _error = '';
    });
    try {
      final next = (_page?.page ?? 0) + 1;
      final result = await widget.controller.booklistBooks(
        widget.list.href,
        page: next,
      );
      if (mounted)
        setState(() {
          final old = _page?.books ?? <Book>[];
          final seen = old.map((b) => b.ref).toSet();
          final added = result.books.where((b) => seen.add(b.ref)).toList();
          final merged = [...old, ...added];
          _hasMore =
              added.isNotEmpty &&
              (result.totalPages > next ||
                  merged.length < widget.list.quantity);
          _page = BookPage(merged, next, result.totalPages);
        });
    } catch (error) {
      if (mounted) setState(() => _error = '$error');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final books = _page?.books ?? const <Book>[];
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(widget.list.title)),
      floatingActionButton: ScrollQuickActions(
        visible: _showTop,
        tag: 'booklist-${widget.list.id}',
        onTop: _toTop,
      ),
      body: SafeArea(
        child: _loading && books.isEmpty
            ? const Center(child: CircularProgressIndicator())
            : _error.isNotEmpty && books.isEmpty
            ? ListView(
                padding: const EdgeInsets.all(14),
                children: [ErrorPanel(message: _error, onRetry: _load)],
              )
            : ListView(
                controller: _scroll,
                padding: const EdgeInsets.fromLTRB(14, 10, 14, 72),
                children: [
                  Text(
                    '已显示 ${books.length} 本${widget.list.quantity > 0 ? ' / 共 ${widget.list.quantity} 本' : ''}',
                  ),
                  if (widget.list.description.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 14),
                      child: Text(
                        widget.list.description,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                          height: 1.6,
                        ),
                      ),
                    ),
                  if (books.isEmpty)
                    const EmptyState(
                      icon: Icons.menu_book_outlined,
                      title: '这个书单还没有书',
                      message: '换个书单看看。',
                    )
                  else
                    ...books.map(
                      (book) => Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: BookTile(
                          book,
                          onTap: () =>
                              showBookDetails(context, widget.controller, book),
                        ),
                      ),
                    ),
                  if (_error.isNotEmpty)
                    ErrorPanel(message: _error, onRetry: _load),
                  if (_hasMore && books.isNotEmpty)
                    OutlinedButton(
                      onPressed: _loading ? null : _load,
                      child: Text(_loading ? '加载中…' : '显示更多'),
                    ),
                ],
              ),
      ),
    );
  }
}

class DownloadTile extends StatelessWidget {
  final DownloadRecord item;
  final ReaderController controller;
  final bool selected;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  const DownloadTile({
    super.key,
    required this.item,
    required this.controller,
    this.selected = false,
    this.onTap,
    this.onLongPress,
  });
  @override
  Widget build(BuildContext context) {
    final progress = item.progress;
    return GestureDetector(
      onTap: onTap,
      onLongPress: onLongPress,
      child: Card(
        color: selected
            ? Theme.of(context).colorScheme.secondaryContainer
            : null,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              if (selected) const Icon(Icons.check_circle_rounded, size: 22),
              if (selected) const SizedBox(width: 8),
              InkWell(
                onTap: controller.selectingDownloads
                    ? onTap
                    : () => showBookDetails(context, controller, item.book),
                child: BookCover(item.book, width: 48, height: 70),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 6),
                    Text(
                      item.status == 'complete'
                          ? item.fileName
                          : item.error.isNotEmpty
                          ? item.error
                          : item.status == 'paused'
                          ? (progress != null
                                ? '已暂停 · ${(progress * 100).round()}%（${fileSize(item.received)} / ${fileSize(item.total)}）'
                                : '已暂停 · 已下载 ${fileSize(item.received)}')
                          : progress == null
                          ? (item.received > 0
                                ? '正在下载 ${fileSize(item.received)}'
                                : '正在准备下载…')
                          : '正在下载 ${(progress * 100).round()}%（${fileSize(item.received)} / ${fileSize(item.total)}）',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    if (progress != null && !item.complete)
                      Padding(
                        padding: const EdgeInsets.only(top: 9),
                        child: LinearProgressIndicator(value: progress),
                      ),
                    if (item.complete)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Wrap(
                          spacing: 8,
                          children: [
                            OutlinedButton.icon(
                              onPressed: () => guarded(
                                context,
                                () => NativeBridge().openFile(item),
                              ),
                              icon: const Icon(
                                Icons.open_in_new_rounded,
                                size: 16,
                              ),
                              label: const Text('打开'),
                            ),
                            OutlinedButton.icon(
                              onPressed: () => guarded(
                                context,
                                () => NativeBridge().shareFile(item),
                              ),
                              icon: const Icon(Icons.share_outlined, size: 16),
                              label: const Text('分享'),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
              if (item.status == 'failed' && !controller.selectingDownloads)
                IconButton(
                  tooltip: item.received > 0 ? '断点继续下载' : '重新获取链接并下载',
                  onPressed: () => guarded(context, () async {
                    await requestBookDownload(
                      context,
                      controller,
                      item.book,
                      refreshLink: true,
                    );
                  }),
                  icon: const Icon(Icons.refresh_rounded),
                ),
              if ((item.active || item.status == 'paused') && !selected)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: item.status == 'paused' ? '继续下载' : '暂停下载',
                      onPressed: () => guarded(
                        context,
                        () => item.status == 'paused'
                            ? controller.resumeDownload(item.id)
                            : controller.pauseDownload(item.id),
                      ),
                      icon: Icon(
                        item.status == 'paused'
                            ? Icons.play_arrow_rounded
                            : Icons.pause_rounded,
                      ),
                    ),
                    IconButton(
                      tooltip: '取消下载',
                      onPressed: () => guarded(
                        context,
                        () => controller.cancelDownload(item.id),
                      ),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class ProfileScreen extends StatelessWidget {
  final ReaderController controller;
  const ProfileScreen({super.key, required this.controller});
  String quota(Map<String, dynamic> p) {
    final used = intValue(p['downloads_today'] ?? p['dailyDownloadsCount']);
    final limit = intValue(p['downloads_limit'] ?? p['dailyDownloadLimit']);
    return limit > 0 ? '今日已用 $used / $limit 次下载' : '账户信息已同步';
  }

  String themeLabel(ThemeMode mode) => mode == ThemeMode.dark
      ? '深色模式'
      : mode == ThemeMode.light
      ? '浅色模式'
      : '跟随系统';

  String avatarUrl(ReaderController c) {
    final p = c.profileData ?? const <String, dynamic>{};
    final nested = p['avatar'] is Map ? p['avatar'] as Map : const {};
    final raw = textValue(
      p['avatar_url'] ??
          p['avatarUrl'] ??
          (p['avatar'] is String ? p['avatar'] : null) ??
          p['photo'] ??
          p['image'] ??
          nested['url'] ??
          nested['src'],
    );
    if (raw.isEmpty) return '';
    try {
      var uri = Uri.parse(c.activeOrigin).resolve(raw);
      if (uri.scheme == 'http') uri = uri.replace(scheme: 'https');
      return uri.toString();
    } catch (_) {
      return '';
    }
  }

  Map<String, String> _avatarHeaders(ReaderController c, String url) {
    final headers = <String, String>{'User-Agent': 'Mozilla/5.0 z-lib-android'};
    final session = c.session;
    if (session == null) return headers;
    try {
      final image = Uri.parse(url);
      if (image.host == Uri.parse(c.activeOrigin).host) {
        headers['remix-userid'] = session.userId;
        headers['remix-userkey'] = session.userKey;
      }
    } catch (_) {}
    return headers;
  }

  Widget _avatarFallback(BuildContext context) => ColoredBox(
    color: Theme.of(context).colorScheme.primaryContainer,
    child: Icon(
      Icons.person_rounded,
      color: Theme.of(context).colorScheme.primary,
    ),
  );

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: controller,
    builder: (context, _) => _buildContent(context),
  );

  Widget _buildContent(BuildContext context) {
    final c = controller;
    return ListView(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 18),
      children: [
        Text(
          '我的账户',
          style: Theme.of(context).textTheme.headlineSmall
              ?.copyWith(fontSize: 22),
        ),
        const Divider(),
        const SizedBox(height: 10),
        Padding(
          padding: const EdgeInsets.all(12),
          child: c.loggedIn
              ? Row(
                  children: [
                    Builder(
                      builder: (_) {
                        final avatar = avatarUrl(c);
                        return ClipOval(
                          child: SizedBox.square(
                            dimension: 50,
                            child: avatar.isEmpty
                                ? _avatarFallback(context)
                                : Image.network(
                                    avatar,
                                    fit: BoxFit.cover,
                                    headers: _avatarHeaders(c, avatar),
                                    errorBuilder: (_, __, ___) =>
                                        _avatarFallback(context),
                                  ),
                          ),
                        );
                      },
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            c.session!.email.isEmpty
                                ? '已登录账户'
                                : c.session!.email,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.titleSmall,
                          ),
                          const SizedBox(height: 4),
                          Text(
                            c.profileData == null
                                ? '正在获取账户信息…'
                                : quota(c.profileData!),
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                          if (c.profileData != null)
                            Builder(
                              builder: (context) {
                                final used = intValue(
                                  c.profileData!['downloads_today'] ??
                                      c.profileData!['dailyDownloadsCount'],
                                );
                                final limit = intValue(
                                  c.profileData!['downloads_limit'] ??
                                      c.profileData!['dailyDownloadLimit'],
                                );
                                if (limit <= 0) return const SizedBox.shrink();
                                final ratio = (used / limit).clamp(0.0, 1.0);
                                final colors = Theme.of(context).colorScheme;
                                return Padding(
                                  padding: const EdgeInsets.only(top: 6),
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(4),
                                    child: LinearProgressIndicator(
                                      value: ratio,
                                      minHeight: 5,
                                      backgroundColor:
                                          colors.surfaceContainerHighest,
                                      color: ratio >= 1.0
                                          ? colors.error
                                          : colors.primary,
                                    ),
                                  ),
                                );
                              },
                            ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: '刷新额度',
                      onPressed: () => guarded(context, c.loadProfile),
                      icon: const Icon(Icons.refresh_rounded, size: 20),
                    ),
                    IconButton(
                      tooltip: '退出登录',
                      onPressed: () {
                        showDialog(
                          context: context,
                          builder: (_) => AlertDialog(
                            title: const Text('退出登录？'),
                            content: const Text('退出后仍可保留本地下载文件。'),
                            actions: [
                              TextButton(
                                onPressed: () => Navigator.pop(context),
                                child: const Text('取消'),
                              ),
                              FilledButton(
                                onPressed: () {
                                  Navigator.pop(context);
                                  c.logout();
                                },
                                child: const Text('退出'),
                              ),
                            ],
                          ),
                        );
                      },
                      icon: const Icon(Icons.logout_rounded),
                    ),
                  ],
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        CircleAvatar(
                          radius: 25,
                          backgroundColor: Theme.of(context)
                              .colorScheme
                              .primaryContainer,
                          child: Icon(
                            Icons.person_outline_rounded,
                            color: Theme.of(context).colorScheme.primary,
                          ),
                        ),
                        const SizedBox(width: 14),
                        const Expanded(child: Text('登录后可下载图书、同步云端收藏与历史')),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: FilledButton(
                            onPressed: () => showLogin(context, c),
                            child: const Text('登录'),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: OutlinedButton(
                            onPressed: () => guarded(
                              context,
                              () => showRegister(context, c),
                            ),
                            child: const Text('注册'),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
        ),
        const SizedBox(height: 10),
        ListTileTheme(
          data: ListTileThemeData(
            titleTextStyle: Theme.of(context).textTheme.titleMedium
                ?.copyWith(fontSize: 17),
            subtitleTextStyle: Theme.of(context).textTheme.bodySmall
                ?.copyWith(fontSize: 13),
          ),
          child: Column(
            children: [
              ListTile(
                minTileHeight: 56,
                contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                leading: const Icon(Icons.bookmarks_outlined),
                title: const Text('我的收藏'),
                subtitle: c.bookmarks.isNotEmpty
                    ? Text('${c.bookmarks.length} 本')
                    : null,
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () {
                  final navigator = Navigator.of(context);
                  navigator.pop();
                  navigator.push(
                    MaterialPageRoute<void>(
                      builder: (_) => BookmarksPage(controller: c),
                    ),
                  );
                },
              ),
              const Divider(),
              ListTile(
                dense: false,
                minTileHeight: 56,
                minVerticalPadding: 2,
                contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                leading: Badge(
                  isLabelVisible: c.activeDownloads > 0,
                  label: Text('${c.activeDownloads}'),
                  child: const Icon(Icons.download_rounded),
                ),
                title: const Text('下载任务'),
                subtitle: c.downloads.isNotEmpty
                    ? Text('${c.downloads.length} 条记录')
                    : null,
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () {
                  Navigator.pop(context);
                  showModalBottomSheet<void>(
                    context: context,
                    isScrollControlled: true,
                    useSafeArea: true,
                    builder: (_) => FractionallySizedBox(
                      heightFactor: .92,
                      child: DownloadsScreen(controller: c),
                    ),
                  );
                },
              ),
              const Divider(),
              ListTile(
                dense: false,
                minTileHeight: 56,
                minVerticalPadding: 2,
                contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                leading: const Icon(Icons.lan_outlined),
                title: const Text('连接线路'),
                subtitle: Text(c.host),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => showRoutes(context, c),
              ),
              const Divider(),
              ListTile(
                minTileHeight: 56,
                dense: false,
                contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                leading: const Icon(Icons.settings_outlined),
                title: const Text('设置'),
                subtitle: const Text('外观、下载、缓存、捐赠与版本'),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () {
                  final navigator = Navigator.of(context);
                  navigator.pop();
                  navigator.push(
                    MaterialPageRoute<void>(
                      builder: (_) => SettingsPage(controller: c),
                    ),
                  );
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        Center(
          child: Text(
            'xlib ${c.version}',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
      ],
    );
  }
}

/// 独立设置页：按「外观」「下载与存储」「网络」「关于与支持」分组排版。
class SettingsPage extends StatelessWidget {
  final ReaderController controller;
  const SettingsPage({super.key, required this.controller});

  String _themeLabel(ThemeMode mode) => mode == ThemeMode.dark
      ? '深色模式'
      : mode == ThemeMode.light
      ? '浅色模式'
      : '跟随系统';

  Widget _sectionTitle(BuildContext context, String label) => Padding(
    padding: const EdgeInsets.fromLTRB(6, 16, 6, 8),
    child: Text(
      label,
      style: Theme.of(context).textTheme.labelLarge?.copyWith(
        color: Theme.of(context).colorScheme.primary,
        fontWeight: FontWeight.w600,
      ),
    ),
  );

  Widget _groupCard(List<Widget> children) => Card(
    margin: EdgeInsets.zero,
    clipBehavior: Clip.antiAlias,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < children.length; i++) ...[
          if (i > 0) const Divider(height: 1, indent: 56),
          children[i],
        ],
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final c = controller;
    return Scaffold(
      appBar: AppBar(title: const Text('设置')),
      body: AnimatedBuilder(
        animation: c,
        builder: (context, _) => ListView(
          padding: EdgeInsets.fromLTRB(
            16,
            4,
            16,
            28 + MediaQuery.paddingOf(context).bottom,
          ),
          children: [
            _sectionTitle(context, '显示与外观'),
            _groupCard([
              ListTile(
                leading: const Icon(Icons.palette_outlined),
                title: const Text('外观'),
                subtitle: Text(_themeLabel(c.theme)),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => showTheme(context, c),
              ),
            ]),
            _sectionTitle(context, '微信读书'),
            _groupCard([
              SwitchListTile(
                secondary: const Icon(Icons.auto_stories_outlined),
                title: const Text('启用微信读书'),
                subtitle: const Text('作为可选功能，关闭后隐藏底栏与搜索联动'),
                value: c.wereadEnabled,
                onChanged: (v) => unawaited(c.setWereadEnabled(v)),
              ),
              if (c.wereadEnabled) ...[
                SwitchListTile(
                  secondary: const Icon(Icons.view_carousel_outlined),
                  title: const Text('底栏显示「微信读书」'),
                  subtitle: const Text('控制首页下方导航栏是否显示微信读书入口'),
                  value: c.showWereadTab,
                  onChanged: (v) => unawaited(c.setShowWereadTab(v)),
                ),
                SwitchListTile(
                  secondary: const Icon(Icons.manage_search_rounded),
                  title: const Text('搜索页显示「微信读书」'),
                  subtitle: const Text('控制搜索栏目是否显示微信读书来源选项'),
                  value: c.showWereadSearch,
                  onChanged: (v) => unawaited(c.setShowWereadSearch(v)),
                ),
              ],
            ]),
            _sectionTitle(context, '下载与存储'),
            _groupCard([
              ListTile(
                leading: Badge(
                  isLabelVisible: c.activeDownloads > 0,
                  label: Text('${c.activeDownloads}'),
                  child: const Icon(Icons.download_rounded),
                ),
                title: const Text('下载任务'),
                subtitle: Text(
                  c.downloads.isEmpty ? '查看与管理下载队列' : '共 ${c.downloads.length} 条记录',
                ),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () {
                  showModalBottomSheet<void>(
                    context: context,
                    isScrollControlled: true,
                    useSafeArea: true,
                    builder: (_) => FractionallySizedBox(
                      heightFactor: .92,
                      child: DownloadsScreen(controller: c),
                    ),
                  );
                },
              ),
              ListTile(
                leading: const Icon(Icons.folder_open_rounded),
                title: const Text('下载目录'),
                subtitle: Text(
                  c.directory,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => showDirectory(context, c),
              ),
              _CacheClearTile(controller: c, horizontalPadding: 16),
            ]),
            _sectionTitle(context, '网络与线路'),
            _groupCard([
              ListTile(
                leading: const Icon(Icons.lan_outlined),
                title: const Text('连接线路'),
                subtitle: Text(c.host),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => showRoutes(context, c),
              ),
            ]),
            _sectionTitle(context, '支持与关于'),
            _groupCard([
              ListTile(
                leading: const Icon(Icons.volunteer_activism_outlined),
                title: const Text('捐赠'),
                subtitle: const Text('请开发者喝杯咖啡或前往 Z-Library 官方捐款'),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => TipPage(controller: c),
                  ),
                ),
              ),
              ListTile(
                leading: const Icon(Icons.star_outline_rounded),
                title: const Text('给项目点 Star'),
                subtitle: const Text('在 GitHub 支持开源维护'),
                trailing: const Icon(Icons.open_in_new_rounded, size: 18),
                onTap: () =>
                    guarded(context, () => c.native.openUrl(kGithubRepoUrl)),
              ),
              ListTile(
                leading: const Icon(Icons.menu_book_outlined),
                title: const Text('一起读书'),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () =>
                    guarded(context, () => c.native.openUrl(kReadingClubUrl)),
              ),
              ListTile(
                leading: const Icon(Icons.history_rounded),
                title: const Text('历史版本'),
                subtitle: Text('当前版本 ${c.version}'),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => ReleasesPage(controller: c),
                  ),
                ),
              ),
            ]),
          ],
        ),
      ),
    );
  }
}

class _CacheClearTile extends StatefulWidget {
  final ReaderController controller;
  final double horizontalPadding;
  const _CacheClearTile({
    required this.controller,
    this.horizontalPadding = 4,
  });
  @override
  State<_CacheClearTile> createState() => _CacheClearTileState();
}

class _CacheClearTileState extends State<_CacheClearTile> {
  ({int files, int bytes})? _stats;
  bool _clearing = false;

  @override
  void initState() {
    super.initState();
    unawaited(_refresh());
  }

  Future<void> _refresh() async {
    final s = await widget.controller.cacheStats();
    if (mounted) setState(() => _stats = s);
  }

  Future<void> _confirmAndClear() async {
    if (_clearing) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        title: const Text('清理应用缓存？'),
        content: const Text('将清理封面图片缓存与首页列表缓存，不会删除已下载的电子书或退出当前账号。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogCtx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogCtx, true),
            child: const Text('立即清理'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _clearing = true);
    try {
      final freed = await widget.controller.clearCaches();
      await _refresh();
      widget.controller.say(
        freed > 0 ? '已清理缓存，释放 ${fileSize(freed)}' : '缓存已是干净状态',
      );
    } finally {
      if (mounted) setState(() => _clearing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = _stats;
    final subtitle = _clearing
        ? '正在清理…'
        : s == null
        ? '统计中…'
        : s.bytes == 0
        ? '暂无缓存占用'
        : '封面与首页缓存 ${fileSize(s.bytes)}（${s.files} 个文件）';
    return ListTile(
      dense: false,
      minTileHeight: 56,
      minVerticalPadding: 2,
      contentPadding: EdgeInsets.symmetric(horizontal: widget.horizontalPadding),
      leading: const Icon(Icons.cleaning_services_outlined),
      title: const Text('清理缓存'),
      subtitle: Text(subtitle),
      trailing: const Icon(Icons.chevron_right_rounded),
      onTap: _clearing ? null : _confirmAndClear,
    );
  }
}

class ErrorPanel extends StatelessWidget {
  final String message;
  final VoidCallback onRetry;
  const ErrorPanel({super.key, required this.message, required this.onRetry});
  @override
  Widget build(BuildContext context) => Card(
    color: Theme.of(context).colorScheme.errorContainer,
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Row(
        children: [
          Expanded(
            child: Text(
              message,
              style: TextStyle(
                color: Theme.of(context).colorScheme.onErrorContainer,
              ),
            ),
          ),
          IconButton(
            onPressed: onRetry,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
    ),
  );
}

class BookmarksPage extends StatefulWidget {
  final ReaderController controller;
  const BookmarksPage({super.key, required this.controller});

  @override
  State<BookmarksPage> createState() => _BookmarksPageState();
}

class _BookmarksPageState extends State<BookmarksPage> {
  @override
  void initState() {
    super.initState();
    if (widget.controller.loggedIn) {
      unawaited(widget.controller.loadBookmarks(pushLocal: true));
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    return Scaffold(
      appBar: AppBar(
        title: const Text('我的收藏'),
        actions: [
          if (c.loggedIn)
            IconButton(
              tooltip: '同步云端收藏',
              onPressed: c.bookmarksLoading
                  ? null
                  : () => c.loadBookmarks(pushLocal: true),
              icon: const Icon(Icons.sync_rounded),
            ),
        ],
      ),
      body: SafeArea(
        child: ListenableBuilder(
          listenable: c,
          builder: (context, _) {
            final books = c.bookmarks;
            final scheme = Theme.of(context).colorScheme;
            final syncLabel = !c.loggedIn
                ? '未登录 · 当前仅保存在本机，登录后自动同步到 Z-Library 账号'
                : c.bookmarksLoading
                ? '正在与 Z-Library 账号同步收藏…'
                : c.bookmarksError.isNotEmpty
                ? '同步失败：${c.bookmarksError}'
                : '已同步至 Z-Library 账号（${books.length} 本）· 下拉可刷新';
            if (c.bookmarksLoading && books.isEmpty) {
              return const Center(child: CircularProgressIndicator());
            }
            return Column(
              children: [
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 8,
                  ),
                  color: scheme.surfaceContainerLow,
                  child: Row(
                    children: [
                      Icon(
                        c.loggedIn
                            ? (c.bookmarksError.isNotEmpty
                                  ? Icons.cloud_off_rounded
                                  : Icons.cloud_done_outlined)
                            : Icons.phone_android_rounded,
                        size: 16,
                        color: c.bookmarksError.isNotEmpty
                            ? scheme.error
                            : scheme.primary,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          syncLabel,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ),
                    ],
                  ),
                ),
                if (c.bookmarksLoading) const LinearProgressIndicator(minHeight: 2),
                Expanded(
                  child: RefreshIndicator(
                    onRefresh: () => c.loadBookmarks(pushLocal: true),
                    child: books.isEmpty
                        ? ListView(
                            children: [
                              const SizedBox(height: 120),
                              Center(
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 32,
                                  ),
                                  child: Text(
                                    c.loggedIn
                                        ? (c.bookmarksError.isNotEmpty
                                              ? '收藏同步失败：${c.bookmarksError}\n下拉可重试'
                                              : '还没有收藏，可在书籍详情页点「收藏」添加')
                                        : '还没有收藏。登录后收藏会双向同步到你的 Z-Library 账号，换设备登录也能看到。',
                                    textAlign: TextAlign.center,
                                    style: Theme.of(context)
                                        .textTheme
                                        .bodyMedium,
                                  ),
                                ),
                              ),
                            ],
                          )
                        : ListView.builder(
                            padding: const EdgeInsets.all(12),
                            itemCount: books.length,
                            itemBuilder: (context, index) {
                              final book = books[index];
                              return BookTile(
                                book,
                                key: ValueKey(book.ref),
                                downloaded: c.isBookDownloaded(book),
                                onTap: () => showBookDetails(context, c, book),
                                trailing: IconButton(
                                  tooltip: '取消收藏',
                                  icon: const Icon(Icons.bookmark_rounded),
                                  onPressed: () => guarded(context, () async {
                                    await c.toggleBookmark(book);
                                  }),
                                ),
                              );
                            },
                          ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

Future<void> showBookDetails(
  BuildContext context,
  ReaderController c,
  Book initial,
) async {
  // 未登录时看不了详情（服务端要求登录），先引导登录；登录成功后直接继续打开详情。
  if (!c.loggedIn) {
    final ok = await showLogin(context, c);
    if (!ok || !c.loggedIn || !context.mounted) return;
  }
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => BookDetailsSheet(controller: c, initial: initial),
  );
}

class BookDetailsSheet extends StatefulWidget {
  final ReaderController controller;
  final Book initial;
  const BookDetailsSheet({
    super.key,
    required this.controller,
    required this.initial,
  });
  @override
  State<BookDetailsSheet> createState() => _BookDetailsSheetState();
}

class _BookDetailsSheetState extends State<BookDetailsSheet> {
  late Book book;
  bool titleExpanded = false;
  bool loading = true;
  bool _previewLoading = false;
  String error = '';
  List<Book> _formats = const [];
  List<Book> _similar = const [];
  int _loadToken = 0;

  @override
  void initState() {
    super.initState();
    book = widget.initial;
    unawaited(load());
  }

  Future<void> _switchEdition(Book next) async {
    setState(() {
      book = next;
      loading = true;
      error = '';
      _formats = const [];
      _similar = const [];
    });
    await load(target: next);
  }

  /// 调用 Z-Library 官方在线阅读器试读（不经过下载通道，不扣每日下载额度，未登录也可试读）。
  Future<void> _openOnlinePreview(BuildContext context) async {
    if (_previewLoading) return;
    final c = widget.controller;
    setState(() => _previewLoading = true);
    try {
      final url = await c.onlineReadUrl(book);
      if (!mounted || !context.mounted) return;
      if (url == null || url.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('这本书暂不支持 Z-Library 官方在线试读，可直接下载后阅读')),
        );
        return;
      }
      final fallbackBookUrl = (c.activeOrigin.isNotEmpty && book.hash.isNotEmpty)
          ? (book.id.isNotEmpty
                ? '${c.activeOrigin}/book/${Uri.encodeComponent(book.id)}/${Uri.encodeComponent(book.hash)}'
                : '${c.activeOrigin}/book/${Uri.encodeComponent(book.hash)}')
          : null;
      await Navigator.push<void>(
        context,
        MaterialPageRoute(
          builder: (_) => WebViewPage(
            url: url,
            title: '在线试读 · ${book.title}',
            session: c.session,
            extraCookieOrigin: c.activeOrigin,
            extraCookies: c.api.transport.cookies(c.activeOrigin),
            fallbackBookPageUrl: fallbackBookUrl,
            allowZoom: true,
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _previewLoading = false);
    }
  }

  Future<void> load({Book? target}) async {
    final seed = target ?? book;
    final token = ++_loadToken;
    // 并行拉取其他格式版本与相似推荐（弱网失败静默忽略，不影响主详情）。
    if (seed.downloadable) {
      unawaited(() async {
        try {
          final results = await Future.wait([
            widget.controller
                .bookFormats(seed)
                .catchError((_) => const <Book>[]),
            widget.controller
                .similarBooks(seed)
                .catchError((_) => const <Book>[]),
          ]);
          if (!mounted || token != _loadToken) return;
          setState(() {
            _formats = results[0];
            _similar = results[1];
          });
        } catch (_) {}
      }());
    }
    try {
      final detailed = await widget.controller.details(seed);
      if (!mounted || token != _loadToken) return;
      setState(() => book = detailed);
      // 详情接口已用 book.hash 拉过一次 HTML；只有内部因 hash 不匹配换了版本时，
      // 才补查一次原始搜索结果的 hash，避免对同一个 hash 重复发请求。
      if (book.commentCount == 0 &&
          seed.hash.isNotEmpty &&
          seed.hash != book.hash) {
        try {
          final probe = Book.fromJson({
            ...book.toJson(),
            'hash': seed.hash,
          });
          final c = await widget.controller.bookComments(probe);
          if (c.total > 0 && mounted && token == _loadToken) {
            book = Book.fromJson({
              ...book.toJson(),
              'commentCount': c.total,
            });
          }
        } catch (_) {}
      }
    } catch (e) {
      // 未登录逛书时如果线路不支持匿名拉详情，保留已有卡片信息平滑展示，不弹出报错条。
      if (token == _loadToken &&
          (widget.controller.loggedIn || seed.title.trim().isEmpty)) {
        error = '$e';
      }
    } finally {
      if (mounted && token == _loadToken) setState(() => loading = false);
    }
  }

  /// 选择要加入的书单并加入（与「收藏」是两件事）。
  Future<void> _addToBooklist(BuildContext context) async {
    final c = widget.controller;
    if (c.myBooklistPage == null) await c.loadMyBooklists();
    if (!mounted || !context.mounted) return;
    final lists = c.myBooklistPage?.lists ?? const <Booklist>[];
    if (lists.isEmpty) {
      c.say('还没有书单，请先在「书单」页新建');
      return;
    }
    final picked = await showModalBottomSheet<Booklist>(
      context: context,
      builder: (d) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.all(16),
              child: Text(
                '选择要加入的书单',
                style: TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
            Flexible(
              child: ListView.builder(
                shrinkWrap: true,
                itemCount: lists.length,
                itemBuilder: (d, i) => ListTile(
                  leading: const Icon(Icons.collections_bookmark_outlined),
                  title: Text(lists[i].title),
                  subtitle: lists[i].quantity > 0
                      ? Text('${lists[i].quantity} 本')
                      : null,
                  onTap: () => Navigator.pop(d, lists[i]),
                ),
              ),
            ),
          ],
        ),
      ),
    );
    if (picked == null) return;
    try {
      await c.addBookToBooklist(book, picked);
    } catch (e) {
      c.say('$e');
    }
  }

  @override
  Widget build(BuildContext context) => FractionallySizedBox(
    heightFactor: .92,
    child: SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        22,
        4,
        22,
        28 + MediaQuery.paddingOf(context).bottom,
      ),
      child: SelectionArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                LayoutBuilder(
                  builder: (context, _) {
                    final width = MediaQuery.sizeOf(context).width < 500
                        ? 78.0
                        : 100.0;
                    return BookCover(book, width: width, height: width * 1.45);
                  },
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      LayoutBuilder(
                        builder: (context, constraints) {
                          final style = DefaultTextStyle.of(context).style
                              .merge(
                                Theme.of(context).textTheme.titleLarge
                                    ?.copyWith(fontSize: 20, height: 1.25),
                              );
                          final measure = TextPainter(
                            text: TextSpan(text: book.title, style: style),
                            maxLines: 2,
                            ellipsis: '…',
                            textDirection: Directionality.of(context),
                            textScaler: MediaQuery.textScalerOf(context),
                            locale: Localizations.maybeLocaleOf(context),
                          )..layout(maxWidth: constraints.maxWidth);
                          final overflows = measure.didExceedMaxLines;
                          measure.dispose();
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                book.title,
                                style: style,
                                maxLines: titleExpanded ? null : 2,
                                overflow: titleExpanded
                                    ? TextOverflow.visible
                                    : TextOverflow.ellipsis,
                              ),
                              if (overflows)
                                TextButton(
                                  onPressed: () => setState(
                                    () => titleExpanded = !titleExpanded,
                                  ),
                                  child: Text(
                                    titleExpanded ? '收起书名' : '展开完整书名',
                                  ),
                                ),
                            ],
                          );
                        },
                      ),
                      const SizedBox(height: 8),
                      InkWell(
                        onTap:
                            book.author.trim().isEmpty &&
                                book.authorProfile.isEmpty
                            ? null
                            : () => Navigator.push<void>(
                                context,
                                MaterialPageRoute(
                                  builder: (_) => AuthorPage(
                                    controller: widget.controller,
                                    author: book.author,
                                    authorProfile: book.authorProfile,
                                  ),
                                ),
                              ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Flexible(
                              child: Text(
                                book.author.isEmpty ? '作者信息暂缺' : book.author,
                                style: Theme.of(context).textTheme.titleMedium
                                    ?.copyWith(
                                      color:
                                          book.author.trim().isEmpty &&
                                              book.authorProfile.isEmpty
                                          ? null
                                          : Theme.of(context)
                                                .colorScheme
                                                .primary,
                                    ),
                              ),
                            ),
                            if (book.author.trim().isNotEmpty ||
                                book.authorProfile.isNotEmpty) ...[
                              const SizedBox(width: 4),
                              Icon(
                                Icons.open_in_new,
                                size: 13,
                                color: Theme.of(context).colorScheme.primary,
                              ),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(height: 8),
                      // 书籍评价：点评分看评论；推荐/不推荐投票。
                      Row(
                        children: [
                          InkWell(
                            onTap: () => Navigator.push<void>(
                              context,
                              MaterialPageRoute(
                                builder: (_) => ReviewsPage(
                                  controller: widget.controller,
                                  book: book,
                                  commentCount: book.commentCount,
                                ),
                              ),
                            ),
                            borderRadius: BorderRadius.circular(12),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 4,
                              ),
                              decoration: BoxDecoration(
                                color: Theme.of(context).colorScheme.primary
                                    .withValues(alpha: .08),
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.star_rounded,
                                    size: 15,
                                    color: Theme.of(context)
                                        .colorScheme
                                        .primary,
                                  ),
                                  const SizedBox(width: 4),
                                  Text(
                                    // 评价（打分人数）与评论（文字条数）分开列出。
                                    [
                                      if (book.ratingCount > 0)
                                        '${book.rating.toStringAsFixed(1)} · ${book.ratingCount} 人评价',
                                      if (book.commentCount > 0)
                                        '${book.commentCount} 条评论',
                                      if (book.ratingCount == 0 &&
                                          book.commentCount == 0)
                                        '查看评论',
                                    ].join(' · '),
                                    style: Theme.of(context).textTheme.bodySmall
                                        ?.copyWith(
                                          color: Theme.of(context)
                                              .colorScheme
                                              .primary,
                                        ),
                                  ),
                                  const SizedBox(width: 2),
                                  Icon(
                                    Icons.chevron_right,
                                    size: 14,
                                    color: Theme.of(context)
                                        .colorScheme
                                        .primary,
                                  ),
                                ],
                              ),
                            ),
                          ),
                          const Spacer(),
                          if (book.id.isNotEmpty) ...[
                            IconButton(
                              tooltip: '推荐',
                              icon: const Icon(
                                Icons.thumb_up_alt_outlined,
                                size: 18,
                              ),
                              onPressed: () => guarded(context, () async {
                                await widget.controller.voteBook(book, 1);
                                if (context.mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(content: Text('已推荐这本书')),
                                  );
                                }
                              }),
                            ),
                            IconButton(
                              tooltip: '不推荐',
                              icon: const Icon(
                                Icons.thumb_down_alt_outlined,
                                size: 18,
                              ),
                              onPressed: () => guarded(context, () async {
                                await widget.controller.voteBook(book, -1);
                                if (context.mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(content: Text('已提交评价')),
                                  );
                                }
                              }),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 6,
                        children: [
                          if (book.extension.isNotEmpty) Pill(book.extension),
                          if (book.size.isNotEmpty) Pill(book.size),
                          if (book.year.isNotEmpty) Pill(book.year),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            LayoutBuilder(
              builder: (context, constraints) {
                final saved = widget.controller.bookmarked(book);
                final existingDownload =
                    widget.controller.completedDownloadFor(book);
                final actions = <Widget>[
                  IconButton.outlined(
                    tooltip: saved ? '取消收藏' : '收藏',
                    onPressed: () => guarded(context, () async {
                      await widget.controller.toggleBookmark(book);
                      if (mounted) setState(() {});
                    }),
                    icon: Icon(saved ? Icons.bookmark : Icons.bookmark_border),
                  ),
                  IconButton.outlined(
                    tooltip: '加入书单',
                    onPressed: () => _addToBooklist(context),
                    icon: const Icon(Icons.playlist_add),
                  ),
                  if (book.downloadable)
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                      ),
                      onPressed: _previewLoading
                          ? null
                          : () => guarded(
                              context,
                              () => _openOnlinePreview(context),
                            ),
                      icon: _previewLoading
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(
                              Icons.chrome_reader_mode_outlined,
                              size: 18,
                            ),
                      label: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          _previewLoading ? '获取中…' : '在线试读',
                          maxLines: 1,
                          softWrap: false,
                        ),
                      ),
                    ),
                  if (existingDownload != null) ...[
                    FilledButton.icon(
                      style: FilledButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                      ),
                      onPressed: () => guarded(context, () async {
                        if (await widget.controller.native
                            .fileAvailable(existingDownload.uri)) {
                          await widget.controller.native
                              .openFile(existingDownload);
                        } else {
                          if (!context.mounted) return;
                          final queued = await requestBookDownload(
                            context,
                            widget.controller,
                            book,
                          );
                          if (queued && context.mounted) Navigator.pop(context);
                        }
                      }),
                      icon: const Icon(Icons.menu_book_rounded, size: 18),
                      label: const FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text('直接打开', maxLines: 1, softWrap: false),
                      ),
                    ),
                    IconButton.outlined(
                      tooltip: '重新下载',
                      onPressed: () => guarded(context, () async {
                        final queued = await requestBookDownload(
                          context,
                          widget.controller,
                          book,
                        );
                        if (queued && context.mounted) Navigator.pop(context);
                      }),
                      icon: const Icon(Icons.download_rounded, size: 18),
                    ),
                  ] else
                    FilledButton.icon(
                      style: FilledButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                      ),
                      onPressed: () => guarded(context, () async {
                        final queued = await requestBookDownload(
                          context,
                          widget.controller,
                          book,
                        );
                        if (queued && context.mounted) Navigator.pop(context);
                      }),
                      icon: const Icon(Icons.download_rounded, size: 18),
                      label: const FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text('下载', maxLines: 1, softWrap: false),
                      ),
                    ),
                ];
                if (constraints.maxWidth <
                    300 * MediaQuery.textScalerOf(context).scale(1)) {
                  return Wrap(spacing: 8, runSpacing: 8, children: actions);
                }
                return Row(
                  children: [
                    actions.first,
                    for (var i = 1; i < actions.length; i++) ...[
                      const SizedBox(width: 8),
                      // 图标按钮（加入书单、重新下载）保持紧凑尺寸，避免挤压文字按钮。
                      if (actions[i] is IconButton)
                        actions[i]
                      else
                        Expanded(
                          child: SizedBox(height: 46, child: actions[i]),
                        ),
                    ],
                  ],
                );
              },
            ),
            const SizedBox(height: 16),
            if (loading) const LinearProgressIndicator(),
            if (error.isNotEmpty) ErrorPanel(message: error, onRetry: load),
            if (_formats.isNotEmpty) ...[
              Text('其他格式版本', style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  for (final alt in _formats)
                    ActionChip(
                      avatar: const Icon(Icons.swap_horiz_rounded, size: 16),
                      label: Text(
                        [
                          if (alt.extension.isNotEmpty)
                            alt.extension.toUpperCase()
                          else
                            '其他版本',
                          if (alt.size.isNotEmpty) alt.size,
                          if (alt.year.isNotEmpty) alt.year,
                        ].join(' · '),
                      ),
                      onPressed: () => _switchEdition(alt),
                    ),
                ],
              ),
              const SizedBox(height: 16),
            ],
            if (book.description.isNotEmpty) ...[
              Text('内容简介', style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 8),
              Text(book.description),
            ],
            if (book.publisher.isNotEmpty ||
                book.isbn.isNotEmpty ||
                book.language.isNotEmpty) ...[
              const SizedBox(height: 22),
              Text('图书信息', style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 10),
              if (book.publisher.isNotEmpty) InfoRow('出版社', book.publisher),
              if (book.isbn.isNotEmpty) InfoRow('ISBN', book.isbn),
              if (book.language.isNotEmpty) InfoRow('语言', book.language),
            ],
            if (_similar.isNotEmpty) ...[
              const SizedBox(height: 22),
              Text('相似图书', style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 10),
              SizedBox(
                height: 186,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: _similar.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 10),
                  itemBuilder: (context, index) {
                    final item = _similar[index];
                    return SizedBox(
                      width: 96,
                      child: InkWell(
                        borderRadius: BorderRadius.circular(10),
                        onTap: () =>
                            showBookDetails(context, widget.controller, item),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            BookCover(item, width: 96, height: 134),
                            const SizedBox(height: 6),
                            Text(
                              item.title,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.bodySmall
                                  ?.copyWith(height: 1.2),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ],
        ),
      ),
    ),
  );
}

class InfoRow extends StatelessWidget {
  final String label, value;
  const InfoRow(this.label, this.value, {super.key});
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 7),
    child: Row(
      children: [
        SizedBox(width: 70, child: Text(label)),
        Expanded(child: Text(value)),
      ],
    ),
  );
}

/// 删除历史记录：让用户选择只删本地，还是同时删云端。
Future<void> confirmDeleteHistory(
  BuildContext context,
  ReaderController c,
  Book book,
) async {
  final choice = await showDialog<String>(
    context: context,
    builder: (d) => AlertDialog(
      title: const Text('删除这条历史记录？'),
      content: Text(
        '《${book.title}》\n\n'
        '本地删除：只在本机隐藏，账户里的下载历史仍保留。\n'
        '云端删除：同时从账户的下载历史中移除（已下载的文件不受影响）。',
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(d), child: const Text('取消')),
        TextButton(
          onPressed: () => Navigator.pop(d, 'local'),
          child: const Text('本地删除'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(d, 'cloud'),
          child: const Text('云端删除'),
        ),
      ],
    ),
  );
  if (choice == null || !context.mounted) return;
  if (choice == 'local') {
    await guarded(context, () => c.hideHistory(book));
  } else {
    await guarded(context, () => c.deleteHistoryRemote(book));
  }
}

Future<void> showHistory(BuildContext context, ReaderController c) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => FractionallySizedBox(
      heightFactor: .92,
      child: AnimatedBuilder(
        animation: c,
        builder: (context, _) {
          final page = c.visibleHistoryPage;
          late final Widget content;
          if (c.historyLoading && page == null) {
            content = const Center(child: CircularProgressIndicator());
          } else if (page == null) {
            content = Center(
              child: FilledButton(
                onPressed: c.loadHistory,
                child: const Text('加载历史记录'),
              ),
            );
          } else if (page.books.isEmpty) {
            content = const EmptyState(
              icon: Icons.history_rounded,
              title: '暂无云端历史',
              message: '完成下载后，账户历史会在这里显示。',
            );
          } else {
            final hasMore = page.page < page.totalPages;
            content = NotificationListener<ScrollNotification>(
              onNotification: (notification) {
                final current = c.historyPage;
                if (notification.metrics.axis == Axis.vertical &&
                    notification.metrics.extentAfter < 300 &&
                    current != null &&
                    current.page < current.totalPages &&
                    !c.historyLoading) {
                  unawaited(c.loadHistory(page: current.page + 1));
                }
                return false;
              },
              child: ListView.separated(
                padding: EdgeInsets.fromLTRB(
                  16,
                  4,
                  16,
                  22 + MediaQuery.paddingOf(context).bottom,
                ),
                itemCount: page.books.length + (hasMore ? 1 : 0),
                separatorBuilder: (_, __) => const SizedBox(height: 10),
                itemBuilder: (context, i) {
                  if (i >= page.books.length) {
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Center(
                        child: OutlinedButton.icon(
                          onPressed: c.historyLoading
                              ? null
                              : () => c.loadHistory(page: page.page + 1),
                          icon: const Icon(Icons.expand_more_rounded),
                          label: Text(
                            c.historyLoading ? '加载中…' : '加载更多历史记录',
                          ),
                        ),
                      ),
                    );
                  }
                  return BookTile(
                    page.books[i],
                    onTap: () => showBookDetails(context, c, page.books[i]),
                    showDownloadDate: true,
                  );
                },
              ),
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 0, 16, 12),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        page == null || page.books.isEmpty
                            ? '账户下载历史'
                            : '账户下载历史（${page.books.length}）',
                        style: Theme.of(context).textTheme.headlineSmall,
                      ),
                    ),
                    if (page != null && page.page < page.totalPages)
                      TextButton(
                        onPressed: c.historyLoading || c.historyLoadingAll
                            ? null
                            : () => c.loadAllHistory(),
                        child: Text(c.historyLoadingAll ? '加载中…' : '加载全部'),
                      ),
                  ],
                ),
              ),
              if (c.historyError.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: ErrorPanel(
                    message: c.historyError,
                    onRetry: c.loadHistory,
                  ),
                ),
              Expanded(child: content),
            ],
          );
        },
      ),
    ),
  );
}

Future<void> showDirectory(BuildContext context, ReaderController c) {
  return showModalBottomSheet<void>(
    context: context,
    builder: (_) => Padding(
      padding: const EdgeInsets.fromLTRB(24, 0, 24, 28),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('下载目录', style: Theme.of(context).textTheme.headlineSmall),
          const SizedBox(height: 8),
          const Text('下载完成后，文件会出现在这个目录中。Android 会记住你授予的目录权限。'),
          const SizedBox(height: 18),
          Card(
            child: ListTile(
              leading: const Icon(Icons.folder_rounded),
              title: Text(c.directory),
              subtitle: const Text('当前目录'),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () {
                Navigator.pop(context);
                guarded(context, c.chooseDirectory);
              },
            ),
          ),
          const SizedBox(height: 10),
          OutlinedButton.icon(
            onPressed: () {
              Navigator.pop(context);
              guarded(context, c.resetDirectory);
            },
            icon: const Icon(Icons.restore_rounded),
            label: const Text('恢复应用默认目录'),
          ),
        ],
      ),
    ),
  );
}

/// 字体微调滑块：左侧标注「默认 100%」，右侧显示当前值，点击数值可复位。
class _TuningSlider extends StatelessWidget {
  final String label;
  final double value, min, max;
  final int divisions;
  final ValueChanged<double> onChanged;
  final VoidCallback onEnd;
  const _TuningSlider({
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.divisions,
    required this.onChanged,
    required this.onEnd,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final pct = '${(value * 100).round()}%';
    final isDefault = (value - 1.0).abs() < .001;
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(label, style: theme.textTheme.bodySmall),
              const SizedBox(width: 6),
              Text(
                '默认 100%',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const Spacer(),
              if (!isDefault)
                GestureDetector(
                  onTap: () {
                    onChanged(1.0);
                    onEnd();
                  },
                  child: Text(
                    pct,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.primary,
                      decoration: TextDecoration.underline,
                    ),
                  ),
                )
              else
                Text(pct, style: theme.textTheme.bodySmall),
            ],
          ),
          Slider(
            value: value.clamp(min, max),
            min: min,
            max: max,
            divisions: divisions,
            label: pct,
            onChanged: onChanged,
            onChangeEnd: (_) => onEnd(),
          ),
        ],
      ),
    );
  }
}

/// 字体选项的显示名。
/// 在补丁字体与内置远程字体里找字体。
RemoteFont? _findFont(ReaderController c, String id) {
  for (final f in c.allRemoteFonts) {
    if (f.id == id) return f;
  }
  return null;
}

String _fontLabel(ReaderController c, String id) {
  if (id == kBuiltinRecommendedFontId) return '霞鹜文楷（推荐）';
  if (id == 'system') return '跟随系统默认';
  if (id == 'serif') return '宋体风格 · 衬线';
  final f = _findFont(c, id);
  if (f != null) {
    final needDownload =
        f.urls.isNotEmpty && !c.installedRemoteFonts.contains(id);
    return '${f.title}${needDownload ? ' · 需下载' : ''}';
  }
  return id;
}

/// 固定高度的字体选择弹窗：从底部固定位置弹出，条目多时上下滚动。
Future<void> _showFontPicker(BuildContext context, ReaderController c) {
  final importedIds = {for (final f in c.importedFonts) f.id};
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (sheetContext) => SizedBox(
      height: 400,
      child: AnimatedBuilder(
        animation: c,
        builder: (context, _) => ListView(
          children: [
            ListTile(
              dense: true,
              leading: const Icon(Icons.file_upload_outlined, size: 20),
              title: const Text('导入本地字体'),
              subtitle: const Text(
                '支持 TTF / OTF / TTC，仅保存在本机',
                style: TextStyle(fontSize: 11),
              ),
              onTap: () {
                Navigator.pop(sheetContext);
                unawaited(c.importFont());
              },
            ),
            const Divider(height: 1),
            _fontTile(context, c, kBuiltinRecommendedFontId),
            _fontTile(context, c, 'system'),
            _fontTile(context, c, 'serif'),
            for (final f in c.allRemoteFonts)
              _fontTile(
                context,
                c,
                f.id,
                removable: importedIds.contains(f.id),
              ),
          ],
        ),
      ),
    ),
  );
}

Widget _fontTile(
  BuildContext context,
  ReaderController c,
  String id, {
  bool removable = false,
}) {
  final selected = c.fontFamily == id;
  return ListTile(
    dense: true,
    leading: Icon(
      selected ? Icons.check_circle_rounded : Icons.circle_outlined,
      size: 20,
      color: selected
          ? Theme.of(context).colorScheme.primary
          : Theme.of(context).colorScheme.onSurfaceVariant,
    ),
    title: Text(_fontLabel(c, id)),
    selected: selected,
    trailing: removable
        ? IconButton(
            icon: const Icon(Icons.delete_outline, size: 18),
            tooltip: '移除已导入字体',
            onPressed: () => unawaited(c.removeRemoteFont(id)),
          )
        : null,
    onTap: () {
      Navigator.pop(context);
      unawaited(c.selectFontFamily(id));
    },
  );
}

Future<void> showTheme(BuildContext context, ReaderController c) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => AnimatedBuilder(
      animation: c,
      builder: (context, _) => ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * .82,
        ),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 4, 24, 32),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('外观', style: Theme.of(context).textTheme.headlineSmall),
              const SizedBox(height: 14),
              Text('字体', style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 8),
              InkWell(
                onTap: () => _showFontPicker(context, c),
                borderRadius: BorderRadius.circular(4),
                child: InputDecorator(
                  decoration: const InputDecoration(
                    labelText: '字体样式',
                    border: OutlineInputBorder(),
                    suffixIcon: Icon(Icons.arrow_drop_down),
                  ),
                  child: Text(
                    _fontLabel(c, c.fontFamily),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
              if (c.fontBusy != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Row(
                    children: [
                      const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '正在下载字体“${_findFont(c, c.fontBusy!)?.title ?? ''}”…',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ),
                    ],
                  ),
                ),
              if (c.fontError.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    c.fontError,
                    style: Theme.of(context).textTheme.bodySmall
                        ?.copyWith(color: Theme.of(context).colorScheme.error),
                  ),
                ),
              if (_findFont(c, c.fontFamily) != null &&
                  c.installedRemoteFonts.contains(c.fontFamily))
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton.icon(
                    onPressed: () =>
                        unawaited(c.removeRemoteFont(c.fontFamily)),
                    icon: const Icon(Icons.delete_outline, size: 16),
                    label: Text(
                      _findFont(c, c.fontFamily)?.urls.isEmpty == true
                          ? '移除已导入字体'
                          : '移除已下载字体',
                    ),
                  ),
                ),
              const SizedBox(height: 8),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 12,
                ),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.surfaceContainerHighest
                      .withValues(alpha: .5),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Text(
                  '字体预览：读一本好书，慢享一段时光。',
                  style: TextStyle(
                    fontFamily: c.fontFamily == 'system' ? null : c.fontFamily,
                    fontSize: 17,
                    letterSpacing: (c.fontWidth - 1.0) * 6.0,
                  ),
                ),
              ),
              const SizedBox(height: 8),
              _TuningSlider(
                label: '字体大小',
                value: c.fontScale,
                min: .85,
                max: 1.35,
                divisions: 10,
                onChanged: c.setFontScale,
                onEnd: () => unawaited(c.persist()),
              ),
              _TuningSlider(
                label: '字体宽度',
                value: c.fontWidth,
                min: .85,
                max: 1.25,
                divisions: 8,
                onChanged: c.setFontWidth,
                onEnd: () => unawaited(c.persist()),
              ),
              _TuningSlider(
                label: '字体粗细',
                value: c.fontWeightScale,
                min: .7,
                max: 1.4,
                divisions: 7,
                onChanged: c.setFontWeightScale,
                onEnd: () => unawaited(c.persist()),
              ),
              const SizedBox(height: 18),
              Text('显示模式', style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 4),
              RadioListTile<ThemeMode>(
                value: ThemeMode.system,
                groupValue: c.theme,
                onChanged: (v) {
                  if (v != null) unawaited(c.setTheme(v));
                },
                title: const Text('跟随系统'),
                secondary: const Icon(Icons.brightness_auto_rounded),
              ),
              RadioListTile<ThemeMode>(
                value: ThemeMode.light,
                groupValue: c.theme,
                onChanged: (v) {
                  if (v != null) unawaited(c.setTheme(v));
                },
                title: const Text('浅色模式'),
                secondary: const Icon(Icons.light_mode_rounded),
              ),
              RadioListTile<ThemeMode>(
                value: ThemeMode.dark,
                groupValue: c.theme,
                onChanged: (v) {
                  if (v != null) unawaited(c.setTheme(v));
                },
                title: const Text('深色模式'),
                secondary: const Icon(Icons.dark_mode_rounded),
              ),
              const Divider(height: 24),
              Text('主题风格', style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 8),
              _AppearanceChoice(
                value: 'classic',
                selected: c.themeStyle,
                title: '经典暖纸（默认）',
                subtitle: '原有暖纸配色、轻量卡片与紧凑布局。',
                onTap: c.setThemeStyle,
              ),
              _AppearanceChoice(
                value: 'glass',
                selected: c.themeStyle,
                title: '液态玻璃',
                subtitle: '护眼渐变光斑背景、磨砂半透明卡片与玻璃悬浮导航。',
                previewColor: c.glassTint != 0
                    ? (Color(c.glassTint).computeLuminance() < .05
                          ? Color(c.glassTint)
                          : HSLColor.fromColor(Color(c.glassTint))
                                .withLightness(
                                  Theme.of(context).brightness ==
                                          Brightness.dark
                                      ? .18
                                      : .90,
                                )
                                .toColor())
                    : c.glassGradient > 0
                    ? kGlassGradients[c.glassGradient - 1].first
                    : null,
                onTap: c.setThemeStyle,
              ),
              if (c.themeStyle == 'glass') ...[
                const SizedBox(height: 4),
                Text(
                  '玻璃背景 · 渐变',
                  style: Theme.of(context).textTheme.titleSmall
                      ?.copyWith(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    _DefaultTintDot(
                      selected: c.glassTint == 0 && c.glassGradient == 0,
                      onTap: () => unawaited(c.setGlassGradient(0)),
                    ),
                    for (var i = 0; i < kGlassGradients.length; i++)
                      _GradientDot(
                        colors: kGlassGradients[i],
                        selected: c.glassTint == 0 && c.glassGradient == i + 1,
                        onTap: () => unawaited(c.setGlassGradient(i + 1)),
                      ),
                  ],
                ),
                const SizedBox(height: 10),
                Text(
                  '玻璃背景 · 纯色',
                  style: Theme.of(context).textTheme.titleSmall
                      ?.copyWith(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    // 内置纯色 + 补丁追加的纯色（例如纯黑背景）。
                    for (final tint in {
                      ...kGlassTints,
                      for (final t in c.patchGlassTints) t.color,
                    })
                      _AccentDot(
                        color: tint,
                        selected: c.glassTint == tint,
                        onTap: () => unawaited(c.setGlassTint(tint)),
                      ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  '渐变是多种颜色过渡，纯色是单一颜色背景。',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                const SizedBox(height: 8),
              ],
              _AppearanceChoice(
                value: 'custom',
                selected: c.themeStyle,
                title: '自选配色',
                subtitle: '统一圆角与浅色卡片，点下面的颜色就能任意换主题色。',
                onTap: c.setThemeStyle,
              ),
              if (c.themeStyle == 'custom') ...[
                const SizedBox(height: 4),
                Text(
                  '主题色',
                  style: Theme.of(context).textTheme.titleSmall
                      ?.copyWith(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    // 常用色在前；补丁下发的配色预设追加在后面。
                    for (final color in {
                      ...kAccentColors,
                      for (final preset in c.patchColorPresets) preset.color,
                    })
                      _AccentDot(
                        color: color,
                        selected: c.accentColor == color,
                        onTap: () => unawaited(c.setAccentColor(color)),
                      ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  '常用颜色在前，点一下立即生效。',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                const SizedBox(height: 8),
              ],
              _AppearanceChoice(
                value: 'eink',
                selected: c.themeStyle,
                title: '墨水屏纸面',
                subtitle: '黑白灰高对比、无动画，适合墨水屏。',
                onTap: c.setThemeStyle,
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

/// 自选配色的常用色（前面的更常用）。
const kAccentColors = <int>[
  0xff1e88e5, // 天空蓝
  0xff43a047, // 森绿
  0xff00897b, // 青绿
  0xff8e24aa, // 紫罗兰
  0xffe53935, // 朱红
  0xfffb8c00, // 橙色
  0xff3949ab, // 靛蓝
  0xffd81b60, // 玫瑰粉
  0xff6d4c41, // 咖啡棕
  0xff546e7a, // 蓝灰
  0xff7cb342, // 草绿
  0xfffbc02d, // 明黄
  0xff00acc1, // 青色
  0xff00838f, // 深青
  0xff9e9e9e, // 银灰
  0xff212121, // 墨黑
];

/// 液态玻璃背景的渐变预设（浅色模式展示色）。
const kGlassGradients = <List<Color>>[
  [Color(0xffd8e4f0), Color(0xffe0d8f0), Color(0xffdcdcee)], // 蓝紫
  [Color(0xffd8f0e8), Color(0xffd0e8e0), Color(0xffdcf0d8)], // 青绿
  [Color(0xfff0e4d0), Color(0xfff0dcc8), Color(0xfff0d8c8)], // 暖橙
];

/// 渐变圆点。
class _GradientDot extends StatelessWidget {
  final List<Color> colors;
  final bool selected;
  final VoidCallback onTap;
  const _GradientDot({
    required this.colors,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(22),
      onTap: onTap,
      child: Container(
        width: 40,
        height: 40,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: colors,
          ),
          border: Border.all(
            color: selected
                ? Theme.of(context).colorScheme.surface
                : Colors.white.withValues(alpha: .5),
            width: selected ? 4 : 1.5,
          ),
          boxShadow: selected
              ? [
                  BoxShadow(
                    color: colors.first.withValues(alpha: .45),
                    blurRadius: 12,
                    offset: const Offset(0, 3),
                  ),
                ]
              : null,
        ),
        child: selected
            ? const Icon(Icons.check_rounded, color: Colors.white, size: 20)
            : null,
      ),
    );
  }
}

/// 液态玻璃背景的可选色调（经典、差别明显的颜色）。
const kGlassTints = <int>[
  0xff4a7ba8, // 蓝
  0xff4a9a6a, // 绿
  0xffc08a3a, // 橙
  0xffc05a5a, // 红
  0xff8a5ab0, // 紫
  0xff3a9a9a, // 青
  0xffd0608a, // 粉
  0xff7a7a8a, // 灰
  // 经典暖纸色系（暖米黄 / 暖陶 / 暖棕 / 暖橄榄）
  0xffd9c39a, // 米黄
  0xffc9996a, // 暖陶
  0xffa08050, // 暖棕
  0xff8a9a5a, // 暖橄榄
];

/// 「默认」玻璃背景色调的圆点：渐变底 + 「默认」字样。
class _DefaultTintDot extends StatelessWidget {
  final bool selected;
  final VoidCallback onTap;
  const _DefaultTintDot({required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(22),
      onTap: onTap,
      child: Container(
        width: 48,
        height: 40,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: const Color(0xffd9e8e8),
          border: Border.all(
            color: selected
                ? Theme.of(context).colorScheme.surface
                : Colors.white.withValues(alpha: .5),
            width: selected ? 4 : 1.5,
          ),
          boxShadow: selected
              ? [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: .18),
                    blurRadius: 12,
                    offset: const Offset(0, 3),
                  ),
                ]
              : null,
        ),
        child: Center(
          child: Text(
            '默认',
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              fontWeight: FontWeight.w700,
              color: const Color(0xff4a6b6b),
            ),
          ),
        ),
      ),
    );
  }
}

/// 主题色小圆点。
class _AccentDot extends StatelessWidget {
  final int color;
  final bool selected;
  final VoidCallback onTap;
  const _AccentDot({
    required this.color,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final c = Color(color);
    return InkWell(
      borderRadius: BorderRadius.circular(22),
      onTap: onTap,
      child: Container(
        width: 40,
        height: 40,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: c,
          border: Border.all(
            color: selected
                ? Theme.of(context).colorScheme.surface
                : Colors.white.withValues(alpha: .5),
            width: selected ? 4 : 1.5,
          ),
          boxShadow: selected
              ? [
                  BoxShadow(
                    color: c.withValues(alpha: .45),
                    blurRadius: 12,
                    offset: const Offset(0, 3),
                  ),
                ]
              : null,
        ),
        child: selected
            ? const Icon(Icons.check_rounded, color: Colors.white, size: 20)
            : null,
      ),
    );
  }
}

class _AppearanceChoice extends StatelessWidget {
  final String value, selected, title, subtitle;
  final ValueChanged<String> onTap;
  final Color? previewColor;
  const _AppearanceChoice({
    required this.value,
    required this.selected,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.previewColor,
  });

  @override
  Widget build(BuildContext context) {
    final active = value == selected;
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color:
            previewColor ??
            (active
                ? colors.primaryContainer.withValues(alpha: .65)
                : colors.surfaceContainerHighest.withValues(alpha: .34)),
        borderRadius: BorderRadius.circular(18),
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: () => onTap(value),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: Theme.of(context).textTheme.titleSmall
                            ?.copyWith(fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
                if (active)
                  Icon(Icons.check_circle_rounded, color: colors.primary),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 历史记录条目：可选的日期头 + 封面 + 书名作者 + 格式/大小/时间 + 下载与删除操作。
///
/// 历史列表和「历史搜索」页共用，保证两边展示的字段完全一致。
/// [dateHeader] 为空时不显示日期头，此时时间会显示成完整的年月日时分。
class HistoryTile extends StatelessWidget {
  final Book book;
  final ReaderController controller;
  final String? dateHeader;
  const HistoryTile({
    super.key,
    required this.book,
    required this.controller,
    this.dateHeader,
  });

  static String _two(int value) => value.toString().padLeft(2, '0');

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final date = book.localDownloadTime;
    final time = date == null
        ? book.downloadedAt
        : dateHeader == null
        ? '${date.year}-${_two(date.month)}-${_two(date.day)} '
              '${_two(date.hour)}:${_two(date.minute)}'
        : TimeOfDay.fromDateTime(date).format(context);
    final meta = [
      book.extension,
      book.size,
      time,
    ].where((v) => v.isNotEmpty).join(' · ');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (dateHeader != null)
          Padding(
            padding: const EdgeInsets.only(top: 10, bottom: 4),
            child: Text(
              dateHeader!,
              style: TextStyle(
                fontSize: 13,
                color: Theme.of(context).colorScheme.primary,
              ),
            ),
          ),
        InkWell(
          onTap: () => showBookDetails(context, c, book),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Row(
              children: [
                BookCover(book, width: 40, height: 56),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        book.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      if (book.author.isNotEmpty)
                        Text(
                          book.author,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      Text(meta, style: Theme.of(context).textTheme.bodySmall),
                    ],
                  ),
                ),
                BookAction(book: book, controller: c),
                IconButton(
                  tooltip: '删除历史记录',
                  icon: const Icon(Icons.delete_outline, size: 19),
                  onPressed: () => confirmDeleteHistory(context, c, book),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// 下载历史的独立搜索页：按书名、作者、格式过滤已加载的历史记录。
class HistorySearchPage extends StatefulWidget {
  final ReaderController controller;
  const HistorySearchPage({super.key, required this.controller});

  @override
  State<HistorySearchPage> createState() => _HistorySearchPageState();
}

class _HistorySearchPageState extends State<HistorySearchPage> {
  final input = TextEditingController();
  final _scroll = ScrollController();
  bool _showActions = false;
  String query = '';

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
  }

  @override
  void dispose() {
    input.dispose();
    _scroll.removeListener(_onScroll);
    _scroll.dispose();
    super.dispose();
  }

  void _onScroll() {
    final show = _scroll.hasClients && _scroll.offset > 280;
    if (show != _showActions) setState(() => _showActions = show);
  }

  void _toTop() {
    if (!_scroll.hasClients) return;
    _scroll.animateTo(
      0,
      duration: const Duration(milliseconds: 320),
      curve: Curves.easeOutCubic,
    );
  }

  List<Book> _results(ReaderController c) {
    final all = c.visibleHistoryPage?.books ?? const <Book>[];
    final text = query.trim().toLowerCase();
    if (text.isEmpty) return all;
    return all.where((book) {
      return book.title.toLowerCase().contains(text) ||
          book.author.toLowerCase().contains(text) ||
          book.extension.toLowerCase().contains(text);
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    return AnimatedBuilder(
      animation: c,
      builder: (context, _) {
        final all = c.visibleHistoryPage?.books ?? const <Book>[];
        final results = _results(c);
        return Scaffold(
          appBar: AppBar(
            titleSpacing: 0,
            title: TextField(
              controller: input,
              autofocus: true,
              textInputAction: TextInputAction.search,
              onChanged: (value) => setState(() => query = value),
              decoration: InputDecoration(
                hintText: '搜书名、作者或格式',
                isDense: true,
                suffixIcon: query.isEmpty
                    ? null
                    : IconButton(
                        tooltip: '清空',
                        icon: const Icon(Icons.close, size: 18),
                        onPressed: () {
                          input.clear();
                          setState(() => query = '');
                        },
                      ),
              ),
            ),
          ),
          body: SafeArea(
            child: Stack(
              children: [
                results.isEmpty
                    ? ListView(
                        children: [
                          EmptyState(
                            icon: Icons.search_off_rounded,
                            title: query.isEmpty ? '还没有历史记录' : '没有匹配的记录',
                            message: query.isEmpty
                                ? '先到首页下载几本书，这里就会出现下载历史。'
                                : '「$query」在已加载的 ${all.length} 条记录里没有找到。'
                                      '可以回到列表，待加载更多后再搜。',
                          ),
                        ],
                      )
                    : ListView.separated(
                        controller: _scroll,
                        padding: const EdgeInsets.fromLTRB(16, 6, 16, 24),
                        itemCount: results.length,
                        separatorBuilder: (_, _) => const Divider(height: 1),
                        itemBuilder: (context, index) =>
                            HistoryTile(book: results[index], controller: c),
                      ),
                Positioned(
                  right: 16,
                  bottom: 16,
                  child: ScrollQuickActions(
                    visible: _showActions,
                    tag: 'history-search',
                    onTop: _toTop,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// 首页的一个分类页：标题 + 纵向瀑布流 + 换一批。
///
/// 和「热门推荐」平级，用 TabBarView 左右滑动切换，内部照常上下滚动。
class SectionGridTab extends StatefulWidget {
  final HomeSection spec;
  final ReaderController controller;
  final ScrollController scrollController;
  final VoidCallback onSearch;
  const SectionGridTab({
    super.key,
    required this.spec,
    required this.controller,
    required this.scrollController,
    required this.onSearch,
  });

  @override
  State<SectionGridTab> createState() => _SectionGridTabState();
}

class _SectionGridTabState extends State<SectionGridTab> {
  bool _refreshing = false;

  /// 刷新：短暂停顿显示转圈，然后换成新顺序并回到顶部。
  /// 纯本地操作，不受正在进行的分页加载影响。
  Future<void> _refresh() async {
    if (_refreshing) return;
    setState(() => _refreshing = true);
    await Future<void>.delayed(const Duration(milliseconds: 320));
    if (!mounted) return;
    widget.controller.shuffleSection(widget.spec);
    if (widget.scrollController.hasClients) {
      widget.scrollController.jumpTo(0);
    }
    if (mounted) setState(() => _refreshing = false);
  }

  @override
  void initState() {
    super.initState();
    // TabBarView 是懒构建的，第一次切到这个分类时才发请求，
    // 避免启动瞬间连打五个检索把线路打到限流。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final c = widget.controller;
      if (!c.sectionBooks.containsKey(widget.spec.id) &&
          !c.sectionLoading.contains(widget.spec.id)) {
        unawaited(c.loadSection(widget.spec));
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final spec = widget.spec;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final books = c.sectionBooks[spec.id] ?? const <Book>[];
    final loading = c.sectionLoading.contains(spec.id);
    final error = c.sectionErrors[spec.id] ?? '';
    return NotificationListener<ScrollNotification>(
      onNotification: (notification) {
        // 滑到接近底部就追加下一页，书单可以一直往下延伸。
        if (notification.metrics.axis == Axis.vertical &&
            notification.metrics.extentAfter < 500 &&
            c.sectionHasMore[spec.id] == true &&
            !c.sectionLoading.contains(spec.id)) {
          unawaited(c.loadMoreSection(spec));
        }
        return false;
      },
      child: RefreshIndicator(
        onRefresh: () => c.loadSection(spec),
        child: CustomScrollView(
          controller: widget.scrollController,
          slivers: [
            // 每个分区顶部都有搜索框，且会随内容一起滚走。
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 2),
              sliver: SliverToBoxAdapter(
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    alignment: Alignment.centerLeft,
                  ),
                  icon: const Icon(Icons.search),
                  label: const Text('搜书名、作者或关键词'),
                  onPressed: widget.onSearch,
                ),
              ),
            ),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(14, 6, 6, 0),
              sliver: SliverToBoxAdapter(
                child: Row(
                  children: [
                    // 分类名可能很长，用 Expanded 收紧并省略，
                    // 否则会把右边的刷新按钮挤出屏幕。
                    Expanded(
                      child: Text(
                        spec.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleLarge,
                      ),
                    ),
                    if (books.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(left: 8),
                        child: Text(
                          '已加载 ${books.length} 本',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ),
                    IconButton(
                      tooltip: '刷新',
                      onPressed: _refresh,
                      icon: _refreshing
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.refresh_rounded),
                    ),
                  ],
                ),
              ),
            ),
            if (books.isEmpty && (loading || c.probing))
              SliverFillRemaining(
                hasScrollBody: false,
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const CircularProgressIndicator(),
                      const SizedBox(height: 14),
                      Text(
                        c.probing ? '正在连接线路…' : '正在加载分类书籍…',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              )
            else if (error.isNotEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: EmptyState(
                  icon: Icons.cloud_off,
                  title: '这个分类没加载出来',
                  message: error,
                  action: '重试',
                  onAction: () => c.loadSection(spec),
                ),
              )
            else if (books.isEmpty)
              const SliverFillRemaining(
                hasScrollBody: false,
                child: EmptyState(
                  icon: Icons.search_off_rounded,
                  title: '暂无内容',
                  message: '换个分类看看，或者下拉重新加载。',
                ),
              )
            else ...[
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(14, 6, 14, 12),
                sliver: SliverGrid(
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 3,
                    crossAxisSpacing: 10,
                    mainAxisSpacing: 14,
                    childAspectRatio: .56,
                  ),
                  delegate: SliverChildBuilderDelegate((context, index) {
                    final book = books[index];
                    return InkWell(
                      borderRadius: BorderRadius.circular(8),
                      onTap: () => showBookDetails(context, c, book),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: LayoutBuilder(
                              builder: (context, constraints) => BookCover(
                                book,
                                width: constraints.maxWidth,
                                height: constraints.maxHeight,
                              ),
                            ),
                          ),
                          const SizedBox(height: 5),
                          Text(
                            book.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 12,
                              height: 1.3,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    );
                  }, childCount: books.length),
                ),
              ),
              SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.fromLTRB(
                    14,
                    6,
                    14,
                    24 + MediaQuery.paddingOf(context).bottom,
                  ),
                  child: Center(
                    child: loading
                        ? const Padding(
                            padding: EdgeInsets.all(8),
                            child: CircularProgressIndicator(),
                          )
                        : c.sectionHasMore[spec.id] == true
                        ? OutlinedButton.icon(
                            onPressed: () => c.loadMoreSection(spec),
                            icon: const Icon(Icons.expand_more_rounded),
                            label: const Text('加载更多'),
                          )
                        : Text(
                            '已经到底了 · 共 ${books.length} 本',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// 分区管理：拖动排序、删除、从线路官方分类里添加。
///
/// 整个面板是一个 CustomScrollView：分区用 SliverReorderableList（能跟着滚），
/// 802 个官方分类用 SliverList 懒构建，不会一次全渲染。
class SectionManagerSheet extends StatefulWidget {
  final ReaderController controller;
  const SectionManagerSheet({super.key, required this.controller});

  @override
  State<SectionManagerSheet> createState() => _SectionManagerSheetState();
}

class _SectionManagerSheetState extends State<SectionManagerSheet> {
  final _search = TextEditingController();
  String _filter = '';

  /// 官方分类的中文名，只覆盖常用的那批，其余直接显示原名。
  static const _zhNames = <int, String>{
    40: '建筑',
    42: '音乐',
    43: '摄影',
    44: '电影',
    45: '雕塑',
    55: '素描',
    56: '绘画',
    70: '商业金融',
    84: '参考工具',
    91: '真实犯罪',
    92: '战争与间谍',
    94: '生物学',
    95: '人类学',
    101: '遗传学',
    107: '动物学',
    111: '会计',
    113: '管理与领导力',
    114: '销售与营销',
    118: '个人理财',
    122: '投资',
    126: '分析化学',
    133: '生物化学',
    140: '漫画',
    141: '计算机与技术',
    144: '童话神话',
    149: '幽默',
    150: '文学与小说',
    151: '悬疑推理',
    153: '科幻奇幻',
    157: '动漫',
    159: '儿童读物',
    163: 'DC 漫画',
    164: '漫威',
    168: '算法与数据结构',
    169: '人工智能',
    172: '计算机图形',
    173: '计算机科学',
    175: '密码学',
    177: '数据库',
    186: 'Web 开发',
    187: '互联网',
    190: '媒体',
    192: '网络',
    194: '操作系统',
    198: '编程',
    199: '网络安全',
  };

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.controller.loadCategories();
    });
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  String _titleOf(ZlibCategory cat) => _zhNames[cat.id] ?? cat.name;

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return FractionallySizedBox(
      heightFactor: .92,
      child: AnimatedBuilder(
        animation: c,
        builder: (context, _) {
          final existing = c.sections.map((s) => s.categoryId).toSet();
          final filter = _filter.toLowerCase();
          final categories = c.zlibCategories.where((cat) {
            if (filter.isEmpty) return true;
            return _titleOf(cat).toLowerCase().contains(filter) ||
                cat.name.toLowerCase().contains(filter);
          }).toList();
          return Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 2, 8, 0),
                child: Row(
                  children: [
                    Expanded(
                      child: Text('管理分区', style: theme.textTheme.titleLarge),
                    ),
                    TextButton(
                      onPressed: c.resetSections,
                      child: const Text('恢复默认', style: TextStyle(fontSize: 12)),
                    ),
                    IconButton(
                      tooltip: '完成',
                      icon: const Icon(Icons.close, size: 20),
                      onPressed: () => Navigator.pop(context),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: CustomScrollView(
                  slivers: [
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(20, 0, 20, 6),
                      sliver: SliverToBoxAdapter(
                        child: Text(
                          '全部拖左侧手柄排序，垃圾桶删除；下面的官方分类点一下就能加进来。'
                          '「恢复默认」可一键回到首次安装时的顺序。',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ),
                    SliverReorderableList(
                      itemCount: c.sections.length,
                      onReorder: c.reorderSections,
                      // 默认拖动代理会带一层 elevation 阴影，看起来像一整块
                      // 灰色遮挡从下方浮起。这里改成不透明、无阴影的卡片。
                      proxyDecorator: (child, index, animation) => Material(
                        color: colors.surface,
                        elevation: 0,
                        shadowColor: Colors.transparent,
                        borderRadius: BorderRadius.circular(12),
                        clipBehavior: Clip.antiAlias,
                        child: child,
                      ),
                      itemBuilder: (context, index) {
                        final spec = c.sections[index];
                        // 不透明底色，避免拖动代理和下面的内容叠出灰影。
                        return Material(
                          key: ValueKey(spec.id),
                          color: colors.surface,
                          child: ListTile(
                            dense: true,
                            leading: ReorderableDragStartListener(
                              index: index,
                              child: const Icon(Icons.drag_handle, size: 20),
                            ),
                            title: Text(
                              spec.title,
                              style: const TextStyle(fontSize: 14),
                            ),
                            subtitle: Text(
                              spec.builtin
                                  ? '内置分区'
                                  : spec.isCategory
                                  ? '官方分类 #${spec.categoryId}'
                                  : '关键词：${spec.query}',
                              style: TextStyle(
                                fontSize: 11,
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                            trailing: spec.builtin
                                ? null
                                : IconButton(
                                    tooltip: '删除',
                                    icon: const Icon(
                                      Icons.delete_outline,
                                      size: 19,
                                    ),
                                    onPressed: () => c.removeSection(spec.id),
                                  ),
                          ),
                        );
                      },
                    ),
                    const SliverToBoxAdapter(child: Divider(height: 20)),
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
                      sliver: SliverToBoxAdapter(
                        child: Row(
                          children: [
                            Text('添加官方分类', style: theme.textTheme.titleMedium),
                            const SizedBox(width: 8),
                            if (c.categoriesLoading)
                              const SizedBox(
                                width: 14,
                                height: 14,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              ),
                            const Spacer(),
                            Text(
                              '${c.zlibCategories.length} 个',
                              style: theme.textTheme.bodySmall,
                            ),
                          ],
                        ),
                      ),
                    ),
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
                      sliver: SliverToBoxAdapter(
                        child: TextField(
                          controller: _search,
                          onChanged: (value) =>
                              setState(() => _filter = value.trim()),
                          decoration: const InputDecoration(
                            hintText: '搜分类，例如 小说 / 计算机 / Computer',
                            isDense: true,
                            prefixIcon: Icon(Icons.search, size: 18),
                          ),
                        ),
                      ),
                    ),
                    if (c.categoriesError.isNotEmpty)
                      SliverPadding(
                        padding: const EdgeInsets.all(20),
                        sliver: SliverToBoxAdapter(
                          child: Text(
                            c.categoriesError,
                            textAlign: TextAlign.center,
                            style: TextStyle(color: colors.error, fontSize: 12),
                          ),
                        ),
                      )
                    else if (categories.isEmpty)
                      SliverFillRemaining(
                        hasScrollBody: false,
                        child: Center(
                          child: c.categoriesLoading
                              ? const CircularProgressIndicator()
                              : Text(
                                  '没有匹配的分类',
                                  style: theme.textTheme.bodySmall,
                                ),
                        ),
                      )
                    else
                      SliverList.builder(
                        itemCount: categories.length,
                        itemBuilder: (context, index) {
                          final cat = categories[index];
                          final added = existing.contains(cat.id);
                          return ListTile(
                            dense: true,
                            title: Text(
                              _titleOf(cat),
                              style: const TextStyle(fontSize: 14),
                            ),
                            subtitle: Text(
                              cat.name,
                              style: TextStyle(
                                fontSize: 11,
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                            trailing: added
                                ? Text(
                                    '已添加',
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: colors.onSurfaceVariant,
                                    ),
                                  )
                                : IconButton(
                                    tooltip: '添加',
                                    icon: const Icon(
                                      Icons.add_circle_outline,
                                      size: 20,
                                    ),
                                    onPressed: () => c.addSection(
                                      HomeSection(
                                        'cat-${cat.id}',
                                        _titleOf(cat),
                                        '',
                                        categoryId: cat.id,
                                      ),
                                    ),
                                  ),
                          );
                        },
                      ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// 版本历史页：列出 Gitee 上的发行版，含版本号、时间、更新说明、下载入口。
class ReleasesPage extends StatefulWidget {
  final ReaderController controller;
  const ReleasesPage({super.key, required this.controller});

  @override
  State<ReleasesPage> createState() => _ReleasesPageState();
}

class _ReleasesPageState extends State<ReleasesPage> {
  final ScrollController _scroll = ScrollController();
  bool _showActions = false;
  String _query = '';
  int _matchIndex = 0;
  List<String> _abis = const [];
  final Map<String, GlobalKey> _cardKeys = {};

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // 每次进入都后台刷新（有缓存时先显示缓存，网络失败也不空白）。
      widget.controller.loadReleases();
      // 打开历史版本页时自动检查手机里缺少/已安装哪些补丁。
      widget.controller.checkPatches();
    });
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final abis = await widget.controller.native.supportedAbis();
      if (mounted) setState(() => _abis = abis);
    });
  }

  @override
  void dispose() {
    _scroll.removeListener(_onScroll);
    _scroll.dispose();
    super.dispose();
  }

  void _onScroll() {
    final show = _scroll.hasClients && _scroll.offset > 80;
    if (show != _showActions) setState(() => _showActions = show);
  }

  void _scrollToTop() {
    if (!_scroll.hasClients) return;
    _scroll.animateTo(
      0,
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeOut,
    );
  }

  Future<void> _openSearch() async {
    final input = TextEditingController(text: _query);
    final result = await showDialog<String>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('搜索版本'),
        content: TextField(
          controller: input,
          autofocus: true,
          decoration: const InputDecoration(hintText: '版本号或更新内容关键词'),
          onSubmitted: (value) => Navigator.pop(d, value),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(d, ''),
            child: const Text('清除'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(d, input.text),
            child: const Text('搜索'),
          ),
        ],
      ),
    );
    if (result == null || !mounted) return;
    setState(() {
      _query = result.trim();
      _matchIndex = 0;
    });
  }

  List<AppRelease> _filtered() {
    if (_query.isEmpty) return widget.controller.releases;
    final q = _query.toLowerCase();
    return widget.controller.releases
        .where(
          (r) =>
              r.version.toLowerCase().contains(q) ||
              r.name.toLowerCase().contains(q) ||
              r.body.toLowerCase().contains(q),
        )
        .toList();
  }

  void _jumpTo(int index, List<AppRelease> releases) {
    if (index < 0 || index >= releases.length) return;
    setState(() => _matchIndex = index);
    final target = _cardKeys[releases[index].tag]?.currentContext;
    if (target == null) return;
    Scrollable.ensureVisible(
      target,
      duration: const Duration(milliseconds: 250),
      curve: Curves.easeOut,
      alignment: .08,
    );
  }

  /// 把搜索词命中的片段高亮显示。
  Widget _highlighted(String text, TextStyle? style) {
    if (_query.isEmpty) return Text(text, style: style);
    final lower = text.toLowerCase();
    final q = _query.toLowerCase();
    final spans = <TextSpan>[];
    var start = 0;
    while (true) {
      final index = lower.indexOf(q, start);
      if (index < 0) break;
      if (index > start)
        spans.add(TextSpan(text: text.substring(start, index)));
      spans.add(
        TextSpan(
          text: text.substring(index, index + q.length),
          style: TextStyle(
            backgroundColor: const Color(0xffffd54f).withValues(alpha: .75),
            fontWeight: FontWeight.w700,
          ),
        ),
      );
      start = index + q.length;
    }
    if (spans.isEmpty) return Text(text, style: style);
    if (start < text.length) spans.add(TextSpan(text: text.substring(start)));
    return Text.rich(TextSpan(style: style, children: spans));
  }

  String _date(String iso) {
    if (iso.isEmpty) return '';
    final match = RegExp(r'^(\d{4})-(\d{2})-(\d{2})').firstMatch(iso);
    return match == null ? iso : '${match[1]}-${match[2]}-${match[3]}';
  }

  /// 固定在顶部的下载入口：所有版本共用这一组按钮。
  Widget _patchesCard(ThemeData theme, ReaderController c) {
    final colors = theme.colorScheme;
    final installedCount = c.patches
        .where((p) => isPatchInstalled(p, c.installedPatches))
        .length;
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 8, 8, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.extension_outlined, size: 18, color: colors.primary),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    c.patches.isEmpty
                        ? '版本补丁'
                        : '版本补丁 · 已安装 $installedCount/${c.patches.length}',
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                TextButton(
                  onPressed: c.patchesLoading ? null : c.checkPatches,
                  child: Text(c.patchesLoading ? '检查中…' : '检查补丁'),
                ),
              ],
            ),
            if (c.patchesError.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 2, bottom: 4, right: 6),
                child: Text(
                  c.patchesError,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.error,
                  ),
                ),
              ),
            if (c.patchesLoading && c.patches.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 8),
                child: LinearProgressIndicator(),
              )
            else if (c.patches.isEmpty && c.patchesError.isEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 2, bottom: 4, right: 12),
                child: Text(
                  '暂无补丁。小修复（比如官方换域名、补充配色）会通过这里下发，不用等新版本。',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              )
            else
              for (final patch in c.patches) _patchRow(theme, c, patch),
          ],
        ),
      ),
    );
  }

  Widget _patchRow(ThemeData theme, ReaderController c, AppPatch patch) {
    final colors = theme.colorScheme;
    final installed = isPatchInstalled(patch, c.installedPatches);
    final busy = c.patchBusy == patch.id;
    final meta = [
      patch.kindLabel,
      if (patch.size > 0) '${(patch.size / 1024).toStringAsFixed(1)} KB',
      if (installed) '已安装',
    ].join(' · ');
    return Padding(
      padding: const EdgeInsets.only(top: 8, right: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  patch.title,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (patch.description.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      patch.description,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(
                    meta,
                    style: theme.textTheme.bodySmall?.copyWith(fontSize: 11),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          if (installed)
            TextButton(
              onPressed: c.patchBusy != null
                  ? null
                  : () => c.removePatch(patch.id),
              child: const Text('移除'),
            )
          else
            FilledButton.tonal(
              style: FilledButton.styleFrom(
                minimumSize: const Size(64, 40),
                padding: const EdgeInsets.symmetric(horizontal: 14),
              ),
              onPressed: c.patchBusy != null
                  ? null
                  : () => c.installPatch(patch),
              child: Text(busy ? '安装中…' : '安装'),
            ),
        ],
      ),
    );
  }

  Widget _downloadCard(ThemeData theme, ReaderController c) {
    final update = c.latestUpdate();
    final abi = update?.abiFor(_abis);
    return Card(
      color: theme.colorScheme.primaryContainer.withValues(alpha: .35),
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (update != null) ...[
              Text(
                '发现新版本 v${update.version}',
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                _summary(update.body),
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                  height: 1.45,
                ),
              ),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: () => installReleaseUpdate(context, c, update),
                  icon: const Icon(Icons.system_update_alt, size: 18),
                  label: const Text('立即安装'),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                abi == null ? '该版本没有适配你手机的安装包，请用下面的方式手动安装' : '适配你的手机：$abi',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: abi == null
                      ? theme.colorScheme.error
                      : theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                '备用下载',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 6),
            ] else ...[
              Text(
                '当前已是最新版本 v${c.version}',
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 10),
            ],
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () =>
                        guarded(context, () => c.native.openUrl(netdiskUrl)),
                    child: const Text('网盘', maxLines: 1),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => guarded(
                      context,
                      () => c.native.openUrl(githubReleasesPage),
                    ),
                    child: const Text('GitHub', maxLines: 1),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => guarded(
                      context,
                      () => c.native.openUrl(giteeReleasesPage),
                    ),
                    child: const Text('Gitee', maxLines: 1),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              '网盘密码：$netdiskPassword',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _summary(String body) {
    final lines = releaseNotes(body)
        .split('\n')
        .where((line) => line.trim().isNotEmpty)
        .toList();
    if (lines.isEmpty) return '';
    return lines.take(3).join('\n');
  }

  Widget _releaseCard(
    ThemeData theme,
    ReaderController c,
    AppRelease release, {
    bool current = false,
  }) {
    final isCurrent = release.version == c.version;
    final text = releaseNotes(release.body);
    final date = _date(release.publishedAt);
    return Card(
      key: _cardKeys.putIfAbsent(release.tag, () => GlobalKey()),
      shape: current
          ? RoundedRectangleBorder(
              side: BorderSide(color: theme.colorScheme.primary, width: 2),
              borderRadius: BorderRadius.circular(12),
            )
          : null,
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: _highlighted(
                    release.name.isNotEmpty
                        ? release.name
                        : 'v${release.version}',
                    theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (isCurrent)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: theme.colorScheme.primaryContainer,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      '当前版本',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onPrimaryContainer,
                      ),
                    ),
                  ),
              ],
            ),
            if (date.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                '发布于 $date',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
            if (text.isNotEmpty) ...[
              const SizedBox(height: 10),
              _highlighted(
                text,
                theme.textTheme.bodyMedium?.copyWith(height: 1.5),
              ),
            ],
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('历史版本')),
      body: SafeArea(
        child: ListenableBuilder(
          listenable: c,
          builder: (context, _) {
            if (c.releasesLoading && c.releases.isEmpty) {
              return const Center(child: CircularProgressIndicator());
            }
            final releases = _filtered();
            return Stack(
              children: [
                RefreshIndicator(
                  onRefresh: c.loadReleases,
                  child: ListView(
                    controller: _scroll,
                    padding: const EdgeInsets.all(14),
                    children: [
                      _downloadCard(theme, c),
                      _patchesCard(theme, c),
                      if (_query.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 4),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  '搜索：$_query',
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: theme.colorScheme.onSurfaceVariant,
                                  ),
                                ),
                              ),
                              TextButton(
                                onPressed: () => setState(() {
                                  _query = '';
                                  _matchIndex = 0;
                                }),
                                child: const Text('清除'),
                              ),
                            ],
                          ),
                        ),
                      const SizedBox(height: 4),
                      if (releases.isEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 80),
                          child: Center(
                            child: Text(
                              _query.isEmpty
                                  ? '还没有版本记录，或暂时连不上更新源'
                                  : '没有匹配「$_query」的版本',
                            ),
                          ),
                        )
                      else
                        for (var i = 0; i < releases.length; i++)
                          _releaseCard(
                            theme,
                            c,
                            releases[i],
                            current:
                                _query.isNotEmpty &&
                                i == _matchIndex.clamp(0, releases.length - 1),
                          ),
                    ],
                  ),
                ),
                Positioned(
                  right: 16,
                  bottom: 16,
                  child: AnimatedSlide(
                    offset: _showActions ? Offset.zero : const Offset(0, .35),
                    duration: const Duration(milliseconds: 180),
                    curve: Curves.easeOut,
                    child: AnimatedOpacity(
                      opacity: _showActions ? 1 : 0,
                      duration: const Duration(milliseconds: 180),
                      child: IgnorePointer(
                        ignoring: !_showActions,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            if (_query.isNotEmpty) ...[
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 9,
                                  vertical: 4,
                                ),
                                decoration: BoxDecoration(
                                  color:
                                      theme.colorScheme.surfaceContainerHighest,
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: Text(
                                  '${releases.isEmpty ? 0 : _matchIndex.clamp(0, releases.length - 1) + 1}/${releases.length}',
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: theme.colorScheme.onSurfaceVariant,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 6),
                              FloatingActionButton.small(
                                heroTag: 'releases-prev',
                                tooltip: '上一个匹配',
                                onPressed: _matchIndex > 0
                                    ? () => _jumpTo(_matchIndex - 1, releases)
                                    : null,
                                backgroundColor:
                                    theme.colorScheme.surfaceContainerHighest,
                                foregroundColor:
                                    theme.colorScheme.onSurfaceVariant,
                                child: const Icon(
                                  Icons.keyboard_arrow_up,
                                  size: 20,
                                ),
                              ),
                              const SizedBox(height: 8),
                              FloatingActionButton.small(
                                heroTag: 'releases-next',
                                tooltip: '下一个匹配',
                                onPressed: _matchIndex < releases.length - 1
                                    ? () => _jumpTo(_matchIndex + 1, releases)
                                    : null,
                                backgroundColor:
                                    theme.colorScheme.surfaceContainerHighest,
                                foregroundColor:
                                    theme.colorScheme.onSurfaceVariant,
                                child: const Icon(
                                  Icons.keyboard_arrow_down,
                                  size: 20,
                                ),
                              ),
                              const SizedBox(height: 10),
                            ],
                            FloatingActionButton.small(
                              heroTag: 'releases-search',
                              tooltip: '搜索',
                              onPressed: _openSearch,
                              backgroundColor:
                                  theme.colorScheme.primaryContainer,
                              foregroundColor:
                                  theme.colorScheme.onPrimaryContainer,
                              child: const Icon(Icons.search, size: 20),
                            ),
                            const SizedBox(height: 10),
                            FloatingActionButton.small(
                              heroTag: 'releases-top',
                              tooltip: '回到顶部',
                              onPressed: _scrollToTop,
                              backgroundColor:
                                  theme.colorScheme.surfaceContainerHighest,
                              foregroundColor:
                                  theme.colorScheme.onSurfaceVariant,
                              child: const Icon(Icons.arrow_upward, size: 20),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// 应用内更新：下载适配当前手机的 APK，再调起系统安装。
/// 返回 true 表示已调起安装界面。
Future<bool> installReleaseUpdate(
  BuildContext context,
  ReaderController c,
  AppRelease release,
) async {
  final abis = await c.native.supportedAbis();
  final url = release.apkFor(abis);
  if (url == null) {
    if (context.mounted) {
      await showDialog<void>(
        context: context,
        builder: (d) => AlertDialog(
          title: const Text('没有适配的安装包'),
          content: Text(
            '这个版本没有适配你手机（${abis.join(' / ')}）的安装包，'
            '请用「网盘下载」或「Gitee 下载」手动安装。',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(d),
              child: const Text('知道了'),
            ),
          ],
        ),
      );
    }
    return false;
  }
  // 尽量获取官方 SHA-256 用于下载后完整性校验（超时不阻塞下载）。
  String? expectedSha256;
  try {
    expectedSha256 = await fetchExpectedApkSha256(
      release,
      abis,
    ).timeout(const Duration(seconds: 4));
  } catch (_) {}
  // 后台下载：进度条全局显示，不阻塞界面，支持断点续传。
  await c.startUpdateDownload(
    url,
    version: release.version,
    expectedSha256: expectedSha256,
  );
  return true;
}

/// 新版本更新弹窗，带两个下载入口和「以后不再弹出」勾选。
class UpdatePrompt extends StatefulWidget {
  final AppRelease release;
  final ReaderController controller;
  const UpdatePrompt({
    super.key,
    required this.release,
    required this.controller,
  });

  @override
  State<UpdatePrompt> createState() => _UpdatePromptState();
}

class _UpdatePromptState extends State<UpdatePrompt> {
  bool hide = false;

  void _close({bool install = false}) {
    Navigator.pop(context, (hide: hide, install: install));
  }

  void _open(String url) {
    final shouldHide = hide;
    Navigator.pop(context, (hide: shouldHide, install: false));
    unawaited(NativeBridge().openUrl(url));
  }

  @override
  Widget build(BuildContext context) {
    final text = releaseNotes(widget.release.body);
    final theme = Theme.of(context);
    return AlertDialog(
      title: Text('发现新版本 ${widget.release.version}'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (text.isNotEmpty)
              Text(text, maxLines: 8, overflow: TextOverflow.ellipsis),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => _open(netdiskUrl),
                    icon: const Icon(Icons.cloud_download_outlined, size: 16),
                    label: const Text('网盘'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => _open(widget.release.giteeUrl),
                    icon: const Icon(Icons.code, size: 16),
                    label: const Text('Gitee'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              '网盘密码：$netdiskPassword',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 8),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: hide,
              title: const Text('以后不再弹出更新提醒'),
              onChanged: (value) => setState(() => hide = value ?? false),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => _close(), child: const Text('以后再说')),
        FilledButton.icon(
          onPressed: () => _close(install: true),
          icon: const Icon(Icons.system_update_alt, size: 18),
          label: const Text('立即安装'),
        ),
      ],
    );
  }
}

/// 玻璃折射 shader（按 AndroidLiquidGlass / Godot 示例的 SDF 径向折射思路）。
/// 用 FlutterFragCoord() 取片段坐标，中心原样、边缘沿法线向内采样（四次方衰减）。
FragmentProgram? _lensProgram;
bool _lensProgramTried = false;

Future<void> _ensureLensProgram() async {
  if (_lensProgramTried) return;
  _lensProgramTried = true;
  if (!ImageFilter.isShaderFilterSupported) return;
  try {
    _lensProgram = await FragmentProgram.fromAsset('shaders/lens.frag');
  } catch (_) {
    _lensProgram = null;
  }
}

ImageFilter _lensFilter(Offset? centerPx, double halfPx) {
  final program = _lensProgram;
  if (program != null &&
      centerPx != null &&
      ImageFilter.isShaderFilterSupported) {
    try {
      final shader = program.fragmentShader();
      // uniform float 索引（忽略 sampler）：
      //   u_size(引擎注入)=0,1  u_center=2,3  u_radius=4  u_strength=5
      shader
        ..setFloat(2, centerPx.dx) // 控件中心（全屏物理像素）
        ..setFloat(3, centerPx.dy)
        ..setFloat(4, halfPx * 0.95) // 折射半径
        ..setFloat(5, halfPx * 1.6); // 边缘向内偏移强度
      return ImageFilter.shader(shader);
    } catch (_) {
      // 落到磨砂回退
    }
  }
  // 回退：透明磨砂玻璃
  return ImageFilter.blur(sigmaX: 6, sigmaY: 6);
}
