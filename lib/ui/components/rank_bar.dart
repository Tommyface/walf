import 'package:material_ui/material_ui.dart';

import '../theme/weft_dimens.dart';
import '../theme/weft_tokens.dart';

/// 榜单条：横向可滚的分类名，选中项带下划线。
///
/// 几何：间距 22、字号 15.5、下划线 2.5。三个数一起定「榜单条」的手感——
/// 间距小于 18 会显得挤，大于 26 会让横向滚动超过一屏才看全。
/// 下划线用 2.5 而不是 2：2 在高密度屏上视觉偏细，3 又太重。
class RankBar extends StatelessWidget {
  const RankBar({
    super.key,
    required this.labels,
    required this.selected,
    required this.onSelected,
    this.padding = const EdgeInsets.symmetric(
      horizontal: WeftDimens.pagePadding,
    ),
  });

  final List<String> labels;
  final int selected;
  final ValueChanged<int> onSelected;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: padding,
      child: Row(
        children: [
          for (final (index, label) in labels.indexed)
            Padding(
              padding: EdgeInsets.only(
                right: index == labels.length - 1 ? 0 : WeftDimens.rankBarGap,
              ),
              child: _RankTab(
                label: label,
                active: index == selected,
                accent: theme.colorScheme.primary,
                muted: theme.colorScheme.onSurfaceVariant,
                onTap: () => onSelected(index),
              ),
            ),
        ],
      ),
    );
  }
}

class _RankTab extends StatelessWidget {
  const _RankTab({
    required this.label,
    required this.active,
    required this.accent,
    required this.muted,
    required this.onTap,
  });

  final String label;
  final bool active;
  final Color accent;
  final Color muted;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          AnimatedDefaultTextStyle(
            duration: WeftDimens.durationSelection,
            curve: Curves.easeOut,
            style: WeftType.body.copyWith(
              fontSize: WeftDimens.rankBarFont,
              fontWeight: active ? FontWeight.w600 : FontWeight.w400,
              color: active ? accent : muted,
            ),
            child: Text(label),
          ),
          const SizedBox(height: 6),
          AnimatedContainer(
            duration: WeftDimens.durationSelection,
            curve: Curves.easeOut,
            height: WeftDimens.rankBarUnderline,
            width: active ? _measure(label) : 0,
            decoration: BoxDecoration(
              color: accent,
              borderRadius: BorderRadius.circular(WeftDimens.rankBarUnderline),
            ),
          ),
        ],
      ),
    );
  }

  /// 下划线宽度按字数估：中文一字约 15.5px，两字 31、三字 46.5。
  ///
  /// 不用 `IntrinsicWidth` 是因为它会在每帧触发一次额外布局，
  /// 榜单条横向滚动时这层开销会被放大。
  double _measure(String text) => text.runes.length * WeftDimens.rankBarFont;
}
