import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/bridge_errors.dart';
import '../domain/models.dart';
import '../data/ranking_models.dart';
import '../data/local/local_store.dart';
import '../repository/app_repository.dart';
import './app_providers.dart';

/// 排行榜状态。
///
/// 从 `_RankingsScreenState` 的 11 个字段搬出来：`boards` / `board` / `items` /
/// `loading` / `more` / `hasMore` / `failedMore` / `page` / `generation` / `error` / `updated`。
/// 屏幕只剩「滚动控制器」这一个纯 UI 局部态。
class RankingsState {
  const RankingsState({
    this.boards = const [],
    this.board,
    this.items = const [],
    this.loading = true,
    this.more = false,
    this.hasMore = false,
    this.failedMore = false,
    this.page = 1,
    this.error,
    this.updated = '',
  });

  final List<RankingBoard> boards;
  final RankingBoard? board;
  final List<RankingItem> items;
  final bool loading;
  final bool more;
  final bool hasMore;
  final bool failedMore;
  final int page;
  final String? error;
  final String updated;

  bool get isEmpty => items.isEmpty;

  RankingsState copyWith({
    List<RankingBoard>? boards,
    RankingBoard? board,
    List<RankingItem>? items,
    bool? loading,
    bool? more,
    bool? hasMore,
    bool? failedMore,
    int? page,
    String? error,
    bool clearError = false,
    String? updated,
  }) => RankingsState(
    boards: boards ?? this.boards,
    // 与其它字段一致：未传 board 时保留当前选中项。
    // 原实现 `board: board` 会让 load()/loadMore() 等不传 board 的
    // copyWith 把已选榜单抹成 null，导致 initialize 后 board 丢失。
    board: board ?? this.board,
    items: items ?? this.items,
    loading: loading ?? this.loading,
    more: more ?? this.more,
    hasMore: hasMore ?? this.hasMore,
    failedMore: failedMore ?? this.failedMore,
    page: page ?? this.page,
    error: clearError ? null : (error ?? this.error),
    updated: updated ?? this.updated,
  );
}

/// 排行榜控制器。
///
/// 代次语义与 P2 的聚合一致：`_generation` 每次请求自增，旧代次结果静默丢弃。
/// `error` 按 severity 决定要不要冒泡到 UI：`silent` 只写日志。
class RankingsNotifier extends Notifier<RankingsState> {
  /// 生产入口走无参构造，依赖在 [build] 里从 provider 解析；
  /// 测试可通过 [rankingsProvider] 的 overrideWith 显式注入桩与闭包。
  RankingsNotifier({
    CatalogRankingGateway? catalog,
    bool Function(String source)? allowsSource,
    bool Function()? hideVip,
  }) : _catalogOverride = catalog,
       _allowsSourceOverride = allowsSource,
       _hideVipOverride = hideVip;

  final CatalogRankingGateway? _catalogOverride;
  final bool Function(String source)? _allowsSourceOverride;
  final bool Function()? _hideVipOverride;

  /// 只依赖榜单一面：拿不到目录/聚合/搜索能力，权限写在类型上。
  late CatalogRankingGateway _catalog;

  /// 只依赖两个判据，不把整个 `LocalStore` 拖进来——测试可以直接传闭包。
  late bool Function(String source) _allowsSource;
  late bool Function() _hideVip;

  bool get hideVip => _hideVip();

  int _generation = 0;

  @override
  RankingsState build() {
    ref.onDispose(() => _generation++);
    final catalog = _catalogOverride;
    final allowsSource = _allowsSourceOverride;
    final hideVip = _hideVipOverride;
    if (catalog != null && allowsSource != null && hideVip != null) {
      _catalog = catalog;
      _allowsSource = allowsSource;
      _hideVip = hideVip;
    } else {
      final store = ref.watch(storeProvider);
      if (store == null) throw StateError('store 尚未初始化');
      _catalog = ref.watch(catalogProvider);
      _allowsSource = store.allowsSource;
      _hideVip = () => store.hideVip;
    }
    return const RankingsState();
  }

  Future<void> initialize(String groupId) async {
    final generation = ++_generation;
    state = state.copyWith(loading: true, clearError: true);
    try {
      final boards = (await _catalog.rankingBoards())
          .where((board) => _allowsSource(board.source))
          .toList();
      if (generation != _generation) return;
      final board =
          boards.where((b) => b.groupId == groupId).firstOrNull ??
          boards.firstOrNull;
      state = state.copyWith(
        boards: boards,
        board: board,
        loading: false,
        clearError: true,
      );
      if (board != null) await load();
    } catch (error) {
      if (generation != _generation) return;
      final silent = _isSilent(error);
      state = state.copyWith(
        loading: false,
        error: silent ? null : _text(error),
        clearError: silent,
      );
    }
  }

  Future<void> load({bool more = false, bool force = false}) async {
    final board = state.board;
    if (board == null) return;
    if (more && (state.loading || state.more || !state.hasMore)) return;
    final generation = ++_generation;
    state = state.copyWith(
      loading: !more,
      more: more,
      clearError: true,
      failedMore: false,
    );
    try {
      final result = await _catalog.rankings(
        board.id,
        page: more ? state.page + 1 : 1,
        force: force,
      );
      if (generation != _generation) return;
      final rows = <String, RankingItem>{
        if (more)
          for (final item in state.items) item.drama.id: item,
        for (final item in result.items) item.drama.id: item,
      };
      state = state.copyWith(
        items: rows.values.toList()..sort((a, b) => a.rank.compareTo(b.rank)),
        page: result.page,
        hasMore: result.hasMore,
        updated: result.updatedText,
        error: result.warning.isEmpty ? null : result.warning,
        clearError: result.warning.isEmpty,
        loading: false,
        more: false,
      );
    } catch (error) {
      if (generation != _generation) return;
      final silent = _isSilent(error);
      state = state.copyWith(
        error: silent ? null : _text(error),
        clearError: silent,
        failedMore: more,
        loading: false,
        more: false,
      );
    }
  }

  void select(RankingBoard board) {
    if (state.board?.id == board.id) return;
    _generation++;
    state = state.copyWith(
      board: board,
      items: const [],
      updated: '',
      page: 1,
      hasMore: false,
    );
  }

  bool _isSilent(Object error) =>
      error is AppFailure && error.severity == FailureSeverity.silent;

  String _text(Object error) => error.toString();
}

/// 排行榜 Notifier 的 Provider。
///
/// `autoDispose`：离开榜单页即释放，重进重新拉——排行榜是低频页，缓存反而会显示过期数据。
final rankingsProvider =
    NotifierProvider.autoDispose<RankingsNotifier, RankingsState>(
      () => RankingsNotifier(),
    );
