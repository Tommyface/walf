import 'package:material_ui/material_ui.dart';

import '../theme/weft_dimens.dart';
import '../theme/weft_tokens.dart';
import 'section_header.dart';

/// 首页「三榜 + 继续观看 + 最近更新」高亮区块（批次 D5）。
///
/// 与 `design-ref/prototype-v3.html` 的首屏结构对应（line 754–776）：
/// - 三榜：热播 / 新剧 / 口碑，滑块 pill 跟随选中项，右侧排序动作；
/// - 继续观看：横向滚动，卡片 232×130、圆角 14、底部进度条；
/// - 最近更新：纵向网格 + 「共 N 部」分区标题。
///
/// 组件只负责布局与交互，数据全部由构造参数注入，故可脱离 provider 单测。
/// 视觉尺寸（232×130 / r14 / pill）来自 [WeftDimens] 与设计稿逐值对应。
class HomeHighlights extends StatelessWidget {
  const HomeHighlights({
    super.key,
    required this.boardLabels,
    required this.selectedBoard,
    required this.onBoardChanged,
    this.onSort,
    required this.continueWatching,
    required this.continueBuilder,
    required this.onOpenContinue,
    required this.recentCount,
    required this.recentBuilder,
  });

  /// 三榜标签，如 ['热播榜', '新剧榜', '口碑榜']。为空则不渲染榜单行。
  final List<String> boardLabels;
  final int selectedBoard;
  final ValueChanged<int> onBoardChanged;
  final VoidCallback? onSort;

  /// 继续观看条目数。为 0 时不渲染该区。
  final int continueWatching;

  /// 构建第 index 张继续观看卡片（232×130 由本组件给定尺寸约束）。
  final IndexedWidgetBuilder continueBuilder;
  final ValueChanged<int> onOpenContinue;

  /// 最近更新总数（显示在分区标题右侧）。
  final int recentCount;

  /// 构建第 index 张最近更新卡片。
  final IndexedWidgetBuilder recentBuilder;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (boardLabels.isNotEmpty) _rankBar(context),
        if (continueWatching > 0) _continueRow(context),
        _recentSection(context),
      ],
    );
  }

  Widget _rankBar(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: WeftDimens.pagePadding),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            height: 40,
            child: Row(
              children: [
                for (final (index, label) in boardLabels.indexed)
                  Padding(
                    padding: const EdgeInsets.only(
                      right: WeftDimens.rankBarGap,
                    ),
                    child: GestureDetector(
                      key: ValueKey('rank-board-$index'),
                      onTap: () => onBoardChanged(index),
                      behavior: HitTestBehavior.opaque,
                      child: Text(
                        label,
                        style:
                            (index == selectedBoard
                                    ? WeftType.title
                                    : WeftType.body)
                                .copyWith(
                                  color: index == selectedBoard
                                      ? WeftTokens.text
                                      : theme.colorScheme.onSurfaceVariant,
                                  fontSize: WeftDimens.rankBarFont,
                                ),
                      ),
                    ),
                  ),
                if (onSort != null)
                  Padding(
                    padding: const EdgeInsets.only(left: 4),
                    child: IconButton(
                      key: const ValueKey('rank-sort'),
                      tooltip: '排序与筛选',
                      icon: Icon(
                        Icons.swap_vert_rounded,
                        size: WeftDimens.iconSize,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                      onPressed: onSort,
                    ),
                  ),
              ],
            ),
          ),
          // 选中下划线：设计稿 .rankbar .rt.on:after，2.5px 青绿。
          AnimatedContainer(
            duration: WeftDimens.durationSelection,
            curve: Curves.easeOutCubic,
            height: WeftDimens.rankBarUnderline,
            width: _underlineWidth(boardLabels[selectedBoard]),
            decoration: BoxDecoration(
              color: WeftTokens.accent,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
        ],
      ),
    );
  }

  /// 粗估标签宽度（每字约 [WeftDimens.rankBarFont]），仅用于下划线指示，
  /// 不参与布局——真机可用 LayoutBuilder 精确定位，此处保持零依赖。
  double _underlineWidth(String label) =>
      label.length * WeftDimens.rankBarFont + 4;

  Widget _continueRow(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionHeader(title: '继续观看', action: '全部 ›', onAction: () {}),
        SizedBox(
          height: 130,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(
              horizontal: WeftDimens.pagePadding,
            ),
            itemCount: continueWatching,
            separatorBuilder: (_, __) => const SizedBox(width: 10),
            itemBuilder: (context, index) => SizedBox(
              width: 232,
              height: 130,
              child: GestureDetector(
                key: ValueKey('continue-$index'),
                onTap: () => onOpenContinue(index),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(WeftDimens.cardRadius),
                  child: continueBuilder(context, index),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _recentSection(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionHeader(title: '最近更新', action: '共 $recentCount 部'),
        Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: WeftDimens.pagePadding,
          ),
          child: GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 2,
              mainAxisSpacing: WeftDimens.gridGapV,
              crossAxisSpacing: WeftDimens.gridGapH,
              childAspectRatio: WeftDimens.posterRatio,
            ),
            itemCount: recentCount,
            itemBuilder: recentBuilder,
          ),
        ),
      ],
    );
  }
}
