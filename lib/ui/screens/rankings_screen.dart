import 'package:material_ui/material_ui.dart';

import '../../app/page_route.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../ui/components/catalog_filters.dart';
import '../../data/core_bridge.dart';
import '../../ui/screens/detail_screen.dart';
import '../../data/local/local_store.dart';
import '../../domain/models.dart';
import '../../data/ranking_models.dart';
import '../../ui/components/widgets.dart';
import '../../state/rankings_notifier.dart';
import '../../repository/app_repository.dart';
// E1：令牌深化——只替换字号/圆角等与主题无关的尺寸令牌，颜色仍走 Theme.of
// 保持深浅主题感知。不盲目把 colorScheme 换成深色硬编码 WeftTokens。
import '../theme/weft_dimens.dart';
import '../theme/weft_tokens.dart';

class RankingsScreen extends ConsumerStatefulWidget {
  const RankingsScreen({
    super.key,
    required this.repository,
    required this.store,
    required this.initialGroup,
    this.embedded = false,
  });
  final AppRepository repository;
  final LocalStore store;
  final String initialGroup;

  /// v5：作为底部 tab 内嵌时只返回内容区，不另起 Scaffold / AppBar。
  final bool embedded;

  @override
  ConsumerState<RankingsScreen> createState() => _RankingsScreenState();
}

class _RankingsScreenState extends ConsumerState<RankingsScreen> {
  final _scroll = ScrollController();

  RankingsNotifier get _notifier => ref.read(rankingsProvider.notifier);

  /// build 里用：订阅状态变化。
  RankingsState get _watch => ref.watch(rankingsProvider);

  /// 回调里用：只取当前值，不建立订阅（Riverpod 禁止在 build 外 watch）。
  RankingsState get _read => ref.read(rankingsProvider);

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    widget.repository.catalogUpdates.addListener(_metadataChanged);
    _initialize();
  }

  @override
  void dispose() {
    widget.repository.catalogUpdates.removeListener(_metadataChanged);
    _scroll.removeListener(_onScroll);
    _scroll.dispose();
    super.dispose();
  }

  void _onScroll() {
    final state = _read;
    if (!mounted || !state.hasMore || state.loading || state.more) return;
    if (!_scroll.hasClients) return;
    final position = _scroll.position;
    final threshold = (position.viewportDimension * 1.2).clamp(260.0, 720.0);
    if (position.extentAfter <= threshold) {
      _notifier.load(more: true);
    }
  }

  void _metadataChanged() {
    if (mounted) ref.invalidate(rankingsProvider);
  }

  void _initialize() => _notifier.initialize(widget.initialGroup);

  void _load({bool more = false, bool force = false}) =>
      _notifier.load(more: more, force: force);

  void _select(RankingBoard board) {
    _notifier.select(board);
    if (_scroll.hasClients) _scroll.jumpTo(0);
    _notifier.load();
  }

  @override
  Widget build(BuildContext context) {
    final state = _watch;
    final groups = SourceGroup.fromSources(
      state.boards.map((board) => SourceSite.byId(board.source)).toSet(),
    );
    final boards = state.boards
        .where((board) => board.groupId == state.board?.groupId)
        .toList();
    final items = state.items
        .map(
          (item) => RankingItem(
            item.rank,
            widget.repository.catalogUpdates.current(item.drama),
            metric: item.metric,
          ),
        )
        .where(
          (item) =>
              widget.store.allowsSource(item.drama.source) &&
              !(item.drama.source == 'huangdou' &&
                  widget.store.hideVip &&
                  item.drama.vip),
        )
        .toList();
    // v5：站源切换 + 刷新在两种模式下复用。
    Widget titleBar() => PopupMenuButton<SourceGroup>(
      tooltip: '切换榜单站源',
      enabled: groups.length > 1,
      onSelected: (group) => _select(
        state.boards.firstWhere((board) => board.groupId == group.id),
      ),
      itemBuilder: (_) => [
        for (final group in groups)
          PopupMenuItem(value: group, child: Text(group.name)),
      ],
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            state.board == null
                ? '榜单'
                : '${SourceSite.byId(state.board!.source).groupName}榜单',
            // E1：字号/字重走 WeftType.title，颜色由 AppBar 主题接管。
            style: WeftType.title,
          ),
          if (groups.length > 1) const Icon(Icons.expand_more_rounded),
        ],
      ),
    );
    Widget refreshButton() => RefreshAction(
      loading: state.loading || state.more,
      tooltip: '更新榜单',
      onPressed: state.board == null ? _initialize : () => _load(force: true),
    );
    // v5：内嵌为 tab 时去掉独立 AppBar，把站源切换与刷新移到内容顶部。
    return Scaffold(
      appBar: widget.embedded
          ? null
          : AppBar(title: titleBar(), actions: [refreshButton()]),
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            if (widget.embedded)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 6, 8, 2),
                child: Row(
                  children: [
                    Expanded(child: titleBar()),
                    refreshButton(),
                  ],
                ),
              ),
            if (boards.isNotEmpty)
              CatalogFilters(
                key: ValueKey('ranking-boards-${state.board!.groupId}'),
                categories: [
                  for (final board in boards)
                    CatalogCategory(board.id, board.name),
                ],
                category: state.board!.id,
                onCategory: (id) =>
                    _select(boards.firstWhere((board) => board.id == id)),
                onRetry: () => _load(force: true),
              ),
            if (state.board != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    [
                      state.board!.description,
                      if (state.updated.isNotEmpty) state.updated,
                    ].join(' '),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              ),
            if (state.loading && items.isNotEmpty)
              const LinearProgressIndicator(minHeight: 2),
            if (state.error != null && items.isNotEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        state.error!,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    ),
                    TextButton(
                      onPressed: state.loading || state.more
                          ? null
                          : () => _load(more: state.failedMore, force: true),
                      child: const Text('重试'),
                    ),
                  ],
                ),
              ),
            if (!state.loading && state.boards.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                child: Text(
                  '当前可用站源暂无榜单，可在「站源」中启用其他站源后再试。',
                  // E1：12px → WeftType.small（12.5），设计阶梯内。
                  style: WeftType.small,
                ),
              ),
            Expanded(
              child: state.loading && items.isEmpty
                  ? Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const CircularProgressIndicator(),
                          if (state.board?.source == 'hongguo') ...[
                            const SizedBox(height: 16),
                            const Text('正在获取榜单，数据未完整返回时会自动重试'),
                          ],
                        ],
                      ),
                    )
                  : items.isEmpty
                  ? StatusPanel(
                      title: state.error == null ? '暂无榜单内容' : '榜单暂时无法加载',
                      message: state.error ?? '当前站源暂无可显示的榜单。',
                      onRetry: state.board == null
                          ? _initialize
                          : () => _load(force: true),
                    )
                  : RefreshIndicator(
                      onRefresh: () async => _load(force: true),
                      child: ListView.builder(
                        key: ValueKey('ranking-${state.board!.id}'),
                        controller: _scroll,
                        physics: const AlwaysScrollableScrollPhysics(),
                        padding: const EdgeInsets.fromLTRB(12, 0, 12, 24),
                        itemCount: items.length + 1,
                        itemBuilder: (context, index) {
                          if (index == items.length) {
                            return Center(
                              child: state.more
                                  ? const Padding(
                                      padding: EdgeInsets.all(16),
                                      child: CircularProgressIndicator(),
                                    )
                                  : state.hasMore
                                  ? OutlinedButton(
                                      onPressed: () => _load(more: true),
                                      child: const Text('加载更多'),
                                    )
                                  : const Padding(
                                      padding: EdgeInsets.all(16),
                                      child: Text('已显示全部榜单'),
                                    ),
                            );
                          }
                          final item = items[index];
                          return Card(
                            // key 必须在 Card 上。原来加在 InkWell 上只影响
                            // InkWell 那一层，Card 仍按位置复用——刷新榜单后
                            // onFocusChange 里的 Scrollable.ensureVisible 会
                            // 滚到错的行。
                            //
                            // 用 drama.id 而不是 rank：rank 每次刷新都变，
                            // 拿它做 key 等于每刷一次全量重建。
                            key: ValueKey('rank-${item.drama.id}'),
                            child: InkWell(
                              borderRadius: BorderRadius.circular(12),
                              onFocusChange: (focused) {
                                if (focused) {
                                  Scrollable.ensureVisible(
                                    context,
                                    alignment: .4,
                                  );
                                }
                              },
                              onTap: () => Navigator.push<void>(
                                context,
                                WeftPageRoute(
                                  builder: (_) => DetailScreen(
                                    drama: item.drama,
                                    repository: widget.repository,
                                    store: widget.store,
                                  ),
                                ),
                              ),
                              child: Padding(
                                padding: const EdgeInsets.all(12),
                                child: Row(
                                  children: [
                                    SizedBox(
                                      width: 36,
                                      child: Text(
                                        '${item.rank}',
                                        style: TextStyle(
                                          fontSize: 24,
                                          fontWeight: FontWeight.w800,
                                          color: item.rank <= 3
                                              ? Theme.of(
                                                  context,
                                                ).colorScheme.primary
                                              : Theme.of(
                                                  context,
                                                ).colorScheme.onSurfaceVariant,
                                        ),
                                      ),
                                    ),
                                    SizedBox(
                                      width: 72,
                                      height: 108,
                                      child: DramaCover(
                                        drama: item.drama,
                                        repository: widget.repository,
                                        radius: 8,
                                      ),
                                    ),
                                    const SizedBox(width: 14),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            item.drama.title,
                                            maxLines: 2,
                                            overflow: TextOverflow.ellipsis,
                                            style: Theme.of(
                                              context,
                                            ).textTheme.titleMedium,
                                          ),
                                          if (item.drama.category.isNotEmpty)
                                            Text(
                                              item.drama.category,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                          if (item.metric.isNotEmpty)
                                            Padding(
                                              padding: const EdgeInsets.only(
                                                top: 8,
                                              ),
                                              child: Text(
                                                item.metric,
                                                style: TextStyle(
                                                  color: Theme.of(
                                                    context,
                                                  ).colorScheme.primary,
                                                ),
                                              ),
                                            ),
                                        ],
                                      ),
                                    ),
                                    const Icon(Icons.chevron_right_rounded),
                                  ],
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
