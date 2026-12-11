import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/bridge_errors.dart';
import '../domain/models.dart';
import '../repository/app_repository.dart';
import './app_providers.dart';

/// 聚合首页的分页状态。
///
/// 从 `_AggregatedHomeViewState` 的九个字段搬出来：`_loading` / `_inFlight` /
/// `_loadingMore` / `_hasMore` / `_page` / `_error` / `_warning` / `_items` / `_groupId`。
class AggregateFeedState {
  const AggregateFeedState({
    this.items = const [],
    this.loading = true,
    this.loadingMore = false,
    this.hasMore = false,
    this.page = 1,
    this.error = '',
    this.warning = '',
    this.groupId = '',
    this.totalSources = 0,
    this.succeededSources = 0,
  });

  final List<AggregatedDrama> items;
  final bool loading;
  final bool loadingMore;
  final bool hasMore;
  final int page;
  final String error;
  final String warning;
  final String groupId;

  /// 「4/5 个源已返回」的两个数。Go 侧统计，不经前端推算。
  final int totalSources;
  final int succeededSources;

  bool get isEmpty => items.isEmpty;

  AggregateFeedState copyWith({
    List<AggregatedDrama>? items,
    bool? loading,
    bool? loadingMore,
    bool? hasMore,
    int? page,
    String? error,
    String? warning,
    String? groupId,
    int? totalSources,
    int? succeededSources,
  }) => AggregateFeedState(
    items: items ?? this.items,
    loading: loading ?? this.loading,
    loadingMore: loadingMore ?? this.loadingMore,
    hasMore: hasMore ?? this.hasMore,
    page: page ?? this.page,
    error: error ?? this.error,
    warning: warning ?? this.warning,
    groupId: groupId ?? this.groupId,
    totalSources: totalSources ?? this.totalSources,
    succeededSources: succeededSources ?? this.succeededSources,
  );
}

/// 聚合首页控制器。
///
/// 代次语义与 P2 的聚合链路一致：`_loadSeq` 每次请求自增，旧结果静默丢弃。
/// 与屏幕侧的差别只有一处：`_inFlight` 不进状态——它是并发闸门，不是呈现值，
/// 暴露给 UI 只会让「加载中」出现两次抖动。
class AggregateFeedNotifier extends StateNotifier<AggregateFeedState> {
  AggregateFeedNotifier(this._catalog) : super(const AggregateFeedState());

  final CatalogGateway _catalog;

  int _loadSeq = 0;
  bool _inFlight = false;
  DateTime _lastNetworkAt = DateTime.fromMillisecondsSinceEpoch(0);

  /// 最近一次真正联网聚合的时间，供视图切换节流。
  DateTime get lastNetworkAt => _lastNetworkAt;

  /// 拉一页。`more` 为真时追加，否则替换。
  Future<void> load({
    required List<String> sources,
    required String kind,
    required String query,
    required bool adultView,
    required String Function(Map<String, String> failed) warningText,
    bool more = false,
  }) async {
    if (more) {
      if (state.loadingMore || !state.hasMore) return;
    }
    _inFlight = true;
    final seq = ++_loadSeq;
    final page = more ? state.page + 1 : 1;
    final groupId = more || state.groupId.isNotEmpty
        ? state.groupId
        : 'agg-${sources.join(',')}-$kind-$adultView-$query-$page';
    state = state.copyWith(
      loading: !more,
      loadingMore: more,
      error: '',
      page: more ? state.page : 1,
      groupId: more ? state.groupId : groupId,
    );
    try {
      _lastNetworkAt = DateTime.now();
      final result = await _catalog.aggregateCatalog(
        sources: sources,
        page: page,
        kind: kind,
        query: query,
        adultView: adultView,
        groupId: groupId,
        sourcesTagged: true,
      );
      if (!mounted || seq != _loadSeq) return;
      state = state.copyWith(
        items: more ? [...state.items, ...result.items] : result.items,
        page: result.page,
        hasMore: result.hasMore,
        loading: false,
        loadingMore: false,
        // Go 侧的 stale 提示优先：它说明当前画面是旧快照，比失败源列表更重要。
        warning: result.warning.isNotEmpty
            ? result.warning
            : warningText(result.failedSources),
        totalSources: result.totalSources,
        succeededSources: result.succeededSources,
      );
      if (result.partial && !more) {
        unawaited(
          _refine(groupId, seq, sources, kind, query, adultView, warningText),
        );
      }
    } catch (error) {
      if (!mounted || seq != _loadSeq) return;
      state = state.copyWith(
        error: error is AppFailure ? error.message : '$error',
        loading: false,
        loadingMore: false,
      );
    } finally {
      if (!more && seq == _loadSeq) _inFlight = false;
    }
  }

  Future<void> _refine(
    String groupId,
    int seq,
    List<String> sources,
    String kind,
    String query,
    bool adultView,
    String Function(Map<String, String> failed) warningText,
  ) async {
    try {
      final result = await _catalog.aggregateCatalog(
        sources: sources,
        page: 1,
        kind: kind,
        query: query,
        adultView: adultView,
        groupId: groupId,
        refine: true,
        sourcesTagged: true,
      );
      if (!mounted || seq != _loadSeq || result.partial) return;
      state = state.copyWith(
        items: result.items,
        hasMore: result.hasMore,
        warning: warningText(result.failedSources),
        totalSources: result.totalSources,
        succeededSources: result.succeededSources,
      );
    } catch (_) {}
  }

  /// 先用缓存铺一遍（瞬时），不改变分页游标。
  void primeCache(List<AggregatedDrama> cached) {
    if (cached.isEmpty) return;
    state = state.copyWith(items: cached);
  }

  /// 查询词或分类变更：清屏并重置游标。
  void reset({bool keepItems = false}) {
    _loadSeq++;
    state = AggregateFeedState(
      items: keepItems ? state.items : const [],
      groupId: '',
    );
  }

  bool get inFlight => _inFlight;

  @override
  void dispose() {
    _loadSeq++;
    super.dispose();
  }
}

final aggregateFeedProvider = StateNotifierProvider.autoDispose
    .family<AggregateFeedNotifier, AggregateFeedState, String>(
      (ref, key) => AggregateFeedNotifier(ref.watch(catalogProvider)),
    );
