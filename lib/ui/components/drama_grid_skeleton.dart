import 'package:material_ui/material_ui.dart';

import '../theme/design_tokens.dart';
import 'dramax_card.dart';

/// 剧集网格骨架屏（首屏加载态）。
///
/// 用途：首次加载（尤其站源慢时）先渲染与真实卡片同尺寸的灰块，
/// 让用户在等网络时看到「界面已就绪、内容马上到」，而不是一个孤零零的转圈。
///
/// 与 [DramaXCard] 的尺寸严格对齐：
/// - 列数 / 间距走 `dramaXGridDelegate`，与真实网格同一套算法
/// - 行高走 `DramaXCard.extentFor`，文字区高度一分不差
/// - 海报比例 3:4，标题 13px / 分类 10px，位置与真实卡片一致
///
/// 说明：只做视觉占位，不含任何交互；数据到达后被真实列表替换。
class DramaGridSkeleton extends StatefulWidget {
  const DramaGridSkeleton({super.key, this.count, this.padding});

  /// 占位卡片数量。
  ///
  /// 传 null（默认）时按当前列数自动算：`列数 × 3 行`。
  /// 手机 3 列 = 9 张恰好铺满首屏；平板 6 列 = 18 张也刚好三行。
  /// 真果写死 9 张，宽屏下只铺一行半，下方露白。
  final int? count;

  /// 左右内边距。传 null 时按可用宽度自动取值（<600 → 16，>=600 → 24）。
  ///
  /// 必须与真实网格的 SliverPadding 保持一致：数据到达、骨架被真实
  /// 卡片替换的那一帧，列宽不能横向跳动。
  final double? padding;

  @override
  State<DramaGridSkeleton> createState() => _DramaGridSkeletonState();
}

class _DramaGridSkeletonState extends State<DramaGridSkeleton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1200),
  )..repeat(reverse: true);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    // 用主题色派生灰阶，深浅色模式都能看清。
    // 不用写死 Color(0xFF...) 是因为浅色主题下写死深灰会变成黑块。
    final base = scheme.onSurface.withValues(alpha: .06);
    final highlight = scheme.onSurface.withValues(alpha: .12);
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final color = Color.lerp(base, highlight, _controller.value) ?? base;
        return LayoutBuilder(
          builder: (context, constraints) {
            final padding =
                widget.padding ?? (constraints.maxWidth < 600 ? 16.0 : 24.0);
            final width = constraints.maxWidth - 2 * padding;
            // 列数与真实网格同源，保证骨架→内容切换时列宽不跳。
            final delegate = dramaXGridDelegate(context, width);
            final columns =
                delegate is SliverGridDelegateWithFixedCrossAxisCount
                ? delegate.crossAxisCount
                : 3;
            return GridView.builder(
              padding: EdgeInsets.fromLTRB(padding, 0, padding, 16),
              // 骨架屏不参与滚动：真实列表到达时直接替换，
              // 让它可滚动反而会出现「滚到一半内容变了」的错位。
              physics: const NeverScrollableScrollPhysics(),
              gridDelegate: delegate,
              itemCount: widget.count ?? columns * 3,
              itemBuilder: (context, index) => _SkeletonTile(color: color),
            );
          },
        );
      },
    );
  }
}

/// 单张占位卡：与 [DramaXCard] 的 Column 结构逐层对应。
///
/// 对应关系（真实卡片 → 骨架）：
/// - `AspectRatio(3/4)` 海报 → 同比例灰块
/// - `Padding(10,8,10,10)` + 标题 13px → 12px 灰条
/// - `SizedBox(6)` + 分类 10px → 10px 灰条，宽 60%
class _SkeletonTile extends StatelessWidget {
  const _SkeletonTile({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // 海报区：占满剩余高度，保持 3:4 视觉比例由 extentFor 保证。
        Expanded(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(DramaX.rLg - 2),
            child: ColoredBox(color: color, child: const SizedBox.expand()),
          ),
        ),
        const SizedBox(height: 8),
        // 标题行
        Container(
          height: 12,
          width: double.infinity,
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(3),
          ),
        ),
        const SizedBox(height: 6),
        // 分类行：宽度 60%，与真实卡片「分类 · N集」的视觉长度接近
        FractionallySizedBox(
          widthFactor: .6,
          alignment: Alignment.centerLeft,
          child: Container(
            height: 10,
            decoration: BoxDecoration(
              color: color,
              borderRadius: BorderRadius.circular(3),
            ),
          ),
        ),
      ],
    );
  }
}
