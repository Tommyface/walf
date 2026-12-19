import 'package:material_ui/material_ui.dart';

import '../theme/weft_dimens.dart';
import '../theme/weft_tokens.dart';

/// 「全部剧集」标题行的 sliver 委托。
///
/// 为什么需要它：这一行里有**排序与筛选入口**，是用户改列表状态的唯一通道。
/// 如果把它放进 `SliverToBoxAdapter` 跟着内容一起滚走，用户翻到第 20 部剧
/// 想换排序就得先滑回顶部；做成 `pinned` 之后滑过时停在顶部不动。
///
/// 高度固定（随字体缩放由 [catalogHeaderExtent] 算），内容滚到下面时铺一层
/// 不透明底色——否则海报会从标题后面透出来；`overlapsContent` 为真时补一条
/// 细分割线，滚动状态一眼可辨。
class CatalogHeaderDelegate extends SliverPersistentHeaderDelegate {
  CatalogHeaderDelegate({
    required this.extent,
    required this.background,
    required this.divider,
    required this.child,
  });

  /// 固定高度。min 与 max 相同 → 不做伸缩动画，只有「跟滚」与「钉住」两态。
  final double extent;

  /// 钉住时的不透明底色。必须传不透明色（`scaffoldBackgroundColor`），
  /// 半透明色会让下方海报透出来。
  final Color background;

  /// `overlapsContent` 时的分割线颜色。
  final Color divider;

  final Widget child;

  @override
  double get minExtent => extent;

  @override
  double get maxExtent => extent;

  @override
  Widget build(BuildContext context, double shrinkOffset, bool overlapsContent) =>
      DecoratedBox(
        decoration: BoxDecoration(
          color: background,
          border: overlapsContent
              ? Border(bottom: BorderSide(color: divider, width: 1))
              : null,
        ),
        child: child,
      );

  @override
  bool shouldRebuild(covariant CatalogHeaderDelegate old) =>
      old.extent != extent ||
      old.background != background ||
      old.divider != divider ||
      old.child != child;
}

/// 标题行高度：随字体缩放自适应，避免大字号下被裁。
///
/// 取「标题行高」与「胶囊行高」的较大值再加 16 的上下留白。
/// 不用 `math.max` 是为了不给调用方多加一个 `dart:math` import。
double catalogHeaderExtent(BuildContext context) {
  final scaler = MediaQuery.textScalerOf(context);
  // WeftType.title = 16px / height 22/16
  final title = scaler.scale(16) * (22 / 16);
  // WeftType.label = 11px / height 15/11，胶囊上下各 5 + 1px 描边
  final chip = scaler.scale(11) * (15 / 11) + 12;
  return (title > chip ? title : chip) + 16;
}

/// 窄屏 / 大字号时按钮只留图标，避免标题行溢出。
bool denseCatalogHeader(BuildContext context) {
  final scaled = MediaQuery.textScalerOf(context).scale(11);
  return MediaQuery.sizeOf(context).width < 360 || scaled > 17;
}

/// 「全部剧集」标题行本体。
///
/// 结构：`分类名 ────────  数量  排序胶囊  [多选胶囊]`
///
/// - 左侧标题显示当前分类名（未选分类时显示「全部剧集」），用户滑到深处
///   也知道自己在看哪一类；
/// - 中间的 1px 细线把标题与右侧动作分开，视觉上不挤；
/// - 排序胶囊常态是淡填充，排序非默认或筛了剧集状态时点亮品牌色，
///   一眼能看出「列表被改过」。
class CatalogHeaderBar extends StatelessWidget {
  const CatalogHeaderBar({
    super.key,
    required this.title,
    required this.count,
    required this.sortLabel,
    required this.active,
    required this.onSort,
    this.onSelect,
    this.maxWidth = 860,
  });

  /// 分类名；空串表示「全部剧集」。
  final String title;

  /// 当前可见剧集数量。0 时不显示。
  final int count;

  /// 当前排序名（`CatalogSort.label`），筛选生效时调用方传「已筛选」。
  final String sortLabel;

  /// 排序或筛选是否偏离默认，决定胶囊是否点亮。
  final bool active;

  final VoidCallback onSort;

  /// 多选入口；`null` 表示当前不可多选（无下载权限 / 不支持下载）。
  final VoidCallback? onSelect;

  /// 限宽居中，与首页其它区块对齐。
  final double maxWidth;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dense = denseCatalogHeader(context);
    return Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: WeftDimens.pagePadding,
          ),
          child: Row(
            children: [
              Flexible(
                child: Text(
                  title.isEmpty ? '全部剧集' : title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: WeftType.title.copyWith(color: scheme.onSurface),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Container(
                  height: 1,
                  color: scheme.outlineVariant.withValues(alpha: .6),
                ),
              ),
              if (count > 0) ...[
                const SizedBox(width: 8),
                Text(
                  '$count',
                  style: WeftType.label.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
              const SizedBox(width: 8),
              _Chip(
                key: const ValueKey('open-catalog-view'),
                label: sortLabel,
                icon: Icons.swap_vert_rounded,
                active: active,
                dense: dense,
                onTap: onSort,
              ),
              if (onSelect != null) ...[
                const SizedBox(width: 6),
                _Chip(
                  key: const ValueKey('select-dramas'),
                  label: '多选',
                  icon: Icons.checklist_rounded,
                  active: false,
                  dense: dense,
                  onTap: onSelect!,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// 标题行里的小胶囊按钮。
class _Chip extends StatelessWidget {
  const _Chip({
    super.key,
    required this.label,
    required this.icon,
    required this.active,
    required this.dense,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final bool active;
  final bool dense;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final foreground = active ? scheme.primary : scheme.onSurfaceVariant;
    return Material(
      color: Colors.transparent,
      shape: const StadiumBorder(),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Ink(
          decoration: BoxDecoration(
            color: active
                ? scheme.primary.withValues(alpha: .12)
                : scheme.onSurface.withValues(alpha: .07),
            borderRadius: BorderRadius.circular(999),
            border: active
                ? Border.all(color: scheme.primary.withValues(alpha: .5))
                : null,
          ),
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: dense ? 7 : 9,
              vertical: 5,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 14, color: foreground),
                if (!dense) ...[
                  const SizedBox(width: 4),
                  Text(
                    label,
                    style: WeftType.label.copyWith(
                      color: foreground,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
