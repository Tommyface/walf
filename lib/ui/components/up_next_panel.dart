import 'package:material_ui/material_ui.dart';

import '../theme/design_tokens.dart';
import '../theme/weft_dimens.dart';
import '../theme/weft_tokens.dart';

/// 播放页底部「接下来」预告。
///
/// 设计稿把「下一集是什么」直接摆在播放页里，不用退出播放器就能看到。
/// 只列当前集之后的 2 集：再多会让用户分心去看列表而不是继续播，
/// 而连续观看真正需要的只是「下一集叫什么、多长、哪个源」。
///
/// 点击直接切集（走 [onSelect]），不弹选集面板——用户已经看到标题了，
/// 再弹一层列表等于让他确认一次已经确认过的事。
class UpNextPanel extends StatelessWidget {
  const UpNextPanel({
    super.key,
    required this.items,
    required this.totalEpisodes,
    required this.onSelect,
    this.onOpenAll,
  });

  /// 接下来要播的集（最多取 2 项，调用方负责截断）。
  final List<UpNextItem> items;
  final int totalEpisodes;
  final ValueChanged<int> onSelect;
  final VoidCallback? onOpenAll;

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) return const SizedBox.shrink();
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.bottomCenter,
          end: Alignment.topCenter,
          colors: [
            WeftTokens.scrimTop,
            WeftTokens.scrimTop.withValues(alpha: 0),
          ],
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          WeftDimens.pagePadding,
          16,
          WeftDimens.pagePadding,
          12,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text(
                  '接下来 · 第 ${items.first.number} 集',
                  style: WeftType.title.copyWith(color: WeftTokens.text),
                ),
                const Spacer(),
                if (onOpenAll != null)
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: onOpenAll,
                    child: Text(
                      '共 $totalEpisodes 集',
                      style: WeftType.label.copyWith(
                        color: WeftTokens.muted,
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            for (final item in items)
              _UpNextRow(item: item, onTap: () => onSelect(item.index)),
          ],
        ),
      ),
    );
  }
}

/// 「接下来」列表项。
class UpNextItem {
  const UpNextItem({
    required this.index,
    required this.number,
    required this.title,
    this.durationLabel = '',
    required this.sourceLabel,
  });

  /// 在 `episodes` 里的下标，切集用。
  final int index;

  /// 集号（第几集），显示用。
  final int number;
  final String title;
  final String durationLabel;
  final String sourceLabel;
}

class _UpNextRow extends StatelessWidget {
  const _UpNextRow({required this.item, required this.onTap});

  final UpNextItem item;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          children: [
            Expanded(
              flex: 2,
              child: Text(
                '第 ${item.number} 集 ${item.title}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: WeftType.body.copyWith(color: WeftTokens.text),
              ),
            ),
            const SizedBox(width: 10),
            Text(
              item.durationLabel.isEmpty
                  ? item.sourceLabel
                  : '${item.durationLabel} · ${item.sourceLabel}',
              style: WeftType.label.copyWith(color: WeftTokens.muted),
            ),
          ],
        ),
      ),
    );
  }
}
