import 'package:material_ui/material_ui.dart';

import '../theme/weft_dimens.dart';
import '../theme/weft_tokens.dart';

/// 分区标题行：左侧标题 + 右侧「全部 ›」之类的动作。
///
/// 设计稿的首页有三个分区（继续观看 / 最近更新），每区都用同一套标题行。
/// 标题用 `title` 档（16px / w600），右侧动作与副信息用 `label` 档（11px），
/// 差 5px 字号的对比让「标题」和「辅助信息」一眼分开，不需要额外颜色区分。
class SectionHeader extends StatelessWidget {
  const SectionHeader({
    super.key,
    required this.title,
    this.action,
    this.onAction,
    this.topGap = WeftDimens.sectionGap,
  });

  final String title;

  /// 右侧文字。传空串则不显示，用于「共 128 部」这类纯信息位。
  final String? action;
  final VoidCallback? onAction;
  final double topGap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final actionText = action ?? '';
    return Padding(
      padding: EdgeInsets.only(top: topGap, bottom: 12),
      child: Row(
        children: [
          Text(
            title,
            style: WeftType.title.copyWith(color: theme.colorScheme.onSurface),
          ),
          const Spacer(),
          if (actionText.isNotEmpty)
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onAction,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    actionText,
                    style: WeftType.label.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  if (onAction != null) ...[
                    const SizedBox(width: 2),
                    Icon(
                      Icons.chevron_right_rounded,
                      size: 14,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ],
                ],
              ),
            ),
        ],
      ),
    );
  }
}
