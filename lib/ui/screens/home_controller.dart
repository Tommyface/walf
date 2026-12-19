part of 'home_screen.dart';

extension HomeController on _HomeScreenState {
  Future<void> _load({
    bool more = false,
    bool useCache = false,
    bool force = false,
    bool cacheOnly = false,
  }) async {
    if (_feedState.showRecommendations) return;
    if (more && (_feedState.loading || _feedState.loadingMore || !_feedState.hasMore)) return;
    final generation = _feed.bumpGeneration();
    unawaited(widget.repository.cancelAggregate());
    final group = _group;
    final typed = _search.text.trim();
    final query = _onlineSearch
        ? (typed.isNotEmpty ? typed : _feedState.submittedQuery)
        : '';
    if (query.isNotEmpty) {
      useCache = false;
      cacheOnly = false;
    }
    _feed.patch(
      clearError: true,
      loadingMore: more,
      loading: !more,
      items: !more && query != _feedState.submittedQuery ? const [] : null,
    );
    if (query.isNotEmpty) _categorySelections[group.id] = '';
    void accept(CatalogPage result, {bool cached = false}) {
      if (!mounted || generation != _feedState.generation) return;
      // 「加载更多」时 result.items 是整个累积列表（7200+ 条）。全量交给
      // refreshDramas 会让它每次扫 7200 条 + 重编码 2000 条系列候选
      // （主 isolate 30–60ms，滚动时直接掉帧）。只把新到的/被替换的条目交出去。
      final previous = more
          ? <String, Drama>{for (final item in _feedState.items) item.id: item}
          : null;
      _feed.patch(
        items: result.items,
        hasMore: result.hasMore,
        submittedQuery: query,
        // 只有「缓存先出、后台仍在刷新」才保留转圈；其余情况一律收尾。
        // 之前这里把 cached && !fresh 直接赋给 loading，一旦后续请求被
        // 新一代请求顶掉（generation 变化直接 return），loading 就永远停在
        // true，界面无限转圈只能重启应用。
        loading: cached && !result.fresh,
        loadingMore: false,
        error: result.warning.isEmpty ? null : result.warning,
        clearError: result.warning.isEmpty,
      );
      // 缓存/snapshots 里的数据就是从本地库读出来的，再写回去只会
      // 多一次全量落盘，切 tab 时尤其明显。只有现场抓到的新数据才需要写。
      if (!cached) {
        final changed = previous == null
            ? result.items
            : [
                for (final item in result.items)
                  if (!identical(previous[item.id], item)) item,
              ];
        if (changed.isNotEmpty) {
          unawaited(
            saveUserChange(
              context,
              () => widget.store.refreshDramas(changed),
            ),
          );
        }
      }
    }

    try {
      final result = await _browser.load(
        group,
        category: _category,
        query: query,
        more: more,
        useCache: useCache,
        force: force,
        cacheOnly: cacheOnly,
        onCached: (result) => accept(result, cached: true),
      );
      accept(result);
    } catch (error) {
      if (!mounted || generation != _feedState.generation) return;
      _feed.patch(loading: false, loadingMore: false, error: error.toString());
    } finally {
      // 兜底：无论走哪条分支，这一代请求结束时都不能把转圈留在界面上。
      // 缓存回调可能先把 loading 置真，若真实请求被取消或抛错在
      // generation 校验处 return，就必须在这里收口。
      if (mounted && generation == _feedState.generation) {
        _feed.patch(loading: false, loadingMore: false);
      }
    }
  }

  void _changeSource(SourceSite source, {bool allSources = false}) {
    // 筛选范围优先：范围外的站源不允许被切换按钮选中。
    // 用户设定的筛选是明确意图，切换按钮只在圈定的范围内轮转。
    if (_scoped && !_scope.contains(source.id)) {
      return;
    }
    if (_source.id == source.id && _allSources == allSources) {
      return;
    }
    _debounce?.cancel();
    _search.clear();
    setState(() {
      _feed.patch(showRecommendations: false);
      _feed.patch(selectionMode: false);
      _selectedDramas.clear();
      _source = source;
      _allSources = allSources;
      _feed.patch(
        items: const [],
        hasMore: true,
        submittedQuery: '',
        clearError: true,
      );
    });
    unawaited(
      saveUserChange(
        context,
        () => widget.store.setCatalogSource(source.id, allSources: allSources),
      ),
    );
    if (_scroll.hasClients) {
      _scroll.jumpTo(0);
    }
    _load(useCache: true);
    // 与首屏同一策略：切源后先让剧集请求拿到锁，分类晚 240ms。
    _startupTimer?.cancel();
    _startupTimer = Timer(const Duration(milliseconds: 240), () {
      if (mounted) _loadCategories();
    });
  }

  void _searchChanged(String query) {
    _debounce?.cancel();
    _feed.patch(selectionMode: false);
    _selectedDramas.clear();
    if (_onlineSearch && (_feedState.loading || _feedState.loadingMore)) {
      _feed.bumpGeneration();
      unawaited(_browser.cancel());
      unawaited(widget.repository.cancelAggregate());
      _feed.patch(loading: false, loadingMore: false);
    }
    final typed = query.trim();
    if (typed.isEmpty && _feedState.submittedQuery.isNotEmpty) {
      _feed.setSubmittedQuery('');
    }
    if (_onlineSearch && typed.isEmpty) {
      _debounce = Timer(WeftDimens.debounceSearch, () => _load());
    }
  }

  void _submitSearch(String query) {
    if (_feedState.showRecommendations) {
      _feed.patch(showRecommendations: false);
      _categorySelections[_group.id] = '';
    }
    _feed.patch(selectionMode: false);
    _selectedDramas.clear();
    _search.text = query.trim();
    _feed.setSubmittedQuery(query.trim());
    _debounce?.cancel();
    if (_feedState.aggregateFirst) {
      // 只重置列表会话态，不重建 provider——重建会把持久化的视图模式冲回默认。
      _feed.resetForSearch();
    }
    if (_search.text.isNotEmpty) {
      unawaited(
        saveUserChange(
          context,
          () => widget.store.rememberSearch(_search.text),
        ),
      );
    }
    if (_onlineSearch) {
      _load();
    } else {
      _feed.resetForSearch();
    }
  }

  Future<void> _chooseCatalogView() async {
    final selected = await chooseCatalogView(context, widget.store.catalogView);
    if (selected != null && mounted) {
      await saveUserChange(
        context,
        () => widget.store.setCatalogView(selected),
      );
      if (mounted && _scroll.hasClients) _scroll.jumpTo(0);
    }
  }

  void _openDrama(Drama drama, {bool resume = false, bool download = false}) {
    _pauseCatalog();
    if (download) {
      Navigator.of(context).push(
        WeftPageRoute<void>(
          route: WeftRoute.detail,
          builder: (_) => DetailScreen(
            drama: drama,
            repository: widget.repository,
            store: widget.store,
            downloadOnOpen: true,
          ),
        ),
      );
      return;
    }
    unawaited(
      openPlaybackDirectly(
        context,
        drama: drama,
        repository: widget.repository,
        store: widget.store,
      ),
    );
  }

  void _changeTab(int tab) {
    final returningToDiscover = tab == tabDiscover && _tab != tabDiscover;
    setState(() {
      _tab = tab;
      _feed.patch(selectionMode: false);
      _selectedDramas.clear();
    });
    if (!returningToDiscover) return;
    // 从追剧/本地/我的切回首页：先吃本地快照 + 内存 session，
    // 再由 CatalogBrowser 决定是否后台刷新。之前这里无条件 _load()，
    // 用户只是去看了一眼设置，回来就重新联网抓一遍，既慢又像"快照没生效"。
    // 缓存 fresh 时 CatalogBrowser 直接返回，不再联网。
    _load(useCache: true);
  }

  /// 连点「追剧」6 次弹出站源密码锁（用于启用 / 关闭密码功能）。
  /// v5：原触发点为「最近观看」，该 tab 被「榜单」取代后迁至「追剧」，
  /// 功能本身保留（最近观看内容并入追剧页的「继续观看」区）。
  void _onNavSelected(int tab) {
    if (tab == tabFollow) {
      if (_recentTaps.register(tab)) {
        _openSourceGate();
        return;
      }
    } else {
      _recentTaps.reset();
    }
    _changeTab(tab);
  }

  /// 打开设置（二级页）。设置不再是一级 Tab，从「我的」推入。
  void _openSettings() {
    _pauseCatalog();
    unawaited(
      Navigator.of(context).push(
        WeftPageRoute<void>(
          builder: (_) => SettingsScreen(
            repository: widget.repository,
            store: widget.store,
            onOpenHistory: () => Navigator.of(context).pop(),
          ),
        ),
      ),
    );
  }

  /// 打开「追剧」（独立二级页，带返回键；避免切 Tab 返回退出 App）。
  /// 追剧数据源是 favorites + FollowState（带更新提醒）。
  void _openFollow() {
    _pauseCatalog();
    unawaited(
      Navigator.of(context).push(
        WeftPageRoute<void>(
          builder: (_) => Scaffold(
            appBar: AppBar(title: const Text('追剧')),
            body: SafeArea(
              child: SavedLibrary(
                repository: widget.repository,
                store: widget.store,
                history: false,
                onOpen: _openDrama,
                onContinue: (drama) => _openDrama(drama, resume: true),
                onDownload: widget.repository.supportsDownloads && widget.store.canDownload
                    ? (drama) => _openDrama(drama, download: true)
                    : null,
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// 打开「历史记录」（独立二级页）：全部观看时间线。
  void _openHistory() {
    _pauseCatalog();
    unawaited(
      Navigator.of(context).push(
        WeftPageRoute<void>(
          builder: (_) => Scaffold(
            appBar: AppBar(title: const Text('历史记录')),
            body: SafeArea(
              child: SavedLibrary(
                repository: widget.repository,
                store: widget.store,
                history: true,
                onOpen: _openDrama,
                onContinue: (drama) => _openDrama(drama, resume: true),
                onDownload: widget.repository.supportsDownloads && widget.store.canDownload
                    ? (drama) => _openDrama(drama, download: true)
                    : null,
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// 打开「收藏」（独立二级页）：手动星标清单，独立于追剧。
  void _openFavorites() {
    _pauseCatalog();
    unawaited(
      Navigator.of(context).push(
        WeftPageRoute<void>(
          builder: (_) => StarredScreen(
            store: widget.store,
            repository: widget.repository,
            onOpen: _openDrama,
          ),
        ),
      ),
    );
  }

  /// 打开播放源插件（二级页）。
  void _openPlugins() {
    _pauseCatalog();
    unawaited(
      Navigator.of(context).push(
        WeftPageRoute<void>(
          builder: (_) =>
              ModulesScreen(repository: widget.repository, store: widget.store),
        ),
      ),
    );
  }

  void _openSourceGate() {
    _pauseCatalog();
    unawaited(showSourceGateDialog(context, widget.store));
  }

  void _cancelSelection() => setState(() {
    _feed.patch(selectionMode: false);
    _selectedDramas.clear();
  });

  void _selectDrama(Drama drama) {
    if (!widget.store.canDownload ||
        !widget.repository.supportsDownloads ||
        !widget.store.allowsSource(drama.source)) {
      return;
    }
    if (!_selectedDramas.containsKey(drama.id) &&
        _selectedDramas.length >= BatchDownloads.maxDramas) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('一次最多选择 50 部短剧，请分批下载')));
      return;
    }
    setState(() {
      _feed.patch(selectionMode: true);
      if (_selectedDramas.remove(drama.id) == null) {
        _selectedDramas[drama.id] = drama;
      }
    });
  }

  void _downloadSelected() {
    if (!widget.store.canDownload || _selectedDramas.isEmpty) return;
    _pauseCatalog();
    Navigator.push<void>(
      context,
      WeftPageRoute(
        builder: (_) => BatchDownloadScreen(
          repository: widget.repository,
          store: widget.store,
          dramas: _selectedDramas.values.toList(),
        ),
      ),
    );
  }

  void _dramaActions(Drama drama) => showDramaActions(
    context,
    drama: drama,
    store: widget.store,
    onContinue: () => _openDrama(drama, resume: true),
    onDownload: widget.repository.supportsDownloads && widget.store.canDownload
        ? () => _openDrama(drama, download: true)
        : null,
    onSelect: widget.repository.supportsDownloads && widget.store.canDownload
        ? () => _selectDrama(drama)
        : null,
  );

  Widget _catalogTile(
    Drama drama, {
    Key? key,
    FocusNode? focusNode,
    VoidCallback? onFocus,
  }) {
    final following = widget.store.following(drama.id);
    final canSelect =
        widget.store.canDownload && widget.repository.supportsDownloads;
    return DramaCardTile(
      key: key,
      drama: drama,
      repository: widget.repository,
      onTap: () => _feedState.selectionMode ? _selectDrama(drama) : _openDrama(drama),
      onLongPress: canSelect ? () => _selectDrama(drama) : null,
      onMore: () => _dramaActions(drama),
      selected: _feedState.selectionMode ? _selectedDramas.containsKey(drama.id) : null,
      followBadge: following == null
          ? null
          : '${following.status.label}${following.hasUpdates ? ' · ${following.updateLabel}' : ''}',
    );
  }

  void _pauseCatalog() {
    _debounce?.cancel();
    _feed.bumpGeneration();
    unawaited(_browser.cancel());
    unawaited(widget.repository.cancelAggregate());
    unawaited(widget.repository.cancelSuggestions());
    _feed.patch(loading: false, loadingMore: false);
  }

  bool get _supportsVipFilter =>
      _group.sources.any((source) => source.id == 'huangdou');
  bool get _hideVip => _supportsVipFilter && widget.store.hideVip;

  /// 标题行左侧文案：当前分类名，未选分类时为空（组件会显示「全部剧集」）。
  String get _categoryLabel =>
      _category.startsWith('local:') ? _category.substring(6) : '';

  /// 标题行排序胶囊文案：筛了剧集状态时显示「已筛选」。
  String get _catalogSortLabel {
    final view = widget.store.catalogView;
    if (view.release.isNotEmpty && view.sort == CatalogSort.source) {
      return '已筛选';
    }
    return view.sort.label;
  }

  /// 排序或筛选是否偏离默认，决定胶囊是否点亮品牌色。
  bool get _catalogFilterActive {
    final view = widget.store.catalogView;
    return view.sort != CatalogSort.source || view.release.isNotEmpty;
  }

  /// 当前是否允许多选下载。
  bool get _canSelectDramas =>
      widget.store.canDownload && widget.repository.supportsDownloads;

  /// 进入多选模式：先选一部（点卡片）才会真正进入，这里只是提示用户。
  ///
  /// 真果的做法是把多选入口放在标题行，点一下切到「可点多选」的态。
  /// 澜影的 `_selectDrama` 是「点卡片进多选」，所以这里改成直接提示，
  /// 不伪造一个空选择态——空态下 `_selectionBar` 会是「已选 0 部」，
  /// 比不给入口更让人困惑。
  void _enterSelectionMode() {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('长按任意剧集进入多选，或点卡片右侧的 ⋮')),
    );
  }

  List<Drama> get _visible {
    final items = _feedState.items;
    final query = _search.text.trim().toLowerCase();
    final view = widget.store.catalogView;
    // 缓存键：变一项就得重算（items 列表按引用判定，merge/patch 都会换新列表）。
    final sig =
        '${identityHashCode(items)}|${items.length}|${_stageIntroCache.length}'
        '|$query|$_category|$_homeSignature|${identityHashCode(widget.store)}'
        '|${widget.store.profileEpoch}|${widget.store.hideVip}'
        '|${view.sort.name}|${view.release}|${SourceSite.revision}'
        '|$_allSources|$_source|${_scope.length}';
    if (sig == _visibleSig) return _visibleMemo;
    // 循环外提：原来 _hideVip 写在 where 闭包里，逐项重算
    // _supportsVipFilter → _group → _sourceGroups → _scopedSites →
    // store.sources → SourceSite.visibleValues（每项重建一张 20 项 LinkedHashMap），
    // 2000 项就是 4 万次 map 插入；ANR trace 实测主线程 7.9s 全耗在这里。
    final hideVip = _hideVip;
    final onlineSearch = _onlineSearch;
    final category = _category;
    final localCategory = category.startsWith('local:')
        ? category.substring(6)
        : null;
    // 预计算可放行站源集合：原来每条都调 allowsSource（内部 SourceSite.isAvailable
    // 两次 20 项线性 any + profile.allows），7206 条 × 3 次线性扫描 = 40–55ms。
    // store.sources 已经按 allowsSource 过滤过，直接拿它的 id 集合做 O(1) 判定。
    final allowedSources = <String>{
      for (final site in widget.store.sources) site.id,
    };
    final result = PerfMark.wrap(
      'visible',
      () => sortCatalog(
        items.map(_withStageIntro).where((drama) {
          if (!allowedSources.contains(drama.source)) return false;
          if (localCategory != null &&
              categoryName(drama.category) != localCategory) {
            return false;
          }
          if (hideVip && drama.source == 'huangdou' && drama.vip) {
            return false;
          }
          return onlineSearch ||
              query.isEmpty ||
              matchesDramaQuery(drama, query);
        }),
        view,
      ),
    );
    _visibleSig = sig;
    _visibleMemo = result;
    return result;
  }

  /// 把舞台拉到的简介补回列表（`_load` 整体换列表后 Go 缓存里的
  /// description 还是空，不补的话刷新一次又变「暂无简介」）。
  Drama _withStageIntro(Drama drama) {
    // 先查缓存：绝大多数剧不在缓存里，直接返回。原来是每条都先做
    // description.trim()（7000+ 条、每条分配新字符串），_visible 一次重算
    // 45–70ms 主要就花在这里。
    final intro = _stageIntroCache[drama.id];
    if (intro == null || intro.isEmpty) return drama;
    if (drama.description.trim().isNotEmpty) return drama;
    return Drama(
      id: drama.id,
      source: drama.source,
      sourceId: drama.sourceId,
      title: drama.title,
      description: intro,
      cover: drama.cover,
      episodes: drama.episodes,
      category: drama.category,
      vip: drama.vipStatus,
      heat: drama.heat,
      views: drama.views,
      onlineDate: drama.onlineDate,
      tags: drama.tags,
      releaseStatus: drama.releaseStatus,
    );
  }

  /// 全部可选站源（跨分组去重），供聚合视图使用。
  List<SourceSite> _allSites() {
    final sites = <SourceSite>[];
    for (final group in _sourceGroups) {
      for (final source in group.sources) {
        if (!sites.any((item) => item.id == source.id)) sites.add(source);
      }
    }
    return sites;
  }

  /// 筛选范围变了、当前站源落到范围外时，就地收敛到范围内第一个。
  /// 不收敛的话页面会停在「筛选了 A/B，但正在看 C」的错位状态。
  /// 返回 true 表示已经排了一次站源切换（那会自带重新加载），
  /// 调用方就不必再自己触发一次加载。
  bool _reconcileScope() {
    if (!_scoped) return false;
    if (_scope.contains(_source.id)) return false;
    final first = _scopedSites.firstOrNull;
    if (first == null) return false;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scoped || _scope.contains(_source.id)) return;
      _changeSource(first);
    });
    return true;
  }
}
