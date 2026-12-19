import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../ui/components/catalog_filters.dart';
import '../../data/core_bridge.dart';
import '../../data/local/local_store.dart';
import '../../domain/models.dart';
import '../../ui/screens/playback_launch_screen.dart';
import '../../ui/components/dramax_card.dart';
import '../../ui/components/drama_grid_skeleton.dart';
import '../../ui/components/widgets.dart';
import '../../state/paged_feed_notifier.dart';
import '../../repository/app_repository.dart';

class RecommendationsScreen extends ConsumerStatefulWidget {
  const RecommendationsScreen({
    super.key,
    required this.repository,
    required this.store,
    this.embedded = false,
  });
  final AppRepository repository;
  final LocalStore store;
  final bool embedded;

  @override
  ConsumerState<RecommendationsScreen> createState() => _RecommendationsScreenState();
}

class _RecommendationsScreenState extends ConsumerState<RecommendationsScreen> {
  static const _genres = [
    CatalogCategory('short_play', '真人剧'),
    CatalogCategory('comic_series', '漫剧'),
    CatalogCategory('ai_series', 'AI 剧'),
  ];
  final _scroll = ScrollController();
  String _genre = 'short_play';

  static const _feedKey = 'recommendations';

  PagedFeedNotifier<Drama> get _feed =>
      ref.read(pagedFeedProvider(_feedKey).notifier) as PagedFeedNotifier<Drama>;
  PagedFeedState<Drama> get _feedState =>
      ref.read(pagedFeedProvider(_feedKey)) as PagedFeedState<Drama>;

  List<Drama> get _items => _feedState.items;
  bool get _loading => _feedState.loading;
  bool get _more => _feedState.more;
  bool get _hasMore => _feedState.hasMore;
  bool get _failedMore => _feedState.failedMore;
  String? get _error => _feedState.error;
  int get _generation => _feedState.generation;

  @override
  void initState() {
    super.initState();
    widget.repository.catalogUpdates.addListener(_metadataChanged);
    _load();
  }

  @override
  void dispose() {
    widget.repository.catalogUpdates.removeListener(_metadataChanged);
    unawaited(widget.repository.cancelRecommendations());
    _scroll.dispose();
    super.dispose();
  }

  void _metadataChanged() {
    final drama = widget.repository.catalogUpdates.latest;
    if (!mounted || drama == null) return;
    _feed.mergeById({drama.id: drama}, (item) => item.id, (a, b) => a.merge(b));
  }

  Future<void> _load({bool more = false, bool force = false}) async {
    if (more && (_loading || _more || !_hasMore)) return;
    final generation = _feed.begin();
    final genre = _genre;
    _feed.startLoading(more: more);
    _feed.patch(failedMore: more);
    try {
      await widget.repository.cancelRecommendations();
      if (!mounted || generation != _generation) return;
      final page = await widget.repository.recommendations(
        genre,
        more: more,
        force: force,
      );
      if (!_feed.alive(generation)) return;
      if (more) {
        _feed.append(
          page.items,
          hasMore: page.hasMore,
          warning: page.warning.isEmpty ? null : page.warning,
        );
      } else {
        _feed.replace(
          page.items,
          hasMore: page.hasMore,
          warning: page.warning.isEmpty ? null : page.warning,
        );
      }
    } catch (error) {
      if (!_feed.alive(generation)) return;
      _feed.fail(error, more: more);
    }
  }

  void _select(String genre) {
    if (_genre == genre) return;
    setState(() => _genre = genre);
    _feed.reset();
    if (_scroll.hasClients) _scroll.jumpTo(0);
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final refresh = RefreshAction(
      loading: _loading || _more,
      tooltip: '刷新推荐',
      onPressed: () => _load(force: true),
    );
    final content = Column(
      children: [
        CatalogFilters(
          categories: _genres,
          category: _genre,
          onCategory: _select,
          onRetry: () => _load(force: true),
          trailing: widget.embedded ? refresh : null,
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Text(
              '公开推荐 · 已加载 ${_items.length} 部',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        ),
        if (_loading && _items.isNotEmpty)
          const LinearProgressIndicator(minHeight: 2),
        if (_error != null && _items.isNotEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    _error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
                TextButton(
                  onPressed: _loading || _more
                      ? null
                      : () => _load(more: _failedMore, force: !_failedMore),
                  child: const Text('重试'),
                ),
              ],
            ),
          ),
        Expanded(
          child: !widget.store.allowsSource('hongguo')
              ? const StatusPanel(title: '当前用户未开放红果', message: '可在用户管理中调整站源权限。')
              : _loading && _items.isEmpty
              // 首屏等红果返回时铺与真实卡片同尺寸的骨架：
              // 用户看到的是「界面已就绪」，而不是一个孤零零的转圈。
              // padding 必须写 16——本页真实网格是 EdgeInsets.all(16)，
              // 不传的话宽屏下骨架走 24，替换那一帧会横向跳。
              ? const DramaGridSkeleton(padding: 16.0)
              : _items.isEmpty
              ? StatusPanel(
                  title: _error == null ? '暂无推荐' : '推荐暂时无法加载',
                  message: _error ?? '稍后刷新可获取新的推荐。',
                  onRetry: () => _load(force: true),
                )
              : LayoutBuilder(
                  builder: (context, constraints) => RefreshIndicator(
                    onRefresh: () => _load(force: true),
                    child: CustomScrollView(
                      controller: _scroll,
                      physics: const AlwaysScrollableScrollPhysics(),
                      slivers: [
                        SliverPadding(
                          padding: const EdgeInsets.all(16),
                          sliver: SliverGrid(
                            gridDelegate: dramaXGridDelegate(
                              context,
                              constraints.maxWidth - 32,
                            ),
                            delegate: SliverChildBuilderDelegate((
                              context,
                              index,
                            ) {
                              final drama = _items[index];
                              return DramaXCard(
                                key: ValueKey(drama.id),
                                drama: drama,
                                repository: widget.repository,
                                onTap: () => unawaited(
                                  openPlaybackDirectly(
                                    context,
                                    drama: drama,
                                    repository: widget.repository,
                                    store: widget.store,
                                  ),
                                ),
                              );
                            }, childCount: _items.length),
                          ),
                        ),
                        SliverToBoxAdapter(
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                            child: Center(
                              child: _more
                                  ? const CircularProgressIndicator()
                                  : _hasMore
                                  ? OutlinedButton.icon(
                                      onPressed: () => _load(more: true),
                                      icon: const Icon(
                                        Icons.auto_awesome_rounded,
                                      ),
                                      label: const Text('继续推荐'),
                                    )
                                  : TextButton(
                                      onPressed: () => _load(force: true),
                                      child: const Text('本轮推荐已看完，刷新获取新推荐'),
                                    ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
        ),
      ],
    );
    if (widget.embedded) return content;
    return Scaffold(
      appBar: AppBar(title: const Text('红果推荐'), actions: [refresh]),
      body: SafeArea(top: false, child: content),
    );
  }
}
