import 'package:flutter/material.dart';

import '../../ui/theme/design_tokens.dart';
import '../theme/weft_dimens.dart';
import '../theme/weft_tokens.dart';

/// 底部胶囊导航。
///
/// 几何全部来自 [WeftDimens]：左右 44、高 60、全圆角 30、距底 20。
/// 选中态不是换颜色，而是浮起一枚药丸（52×38，全圆角 19）——药丸只包图标与
/// 短标签，未选中项只有图标，靠「有没有药丸」区分当前状态，比单纯改色更明显。
class AppBottomNavigation extends StatelessWidget {
  const AppBottomNavigation({
    super.key,
    required this.selectedIndex,
    required this.onDestinationSelected,
    required this.destinations,
  });

  final int selectedIndex;
  final ValueChanged<int> onDestinationSelected;
  final List<NavigationDestination> destinations;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final accent = colors.primary;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        WeftDimens.capsuleInset,
        0,
        WeftDimens.capsuleInset,
        WeftDimens.capsuleBottom,
      ),
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(WeftDimens.capsuleRadius),
          gradient: const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [WeftTokens.glassTop, WeftTokens.glassBottom],
          ),
          border: Border.all(color: WeftTokens.glassBorder, width: 1),
          boxShadow: const [
            BoxShadow(
              color: DramaX.glassShadowDark,
              blurRadius: 24,
              offset: Offset(0, 8),
            ),
          ],
        ),
        child: SizedBox(
          height: WeftDimens.capsuleHeight,
          child: Row(
            children: [
              for (final (index, destination) in destinations.indexed)
                Expanded(
                  child: Semantics(
                    container: true,
                    button: true,
                    selected: index == selectedIndex,
                    child: Tooltip(
                      message: destination.label,
                      excludeFromSemantics: true,
                      child: InkWell(
                        key: ValueKey('bottom-nav-$index'),
                        borderRadius: BorderRadius.circular(
                          WeftDimens.pillRadius,
                        ),
                        onTap: () => onDestinationSelected(index),
                        child: Center(
                          child: _TabPill(
                            destination: destination,
                            selected: index == selectedIndex,
                            accent: accent,
                            muted: colors.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TabPill extends StatelessWidget {
  const _TabPill({
    required this.destination,
    required this.selected,
    required this.accent,
    required this.muted,
  });

  final NavigationDestination destination;
  final bool selected;
  final Color accent;
  final Color muted;

  @override
  Widget build(BuildContext context) {
    // 选中：52×38 药丸，图标 + 短标签上下叠；未选中：只有图标。
    if (!selected) {
      return IconTheme(
        data: IconThemeData(size: WeftDimens.pillIconSize, color: muted),
        child: destination.icon,
      );
    }
    return AnimatedContainer(
      duration: WeftDimens.durationPanel,
      curve: Curves.easeOutCubic,
      width: WeftDimens.pillWidth,
      height: WeftDimens.pillHeight,
      decoration: BoxDecoration(
        color: accent,
        borderRadius: BorderRadius.circular(WeftDimens.pillRadius),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          IconTheme(
            data: IconThemeData(
              size: WeftDimens.pillIconSize,
              color: WeftTokens.onFill,
            ),
            child: destination.selectedIcon ?? destination.icon,
          ),
          const SizedBox(height: 1),
          Text(
            destination.label,
            textAlign: TextAlign.center,
            maxLines: 1,
            overflow: TextOverflow.clip,
            style: WeftType.tab.copyWith(
              color: WeftTokens.onFill,
              fontSize: WeftDimens.pillLabelSize,
            ),
          ),
        ],
      ),
    );
  }
}
