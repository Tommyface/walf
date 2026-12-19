part of 'home_screen.dart';

extension HomeLifecycle on _HomeScreenState {
  void _updateChanged() {
    if (!mounted) return;
    final signature = Object.hashAll([
      for (final group in _sourceGroups)
        for (final source in group.sources) ...[
          source.id,
          _updater.status(source.id)?.running,
          _updater.status(source.id)?.count,
          _updater.status(source.id)?.updatedAt,
          _updater.status(source.id)?.completed,
          _updater.status(source.id)?.total,
          _updater.error(source.id),
        ],
    ]);
    if (signature == _updateSignature) return;
    _updateSignature = signature;
    _feed.touch();
  }

  /// 密码锁切换后可见站源会变，这里把当前站源归一化到仍然可见的站源。
  void _sourcesChanged() {
    if (!mounted) return;
    final visible = widget.store.sources;
    final signature = visible.map((site) => site.id).join(',');
    // catalogView 由 _chooseCatalogView 自己 setState，不进签名。
    final nextHomeSignature =
        '$signature|${widget.store.canDownload}|${widget.store.locked}';
    final homeChanged = nextHomeSignature != _homeSignature;
    _homeSignature = nextHomeSignature;
    if (signature == _sourceSignature) {
      // 站源没变，但下载权限/视图/锁定态变了 —— 只重建首页，不重新选源。
      if (homeChanged) _feed.touch();
      return;
    }
    final wasEmpty = _sourceSignature.isEmpty;
    _sourceSignature = signature;
    if (visible.isEmpty) {
      _feed.patch(
        items: const [],
        hasMore: false,
        loading: false,
        loadingMore: false,
      );
      return;
    }
    final allowed = visible.map((site) => site.id).toSet();
    if (!wasEmpty &&
        allowed.contains(_source.id) &&
        _source.id == widget.store.source) {
      return;
    }
    _changeSource(SourceSite.byId(widget.store.source));
  }

  void _catalogUpdated(String source) {
    if (!mounted) return;
    _changedSources.add(source);
    _catalogRevision++;
    _feed.touch();
    _cacheRefreshTimer?.cancel();
    _cacheRefreshTimer = Timer(WeftDimens.deferCacheRefresh, () {
      unawaited(_reloadUpdatedCache());
    });
  }

  Future<void> _reloadUpdatedCache() async {
    if (_refreshingUpdatedCache) return;
    _refreshingUpdatedCache = true;
    final epoch = widget.store.profileEpoch;
    try {
      while (mounted &&
          _changedSources.isNotEmpty &&
          epoch == widget.store.profileEpoch) {
        final sources = Set.of(_changedSources);
        _changedSources.clear();
        final updates = <String, Drama>{};
        for (final source in sources) {
          if (!widget.store.allowsSource(source)) continue;
          try {
            final cached = await widget.repository.cached(source);
            for (final drama in cached.items) {
              if (widget.store.allowsSource(drama.source)) {
                updates[drama.id] = drama;
              }
            }
          } catch (error) {
            if (mounted && epoch == widget.store.profileEpoch) {
              _feed.setError('更新后读取缓存失败：$error');
            }
          }
        }
        if (!mounted || epoch != widget.store.profileEpoch) return;
        _browser.updateDramas(updates.values);
        _feed.mergeItems(updates);
        for (final id in _selectedDramas.keys.toList()) {
          if (updates[id] != null) {
            _selectedDramas[id] = _selectedDramas[id]!.merge(updates[id]!);
          }
        }
        await saveUserChange(
          context,
          () => widget.store.refreshDramas(updates.values),
        );
        if (!mounted || epoch != widget.store.profileEpoch) return;
        if (_group.sources.any((source) => sources.contains(source.id))) {
          await _loadCategories(cacheOnly: true);
          if (mounted &&
              !_feedState.loading &&
              !_feedState.loadingMore &&
              (!_onlineSearch || _search.text.trim().isEmpty)) {
            await _load(cacheOnly: true);
          }
        }
      }
    } finally {
      _refreshingUpdatedCache = false;
    }
  }


  void _onCatalogScroll() {
    if (!mounted ||
        _feedState.showRecommendations ||
        !_feedState.hasMore ||
        _feedState.loading ||
        _feedState.loadingMore ||
        !_scroll.hasClients) {
      return;
    }
    final position = _scroll.position;
    final threshold = (position.viewportDimension * 1.5).clamp(320.0, 900.0);
    if (position.extentAfter > threshold || _catalogLoadScheduled) return;
    _catalogLoadScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _catalogLoadScheduled = false;
      if (!mounted ||
          _feedState.showRecommendations ||
          !_feedState.hasMore ||
          _feedState.loading ||
          _feedState.loadingMore ||
          !_scroll.hasClients) {
        return;
      }
      unawaited(_load(more: true));
    });
  }

  /// 筛选范围变化：立刻收敛当前站源并重建，让切换按钮的候选跟着变。
  void _onAggregateChanged() {
    if (!mounted) return;
    // 聚合模式下 body 是 AggregatedHomeView，它自己监听同一个 controller，
    // 走 reset + force load 真正换数据。这里再跑普通浏览的 load/categories
    // 是双份请求：写的是不可见的 homeFeedProvider，而且 _load() 开头会
    // cancelAggregate()，可能把刚发起的聚合请求一起取消掉。
    // 只保留 scope 收敛（切回普通浏览时站源合法）与 header 重建。
    if (_feedState.aggregateFirst) {
      _reconcileScope();
      _feed.touch();
      return;
    }
    final change = _aggregate.lastChange;
    if (change == AggregateChange.sources) {
      // 筛选范围变了，列表必须重新取：只 setState 会让用户看到「勾了 51短剧，
      // 列表还是全部站源」。当前站源若已落到范围外，_changeSource 会带着
      // 新范围重新加载，这里不再重复发请求。
      if (_reconcileScope()) {
        _feed.touch();
        return;
      }
      final group = _group;
      _feed.patch(
        items: const [],
        hasMore: true,
        submittedQuery: '',
        clearError: true,
        loading: true,
        loadingMore: false,
      );
      _categorySelections[group.id] = '';
      unawaited(_load(useCache: true));
      unawaited(_loadCategories());
      return;
    }
    _reconcileScope();
    _feed.touch();
  }

  void _metadataChanged() {
    PerfMark.wrap('meta', () {
      final drama = widget.repository.catalogUpdates.latest;
      if (!mounted || drama == null || !widget.store.allowsSource(drama.source)) {
        return;
      }
      _browser.updateDrama(drama);
      _feed.mergeItems({drama.id: drama});
      unawaited(saveUserChange(context, () => widget.store.refreshDrama(drama)));
    });
  }
}
