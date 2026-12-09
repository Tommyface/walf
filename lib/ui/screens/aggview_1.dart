part of 'aggregated_home_screen.dart';

extension Aggview1 on _AggregatedHomeViewState {
  Set<String> _adultSources = const {};

  (String, List<String>)? _sourceIdsCache;

  AggregateController get _ctl => widget.controller;

  @override
  void initState() {
    super.initState();
    _ctl.addListener(_onControllerChanged);
    widget.store.addListener(_onStoreChanged);
    _bootstrap();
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
    if (change == AggregateChange.sources) {
      // 勾选站源必须真正换一批数据：缓存重排会留下上一批条目，
      // 用户会看到「只选了 A，列表里却是 B 的剧」。
      _feed.reset();
      unawaited(_load());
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
    } catch (_) {
      return const [];
    }
  }

  Future<void> _load({bool more = false}) async {
    await _feed.load(
      sources: _sourceIds,
      kind: _ctl.kind,
      query: widget.query,
      adultView: _ctl.adultView,
      warningText: _warningText,
      more: more,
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
