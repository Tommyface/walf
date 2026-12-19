part of 'home_screen.dart';

extension HomeCatalog on _HomeScreenState {

  /// 发现页舞台是否展示。
  ///
  /// 只在「全部」分类、未搜索、非推荐、非选择模式时出现：选了具体分类就
  /// 说明用户想看那一类的完整列表，再在顶上堆轮播和分类入口是干扰。
  ///
  /// 不再看 `loading`：缓存先出后后台刷新时 loading 会短暂为 true，
  /// 老写法会把舞台整块拆掉、页面跳成「全部剧集」网格，下一帧又变回舞台——
  /// 一帧的布局切换看起来就像闪屏。列表为空时 `_visible.length >= 8` 已能兜底。
  bool get _stageVisible =>
      !_feedState.showRecommendations &&
      !_feedState.selectionMode &&
      _feedState.submittedQuery.isEmpty &&
      _search.text.trim().isEmpty &&
      _category.isEmpty &&
      _visible.length >= 8;

  /// 轮播一窗几部。同时是「换一批」每次挪的步长。
  static const _stageWindow = 5;

  /// 从已加载列表里按偏移环形取一窗。
  List<Drama> _stageRing(List<Drama> pool, int start, int count) {
    if (pool.isEmpty) return const <Drama>[];
    final n = pool.length < count ? pool.length : count;
    final out = <Drama>[];
    for (var i = 0; i < n; i++) {
      out.add(pool[(start + i) % pool.length]);
    }
    return out;
  }

  /// 轮播窗口：从当前偏移开始取 5 部。
  List<Drama> get _stageBillboard {
    final pool = _visible;
    if (pool.isEmpty) return const <Drama>[];
    return _stageRing(pool, _stageOffset % pool.length, _stageWindow);
  }

  String get _stageBillboardLabel => '推荐';

  int get _stageStartRank => _stageOffset + 1;

  /// 可选的分类入口全集（去掉空 id、「全部」和 `app:` 这类虚拟分类）。
  ///
  /// 必须用 `_allCategories`（全集）而不是 `_displayCategories`：后者已经按
  /// 勾选结果过滤过，拿它当选项集会导致“只勾了一个后就再也找不到其他分类”。
  List<CatalogCategory> get _stageChoices => [
    for (final entry in _allCategories)
      if (entry.id.isNotEmpty &&
          !entry.id.startsWith('app:') &&
          entry.name != '全部')
        entry,
  ];

  /// 分类 tabs 最右的「调整」：胶囊小按钮（图标 + 文案），高度跟 RankBar 对齐。
  Widget _stageAdjustButton(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: Material(
        color: Colors.transparent,
        shape: const StadiumBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: const ValueKey('discover-edit-categories'),
          onTap: _stageEditCategories,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(8, 5, 8, 5),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.tune_rounded, size: 14, color: scheme.onSurfaceVariant),
                const SizedBox(width: 4),
                Text(
                  '调整',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// 「调整」：勾选发现页要展示的分类入口（按分类名存进用户配置）。
  Future<void> _stageEditCategories() async {
    final choices = _stageChoices;
    if (choices.isEmpty) return;
    final picked = await showModalBottomSheet<Set<String>>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(WeftDimens.cardRadius),
        ),
      ),
      builder: (_) => SafeArea(
        child: SectionPickerSheet(
          categories: choices,
          initial: widget.store.discoverSections.toSet(),
        ),
      ),
    );
    if (picked == null || !mounted) return;
    await saveUserChange(
      context,
      () => widget.store.setDiscoverSections(picked),
    );
    if (!mounted) return;
    // 勾选后当前选中的分类可能被过滤掉：回到「全部」，
    // 否则列表还夹在旧分类上，tabs 里却看不到它。
    if (_category.isNotEmpty &&
        !_displayCategories.any((entry) => entry.id == _category)) {
      _changeCategory('');
    }
    setState(() {});
  }

  /// 图文混排：轮播那 5 部之后接着的 5 部，不重复。
  List<Drama> get _stageFeatured {
    final pool = _visible;
    if (pool.length <= _stageWindow) return const <Drama>[];
    return pool.skip(_stageWindow).take(_stageWindow).toList();
  }

  void _stageOpenDrama(Drama drama) => _openDrama(drama);

  void _stagePlayDrama(Drama drama) => _openDrama(drama, resume: true);

  void _stageChooseCategory(DiscoverCategory entry) => _changeCategory(entry.id);

  void _stageRefresh() => setState(() => _stageOffset += _stageWindow);

  /// 简介补全的候选：轮播 5 部 +「值得一看」5 部；聚合模式（多源）再多备
  /// 2 部——聚合页里常有个别源的详情拿不到，靠后面的补位把简介撑满。
  List<Drama> get _stageIntroPool {
    final stage = <Drama>[..._stageBillboard, ..._stageFeatured];
    if (_group.sources.length <= 1) return stage;
    final seen = <String>{for (final drama in stage) drama.id};
    final extra = <Drama>[];
    for (final drama in _visible) {
      if (extra.length >= 2) break;
      if (seen.add(drama.id)) extra.add(drama);
    }
    return <Drama>[...stage, ...extra];
  }

  /// 舞台简介补全：列表接口不带 description，给轮播那 5 部 +「值得一看」
  /// 那 5 部逐部拉一次详情，把简介写回列表 + 本地库，卡片上就能铺开。
  ///
  /// 聚合模式（全部站源）里这些剧来自十几个不同源，单个源超时会把整轮
  /// 拖死：所以每部加 6 秒上限；抛错/超时的下一轮再试一次（最多 2 轮）；
  /// 返回空简介的视为该剧确实没有简介，记下来不再重复打。
  Future<void> _warmStageIntros() async {
    if (_warmingStageIntros || !mounted) return;
    _warmingStageIntros = true;
    try {
      for (var round = 0; round < 2 && mounted; round++) {
        if (round > 0) {
          await Future<void>.delayed(const Duration(seconds: 3));
          if (!mounted) return;
        }
        while (mounted) {
          Drama? target;
          for (final drama in _stageIntroPool) {
            if (drama.description.trim().isNotEmpty) continue;
            if (_stageIntroAsked.contains(drama.id)) continue;
            final tries = _stageIntroTries[drama.id] ?? 0;
            if (tries >= 2) {
              // 两轮都没拿到：当它没有简介，别再排队。
              _stageIntroAsked.add(drama.id);
              continue;
            }
            target = drama;
            _stageIntroTries[drama.id] = tries + 1;
            break;
          }
          if (target == null) break;
          try {
            final detail = await widget.repository
                .detail(target)
                .timeout(const Duration(seconds: 6));
            if (!mounted) return;
            final fresh = detail.drama;
            if (fresh.description.trim().isEmpty) {
              _stageIntroAsked.add(target.id);
              continue;
            }
            final merged = target.merge(fresh);
            _stageIntroCache[merged.id] = merged.description;
            _stageIntroAsked.add(merged.id);
            _browser.updateDrama(merged);
            _feed.mergeItems({merged.id: merged});
            unawaited(widget.store.refreshDramas([merged]));
          } catch (_) {
            // 简介是附加信息：超时/失败不打断首屏，留到下一轮再试一次。
          }
        }
      }
    } finally {
      _warmingStageIntros = false;
    }
  }

  Widget _catalog({required bool selectionInBody, bool showSearch = true}) {
    if (_stageVisible) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_warmStageIntros());
      });
    }
    final items = PerfMark.wrap('visb', () => _visible);
    final television = AppLayout.isTelevision(context);
    return PerfMark.wrap(
      'catalogb',
      () => Column(
      children: [
        if (!television && showSearch)
          PerfMark.wrap('searchb', () => _searchPanel()),
        PerfMark.wrap(
          'filtersb',
          () => CatalogFilters(
            key: ValueKey('filters-${_group.id}'),
            categories: _displayCategories,
            category: _displayCategory,
            error: _feedState.categoriesError,
            onCategory: _changeCategory,
            onRetry: () => _loadCategories(force: true),
            // 分类 tabs 最右：唯一的入口调整按钮（原来那六个宫格入口已下线，
            // 只留这一个「调整」，勾选后仍然是这排 tabs 之外的舞台不再占位）。
            trailing: _stageChoices.isEmpty
                ? null
                : _stageAdjustButton(context),
          ),
        ),
        if (_feedState.showRecommendations)
          Expanded(
            child: GestureDetector(
              onHorizontalDragEnd: television ? null : _swipeCategory,
              child: RecommendationsScreen(
                repository: widget.repository,
                store: widget.store,
                embedded: true,
              ),
            ),
          )
        else ...[
          if (_feedState.loading && _feedState.items.isNotEmpty)
            // RepaintBoundary：进度条是无限循环动画，不隔离的话它每帧
            // 都把下面的列表一起标脏——滚动时白白重绘整屏。
            const RepaintBoundary(
              child: LinearProgressIndicator(minHeight: 2),
            ),
          Expanded(
            child: GestureDetector(
              onHorizontalDragEnd: television ? null : _swipeCategory,
              child: _feedState.loading && _feedState.items.isEmpty
                  // 首屏等站源时画与真实卡片同尺寸的骨架，而不是一个转圈。
                  // 电视端保持转圈：10 英尺外骨架的呼吸动画反而看不清。
                  ? (television
                      ? const Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              CircularProgressIndicator(),
                              SizedBox(height: 18),
                              Text('正在加载剧集'),
                            ],
                          ),
                        )
                      : const DramaGridSkeleton())
                  : _feedState.items.isEmpty && _feedState.error != null
                  ? StatusPanel(
                      title: '暂时无法加载',
                      message: _feedState.error!,
                      onRetry: () => _load(force: true),
                      secondaryAction:
                          widget.repository.supportsSourceManagement
                          ? TextButton(
                              onPressed: _manageSources,
                              child: const Text('站源诊断'),
                            )
                          : null,
                      icon: Icons.wifi_off_rounded,
                    )
                  : items.isEmpty
                  ? StatusPanel(
                      title: '没有找到匹配的短剧',
                      message: _hideVip
                          ? '可以换个搜索词，或显示 VIP 内容。'
                          : widget.store.sources.length > 1
                          ? '可以换个搜索词或切换站源。'
                          : '可以换个搜索词，或刷新后重试。',
                      onRetry:
                          _feedState.hasMore &&
                              !_feedState.loadingMore &&
                              (!_onlineSearch ||
                                  _search.text.isEmpty ||
                                  _group.sources.any(
                                    (source) => source.pagedSearch,
                                  ))
                          ? () => _load(more: true)
                          : null,
                      action: '加载更多',
                    )
                  : LayoutBuilder(
                      builder: (context, constraints) {
                        if (television) {
                          return _televisionGrid(
                            items,
                            constraints.maxWidth,
                            key:
                                'catalog-${_group.id}-$_category-${_feedState.submittedQuery}',
                            controller: _scroll,
                            footer: Padding(
                              padding: const EdgeInsets.fromLTRB(18, 0, 18, 24),
                              child: Center(
                                child: _feedState.loadingMore
                                    ? const CircularProgressIndicator()
                                    : _feedState.hasMore
                                    ? RemoteButton(
                                        label: '加载更多',
                                        icon: Icons.expand_more,
                                        onPressed: () => _load(more: true),
                                      )
                                    : const Text('已经看到这里的全部剧集'),
                              ),
                            ),
                          );
                        }
                        final padding = constraints.maxWidth < 600
                            ? 16.0
                            : 24.0;
                        return PerfMark.wrap(
                          'sliverb',
                          () => PerfProbe(
                          tag: 'scroll',
                          child: RefreshIndicator(
                          onRefresh: _refreshCatalog,
                          child: CustomScrollView(
                            controller: _scroll,
                            physics: const AlwaysScrollableScrollPhysics(),
                            slivers: [
                              // 发现页舞台（热榜轮播 / 分类入口 / 图文混排）。
                              // 数据从已加载列表派生，一次网络请求都不发。
                              if (_stageVisible)
                                SliverToBoxAdapter(
                                  child: RepaintBoundary(
                                    child: DiscoverStage(
                                      key: const ValueKey('discover-stage'),
                                      billboard: _stageBillboard,
                                      billboardLabel: _stageBillboardLabel,
                                      billboardStartRank: _stageStartRank,
                                      categories: const <DiscoverCategory>[],
                                      featured: _stageFeatured,
                                      repository: widget.repository,
                                      active: _tab == tabDiscover,
                                      onOpen: _stageOpenDrama,
                                      onPlay: _stagePlayDrama,
                                      onCategory: _stageChooseCategory,
                                      onEditCategories: _stageEditCategories,
                                      onRefresh: _stageRefresh,
                                    ),
                                  ),
                                ),
                              // 「全部剧集」标题行钉在顶部：这一行里有排序与
                              // 筛选入口，是用户改列表状态的唯一通道。放进
                              // 普通 sliver 会跟着滚走，翻到第 20 部想换排序
                              // 得先滑回顶部。pinned 之后滑过时停在顶上。
                              SliverPersistentHeader(
                                pinned: true,
                                delegate: CatalogHeaderDelegate(
                                  extent: catalogHeaderExtent(context),
                                  background: Theme.of(
                                    context,
                                  ).scaffoldBackgroundColor,
                                  divider: Theme.of(
                                    context,
                                  ).colorScheme.outlineVariant,
                                  child: CatalogHeaderBar(
                                    title: _categoryLabel,
                                    count: items.length,
                                    sortLabel: _catalogSortLabel,
                                    active: _catalogFilterActive,
                                    onSort: _chooseCatalogView,
                                    onSelect: _canSelectDramas
                                        ? _enterSelectionMode
                                        : null,
                                  ),
                                ),
                              ),
                              SliverPadding(
                                padding: EdgeInsets.fromLTRB(
                                  padding,
                                  0,
                                  padding,
                                  16,
                                ),
                                sliver: SliverGrid(
                                  gridDelegate: dramaXGridDelegate(
                                    context,
                                    constraints.maxWidth - 2 * padding,
                                  ),
                                  delegate: SliverChildBuilderDelegate(
                                    // key 用剧 id：列表增删或切换分类时
                                    // Flutter 按 id 复用卡片，滚动不闪。
                                    (_, index) => _catalogTile(
                                      items[index],
                                      key: ValueKey(items[index].id),
                                    ),
                                    childCount: items.length,
                                    addAutomaticKeepAlives: false,
                                    // DramaXCard 内部已有一层 RepaintBoundary，Sliver
                                    // 默认再包一层等于每张卡两个离屏 layer；滚动时每行
                                    // 3 张新卡各建两个 layer，raster 线程被图层分配拖满。
                                    addRepaintBoundaries: false,
                                  ),
                                ),
                              ),
                              SliverToBoxAdapter(
                                child: Padding(
                                  padding: const EdgeInsets.only(bottom: 24),
                                  child: Center(
                                    child: _feedState.loadingMore
                                        // 转圈是无限动画，隔离成独立图层
                                        ? const RepaintBoundary(
                                            child: CircularProgressIndicator(),
                                          )
                                        : _feedState.hasMore
                                        ? OutlinedButton.icon(
                                            onPressed: () => _load(more: true),
                                            icon: const Icon(
                                              Icons.expand_more_rounded,
                                            ),
                                            label: const Text('加载更多'),
                                          )
                                        : Text(
                                            '已经看到这里的全部剧集',
                                            style: TextStyle(
                                              color: Theme.of(
                                                context,
                                              ).colorScheme.onSurfaceVariant,
                                              fontSize: 12,
                                            ),
                                          ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          ),
                          ),
                        );
                      },
                    ),
            ),
          ),
          if (_feedState.selectionMode && selectionInBody)
            _selectionBar(safeBottom: false),
        ],
      ],
      ),
    );
  }
}
