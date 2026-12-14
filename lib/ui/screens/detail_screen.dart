import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../app/page_route.dart';
import '../../app/route.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import '../../ui/components/app_layout.dart';
import '../../data/core_bridge.dart';
import '../../data/diary_service.dart';
import '../../ui/components/cross_source.dart';
import '../../ui/components/source_sheet.dart';
import '../../ui/components/download_picker.dart';
import '../../ui/screens/downloads_screen.dart';
import '../../data/local/local_store.dart';
import '../../domain/models.dart';
import '../../ui/screens/player_screen.dart';
import '../../ui/components/remote_widgets.dart';
import '../../ui/components/widgets.dart';
import '../../ui/screens/sources_screen.dart';
import '../../ui/components/episode_browser.dart';
import '../../ui/components/episode_pick_sheet.dart';
import '../../data/follow_state.dart';
import '../../data/playback_preloader.dart';
import '../../data/hongguo_series.dart';
import '../theme/design_tokens.dart';
import '../theme/weft_dimens.dart';
import '../theme/weft_tokens.dart';
import '../../state/detail_notifier.dart';
import '../../repository/app_repository.dart';

part 'detail_backdrop.dart';
part 'detail_controller.dart';
part 'detail_episodes.dart';
part 'detail_hero.dart';
part 'detail_recs.dart';
part 'detail_routes.dart';

class DetailScreen extends ConsumerStatefulWidget {
  const DetailScreen({
    super.key,
    required this.drama,
    required this.repository,
    required this.store,
    this.resumeOnOpen = false,
    this.downloadOnOpen = false,
    this.switchSources = const [],
    this.switchTitle = '',
    this.adultView = false,
  });
  final Drama drama;
  final AppRepository repository;
  final LocalStore store;
  final bool resumeOnOpen;
  final bool downloadOnOpen;

  /// 同一部剧在其它站源上的候选。非空时详情页提供「切换源」入口，
  /// 用于主源播不了的情况 —— 聚合视图直接进主源，这里就是兜底。
  final List<AggregatedSource> switchSources;
  final String switchTitle;
  final bool adultView;
  @override
  ConsumerState<DetailScreen> createState() => _DetailScreenState();
}

class _DetailScreenState extends ConsumerState<DetailScreen> {
  DetailNotifier get _detailNotifier =>
      ref.read(detailStateProvider(widget.drama.id).notifier);

  DetailState get _detailCurrent =>
      ref.read(detailStateProvider(widget.drama.id));

  DramaDetail? get _detail => _detailCurrent.detail;
  String? get _error => _detailCurrent.error;
  bool get _loading => _detailCurrent.loading;
  int get _episodePage => _detailCurrent.episodePage;

  bool _expandedDescription = false;
  bool _episodesExpanded = false;
  final _episodeAnchor = GlobalKey();
  final _detailScroll = ScrollController();
  bool _initialActionHandled = false;
  late final int _profileEpoch;

  /// 首集预热：详情页停留期间提前解析播放地址，点播放时直接命中。
  ///
  /// 传给 PlayerScreen 复用，所以起播少一次完整的解析往返。
  late final PlaybackPreloader _preloader = PlaybackPreloader(
    widget.repository,
  );

  Widget? get _sourceDiagnostics => widget.repository.supportsSourceManagement
      ? SourceDiagnosticsButton(
          repository: widget.repository,
          store: widget.store,
          drama: widget.drama,
        )
      : null;

  @override
  void initState() {
    super.initState();
    _profileEpoch = widget.store.profileEpoch;
    widget.store.addListener(_onStoreChanged);
    _load();
  }

  @override
  void didUpdateWidget(covariant DetailScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.store != widget.store) {
      oldWidget.store.removeListener(_onStoreChanged);
      widget.store.addListener(_onStoreChanged);
    }
  }

  @override
  void dispose() {
    _detailScroll.dispose();
    _preloader.dispose();
    widget.store.removeListener(_onStoreChanged);
    super.dispose();
  }

  Widget build(BuildContext context) {
    // 建立订阅：字段经 getter 用 ref.read 读取，必须在这里 watch 一次。
    ref.watch(detailStateProvider(widget.drama.id));
    final drama = _detail?.drama ?? widget.drama;
    final watched = widget.store.watched(drama.id);
    final episodes = _detail?.episodes ?? <Episode>[];
    final resumeIndex = resumeEpisodeIndex(episodes, watched);
    final television = AppLayout.isTelevision(context);
    final allowed =
        widget.store.profileEpoch == _profileEpoch &&
        widget.store.allowsSource(drama.source);
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            Navigator.of(context).maybePop(),
        const SingleActivator(LogicalKeyboardKey.goBack): () =>
            Navigator.of(context).maybePop(),
      },
      child: Scaffold(
        extendBodyBehindAppBar: !television,
        appBar: AppBar(
          toolbarHeight: television ? 64 : null,
          backgroundColor: television ? null : Colors.transparent,
          elevation: 0,
          scrolledUnderElevation: 0,
          title: Text(drama.title, overflow: TextOverflow.ellipsis),
          actions: [
            IconButton(
              tooltip: '同名换源',
              onPressed: allowed ? _crossSource : null,
              icon: const Icon(Icons.swap_horiz),
            ),
            RefreshAction(
              loading: _loading,
              tooltip: '更新剧集信息',
              onPressed: allowed ? _load : null,
            ),
          ],
        ),
        body: SafeArea(
          top: false,
          bottom: false,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1200),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  if (!allowed) {
                    return const StatusPanel(
                      title: '当前用户无权访问',
                      message: '请返回剧库后重新选择。',
                    );
                  }
                  if (television || constraints.maxWidth >= 960) {
                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        SizedBox(
                          width: (constraints.maxWidth * .34).clamp(
                            250.0,
                            360.0,
                          ),
                          child: SingleChildScrollView(
                            padding: const EdgeInsets.all(20),
                            child: _overview(drama),
                          ),
                        ),
                        const VerticalDivider(width: 1),
                        Expanded(
                          child: _loading || _error != null || episodes.isEmpty
                              ? _episodeStatus()
                              : Column(
                                  children: [
                                    _seriesSelector(drama),
                                    Expanded(
                                      child: EpisodeBrowser(
                                        episodes: episodes,
                                        currentNumber: watched?.episode,
                                        onSelected: (index) => _play(index),
                                      ),
                                    ),
                                  ],
                                ),
                        ),
                      ],
                    );
                  }
                  final start = _episodePage * episodePageSize;
                  final visible = episodes
                      .skip(start)
                      .take(episodePageSize)
                      .toList();
                  final showEpisodes = _episodesExpanded;
                  return CustomScrollView(
                    controller: _detailScroll,
                    slivers: [
                      // 头图只占 `heroHeight - detailBodyOverlap` 的布局高度，
                      // 实际绘制仍是完整的 `heroHeight`——用 OverflowBox 让它向上溢出。
                      // 这样正文卡片压住头图底部 74px，而滚动到底不会留空白
                      // （`Transform.translate` 不改布局，会留 74px 空档）。
                      SliverToBoxAdapter(
                        child: ClipRect(
                          child: SizedBox(
                            height:
                                WeftDimens.heroHeight -
                                WeftDimens.detailBodyOverlap,
                            child: OverflowBox(
                              alignment: Alignment.topCenter,
                              maxHeight: WeftDimens.heroHeight,
                              child: DetailBackdrop(
                                drama: drama,
                                repository: widget.repository,
                              ),
                            ),
                          ),
                        ),
                      ),
                      SliverToBoxAdapter(
                        child: Container(
                          decoration: BoxDecoration(
                            color: Theme.of(context).colorScheme.surface,
                            borderRadius: const BorderRadius.vertical(
                              top: Radius.circular(WeftDimens.cardRadius),
                            ),
                          ),
                          padding: const EdgeInsets.fromLTRB(
                            WeftDimens.pagePadding,
                            18,
                            WeftDimens.pagePadding,
                            8,
                          ),
                          child: _overview(drama),
                        ),
                      ),
                      if (widget.switchSources.length > 1)
                        SliverToBoxAdapter(
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                            child: _routes(),
                          ),
                        ),
                      if (_loading || _error != null || episodes.isEmpty)
                        SliverFillRemaining(
                          hasScrollBody: false,
                          child: _episodeStatus(),
                        )
                      else ...[
                        SliverToBoxAdapter(child: _seriesSelector(drama)),
                        SliverToBoxAdapter(
                          child: _episodeSummary(
                            episodes,
                            currentNumber: watched?.episode,
                            expanded: showEpisodes,
                          ),
                        ),
                        if (showEpisodes) ...[
                          SliverToBoxAdapter(
                            child: EpisodeRangeBar(
                              key: _episodeAnchor,
                              episodes: episodes,
                              page: _episodePage,
                              title: '分组',
                              currentNumber: watched?.episode,
                              onLocate: _locateEpisode,
                            ),
                          ),
                          SliverPadding(
                            padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
                            sliver: SliverGrid(
                              gridDelegate:
                                  SliverGridDelegateWithFixedCrossAxisCount(
                                    crossAxisCount: _episodeColumns(
                                      constraints.maxWidth,
                                      episodes,
                                    ),
                                    mainAxisExtent: math.max(
                                      54,
                                      MediaQuery.textScalerOf(
                                            context,
                                          ).scale(20) +
                                          30,
                                    ),
                                    crossAxisSpacing: 10,
                                    mainAxisSpacing: 10,
                                  ),
                              delegate: SliverChildBuilderDelegate((
                                context,
                                index,
                              ) {
                                final episode = visible[index];
                                return RemoteEpisodeButton(
                                  key: ValueKey('episode-${episode.number}'),
                                  number: episode.number,
                                  vip: episode.vip,
                                  current: episode.number == watched?.episode,
                                  onPressed: () => _play(start + index),
                                );
                              }, childCount: visible.length),
                            ),
                          ),
                        ],
                      ],
                    ],
                  );
                },
              ),
            ),
          ),
        ),
        bottomNavigationBar: Material(
          color: Theme.of(context).colorScheme.surface,
          child: SafeArea(
            top: false,
            child: Center(
              heightFactor: 1,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1000),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
                  child: Row(
                    children: [
                      if (widget.repository.supportsDownloads &&
                          widget.store.canDownload) ...[
                        IconButton.filledTonal(
                          tooltip: '下载选集',
                          onPressed: allowed && !_loading && episodes.isNotEmpty
                              ? _download
                              : null,
                          style: IconButton.styleFrom(
                            minimumSize: const Size(52, 52),
                          ),
                          icon: const Icon(Icons.download_rounded),
                        ),
                        const SizedBox(width: 12),
                      ],
                      Expanded(
                        child: FilledButton.icon(
                          key: const ValueKey('start-play'),
                          autofocus: television,
                          style: FilledButton.styleFrom(
                            minimumSize: const Size(0, 52),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 12,
                            ),
                          ),
                          onPressed: !allowed || _loading || episodes.isEmpty
                              ? null
                              : () => _play(resumeIndex, resume: true),
                          icon: const Icon(Icons.play_arrow_rounded, size: 26),
                          label: Text(
                            watched != null && episodes.isNotEmpty
                                ? '继续播放 · 第 ${episodes[resumeIndex].number} 集'
                                : '立即播放',
                            textAlign: TextAlign.center,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
