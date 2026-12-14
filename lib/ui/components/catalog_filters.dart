import 'package:material_ui/material_ui.dart';

import '../../domain/entity_1.dart';
import '../theme/weft_dimens.dart';
import '../theme/weft_tokens.dart';
import 'app_layout.dart';
import 'rank_bar.dart';
import 'remote_1.dart';

/// 分类条。
///
/// 设计稿里首页顶部是「三榜横排」（热播 / 新剧 / 口碑），每项是纯文字 + 选中下划线，
/// 不是胶囊 chip。原来这里用 `ChoiceChip` + 圆角 16 + 品牌色底 + 白字，
/// 视觉重量比设计稿重一档——三榜是「排序切换」，不该像按钮那样抢注意力。
///
/// 所以渲染交给 [RankBar]：间距 22、字号 15.5、下划线 2.5，与设计一致。
/// 电视端仍用 [RemoteButton]——遥控需要明确的焦点框，纯文字下划线在电视上不可见。
class CatalogFilters extends StatefulWidget {
  const CatalogFilters({
    super.key,
    required this.categories,
    required this.category,
    required this.onCategory,
    required this.onRetry,
    this.error,
    this.trailing,
  });

  final List<CatalogCategory> categories;
  final String category;
  final String? error;
  final ValueChanged<String> onCategory;
  final VoidCallback onRetry;
  final Widget? trailing;

  @override
  State<CatalogFilters> createState() => _CatalogFiltersState();
}

class _CatalogFiltersState extends State<CatalogFilters> {
  final _anchors = <String, GlobalKey>{};

  @override
  void didUpdateWidget(covariant CatalogFilters oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.category != widget.category) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final anchor = _anchors[widget.category]?.currentContext;
        if (mounted && anchor != null) {
          Scrollable.ensureVisible(
            anchor,
            alignment: .4,
            duration: WeftDimens.durationSelection,
          );
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (widget.error != null && widget.categories.isEmpty) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(
          WeftDimens.pagePadding,
          8,
          WeftDimens.pagePadding,
          8,
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(
                widget.error!,
                style: WeftType.small.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
            TextButton(
              onPressed: widget.onRetry,
              child: const Text('重试'),
            ),
          ],
        ),
      );
    }
    if (widget.categories.isEmpty) return const SizedBox.shrink();

    final television = AppLayout.isTelevision(context);
    final selected = widget.categories.indexWhere(
      (entry) => entry.id == widget.category,
    );
    return Row(
      children: [
        Expanded(
          child: television
              ? SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Row(
                    children: [
                      for (final entry in widget.categories)
                        Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: RemoteButton(
                            key: ValueKey('category-${entry.id}'),
                            label: entry.name,
                            selected: entry.id == widget.category,
                            onPressed: () => widget.onCategory(entry.id),
                          ),
                        ),
                    ],
                  ),
                )
              : RankBar(
                  labels: [
                    for (final entry in widget.categories) entry.name,
                  ],
                  selected: selected < 0 ? 0 : selected,
                  onSelected: (index) =>
                      widget.onCategory(widget.categories[index].id),
                ),
        ),
        if (widget.trailing != null) widget.trailing!,
      ],
    );
  }
}
