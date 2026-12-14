part of 'aggregated_home_screen.dart';

extension Aggview1 on _AggregatedHomeViewState {
  AggregateController get _ctl => widget.controller;

  /// 滚到接近底部时自动翻页，和「按站源浏览」的体感一致。
  ///
  /// 判断全部读聚合自己的状态：aggregation 的 streaming 阶段（边到边铺卡）
  /// 不算翻页窗口——那时 items 还在增长，提前翻页会把两批卡片混在一起。
  void _onAggregateScroll() {
    final current = _current;
    if (!mounted ||
        current.loading ||
        current.loadingMore ||
        current.streaming ||
        !current.hasMore ||
        !_scroll.hasClients) {
      return;
    }
    final position = _scroll.position;
    final threshold = (position.viewportDimension * 1.5).clamp(320.0, 900.0);
    if (position.extentAfter > threshold || _aggregateLoadScheduled) return;
    _aggregateLoadScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _aggregateLoadScheduled = false;
      if (!mounted) return;
      final state = _current;
      if (state.loading ||
          state.loadingMore ||
          state.streaming ||
          !state.hasMore ||
          !_scroll.hasClients) {
        return;
      }
      unawaited(_load(more: true));
    });
  }

  Future<void> _reloadFromCache() async {
    final cachedItems = await _cachedItems();
    if (!mounted) return;
    _feed.primeCache(cachedItems);
    if (mounted) await _load();
  }

  void _onStoreChanged() {
    final next = {
      for (final source in widget.sources)
        if (widget.store.sourceTaggedAdult(source.id)) source.id,
    };
    if (next.length == _adultSources.length && next.containsAll(_adultSources)) {
      return;
    }
    _adultSources = next;
    _groupId = '';
    // 同样不清屏：站源打标变化后用缓存重排，再视情况联网。
    unawaited(_refreshFromCache(change: AggregateChange.sources));
  }

  void _onControllerChanged() {
    final change = _ctl.lastChange;
    _groupId = '';
    if (change == AggregateChange.sources || change == AggregateChange.kind) {
      // 勾选站源 / 切换分类都必须真正换一批数据：缓存重排会留下上一批条目，
      // 用户会看到「选了 AI 短剧，列表里却是真人剧」「切了站源内容不变」。
      // force 让 Go 跳过 stale 快照短路、直接联网——否则首屏拿到的还是上一批快照。
      _feed.reset();
      unawaited(_load(force: true));
      return;
    }
    unawaited(_refreshFromCache(change: change));
  }

  Future<void> _refreshFromCache({required AggregateChange change}) async {
    final cached = await _cachedItems();
    if (!mounted) return;
    _feed.primeCache(cached);
    final stale =
        DateTime.now().difference(_lastNetworkAt) > const Duration(minutes: 2);
    if (change == AggregateChange.sources || stale || cached.isEmpty) {
      if (mounted) await _load();
    }
  }

  Future<void> _loadAdultSources() async {
    _adultSources = {
      for (final source in widget.sources)
        if (widget.store.sourceTaggedAdult(source.id)) source.id,
    };
  }

  Future<void> _bootstrap() async {
    await _loadAdultSources();
    if (!mounted) return;
    await _load();
  }

  List<String> get _sourceIds {
    final wantAdult = _ctl.adultView;
    final selected = _ctl.selectedSources;
    final key =
        '${wantAdult}|${selected.join(',')}|${widget.sources.map((s) => s.id).join(',')}|'
        '${_adultSources.join(',')}|${widget.query.isNotEmpty}';
    final cached = _sourceIdsCache;
    if (cached != null && cached.$1 == key) return cached.$2;
    final ids = <String>[];
    final searching = widget.query.isNotEmpty;
    // 搜索态只把关键词发给声明了在线搜索的源；一个都没有时退回全集，
    // 让 Go 侧对没有 search 导出的源静默跳过，而不是把源列表清空。
    final searchable = searching
        ? widget.sources.where((source) => source.onlineSearch).length
        : 0;
    for (final source in widget.sources) {
      if (searching && searchable > 0 && !source.onlineSearch) continue;
      if (selected.isNotEmpty) {
        if (!selected.contains(source.id)) continue;
      } else if (_adultSources.contains(source.id) != wantAdult) {
        continue;
      }
      ids.add(source.id);
    }
    _sourceIdsCache = (key, ids);
    return ids;
  }

  Future<List<AggregatedDrama>> _cachedItems() async {
    // 本地缓存只按目录维度存，没有关键词维度；搜索态用它铺底会把整页目录
    // 当成搜索结果铺出来，用户看到的就是「搜了但列表没变」。
    if (widget.query.isNotEmpty) return const [];
    try {
      final page = await widget.repository.aggregateCached(
        sources: _sourceIds,
        kind: _ctl.kind,
        adultView: _ctl.adultView,
        sourcesTagged: true,
      );
      return page.items;
    } catch (error, stackTrace) {
      // 缓存读不到就当空，交给后续联网；但「首帧为什么是空的」需要可追溯。
      DiaryService.add('[Aggregate] 读取本地聚合缓存失败: $error\n$stackTrace');
      return const [];
    }
  }

  Future<void> _load({bool more = false, bool force = false}) async {
    final category = _ctl.category;
    // Go 聚合入口接受单个 category id；同类多源的 id 可能不同，取当前启用
    // 站源里第一个命中的即可（红果单源场景完全精确）。热播榜传空串。
    final categoryId = category.categories.values.isNotEmpty
        ? category.categories.values.first
        : '';
    await _feed.load(
      sources: _sourceIds,
      kind: _ctl.kind,
      category: categoryId,
      query: widget.query,
      adultView: _ctl.adultView,
      warningText: _warningText,
      more: more,
      force: force,
    );
  }

  String _warningText(Map<String, String> failed) {
    if (failed.isEmpty) return '';
    final names = <String>[];
    failed.keys.forEach((id) {
      var label = id;
      for (final source in widget.sources) {
        if (source.id == id) {
          label = source.name;
          break;
        }
      }
      if (!names.contains(label)) names.add(label);
    });
    names.sort();
    if (names.length <= 2) return '${names.join('、')}本轮未响应';
    return '${names.take(2).join('、')} 等 ${names.length} 个站源本轮未响应';
  }

  AggregatedSource? _primarySource(AggregatedDrama item) {
    if (item.sources.isEmpty) return null;
    final sorted = [...item.sources]..sort((a, b) {
      if (a.playable != b.playable) return a.playable ? -1 : 1;
      if (a.episodes != b.episodes) return b.episodes.compareTo(a.episodes);
      if (a.vip != b.vip) return a.vip ? 1 : -1;
      return 0;
    });
    return sorted.first;
  }

  void _openItem(AggregatedDrama item) {
    final primary = _primarySource(item);
    if (primary == null) return;
    // 直接进主源详情；「切换源」作为详情页里的一个入口，不再挡在前面。
    Navigator.of(context).push(
      WeftPageRoute<void>(
        builder: (_) => DetailScreen(
          drama: primary.toDrama(item.title),
          repository: widget.repository,
          store: widget.store,
          switchSources: item.sources.length > 1 ? item.sources : const [],
          switchTitle: item.title,
          adultView: _ctl.adultView,
        ),
      ),
    );
  }
}
