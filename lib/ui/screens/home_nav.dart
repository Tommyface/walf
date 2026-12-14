part of 'home_screen.dart';

extension HomeNav on _HomeScreenState {
  Future<void> _loadCategories({
    bool force = false,
    bool cacheOnly = false,
  }) async {
    final group = _group;
    // 本方法在 initState 里被直接调用：bumpCategoryGeneration() 会
    // 同步 patch provider，等于构建期改 state，Riverpod 抛 StateNotifierListenerError。
    // 让出首个事件循环再用 setter bump generation，构建已结束；期间若又有新调用，
    // 它的 generation 更大，本请求靠下面的校验退出，不会覆盖新状态。
    await Future<void>.delayed(Duration.zero);
    if (!mounted) return;
    final generation = _feed.bumpCategoryGeneration();
    _feed.patch(categoriesLoading: true, clearCategoriesError: true);
    final error = await _browser.loadCategories(
      group,
      force: force,
      cacheOnly: cacheOnly,
    );
    if (!mounted ||
        generation != _feedState.categoryGeneration ||
        group.id != _group.id) {
      return;
    }
    _feed.patch(categoriesLoading: false, categoriesError: error);
    if (!_feedState.showRecommendations &&
        _category.isNotEmpty &&
        !_categories.any((entry) => entry.id == _category)) {
      _changeCategory('');
    }
  }

  Future<void> _refreshCatalog() async {
    if (widget.repository.supportsSourceManagement) {
      if (_group.sources.any((source) => _updater.busy(source.id))) return;
      _pauseCatalog();
      await _updater.update(_group.sources);
      return;
    }
    await _loadCategories(force: true);
    if (mounted) await _load(force: true);
  }


  /// 弹出站源组选择菜单（首页头部图标用）。
  ///
  /// 复用 `_changeGroup` 的切换逻辑，只多一层选择弹层——首页去掉 AppBar 后，
  /// 站源切换从标题栏的 PopupMenu 变成了一个图标。
  Future<void> _pickGroup() async {
    final groups = _sourceGroups;
    if (groups.length < 2) return;
    final picked = await showModalBottomSheet<SourceGroup>(
      context: context,
      backgroundColor: Theme.of(context).colorScheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(WeftDimens.cardRadius),
        ),
      ),
      builder: (sheetContext) => SafeArea(
        // 站源多时（11 个模块源）Column 会超出屏高 200+px；改用 Flexible +
        // 可滚动列表，少量源仍是紧凑的 min 高度，多源则滚动而不溢出。
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 12),
            Flexible(
              child: ListView.builder(
                shrinkWrap: true,
                padding: const EdgeInsets.only(bottom: 8),
                itemCount: groups.length,
                itemBuilder: (context, index) {
                  final group = groups[index];
                  return ListTile(
                    title: Text(group.name),
                    trailing: group.id == _group.id
                        ? Icon(
                            Icons.check_rounded,
                            color: Theme.of(sheetContext).colorScheme.primary,
                          )
                        : null,
                    onTap: () => Navigator.of(sheetContext).pop(group),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
    if (picked != null && mounted) _changeGroup(picked);
  }

  void _changeGroup(SourceGroup group) {
    if (_group.id != group.id) {
      _changeSource(group.sources.first, allSources: group.id == 'all');
    }
  }

  /// 聚合视图的站源筛选（右上角图标）。
  ///
  /// 与 [_pickGroup] 的区别：后者改的是普通浏览的 `_source/_group`，
  /// 而聚合模式的 body 是 AggregatedHomeView，只认
  /// [AggregateController.selectedSources]。手机/桌面端没有 AppBar，
  /// 这里必须直接写聚合控制器，否则就会出现「选了站源列表不变」。
  Future<void> _pickAggregateSources() async {
    final picked = await AggregateSourcePickerButton.pick(
      context,
      sources: widget.store.sources,
      initial: _aggregate.selectedSources,
    );
    if (picked != null && mounted) {
      _aggregate.setSelectedSources(picked);
    }
  }

  void _changeCategory(String category) {
    if (category == _recommendationCategory && _group.id == 'hongguo') {
      if (_feedState.showRecommendations) return;
      _pauseCatalog();
      _feed.patch(selectionMode: false);
      _selectedDramas.clear();
      _search.clear();
      _feed.patch(
        showRecommendations: true,
        searchVisible: false,
        submittedQuery: '',
      );
      return;
    }
    if (_category == category && !_feedState.showRecommendations) return;
    _debounce?.cancel();
    _feed.patch(selectionMode: false);
    _selectedDramas.clear();
    _feed.patch(showRecommendations: false);
    setState(() {
      _categorySelections[_group.id] = category;
      if (_onlineSearch && category.isNotEmpty) {
        _search.clear();
        _feed.setSubmittedQuery('');
      }
      _feed.setItems(const []);
      _feed.setHasMore(true);
      _feed.setError(null);
    });
    if (_scroll.hasClients) _scroll.jumpTo(0);
    _load(useCache: true);
  }

  void _swipeCategory(DragEndDetails details) {
    final velocity = details.primaryVelocity ?? 0;
    if (velocity.abs() < 240) return;
    final categories = _displayCategories;
    final index = categories.indexWhere(
      (entry) => entry.id == _displayCategory,
    );
    final next = index + (velocity < 0 ? 1 : -1);
    if (next >= 0 && next < categories.length) {
      _changeCategory(categories[next].id);
    }
  }

  void _toggleSearch() {
    if (AppLayout.isTelevision(context)) {
      _televisionSearch();
      return;
    }
    if (_feedState.showRecommendations) _changeCategory('');
    final hadQuery = _search.text.isNotEmpty || _feedState.submittedQuery.isNotEmpty;
    final nextVisible = !_feedState.searchVisible;
    _feed.patch(searchVisible: nextVisible);
    if (!nextVisible) {
      _search.clear();
      _feed.setSubmittedQuery('');
    }
    if (!_feedState.searchVisible && hadQuery) _searchChanged('');
  }

  void _openRankings() {
    _pauseCatalog();
    Navigator.push<void>(
      context,
      WeftPageRoute(
        builder: (_) => RankingsScreen(
          repository: widget.repository,
          store: widget.store,
          initialGroup: _group.id,
        ),
      ),
    );
  }

  Future<void> _manageSources() async {
    _pauseCatalog();
    await Navigator.push<void>(
      context,
      WeftPageRoute(
        builder: (_) => SourcesScreen(
          repository: widget.repository,
          store: widget.store,
          initialSource: _source.id,
        ),
      ),
    );
    if (!mounted) return;
    await _loadCategories();
    if (mounted && (!_onlineSearch || _feedState.submittedQuery.isEmpty)) {
      await _load(useCache: true);
    }
  }

  Future<void> _chooseDisplayMode() async {
    final selection = await showDialog<String>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('界面模式'),
        children: [
          RadioGroup<String>(
            groupValue: widget.store.displayMode,
            onChanged: (value) => Navigator.pop(context, value),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final mode in const {
                  'auto': '自动识别设备',
                  'television': '电视 / 遥控器',
                  'standard': '手机 / 电脑',
                }.entries)
                  RadioListTile<String>(
                    value: mode.key,
                    autofocus: mode.key == widget.store.displayMode,
                    title: Text(mode.value),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
    if (selection != null && mounted) {
      await saveUserChange(
        context,
        () => widget.store.setDisplayMode(selection),
      );
    }
  }

  Future<void> _televisionSearch() async {
    final query = await showDialog<String>(
      context: context,
      builder: (_) => TelevisionSearchDialog(
        initialValue: _search.text,
        title: _group.id == 'all'
            ? '搜索已开放站源'
            : _onlineSearch
            ? '搜索${_group.name}短剧'
            : '筛选当前已加载短剧',
        recentSearches: widget.store.recentSearches,
        onCancel: () => unawaited(widget.repository.cancelSuggestions()),
        suggestions: _searchSuggestions ? widget.repository.suggestions : null,
      ),
    );
    if (query != null && mounted) {
      _submitSearch(query);
    }
  }

  void _televisionBack() {
    if (_feedState.selectionMode) {
      _cancelSelection();
    } else if (_tab != 0) {
      setState(() => _tab = 0);
    } else if (_search.text.isNotEmpty) {
      _search.clear();
      _searchChanged('');
    }
  }
}
