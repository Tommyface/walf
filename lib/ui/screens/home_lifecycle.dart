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
              _error = '更新后读取缓存失败：$error';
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
              !_loading &&
              !_loadingMore &&
              (!_onlineSearch || _search.text.trim().isEmpty)) {
            await _load(cacheOnly: true);
          }
        }
      }
    } finally {
      _refreshingUpdatedCache = false;
    }
  }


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
    _generation++;
    _categoryGeneration++;
    unawaited(_browser.cancel());
    unawaited(widget.repository.cancelSuggestions());
    _debounce?.cancel();
    _search.dispose();
    _scroll.removeListener(_onCatalogScroll);
    _scroll.dispose();
    super.dispose();
  }

  void _onCatalogScroll() {
    if (!mounted ||
        _showRecommendations ||
        !_hasMore ||
        _loading ||
        _loadingMore ||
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
          _showRecommendations ||
          !_hasMore ||
          _loading ||
          _loadingMore ||
          !_scroll.hasClients) {
        return;
      }
      unawaited(_load(more: true));
    });
  }

  /// 筛选范围变化：立刻收敛当前站源并重建，让切换按钮的候选跟着变。
  void _onAggregateChanged() {
    if (!mounted) return;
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
    final drama = widget.repository.catalogUpdates.latest;
    if (!mounted || drama == null || !widget.store.allowsSource(drama.source)) {
      return;
    }
    _browser.updateDrama(drama);
    _feed.mergeItems({drama.id: drama});
    unawaited(saveUserChange(context, () => widget.store.refreshDrama(drama)));
  }
}
