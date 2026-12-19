import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/frame_timing_log.dart';
import '../data/local/local_store.dart';
import '../domain/models.dart';
import './app_providers.dart';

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
    this.aggregateFirst = false,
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

class HomeFeedNotifier extends Notifier<HomeFeedState> {
  /// [aggregateFirst] 由测试或覆盖入口显式注入；为 null 时从 LocalStore 读回。
  HomeFeedNotifier({this.aggregateFirst});

  final bool? aggregateFirst;

  @override
  HomeFeedState build() {
    final explicit = aggregateFirst;
    if (explicit != null) return HomeFeedState(aggregateFirst: explicit);
    // 发现页视图模式是用户偏好，冷启动从 LocalStore 读回。
    // store 由 main() 在 runApp 前注入：首页构建时必然非空，空值是测试隔离场景。
    final store = ref.read(storeProvider);
    return HomeFeedState(aggregateFirst: store?.aggregateFirst ?? false);
  }

  /// 开新代次并返回它的编号。
  int bumpGeneration() {
    final next = state.generation + 1;
    state = state.copyWith(generation: next);
    return next;
  }

  /// 分类加载代次自增并返回新值（原 `++_categoryGeneration` setter 的替代）。
  int bumpCategoryGeneration() {
    final next = state.categoryGeneration + 1;
    state = state.copyWith(categoryGeneration: next);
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

  /// 分类错误：null 表示「清空」，非 null 表示「设置」。
  ///
  /// copyWith 的 categoriesError:null 语义是「不改」（因为要用 ?? 保留旧值），
  /// 所以清空必须走 clearCategoriesError。屏幕层原来靠一个转发 setter 封装
  /// 这个差异，访问器收敛后由这个方法承接，避免 UI 直接 patch 漏掉清空。
  void setCategoriesError(String? value) => state = state.copyWith(
    categoriesError: value,
    clearCategoriesError: value == null,
  );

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

  /// 提交搜索时重置会话态：列表、游标、UI 开关全部回到初始值，
  /// 但保留 [aggregateFirst] 这一持久化偏好。
  ///
  /// 原来这里用 `ref.invalidate(homeFeedProvider)` 重建整个 notifier，
  /// 会把用户选的「按站源浏览」一起冲回默认聚合视图。
  void resetForSearch() =>
      state = HomeFeedState(aggregateFirst: state.aggregateFirst);

  /// 强制通知一次，不改数据。
  ///
  /// 用于「页面依赖的外部签名变了，但列表状态本身没变」的场景
  /// （站源可见性、下载权限、筛选范围），替代原来的 `setState(() {})`。
  void touch() => state = state.copyWith();

  /// 把一批新数据合并进当前列表（后台更新后用）。
  void mergeItems(Map<String, Drama> updates) {
    if (updates.isEmpty) return;
    PerfMark.wrap('merge', () {
      state = state.copyWith(
        items: [
          for (final item in state.items)
            updates[item.id] == null ? item : item.merge(updates[item.id]!),
        ],
      );
    });
  }
}

final homeFeedProvider =
    NotifierProvider<HomeFeedNotifier, HomeFeedState>(HomeFeedNotifier.new);
