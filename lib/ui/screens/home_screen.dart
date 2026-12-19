import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../app/page_route.dart';
import '../../app/route.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart';

import '../../ui/screens/aggregated_home_screen.dart';
import '../../ui/components/app_layout.dart';
import '../../ui/components/app_bottom_navigation.dart';
import '../../domain/app_build.dart';
import '../../data/core_bridge.dart';
import '../../data/diary_service.dart';
import '../../data/frame_timing_log.dart';
import '../../ui/components/catalog_filters.dart';
import '../../ui/components/perf_probe.dart';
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
import '../components/catalog_header.dart';
import '../components/drama_grid_skeleton.dart';
import '../../ui/theme/design_tokens.dart';
import '../../ui/components/widgets.dart';
import './me_screen.dart';
import '../components/saved_library.dart';
import './starred_screen.dart';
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
import '../../ui/components/home_search_bar.dart';
import '../../ui/components/saved_library.dart';
import '../components/screen_header.dart';
import '../theme/weft_dimens.dart';
import '../theme/weft_tokens.dart';
import '../../state/home_feed_notifier.dart';
import '../../repository/app_repository.dart';
import '../components/discover_stage.dart';
import '../components/remote_1.dart';

part 'home_catalog.dart';
part 'home_controller.dart';
part 'home_lifecycle.dart';
part 'home_nav.dart';
part 'home_sections.dart';
part 'home_app_bar.dart';
part 'home_bootstrap.dart';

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
      // 分类延后一拍：见 _startupTimer 的说明。
      _startupTimer?.cancel();
      _startupTimer = Timer(const Duration(milliseconds: 240), () {
        if (mounted) _loadCategories();
      });
    } else {
      // initState 里同步写 provider state 会在构建期触发 Riverpod 的
      // 构建期修改 provider 的错误；延到首帧之后，行为不变但构建期不再改 state。
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _feed.setLoading(false);
      });
    }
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
    _startupTimer?.cancel();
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

  /// 首屏第二个请求（分类）的延后句柄。
  ///
  /// 冷启动时 `_load`（剧集）与 `_loadCategories`（分类）若在同一帧发起，
  /// 后发的那条要等前一条拿完原生侧的单锁——弱网下两条各 6~8s，排队后
  /// 第二条必然吃满 8s 预算超时。错开 240ms 让剧集先拿到锁，观感无差别。
  Timer? _startupTimer;
  late SourceSite _source;
  bool _allSources = false;
  // 站源整合：发现页默认走「同名合并」，同一部剧跨站源合成一条，
  // 点进详情显示有几条线路；需要看单个站源时切回「按站源浏览」。
  final _aggregate = AggregateController();

  /// 列表状态直接挂在 Notifier 上：屏幕读 `_feedState.xxx`，写走 `_feed.setXxx()`。
  /// 中间的转发 getter/setter 已收敛掉；重建由 build 里的
  /// `ref.watch(homeFeedProvider)` 驱动，字段写入不再需要 setState。
  HomeFeedNotifier get _feed => ref.read(homeFeedProvider.notifier);
  HomeFeedState get _feedState => ref.read(homeFeedProvider);

  int _tab = 0;
  final Set<int> _tabVisited = <int>{};
  // D5：首页三榜选中项。UI 骨架先上线，榜单数据接线留待真机视觉验收后迭代。
  int _highlightBoard = 0;
  final _categorySelections = <String, String>{};
  late final CatalogBrowser _browser;
  late final LibraryUpdater _updater;
  late final CatalogAutoUpdater _autoUpdater;
  final _changedSources = <String>{};
  final _selectedDramas = <String, Drama>{};
  Timer? _cacheRefreshTimer;
  bool _refreshingUpdatedCache = false;
  int _catalogRevision = 0;

  /// 发现页舞台「换一批」的偏移（每次挪一窗）。
  int _stageOffset = 0;

  /// 「值得一看」简介补全：列表缓存里的 description 大多为空（站源列表
  /// 接口不带），只给舞台展示的这几部各拉一次详情把简介填上。
  bool _warmingStageIntros = false;
  final Set<String> _stageIntroAsked = <String>{};

  /// 取回来的简介按剧 id 记住：`_load` 整体换列表（Go 缓存里仍没简介）
  /// 时补回去，不然刷一次分类/刷新又变成「暂无简介」。
  final Map<String, String> _stageIntroCache = <String, String>{};

  /// 每部剧已经试过几次：抛错/超时的下一轮再试一次（最多 2 次）；
  /// 拿到空简介的视为该剧确实没有简介，不再试。
  final Map<String, int> _stageIntroTries = <String, int>{};
  final _recentTaps = RepeatTapGate();
  String _sourceSignature = '';

  /// `_visible` 的最近一次结果。
  ///
  /// 同一帧里 `_stageVisible` / `_stageBillboard` / `_stageFeatured` /
  /// `_stageIntroPool` / `_catalog` 都会各调一次 `_visible`，每次都重新
  /// `where`+`sortCatalog`，而 `where` 里还逐项重算 `_hideVip → _group →
  /// store.sources → visibleValues`（每项重建一张 20 项哈希表）。
  /// ANR trace 实测主线程 7.9s 全卡在这条链上 → 缓存 + 循环外提不变量。
  String _visibleSig = '';
  List<Drama> _visibleMemo = const <Drama>[];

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
    if (_feedState.aggregateFirst) {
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
      _feedState.showRecommendations ? _recommendationCategory : _category;

  /// 当前站源能提供的全部分类（含「全部」）。
  ///
  /// 分类还在拉的时候先不显示本地推导出来的 `local:` 分类：那批是刚从缓存
  /// 剧集里刮出来的，等站源菜单回来会被另一批名字顶掉，整行 tabs 换脸——
  /// 看起来就像启动闪一下。菜单到位后再一起上，一次到位。
  List<CatalogCategory> get _allCategories => [
    CatalogCategory.all,
    if (_group.id == 'hongguo')
      const CatalogCategory(_recommendationCategory, '推荐'),
    for (final entry in _categories)
      if (entry.id.isNotEmpty &&
          !(_feedState.categoriesLoading && entry.local))
        entry,
  ];

  /// 分类 tabs 实际展示的项。
  ///
  /// 发现页原来那 6 个分类入口宫格已下线，勾选结果直接作用在这排 tabs 上：
  /// 勾过就只显示勾选的（按勾选顺序，最多 6 个）；一个都没勾就显示全集。
  /// 勾选的名字在当前站源里一个都对不上（换源/换分组）时回退全集，
  /// 避免整排 tabs 只剩一个「全部」。
  List<CatalogCategory> get _displayCategories {
    final picked = widget.store.discoverSections;
    if (picked.isEmpty) return _allCategories;
    final all = _allCategories;
    final byName = {for (final entry in all) entry.name: entry};
    final out = <CatalogCategory>[CatalogCategory.all];
    for (final name in picked) {
      final entry = byName[name];
      if (entry == null || entry.id == CatalogCategory.all.id) continue;
      if (out.any((existing) => existing.id == entry.id)) continue;
      out.add(entry);
    }
    return out.length > 1 ? out : all;
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    // 订阅列表状态：字段经 getter 用 ref.read 读取，必须在这里 watch 一次。
    ref.watch(homeFeedProvider);
    _reconcileScope();
    final sourceGroups = _sourceGroups;
    return LayoutBuilder(
      builder: (context, constraints) => PerfMark.wrap('homeb', () {
        final television = AppLayout.isTelevision(context);
        final desktop = constraints.maxWidth >= 840;
        final scaffold = Scaffold(
          // 悬浮胶囊：让 body 延伸到导航栏槽位下方，卡片内容可滚到胶囊
          // 背后并透过淡磨砂显示，胶囊才真正「浮」在内容上。否则 body
          // 被限制在导航栏上方，胶囊周围只会露出纯页面底色（无悬浮感）。
          // 列表底部已有 28px + 加载更多按钮的留白，末行不会被胶囊遮住。
          extendBody: !desktop && !television,
          // 设计稿首页没有 AppBar：内容从搜索框开始，站源切换与筛选收进
          // 搜索框右侧的一排小图标。电视端与其它 Tab 仍保留 AppBar——
          // 遥控需要明确的焦点行，二级页需要返回按钮。
          appBar: PerfMark.wrap(
            'appb',
            () => _buildAppBar(
              sourceGroups: sourceGroups,
              television: television,
              maxWidth: constraints.maxWidth,
            ),
          ),
          // 悬浮胶囊改造：body 铺满全屏（含底部手势区），胶囊改为浮在内容
          // 之上的 overlay。这样胶囊下方一直是滚动的卡片内容——图二的
          // 「胶囊浮在图片上」效果。此前胶囊放在 bottomNavigationBar 槽位，
          // 槽位高度把 body 顶上去，胶囊下方永远露一圈纯页面底色（用户反馈
          // 的「胶囊本体下方一圈底色」），怎么调材质都没用。
          body: Stack(
            children: [
              SafeArea(
                top: false,
                // 让内容铺到屏幕底，胶囊才真正浮在滚动内容之上。
                bottom: false,
                child: Padding(
                  // 内容铺满到屏幕底：胶囊下方会是滚动的卡片内容（图二效果），
                  // 不再是一圈空底色。各 tab 末尾已各自留出胶囊高度的留白。
                  padding: EdgeInsets.zero,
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
                  child: _tabStack(desktop: desktop, television: television),
                ),
              ],
            ),
          ),
          ),
          // 胶囊作为浮层叠在滚动内容之上：下方一直是卡片内容（图二效果），
          // 不再是 bottomNavigationBar 槽位留出的一圈空底色。
          if (!desktop && !television)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: _feedState.selectionMode
                  ? _selectionBar()
                  : PerfMark.wrap(
                      'navb',
                      () => AppBottomNavigation(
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
                    ),
            ),
        ],
      ),
          bottomNavigationBar: null,
        );
        if (!television && !_feedState.selectionMode) return scaffold;
        return PopScope(
          canPop:
              !_feedState.selectionMode &&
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
      }),
    );
  }
}
