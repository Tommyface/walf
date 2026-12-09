part of 'detail_screen.dart';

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
    final sorted = [...widget.switchSources]..sort((a, b) {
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
            Text(
              '线路',
              style: WeftType.title.copyWith(color: colors.onSurface),
            ),
            const SizedBox(width: 8),
            Text(
              '按推荐排序',
              style: WeftType.label.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
          ],
        ),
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
          border: Border.all(
            color: active ? Colors.transparent : DramaX.line,
          ),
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
