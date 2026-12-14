import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/bridge_errors.dart';
import '../data/diary_service.dart';
import '../data/native_events.dart';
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
    this.streaming = false,
    this.progress = '',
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

  /// 正在边到边铺卡：本地核心在逐路源推送增量结果。
  final bool streaming;

  /// 增量进度（如「3/12」），来自事件通道。
  final String progress;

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
    bool? streaming,
    String? progress,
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
    streaming: streaming ?? this.streaming,
    progress: progress ?? this.progress,
  );
}

/// 聚合首页控制器。
///
/// 代次语义与 P2 的聚合链路一致：`_loadSeq` 每次请求自增，旧结果静默丢弃。
/// 与屏幕侧的差别只有一处：`_inFlight` 不进状态——它是并发闸门，不是呈现值，
/// 暴露给 UI 只会让「加载中」出现两次抖动。
class AggregateFeedNotifier extends Notifier<AggregateFeedState> {
  /// 只依赖聚合一面：拿不到目录/榜单/搜索能力，权限写在类型上。
  late CatalogAggregateGateway _catalog;

  int _loadSeq = 0;
  bool _inFlight = false;
  DateTime _lastNetworkAt = DateTime.fromMillisecondsSinceEpoch(0);

  /// 增量事件：首屏与后台补拉共用一个 groupId，所以轮询不能收到 done 就停，
  /// 由 [_stopEvents] 在整轮结束时统一收尾。
  final NativeEventPoller _poller = NativeEventPoller();
  StreamSubscription<NativeProgressEvent>? _events;

  /// 最近一次真正联网聚合的时间，供视图切换节流。
  DateTime get lastNetworkAt => _lastNetworkAt;

  @override
  AggregateFeedState build() {
    _catalog = ref.watch(catalogProvider);
    ref.onDispose(() {
      _loadSeq++;
      _stopEvents();
    });
    return const AggregateFeedState();
  }

  void _startEvents(String groupId, int seq) {
    _events?.cancel();
    _events = _poller.start(groupId).listen((event) {
      if (!ref.mounted || seq != _loadSeq) return;
      if (event.items.isEmpty && event.progressLabel.isEmpty) return;
      state = state.copyWith(
        items: mergeAggregated(state.items, event.items),
        streaming: !event.isDone,
        progress: event.progressLabel.isNotEmpty
            ? event.progressLabel
            : state.progress,
      );
    });
  }

  void _stopEvents() {
    _events?.cancel();
    _events = null;
    _poller.stop();
  }

  /// 拉一页。`more` 为真时追加，否则替换。
  Future<void> load({
    required List<String> sources,
    required String kind,
    required String category,
    required String query,
    required bool adultView,
    required String Function(Map<String, String> failed) warningText,
    bool more = false,
    bool force = false,
  }) async {
    if (more) {
      if (state.loadingMore || !state.hasMore) return;
    }
    _inFlight = true;
    final seq = ++_loadSeq;
    final page = more ? state.page + 1 : 1;
    final groupId = more || state.groupId.isNotEmpty
        ? state.groupId
        : 'agg-${sources.join(',')}-$kind-$category-$adultView-$query-$page';
    state = state.copyWith(
      loading: !more,
      loadingMore: more,
      error: '',
      page: more ? state.page : 1,
      groupId: more ? state.groupId : groupId,
      streaming: true,
      progress: '',
    );
    _startEvents(groupId, seq);
    try {
      _lastNetworkAt = DateTime.now();
      DiaryService.add('[聚合首页] 请求 seq=$seq page=$page sources=${sources.join(',')} kind=$kind category=$category');
      final result = await _catalog.aggregateCatalog(
        sources: sources,
        page: page,
        kind: kind,
        category: category,
        query: query,
        adultView: adultView,
        groupId: groupId,
        sourcesTagged: true,
        force: force,
      );
      DiaryService.add(
        '[聚合首页] 返回 seq=$seq items=${result.items.length} '
        'partial=${result.partial} succeeded=${result.succeededSources}/'
        '${result.totalSources} failed=${result.failedSources} warning=${result.warning}',
      );
      if (!ref.mounted || seq != _loadSeq) return;
      state = state.copyWith(
        // 增量事件已经把这一页的卡片铺进列表了：翻页时按 key 合并去重，
        // 不能直接拼接，否则同一部剧会出现两次。
        items: more ? mergeAggregated(state.items, result.items) : result.items,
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
        streaming: result.partial,
      );
      if (result.partial && !more) {
        unawaited(
          _refine(groupId, seq, sources, kind, category, query, adultView, warningText),
        );
      } else {
        _stopEvents();
        state = state.copyWith(streaming: false);
      }
    } catch (error) {
      DiaryService.add('[聚合首页] 失败 seq=$seq error=$error');
      if (!ref.mounted || seq != _loadSeq) return;
      state = state.copyWith(
        error: error is AppFailure ? error.message : '$error',
        loading: false,
        loadingMore: false,
        streaming: false,
      );
      _stopEvents();
    } finally {
      if (!more && seq == _loadSeq) _inFlight = false;
    }
  }

  Future<void> _refine(
    String groupId,
    int seq,
    List<String> sources,
    String kind,
    String category,
    String query,
    bool adultView,
    String Function(Map<String, String> failed) warningText,
  ) async {
    try {
      final result = await _catalog.aggregateCatalog(
        sources: sources,
        page: 1,
        kind: kind,
        category: category,
        query: query,
        adultView: adultView,
        groupId: groupId,
        refine: true,
        sourcesTagged: true,
      );
      if (!ref.mounted || seq != _loadSeq || result.partial) return;
      state = state.copyWith(
        items: result.items,
        hasMore: result.hasMore,
        warning: warningText(result.failedSources),
        totalSources: result.totalSources,
        succeededSources: result.succeededSources,
        streaming: false,
      );
    } catch (_) {
      if (ref.mounted && seq == _loadSeq) {
        state = state.copyWith(streaming: false);
      }
    } finally {
      if (seq == _loadSeq) _stopEvents();
    }
  }

  /// 先用缓存铺一遍（瞬时），不改变分页游标。
  void primeCache(List<AggregatedDrama> cached) {
    if (cached.isEmpty) return;
    state = state.copyWith(items: cached);
  }

  /// 查询词或分类变更：清屏并重置游标。
  void reset({bool keepItems = false}) {
    _loadSeq++;
    _stopEvents();
    state = AggregateFeedState(
      items: keepItems ? state.items : const [],
      groupId: '',
    );
  }

  bool get inFlight => _inFlight;
}

final aggregateFeedProvider = NotifierProvider.autoDispose
    .family<AggregateFeedNotifier, AggregateFeedState, String>(
      (key) => AggregateFeedNotifier(),
    );
