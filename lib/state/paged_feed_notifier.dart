import 'package:flutter_riverpod/flutter_riverpod.dart';

/// 通用分页列表状态。
///
/// 推荐、合并队列、模块列表、下载列表四处是同一套形状：
/// `items` / `loading` / `more` / `hasMore` / `failedMore` / `error` / `generation`。
/// 收成一个泛型状态，各屏只写自己的「怎么取数」，不重复写状态机。
class PagedFeedState<T> {
  const PagedFeedState({
    this.items = const [],
    this.loading = false,
    this.more = false,
    this.hasMore = true,
    this.failedMore = false,
    this.error,
    this.generation = 0,
  });

  final List<T> items;
  final bool loading;
  final bool more;
  final bool hasMore;
  final bool failedMore;
  final String? error;
  final int generation;

  bool get busy => loading || more;
  bool get isEmpty => items.isEmpty;

  PagedFeedState<T> copyWith({
    List<T>? items,
    bool? loading,
    bool? more,
    bool? hasMore,
    bool? failedMore,
    String? error,
    bool clearError = false,
    int? generation,
  }) => PagedFeedState<T>(
    items: items ?? this.items,
    loading: loading ?? this.loading,
    more: more ?? this.more,
    hasMore: hasMore ?? this.hasMore,
    failedMore: failedMore ?? this.failedMore,
    error: clearError ? null : (error ?? this.error),
    generation: generation ?? this.generation,
  );
}

/// 通用分页控制器。
///
/// 只做「代次 + 状态收口 + 错误分流」，取数逻辑由调用方通过 [fetch] 传入。
/// 这样四处的状态机只写一遍，各自保留自己的业务差异。
class PagedFeedNotifier<T> extends StateNotifier<PagedFeedState<T>> {
  PagedFeedNotifier() : super(PagedFeedState<T>());

  /// 开新代次并返回编号。
  int begin() {
    final next = state.generation + 1;
    state = state.copyWith(generation: next);
    return next;
  }

  /// 当前代次是否仍然有效。
  bool alive(int generation) => mounted && generation == state.generation;

  void patch({
    List<T>? items,
    bool? loading,
    bool? more,
    bool? hasMore,
    bool? failedMore,
    String? error,
    bool clearError = false,
    int? generation,
  }) => state = state.copyWith(
    items: items,
    loading: loading,
    more: more,
    hasMore: hasMore,
    failedMore: failedMore,
    error: error,
    clearError: clearError,
    generation: generation,
  );

  /// 整页替换（首次加载、切分类）。
  void replace(List<T> items, {required bool hasMore, String? warning}) {
    state = state.copyWith(
      items: items,
      hasMore: hasMore,
      loading: false,
      more: false,
      error: warning,
      clearError: warning == null,
    );
  }

  /// 追加一页（下拉加载）。
  void append(List<T> items, {required bool hasMore, String? warning}) {
    state = state.copyWith(
      items: [...state.items, ...items],
      hasMore: hasMore,
      loading: false,
      more: false,
      failedMore: false,
      error: warning,
      clearError: warning == null,
    );
  }

  /// 失败收口。
  void fail(Object error, {bool more = false}) {
    state = state.copyWith(
      loading: false,
      more: false,
      failedMore: more,
      error: error.toString(),
    );
  }

  /// 只标忙碌，不动数据。
  void startLoading({bool more = false}) {
    state = state.copyWith(
      loading: !more,
      more: more,
      clearError: true,
      failedMore: false,
    );
  }

  /// 用新数据替换命中 id 的条目，保留顺序。
  void mergeById(
    Map<String, T> updates,
    String Function(T item) idOf,
    T Function(T item, T update) merge,
  ) {
    if (updates.isEmpty) return;
    state = state.copyWith(
      items: [
        for (final item in state.items)
          updates[idOf(item)] == null
              ? item
              : merge(item, updates[idOf(item)]!),
      ],
    );
  }

  /// 切分类：清空列表与游标。
  void reset({bool keepItems = false}) {
    begin();
    state = PagedFeedState<T>(
      items: keepItems ? state.items : const [],
      generation: state.generation,
    );
  }

  @override
  void dispose() {
    begin();
    super.dispose();
  }
}

/// 按 key 分家族；`autoDispose` 离开页面即释放。
final pagedFeedProvider = StateNotifierProvider.autoDispose
    .family<PagedFeedNotifier<Object?>, PagedFeedState<Object?>, String>(
      (ref, key) => PagedFeedNotifier<Object?>(),
    );
