import 'package:material_ui/material_ui.dart';

import '../theme/weft_dimens.dart';
import '../theme/weft_tokens.dart';

/// 页面大标题区。
///
/// 31px / 行高 36 / 字距 -0.8 —— 这三个数一起决定「大标题」的观感，
/// 只改字号会让行距变松。字距必须是负的：正数在大字号下会散开。
///
/// 右侧 `actions` 放图标按钮，与标题基线居中对齐而不是顶对齐——
/// 顶对齐会让图标看起来「浮」在标题上方。
class ScreenHeader extends StatelessWidget {
  const ScreenHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.actions = const [],
    this.padding = const EdgeInsets.fromLTRB(
      WeftDimens.pagePadding,
      WeftDimens.screenTopPad,
      WeftDimens.pagePadding,
      0,
    ),
  });

  final String title;
  final String? subtitle;
  final List<Widget> actions;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: padding,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: WeftType.h1.copyWith(
                    color: theme.colorScheme.onSurface,
                  ),
                ),
                if (subtitle != null && subtitle!.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    subtitle!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: WeftType.small.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (actions.isNotEmpty) ...[
            const SizedBox(width: 8),
            Row(mainAxisSize: MainAxisSize.min, children: actions),
          ],
        ],
      ),
    );
  }
}

/// 顶部渐隐。
///
/// 内容滚到标题下方时用一层从 `bg` 到透明的渐变压住，避免文字与海报边缘打架。
/// 高度 72 是标题区（58）+ 一行正文的视觉过渡距离。
class TopScrim extends StatelessWidget {
  const TopScrim({super.key, this.height = WeftDimens.topScrimHeight});

  final double height;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return IgnorePointer(
      child: Container(
        height: height,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              theme.colorScheme.surface,
              theme.colorScheme.surface.withValues(alpha: 0),
            ],
          ),
        ),
      ),
    );
  }
}
