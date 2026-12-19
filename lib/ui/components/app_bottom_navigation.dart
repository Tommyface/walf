import 'dart:ui' show ImageFilter;

import 'package:material_ui/material_ui.dart';

import '../../app/moving_scope.dart';
import '../../data/frame_timing_log.dart';
import '../theme/weft_dimens.dart';
import '../theme/weft_tokens.dart';

/// 底部胶囊导航（UI 定稿：浅色磨砂玻璃悬浮胶囊，参考用户图二）。
///
/// 几何全部来自 [WeftDimens]：左右 44、高 60、全圆角 30、距底 20。
/// 每一项都是「图标 + 短标签」上下叠（图二同款）；选中态在图标标签外
/// 浮起一枚浅色半透明圆形高亮（52×38，全圆角 19），未选中项无高亮。
///
/// 材质（本版，逐项对齐图二）：
/// - 浅色低透明度白磨砂（alpha 约 24%）+ sigma 16：下方彩色封面能明显
///   透出、被磨成柔和色块，这是「玻璃」观感的来源；厚填充（45%+）会盖死
///   内容变白板，深灰填充（前版）则成实心块，都错。
/// - 零 boxShadow：旧版深色阴影向左右扩散，把胶囊两侧页面背景压暗成一圈
///   「横贯长条」，正是用户说的「周围长条区域」。去掉后胶囊边缘只有玻璃
///   自身色差，干净悬浮。
/// - 白色描边高光勾边缘；图标文字用深色（图二同款深灰黑）。
/// - 选中高亮是浅色半透明白色磨砂圆（不是前版绿色实心药丸），下方内容
///   仍能透出，靠「有没有这层浅色圆」区分当前状态——图二同款。
/// - 胶囊本体独立浮在滚动内容之上（Scaffold extendBody），不占槽位底色。
///
/// 三态（沿用 D2）：只有静止 full 态建 BackdropFilter；转场 degraded 与
/// solid 态跳过滤镜，改用略浓的半透明兜底保证图标可读（sigmaFor 三常量
/// 仍由其它玻璃组件使用，胶囊这里用 capsuleBlurSigma）。
/// 交互：按压 scale [WeftDimens.pressScale] / [WeftDimens.durationPress]；
/// < 360dp 窄屏时 inset 44→24、标签 9.5→9，避免换行。
class AppBottomNavigation extends StatefulWidget {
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
  State<AppBottomNavigation> createState() => _AppBottomNavigationState();
}

class _AppBottomNavigationState extends State<AppBottomNavigation> {
  /// 当前被按住的 Tab 索引；null 表示无按压。
  int? _pressedIndex;

  void _setPressed(int? index) {
    if (_pressedIndex != index) setState(() => _pressedIndex = index);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final light = theme.brightness == Brightness.light;

    // 白色高光描边勾出玻璃边缘（图二同款）；深色主题描边稍暗。
    final glassBorder = light
        ? Colors.white.withValues(alpha: 0.7)
        : Colors.white.withValues(alpha: 0.22);

    // D6：窄屏兜底。
    final narrow =
        MediaQuery.sizeOf(context).width < WeftDimens.narrowScreenWidth;
    final inset = narrow
        ? WeftDimens.capsuleInsetNarrow
        : WeftDimens.capsuleInset;
    final labelSize = narrow
        ? WeftDimens.pillLabelSizeNarrow
        : WeftDimens.pillLabelSize;

    // 三态：静止 full 建淡磨砂；degraded/solid 不建滤镜，用略浓兜底。
    final glassMode = glassModeFor(context);
    // 胶囊默认不建 `BackdropFilter`：贴在屏幕底、叠在整张滚动列表上，
    // 任何背景变化都要重采样一遍全宽背景位图（sigma 16）。
    // A/B：建 65 帧 raster≥16ms，不建 10 帧。`files/capsuleblur` 可重新开启。
    final filtered = glassUsesFilter(glassMode) && GlassTuning.capsuleBlur;
    // 诊断计数：本次 build 到底建没建 BackdropFilter。
    PerfMark.add(filtered ? 'navblur' : 'navsolid', 0);

    // 浅色磨砂玻璃填充：低 alpha 白（约 24%），让下方彩色封面明显透出
    // 并被 sigma16 磨成柔和色块（图二观感）。厚填充会盖死内容变白板。
    // 无滤镜态（转场/低端）略浓，保证没有磨砂时深色图标仍清晰。
    final capsuleFill = filtered
        ? (light ? const Color(0x3DFFFFFF) : const Color(0x2A15181C))
        : (light ? const Color(0x8CFFFFFF) : const Color(0x7015181C));

    return Padding(
      padding: EdgeInsets.fromLTRB(inset, 0, inset, WeftDimens.capsuleBottom),
      child: Stack(
        children: [
          // 底层淡磨砂：作用在胶囊下方的页面内容。阴影在上层，不被裁切。
          if (filtered)
            Positioned.fill(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(WeftDimens.capsuleRadius),
                child: BackdropFilter(
                  filter: ImageFilter.blur(
                    sigmaX: WeftDimens.capsuleBlurSigma,
                    sigmaY: WeftDimens.capsuleBlurSigma,
                  ),
                  child: const SizedBox.expand(),
                ),
              ),
            ),
          DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(WeftDimens.capsuleRadius),
              // 淡磨砂玻璃：半透明填充 + 淡描边 + 轻阴影勾勒悬浮轮廓。
              color: capsuleFill,
              border: Border.all(color: glassBorder, width: 1),
              // 零阴影：阴影会向左右扩散把胶囊两侧背景压暗成「横贯长条」。
              // 悬浮感靠半透明磨砂 + 白描边 + content 透视表达（图二同款）。
            ),
            child: SizedBox(
              height: WeftDimens.capsuleHeight,
              child: Row(
                children: [
                  for (final (index, destination)
                      in widget.destinations.indexed)
                    Expanded(
                      child: Semantics(
                        container: true,
                        button: true,
                        selected: index == widget.selectedIndex,
                        child: Tooltip(
                          message: destination.label,
                          excludeFromSemantics: true,
                          child: _PressableTab(
                            index: index,
                            pressed: _pressedIndex == index,
                            onPressedChange: (down) =>
                                _setPressed(down ? index : null),
                            onTap: () => widget.onDestinationSelected(index),
                            child: _TabPill(
                              destination: destination,
                              selected: index == widget.selectedIndex,
                              // 浅色磨砂玻璃上图标/文字都用深色（图二同款深灰黑）。
                              muted: colors.onSurface.withValues(alpha: 0.82),
                              labelSize: labelSize,
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 按压反馈。只改 transform，130ms，不触发重排（设计稿 line 441）。
class _PressableTab extends StatelessWidget {
  const _PressableTab({
    required this.index,
    required this.pressed,
    required this.onPressedChange,
    required this.onTap,
    required this.child,
  });

  final int index;
  final bool pressed;
  final ValueChanged<bool> onPressedChange;
  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return AnimatedScale(
      scale: pressed ? WeftDimens.pressScale : 1,
      duration: WeftDimens.durationPress,
      curve: Curves.easeOut,
      child: InkWell(
        key: ValueKey('bottom-nav-$index'),
        borderRadius: BorderRadius.circular(WeftDimens.pillRadius),
        onTap: onTap,
        onTapDown: (_) => onPressedChange(true),
        onTapUp: (_) => onPressedChange(false),
        onTapCancel: () => onPressedChange(false),
        child: Center(child: child),
      ),
    );
  }
}

class _TabPill extends StatelessWidget {
  const _TabPill({
    required this.destination,
    required this.selected,
    required this.muted,
    required this.labelSize,
  });

  final NavigationDestination destination;
  final bool selected;
  final Color muted;
  final double labelSize;

  @override
  Widget build(BuildContext context) {
    // 图标 + 短标签上下叠——图二同款：每一项都有文字，不再是「未选中只有图标」。
    // 图标与文字统一用深色（图二深灰黑），选中态靠外层的浅色磨砂圆区分，
    // 而不是靠把图标文字换色。
    final content = Column(
      mainAxisSize: MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        IconTheme(
          data: IconThemeData(size: WeftDimens.pillIconSize, color: muted),
          child: destination.selectedIcon ?? destination.icon,
        ),
        const SizedBox(height: 1),
        Text(
          destination.label,
          textAlign: TextAlign.center,
          maxLines: 1,
          overflow: TextOverflow.clip,
          style: WeftType.tab.copyWith(color: muted, fontSize: labelSize),
        ),
      ],
    );

    // 未选中：无底色，图标 + 标签直接浮在磨砂胶囊上。
    if (!selected) return content;

    // 选中：52×38 全圆角浅色半透明白色磨砂圆——图二同款。
    // 关键：alpha 低（约 42%）让下方彩色封面透出，绝不退回绿色实心药丸。
    // 白描边勾边；靠这层浅色圆与未选中项区分，下方内容仍通透可见。
    return AnimatedContainer(
      duration: WeftDimens.durationPanel,
      curve: Curves.easeOutCubic,
      width: WeftDimens.pillWidth,
      height: WeftDimens.pillHeight,
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.42),
        borderRadius: BorderRadius.circular(WeftDimens.pillRadius),
        border: Border.all(color: Colors.white.withValues(alpha: 0.85), width: 1),
      ),
      // 大字体（textScale ≥ 2）下图标+标签会超过固定 38px 药丸高度并溢出 8px。
      // FittedBox(scaleDown) 只在内容装不下时整体缩小，1.0 缩放下外观完全不变。
      child: FittedBox(fit: BoxFit.scaleDown, child: content),
    );
  }
}
