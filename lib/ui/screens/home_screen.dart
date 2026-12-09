import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/page_route.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart';

import '../../ui/screens/aggregated_home_screen.dart';
import '../../ui/components/app_layout.dart';
import '../../ui/components/app_bottom_navigation.dart';
import '../../domain/app_build.dart';
import '../../data/core_bridge.dart';
import '../../ui/components/catalog_filters.dart';
import '../../feature/home/domain/catalog_browser.dart';
import '../../domain/catalog_sort.dart';
import '../../ui/components/catalog_sort_sheet.dart';
import '../../ui/screens/recommendations_screen.dart';
import '../../ui/screens/rankings_screen.dart';
import '../../ui/screens/detail_screen.dart';
import '../../ui/screens/playback_launch_screen.dart';
import '../../ui/screens/downloads_screen.dart';
import '../../data/local/local_store.dart';
import '../../ui/screens/local_video_screen.dart';
import '../../ui/screens/lan_screen.dart';
import '../../domain/models.dart';
import '../../ui/components/remote_widgets.dart';
import '../../ui/components/dramax_card.dart';
import '../../ui/theme/design_tokens.dart';
import '../../ui/components/widgets.dart';
import '../../ui/components/vip_icon.dart';
import './me_screen.dart';
import '../../ui/screens/modules_screen.dart';
import '../../ui/screens/settings_screen.dart';
import '../../ui/screens/profiles_screen.dart';
import '../../ui/components/search_input.dart';
import '../../ui/components/source_gate_dialog.dart';
import '../../ui/components/source_gate_taps.dart';
import '../../ui/screens/sources_screen.dart';
import '../../ui/screens/batch_download_screen.dart';
import '../../data/batch_downloads.dart';
import '../../ui/components/drama_actions.dart';
import '../../data/catalog_auto_updater.dart';
import '../../ui/components/catalog_search_panel.dart';
import '../../ui/components/drama_card_tile.dart';
import '../../data/library_updater.dart';
import '../../ui/components/saved_library.dart';
import '../components/screen_header.dart';
import '../theme/weft_dimens.dart';
import '../theme/weft_tokens.dart';
import '../../state/home_feed_notifier.dart';
import '../../repository/app_repository.dart';
import '../components/remote_1.dart';


part 'home_catalog.dart';
part 'home_controller.dart';
part 'home_lifecycle.dart';
part 'home_nav.dart';
part 'home_sections.dart';

class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key, required this.repository, required this.store});
  final AppRepository repository;
  final LocalStore store;
  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}


const _recommendationCategory = 'app:recommendations';

const tabDiscover = 0;
const tabFollow = 1;
const tabLocal = 2;
const tabMe = 3;
const tabCount = 4;

class _HomeScreenState extends ConsumerState<HomeScreen>
    with AutomaticKeepAliveClientMixin {
  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onCatalogScroll);
    _source = SourceSite.byId(widget.store.source);
    _allSources = widget.store.catalogView.allSources;
    _sourceSignature = widget.store.sources.map((site) => site.id).join(',');
    _browser = CatalogBrowser(widget.repository);
    _updater = LibraryUpdater(
      widget.repository,
      widget.store,
      onCatalogChanged: _catalogUpdated,
    )..addListener(_updateChanged);
    _updater.startWatching();
    _aggregate.addListener(_onAggregateChanged);
    _autoUpdater = CatalogAutoUpdater(widget.repository, widget.store);
    _autoUpdater.start();
    widget.store.addListener(_sourcesChanged);
    widget.repository.catalogUpdates.addListener(_metadataChanged);
    if (widget.store.sources.isNotEmpty) {
      // 冷启动先把远端快照灌进 Go 内存缓存，再做首帧读取。
      // 之前只在站源管理页手动点按钮才同步，App 一重启内存缓存就是空的，
      // 首屏只能现场联网抓——看起来就像快照根本没起作用。
      unawaited(_seedSnapshotThenLoad());
      _loadCategories();
    } else {
      _loading = false;
    }
  }

  /// 冷启动同步远端快照，再读缓存首帧。
  /// 同步失败不阻塞首屏：本地 catalogs.json 仍可作为兜底。
  Future<void> _seedSnapshotThenLoad() async {
    try {
      await widget.repository.syncCatalogSnapshot(
        widget.store.sources.map((site) => site.id).toList(),
      );
    } catch (_) {
      // 快照同步失败不影响后续本地缓存读取与现场抓取。
    }
    if (!mounted) return;
    _load(useCache: true);
  }

  @override
  void dispose() {
    _aggregate.dispose();
    _updater.removeListener(_updateChanged);
    _aggregate.removeListener(_onAggregateChanged);
    _updater.dispose();
    _autoUpdater.dispose();
    _cacheRefreshTimer?.cancel();
    widget.store.removeListener(_sourcesChanged);
    widget.repository.catalogUpdates.removeListener(_metadataChanged);
    unawaited(_browser.cancel());
    unawaited(widget.repository.cancelSuggestions());
    _debounce?.cancel();
    _search.dispose();
    _scroll.removeListener(_onCatalogScroll);
    _scroll.dispose();
    super.dispose();
  }

  int _updateSignature = 0;
  @override
  bool get wantKeepAlive => true;

  // 四 tab：发现 / 追剧 / 本地 / 我的。榜单并入发现页顶部，设置走「我的」二级页。
  final _search = TextEditingController();
  final _scroll = ScrollController();
  Timer? _debounce;
  late SourceSite _source;
  bool _allSources = false;
  // 站源整合：发现页默认走「同名合并」，同一部剧跨站源合成一条，
  // 点进详情显示有几条线路；需要看单个站源时切回「按站源浏览」。
  final _aggregate = AggregateController();
  bool get _aggregateFirst => _feedState.aggregateFirst;
  set _aggregateFirst(bool value) => _feed.patch(aggregateFirst: value);
  /// 列表状态挂在 Notifier 上；这里用 getter/setter 转发，
  /// 屏幕里 50 多处 `_items` / `_loading` 的读写写法不用改，
  /// 但重建由 `ref.watch(homeFeedProvider)` 驱动，不再需要 `setState`。
  HomeFeedNotifier get _feed => ref.read(homeFeedProvider.notifier);
  HomeFeedState get _feedState => ref.read(homeFeedProvider);

  List<Drama> get _items => _feedState.items;
  set _items(List<Drama> value) => _feed.setItems(value);
  bool get _loading => _feedState.loading;
  set _loading(bool value) => _feed.setLoading(value);
  bool get _loadingMore => _feedState.loadingMore;
  set _loadingMore(bool value) => _feed.setLoadingMore(value);
  bool get _hasMore => _feedState.hasMore;
  set _hasMore(bool value) => _feed.setHasMore(value);
  String? get _error => _feedState.error;
  set _error(String? value) => _feed.setError(value);
  int get _generation => _feedState.generation;
  set _generation(int value) => _feed.patch(generation: value);
  int _tab = 0;
  final Set<int> _tabVisited = <int>{};
  String get _submittedQuery => _feedState.submittedQuery;
  set _submittedQuery(String value) => _feed.setSubmittedQuery(value);
  final _categorySelections = <String, String>{};
  late final CatalogBrowser _browser;
  bool get _searchVisible => _feedState.searchVisible;
  set _searchVisible(bool value) => _feed.patch(searchVisible: value);
  bool get _categoriesLoading => _feedState.categoriesLoading;
  set _categoriesLoading(bool value) =>
      _feed.patch(categoriesLoading: value);
  String? get _categoriesError => _feedState.categoriesError;
  set _categoriesError(String? value) =>
      _feed.patch(categoriesError: value, clearCategoriesError: value == null);
  int get _categoryGeneration => _feedState.categoryGeneration;
  set _categoryGeneration(int value) =>
      _feed.patch(categoryGeneration: value);
  late final LibraryUpdater _updater;
  late final CatalogAutoUpdater _autoUpdater;
  final _changedSources = <String>{};
  final _selectedDramas = <String, Drama>{};
  Timer? _cacheRefreshTimer;
  bool _refreshingUpdatedCache = false;
  int _catalogRevision = 0;
  bool get _selectionMode => _feedState.selectionMode;
  set _selectionMode(bool value) => _feed.patch(selectionMode: value);
  bool get _showRecommendations => _feedState.showRecommendations;
  set _showRecommendations(bool value) =>
      _feed.patch(showRecommendations: value);
  final _recentTaps = RepeatTapGate();
  String _sourceSignature = '';
  /// 首页真正依赖的 store 字段签名。
  ///
  /// 原来 build 用 AnimatedBuilder(animation: widget.store) 监听整个 store，
  /// 它有 26 处 notify —— 后台追剧状态、导出设置、历史写入都会让整棵首页树
  /// 重建，滑动时一重建，可见卡片连带 DramaCover 全部重新注册监听，掉帧
  /// 就来自这里。改成只在下面这些字段真的变了才 setState。
  String _homeSignature = '';
  bool _catalogLoadScheduled = false;

  /// 自定义筛选范围（多选站源面板）。空集表示不限。
  ///
  /// 优先级规则：一旦用户在「筛选站源」里选过，筛选范围就是唯一的准绳 ——
  /// 切换按钮（按站源浏览）只在这个范围内轮转，分组下拉也只剩这些站源。
  /// 没设过筛选时一切照旧，切换按钮管全部站源。两套范围混用会让用户看到
  /// 「切到了某个源但刷新结果还是筛选后的那几个」这种对不上的现象。
  Set<String> get _scope {
    final selected = _aggregate.selectedSources;
    if (selected.isEmpty) return const <String>{};
    // 不再拿当前可见站源去裁剪用户的选择。播放返回、模块重载这类时刻
    // store.sources 会短暂重建，一旦用它过滤，用户勾的 51短剧会被判成
    // 「不在范围内」，表现出来就是筛选自己取消了、列表跳回全部站源。
    // 选择本身只在用户操作筛选面板时改变；不可见的源由渲染层过滤。
    return selected;
  }

  bool get _scoped => _scope.isNotEmpty;

  List<SourceSite> get _scopedSites {
    final scope = _scope;
    if (scope.isEmpty) return widget.store.sources;
    // 保持原顺序，不因筛选重排，避免列表位置跳。
    return widget.store.sources
        .where((source) => scope.contains(source.id))
        .toList();
  }

  List<SourceGroup> get _sourceGroups {
    final sites = _scopedSites;
    final groups = SourceGroup.fromSources(sites);
    return [
      if (groups.length > 1) SourceGroup('all', '全部站源', sites),
      ...groups,
    ];
  }

  SourceGroup get _group =>
      _sourceGroups
          .where((group) => group.id == (_allSources ? 'all' : _source.groupId))
          .firstOrNull ??
      SourceGroup(_source.groupId, _source.groupName, [_source]);
  bool get _onlineSearch => _group.sources.any((source) => source.onlineSearch);
  bool get _searchSuggestions =>
      _group.sources.any((source) => source.searchSuggestions);
  String get _searchHint {
    if (_aggregateFirst) {
      final sites = _scopedSites;
      final online = sites.where((source) => source.onlineSearch).toList();
      if (online.isEmpty) {
        return '筛选本机已更新剧库';
      }
      return online.length == sites.length
          ? '搜索已选 ${sites.length} 个站源'
          : '搜索 ${online.length} 个站源及本机剧库';
    }
    final online = _group.sources
        .where((source) => source.onlineSearch)
        .toList();
    if (online.isEmpty) {
      return '筛选本机已更新剧库';
    }
    final names = online.map((source) => source.name).join('、');
    return online.length == _group.sources.length
        ? '搜索$names'
        : '搜索$names及本机剧库';
  }

  String get _category => _categorySelections[_group.id] ?? '';
  List<CatalogCategory> get _categories => _browser.categories(_group);
  String get _displayCategory =>
      _showRecommendations ? _recommendationCategory : _category;
  List<CatalogCategory> get _displayCategories => [
    CatalogCategory.all,
    if (_group.id == 'hongguo')
      const CatalogCategory(_recommendationCategory, '推荐'),
    ..._categories.where((entry) => entry.id.isNotEmpty),
  ];

  @override
  Widget build(BuildContext context) {
      super.build(context);
      // 订阅列表状态：字段经 getter 用 ref.read 读取，必须在这里 watch 一次。
      ref.watch(homeFeedProvider);
      _reconcileScope();
      final sourceGroups = _sourceGroups;
      return LayoutBuilder(
      builder: (context, constraints) {
        final television = AppLayout.isTelevision(context);
        final desktop = constraints.maxWidth >= 840;
        final scaffold = Scaffold(
          appBar: AppBar(
            toolbarHeight: television ? 64 : null,
            titleSpacing: 12,
            title: _selectionMode
                ? const Text(
                    '选择短剧',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  )
                : _tab == 0
                ? PopupMenuButton<SourceGroup>(
                    key: const ValueKey('source-switch'),
                    tooltip: '切换站源',
                    enabled: sourceGroups.length > 1,
                    onSelected: _changeGroup,
                    itemBuilder: (_) => [
                      for (final group in sourceGroups)
                        PopupMenuItem(
                          value: group,
                          child: Row(
                            children: [
                              Expanded(child: Text(group.name)),
                              if (group.id == _group.id)
                                const Icon(Icons.check_rounded, size: 20),
                            ],
                          ),
                        ),
                    ],
                    child: SizedBox(
                      height: 48,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          // v5.1：DramaX 品牌标识（红黄渐变标记 + 字标），站源组名降为副标题。
                          Container(
                            width: 28,
                            height: 28,
                            decoration: BoxDecoration(
                              gradient: const LinearGradient(
                                colors: [WeftTokens.accent, WeftTokens.brand2],
                              ),
                              borderRadius: BorderRadius.circular(DramaX.rMd),
                            ),
                            child: const Icon(
                              Icons.play_arrow_rounded,
                              color: Colors.white,
                              size: 18,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              RichText(
                                text: TextSpan(
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w800,
                                    fontSize: 17,
                                    letterSpacing: -.3,
                                  ),
                                  children: [
                                    TextSpan(
                                      text: 'Drama',
                                      style: TextStyle(
                                        color: Theme.of(context)
                                            .colorScheme
                                            .onSurface,
                                      ),
                                    ),
                                    TextSpan(
                                      text: 'X',
                                      style: TextStyle(color: DramaX.brand),
                                    ),
                                  ],
                                ),
                              ),
                              ConstrainedBox(
                                constraints: const BoxConstraints(maxWidth: 110),
                                child: Text(
                                  _group.name,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 10,
                                    color: Theme.of(context)
                                        .colorScheme
                                        .onSurfaceVariant,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          if (sourceGroups.length > 1)
                            const Icon(Icons.expand_more_rounded, size: 18),
                        ],
                      ),
                    ),
                  )
                : const Text(appName),
            actions: [
              if (_selectionMode) ...[
                TextButton(
                  key: const ValueKey('clear-catalog-selection'),
                  onPressed: _selectedDramas.isEmpty
                      ? null
                      : () {
                          _selectedDramas.clear();
                          _selectionMode = false;
                        },
                  child: const Text('清空'),
                ),
                TextButton(
                  key: const ValueKey('cancel-catalog-selection'),
                  onPressed: _cancelSelection,
                  child: const Text('取消'),
                ),
              ] else ...[
                if (_tab == 1)
                  IconButton(
                    key: const ValueKey('follow-lan-sync'),
                    tooltip: '追剧同步',
                    onPressed: () => openLanSync(context),
                    icon: const Icon(Icons.sync_rounded),
                  ),
                if (_tab == 0) ...[
                  if (!_showRecommendations)
                    IconButton(
                      tooltip: '排序与筛选 · ${widget.store.catalogView.sort.label}',
                      onPressed: _chooseCatalogView,
                      color:
                          widget.store.catalogView.sort != CatalogSort.source ||
                              widget.store.catalogView.release.isNotEmpty
                          ? Theme.of(context).colorScheme.primary
                          : null,
                      icon: const Icon(Icons.sort_rounded),
                    ),
                  if (_tab == tabDiscover && _aggregateFirst) ...[
                    AggregateSourcePickerButton(
                      controller: _aggregate,
                      sources: widget.store.sources,
                      isAdult: _aggregate.adultView,
                    ),
                    AggregateToggleButton(controller: _aggregate),
                  ],
                  IconButton(
                    key: const ValueKey('open-rankings'),
                    tooltip: '榜单',
                    onPressed: widget.store.sources.isEmpty
                        ? null
                        : _openRankings,
                    icon: const Icon(Icons.leaderboard_outlined),
                  ),
                  // v5.1：投屏 / 设备互联入口，复用现成的 LAN 同步能力。
                  IconButton(
                    key: const ValueKey('open-cast'),
                    tooltip: '投屏 / 设备互联',
                    onPressed: () => openLanSync(context),
                    icon: const Icon(Icons.cast_rounded),
                    color: DramaX.brand,
                  ),
                  if (!_showRecommendations &&
                      widget.store.canDownload &&
                      widget.repository.supportsDownloads)
                    IconButton(
                      key: const ValueKey('select-catalog-dramas'),
                      tooltip: '多选下载',
                      onPressed: () => _selectionMode = true,
                      icon: const Icon(Icons.checklist_rounded),
                    ),
                  IconButton(
                    key: const ValueKey('toggle-search'),
                    tooltip: _searchVisible ? '收起搜索' : '搜索',
                    icon: Icon(
                      _searchVisible
                          ? Icons.search_off_rounded
                          : Icons.search_rounded,
                    ),
                    onPressed: _toggleSearch,
                  ),
                ],
                if (_tab == 0 &&
                    !_showRecommendations &&
                    constraints.maxWidth >= 400)
                  RefreshAction(
                    key: const ValueKey('catalog-refresh'),
                    loading:
                        _loading ||
                        _loadingMore ||
                        _categoriesLoading ||
                        _group.sources.any(
                          (source) => _updater.busy(source.id),
                        ),
                    tooltip: '更新剧库',
                    onPressed: widget.store.sources.isEmpty
                        ? null
                        : _refreshCatalog,
                  ),
                PopupMenuButton<String>(
                  tooltip: '更多',
                  onSelected: (value) {
                    if (value == 'update') {
                      _refreshCatalog();
                    } else if (value == 'aggregate') {
                      _aggregateFirst = !_aggregateFirst;
                    } else if (value == 'sources') {
                      _manageSources();
                    } else if (value == 'settings') {
                      Navigator.push(
                        context,
                        WeftPageRoute<void>(
                          builder: (_) => SettingsScreen(
                            repository: widget.repository,
                            store: widget.store,
                          ),
                        ),
                      );
                    } else if (value == 'users') {
                      Navigator.push(
                        context,
                        WeftPageRoute<void>(
                          builder: (_) => ProfilesScreen(store: widget.store),
                        ),
                      );
                    } else if (value == 'display') {
                      _chooseDisplayMode();
                    } else if (value == 'about') {
                      showAboutDialog(
                        context: context,
                        applicationName: appName,
                        applicationVersion: AppLayout.versionOf(context),
                        applicationIcon: const Icon(
                          Icons.play_circle_filled_rounded,
                          size: 48,
                          color: Color(0xFFFF765F),
                        ),
                        children: [
                          const Text('独立运行，打开即可浏览和播放。观看记录与追剧收藏保存在当前设备。'),
                        ],
                      );
                    }
                  },
                  itemBuilder: (_) => [
                    if (_tab == 0 &&
                        !_showRecommendations &&
                        constraints.maxWidth < 400)
                      PopupMenuItem(
                        value: 'update',
                        enabled:
                            widget.store.sources.isNotEmpty &&
                            !_group.sources.any(
                              (source) => _updater.busy(source.id),
                            ),
                        child: const Text('更新剧库'),
                      ),
                    if (_tab == tabDiscover && !_aggregateFirst)
                      const PopupMenuItem(
                        value: 'aggregate',
                        child: Text('切换到同名合并'),
                      ),
                    if (widget.repository.supportsSourceManagement)
                      const PopupMenuItem(
                        value: 'sources',
                        child: Text('站源管理'),
                      ),
                    const PopupMenuItem(value: 'users', child: Text('用户管理')),
                    const PopupMenuItem(
                      value: 'settings',
                      child: Text('设置与备份'),
                    ),
                    const PopupMenuItem(value: 'display', child: Text('界面模式')),
                    const PopupMenuItem(
                      value: 'about',
                      child: Text('关于$appName'),
                    ),
                  ],
                ),
              ],
              const SizedBox(width: 8),
            ],
          ),
          body: SafeArea(
            top: false,
            child: Row(
              children: [
                if (television) ...[
                  SizedBox(
                    width: 164,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(8, 24, 8, 12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (final entry in [
                            (Icons.explore_rounded, '发现'),
                            (Icons.bookmark_rounded, '追剧'),
                            (Icons.video_library_rounded, '本地'),
                            (Icons.person_rounded, '我的'),
                          ].indexed)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 14),
                              child: RemoteButton(
                                key: ValueKey('tv-nav-${entry.$1}'),
                                label: entry.$2.$2,
                                icon: entry.$2.$1,
                                selected: _tab == entry.$1,
                                autofocus: entry.$1 == 0,
                                onPressed: () => _onNavSelected(entry.$1),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                  const VerticalDivider(width: 1),
                ] else if (desktop) ...[
                  NavigationRail(
                    selectedIndex: _tab,
                    onDestinationSelected: _onNavSelected,
                    labelType: NavigationRailLabelType.all,
                    groupAlignment: -.8,
                    destinations: const [
                      NavigationRailDestination(
                        icon: Icon(Icons.explore_outlined),
                        selectedIcon: Icon(Icons.explore),
                        label: Text('发现'),
                      ),
                      NavigationRailDestination(
                        icon: Icon(Icons.bookmark_border_rounded),
                        selectedIcon: Icon(Icons.bookmark_rounded),
                        label: Text('追剧'),
                      ),
                      NavigationRailDestination(
                        icon: Icon(Icons.video_library_outlined),
                        selectedIcon: Icon(Icons.video_library_rounded),
                        label: Text('本地'),
                      ),
                      NavigationRailDestination(
                        icon: Icon(Icons.person_outline_rounded),
                        selectedIcon: Icon(Icons.person_rounded),
                        label: Text('我的'),
                      ),
                    ],
                  ),
                  const VerticalDivider(width: 1, thickness: 1),
                ],
                Expanded(
                  child: _tabStack(
                    desktop: desktop,
                    television: television,
                  ),
                ),
              ],
            ),
          ),
          bottomNavigationBar: desktop || television
              ? null
              : _selectionMode
              ? _selectionBar()
              : AppBottomNavigation(
                  selectedIndex: _tab,
                  onDestinationSelected: _onNavSelected,
                  destinations: const [
                    NavigationDestination(
                      icon: Icon(Icons.explore_outlined),
                      selectedIcon: Icon(Icons.explore),
                      label: '发现',
                    ),
                    NavigationDestination(
                      icon: Icon(Icons.bookmark_border_rounded),
                      selectedIcon: Icon(Icons.bookmark_rounded),
                      label: '追剧',
                    ),
                    NavigationDestination(
                      icon: Icon(Icons.video_library_outlined),
                      selectedIcon: Icon(Icons.video_library_rounded),
                      label: '本地',
                    ),
                    NavigationDestination(
                      icon: Icon(Icons.person_outline_rounded),
                      selectedIcon: Icon(Icons.person_rounded),
                      label: '我的',
                    ),
                  ],
                ),
        );
        if (!television && !_selectionMode) return scaffold;
        return PopScope(
          canPop:
              !_selectionMode &&
              (!television || _tab == 0 && _search.text.isEmpty),
          onPopInvokedWithResult: (didPop, result) {
            if (!didPop) _televisionBack();
          },
          child: CallbackShortcuts(
            bindings: {
              const SingleActivator(LogicalKeyboardKey.escape): () =>
                  Navigator.of(context).maybePop(),
              const SingleActivator(LogicalKeyboardKey.goBack): () =>
                  Navigator.of(context).maybePop(),
            },
            child: scaffold,
          ),
        );
      });
  }
}
