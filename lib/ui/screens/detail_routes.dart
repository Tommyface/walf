part of 'detail_screen.dart';

// E2：缺集候选弹层依赖的聚合源 → 候选转换。
// 放 part 文件顶部仅供本 extension 使用，避免污染公共 import。

extension DetailRoutes on _DetailScreenState {
  /// 线路胶囊。
  ///
  /// 设计稿把「多源」从隐藏逻辑变成可见的一等公民：详情页有一行「线路（按推荐排序）」，
  /// 下面三颗胶囊，每颗显示「站名 + 清晰度 + 集数」。
  ///
  /// 排序规则（推荐优先）：可播 > 集数多 > 非 VIP > 名称。用户看到的第一颗
  /// 就是最该点的那颗，不需要自己比较。
  ///
  /// 胶囊尺寸 32 高 / 圆角 16 / 内边距 14——比 `ChoiceChip` 矮 6px，
  /// 让三颗胶囊在一行里排得下（常见 360dp 宽屏），不用换行。
  Widget _routes() {
    final colors = Theme.of(context).colorScheme;
    final sorted = [...widget.switchSources]
      ..sort((a, b) {
        if (a.playable != b.playable) return a.playable ? -1 : 1;
        if (a.episodes != b.episodes) return b.episodes.compareTo(a.episodes);
        if (a.vip != b.vip) return a.vip ? 1 : -1;
        return 0;
      });
    if (sorted.isEmpty) return const SizedBox.shrink();
    final current = (_detail?.drama ?? widget.drama).source;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text('线路', style: WeftType.title.copyWith(color: colors.onSurface)),
            const SizedBox(width: 8),
            Text(
              '按推荐排序',
              style: WeftType.label.copyWith(color: colors.onSurfaceVariant),
            ),
          ],
        ),
        if (_shortageHint(sorted) case final hint?) ...[
          const SizedBox(height: 8),
          _ShortageBar(
            text: hint,
            // E2：点缺集提示条弹「延迟低 + 集数全」候选层；选非 warn 项即切源。
            onTap: () => _openEpisodePickSheet(sorted),
          ),
        ],
        const SizedBox(height: 10),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (final route in sorted)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: _RoutePill(
                    label: _routeLabel(route),
                    active: route.source == current,
                    playable: route.playable,
                    onTap: () => _switchTo(route),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  /// 缺集提示：「A站缺第 7 集，点击后自动换到 C 站」。
  ///
  /// 只在「当前源集数少于最佳源」且「有更好的源可切」时出现。
  /// 设计稿这条提示的价值在于：用户点进第 7 集发现播不了之前，
  /// 先告诉他「这一集去别的源」——省掉一次失败点击。
  ///
  /// 不显示的情况：所有源集数一致（没缺）、当前源已是最佳（没得换）。
  String? _shortageHint(List<AggregatedSource> sorted) {
    if (sorted.length < 2) return null;
    final current = (_detail?.drama ?? widget.drama).source;
    final mine = sorted.where((r) => r.source == current).firstOrNull;
    if (mine == null) return null;
    final best = sorted.first;
    if (best.source == current) return null;
    if (best.episodes <= mine.episodes) return null;
    final gap = best.episodes - mine.episodes;
    return '${SourceSite.byId(current).name} 少 $gap 集，'
        '点击后自动换到 ${SourceSite.byId(best.source).name}';
  }

  /// E2：把当前排序后的线路映射为缺集候选，弹层按「延迟低 + 集数全」重排。
  ///
  /// 缺失集号取「最佳源集数」——提示条正是因当前源集数少于最佳源才出现，
  /// 第 `best.episodes` 集即当前源缺失的那一集。选中非 warn 项时切到对应源。
  Future<void> _openEpisodePickSheet(List<AggregatedSource> sorted) async {
    if (sorted.isEmpty) return;
    final current = (_detail?.drama ?? widget.drama).source;
    final missingSeq = sorted
        .map((r) => r.episodes)
        .fold<int>(0, (max, value) => value > max ? value : max);
    if (missingSeq <= 0) return;
    final candidates = sorted
        .map(
          (r) => EpisodeCandidate(
            sourceId: r.source,
            name: SourceSite.byId(r.source).name,
            episodes: r.episodes,
            playable: r.playable,
          ),
        )
        .toList();
    final picked = await showEpisodePickSheet(
      context: context,
      sequence: missingSeq,
      currentSourceName: SourceSite.byId(current).name,
      candidates: candidates,
    );
    if (!mounted || picked == null || picked == current) return;
    final target = sorted.where((r) => r.source == picked).firstOrNull;
    if (target != null) await _switchTo(target);
  }

  String _routeLabel(AggregatedSource route) {
    final name = SourceSite.byId(route.source).name;
    if (route.vip) return '$name VIP';
    if (route.episodes > 0) return '$name ${route.episodes} 集';
    return name;
  }
}

/// 单颗线路胶囊：站名 + 集数，选中态填充强调色。
///
/// 不可播的线路用 `muted` 文字 + `chip` 底，仍可点（点了会提示失败原因），
/// 但视觉上退一档——设计稿里「缺集数的线路」就是这个形态。
class _RoutePill extends StatelessWidget {
  const _RoutePill({
    required this.label,
    required this.active,
    required this.playable,
    required this.onTap,
  });

  final String label;
  final bool active;
  final bool playable;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final fill = active ? WeftTokens.fill : WeftTokens.chip;
    final textColor = active
        ? WeftTokens.onFill
        : playable
        ? colors.onSurface
        : colors.onSurfaceVariant;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: AnimatedContainer(
        duration: WeftDimens.durationSelection,
        height: 32,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        decoration: BoxDecoration(
          color: fill,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: active ? Colors.transparent : DramaX.line),
        ),
        alignment: Alignment.center,
        child: Text(
          label,
          style: WeftType.label.copyWith(
            color: textColor,
            fontWeight: active ? FontWeight.w600 : FontWeight.w500,
          ),
        ),
      ),
    );
  }
}

/// 缺集提示条。
///
/// 用 `warn` 描边 + `warn` 文字，不用填充底：这是「提示」不是「警告」，
/// 用户本来就能正常看其它集，填充色会显得像出错。
class _ShortageBar extends StatelessWidget {
  const _ShortageBar({required this.text, this.onTap});

  final String text;

  /// E2：非空时提示条可点击，弹出缺集候选层；空则退化为纯展示。
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final bar = Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: WeftTokens.warn.withValues(alpha: 0.4)),
      ),
      child: Row(
        children: [
          Icon(Icons.info_outline_rounded, size: 14, color: WeftTokens.warn),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              text,
              style: WeftType.label.copyWith(color: WeftTokens.warn),
            ),
          ),
          if (onTap != null) ...[
            const SizedBox(width: 4),
            Icon(Icons.chevron_right_rounded, size: 14, color: WeftTokens.warn),
          ],
        ],
      ),
    );
    if (onTap == null) return bar;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: bar,
    );
  }
}
