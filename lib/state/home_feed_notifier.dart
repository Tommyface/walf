import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../domain/models.dart';

/// 首页列表的状态。
///
/// 从 `_HomeScreenState` 的六个字段搬出来：`_items` / `_loading` /
/// `_loadingMore` / `_hasMore` / `_error` / `_submittedQuery`，
/// 外加 `_generation` 当并发闸门。
///
/// 保留「字段式」读写接口：屏幕里 50 多处 `_items = …` 的写法不用改，
/// 但每次写入都走 Notifier，重建由 `ref.watch` 驱动，不再需要 `setState`。
class HomeFeedState {
  const HomeFeedState({
    this.items = const [],
    this.loading = true,
    this.loadingMore = false,
    this.hasMore = true,
    this.error,
    this.submittedQuery = '',
    this.generation = 0,
    this.categoryGeneration = 0,
    this.categoriesLoading = false,
    this.categoriesError,
    this.searchVisible = false,
    this.showRecommendations = false,
    this.selectionMode = false,
    this.aggregateFirst = true,
  });

  final List<Drama> items;
  final bool loading;
  final bool loadingMore;
  final bool hasMore;
  final String? error;
  final String submittedQuery;
  final int generation;
  final int categoryGeneration;
  final bool categoriesLoading;
  final String? categoriesError;
  final bool searchVisible;
  final bool showRecommendations;
  final bool selectionMode;
  final bool aggregateFirst;

  HomeFeedState copyWith({
    List<Drama>? items,
    bool? loading,
    bool? loadingMore,
    bool? hasMore,
    String? error,
    bool clearError = false,
    String? submittedQuery,
    int? generation,
    int? categoryGeneration,
    bool? categoriesLoading,
    String? categoriesError,
    bool clearCategoriesError = false,
    bool? searchVisible,
    bool? showRecommendations,
    bool? selectionMode,
    bool? aggregateFirst,
  }) => HomeFeedState(
    items: items ?? this.items,
    loading: loading ?? this.loading,
    loadingMore: loadingMore ?? this.loadingMore,
    hasMore: hasMore ?? this.hasMore,
    error: clearError ? null : (error ?? this.error),
    submittedQuery: submittedQuery ?? this.submittedQuery,
    generation: generation ?? this.generation,
    categoryGeneration: categoryGeneration ?? this.categoryGeneration,
    categoriesLoading: categoriesLoading ?? this.categoriesLoading,
    categoriesError: clearCategoriesError
        ? null
        : (categoriesError ?? this.categoriesError),
    searchVisible: searchVisible ?? this.searchVisible,
    showRecommendations: showRecommendations ?? this.showRecommendations,
    selectionMode: selectionMode ?? this.selectionMode,
    aggregateFirst: aggregateFirst ?? this.aggregateFirst,
  );
}

class HomeFeedNotifier extends StateNotifier<HomeFeedState> {
  HomeFeedNotifier() : super(const HomeFeedState());

  /// 开新代次并返回它的编号。
  int bumpGeneration() {
    final next = state.generation + 1;
    state = state.copyWith(generation: next);
    return next;
  }

  void setItems(List<Drama> items) => state = state.copyWith(items: items);

  void setLoading(bool value) => state = state.copyWith(loading: value);

  void setLoadingMore(bool value) =>
      state = state.copyWith(loadingMore: value);

  void setHasMore(bool value) => state = state.copyWith(hasMore: value);

  void setError(String? value) => state = value == null
      ? state.copyWith(clearError: true)
      : state.copyWith(error: value);

  void setSubmittedQuery(String value) =>
      state = state.copyWith(submittedQuery: value);

  /// 一次性写多条，避免连续 setter 触发多次通知。
  void patch({
    List<Drama>? items,
    bool? loading,
    bool? loadingMore,
    bool? hasMore,
    String? error,
    bool clearError = false,
    String? submittedQuery,
    int? generation,
    int? categoryGeneration,
    bool? categoriesLoading,
    String? categoriesError,
    bool clearCategoriesError = false,
    bool? searchVisible,
    bool? showRecommendations,
    bool? selectionMode,
    bool? aggregateFirst,
  }) => state = state.copyWith(
    items: items,
    loading: loading,
    loadingMore: loadingMore,
    hasMore: hasMore,
    error: error,
    clearError: clearError,
    submittedQuery: submittedQuery,
    generation: generation,
    categoryGeneration: categoryGeneration,
    categoriesLoading: categoriesLoading,
    categoriesError: categoriesError,
    clearCategoriesError: clearCategoriesError,
    searchVisible: searchVisible,
    showRecommendations: showRecommendations,
    selectionMode: selectionMode,
    aggregateFirst: aggregateFirst,
  );

  /// 强制通知一次，不改数据。
  ///
  /// 用于「页面依赖的外部签名变了，但列表状态本身没变」的场景
  /// （站源可见性、下载权限、筛选范围），替代原来的 `setState(() {})`。
  void touch() => state = state.copyWith();

  /// 把一批新数据合并进当前列表（后台更新后用）。
  void mergeItems(Map<String, Drama> updates) {
    if (updates.isEmpty) return;
    state = state.copyWith(
      items: [
        for (final item in state.items)
          updates[item.id] == null ? item : item.merge(updates[item.id]!),
      ],
    );
  }

  @override
  void dispose() {
    super.dispose();
  }
}

final homeFeedProvider =
    StateNotifierProvider<HomeFeedNotifier, HomeFeedState>(
      (ref) => HomeFeedNotifier(),
    );
