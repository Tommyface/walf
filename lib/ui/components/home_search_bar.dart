import 'package:material_ui/material_ui.dart';

import '../theme/design_tokens.dart';
import '../theme/weft_dimens.dart';
import '../theme/weft_tokens.dart';

/// 首页顶部搜索框。
///
/// 它替代了原来的 AppBar 图标群 + 31px 大标题：设计稿首页的第一个元素就是搜索框，
/// 内容从屏幕 0 开始，只靠状态栏内边距避让。
///
/// 高度 40 / 圆角 20 / chip 底色——比输入框更矮更圆，视觉上像「一颗可以点的胶囊」，
/// 点开后才是真正的输入页。这样首页不必承担键盘弹出时的布局抖动。
class HomeSearchBar extends StatelessWidget {
  const HomeSearchBar({
    super.key,
    required this.onTap,
    this.hint = '搜剧名、演员',
    this.trailing = const [],
  });

  final VoidCallback onTap;
  final String hint;

  /// 搜索框右侧的操作图标。设计稿首页无 AppBar，站源切换与筛选收在这里，
  /// 保持「一屏只有一行头部」的视觉密度。
  final List<Widget> trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        height: WeftDimens.searchHeight,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        decoration: BoxDecoration(
          color: theme.colorScheme.surface,
          borderRadius: BorderRadius.circular(WeftDimens.searchRadius),
          border: Border.all(color: DramaX.line),
        ),
        child: Row(
          children: [
            Icon(
              Icons.search_rounded,
              size: WeftDimens.iconSize - 2,
              color: theme.colorScheme.onSurfaceVariant,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                hint,
                style: WeftType.body.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
            for (final action in trailing) action,
          ],
        ),
      ),
    );
  }
}
