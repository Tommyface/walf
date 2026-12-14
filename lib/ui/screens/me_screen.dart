import 'package:material_ui/material_ui.dart';

import '../../data/local/local_store.dart';
import '../../ui/components/app_layout.dart';
import '../../ui/components/profile_bits.dart';
import '../../ui/theme/design_tokens.dart';
import '../theme/weft_dimens.dart';
import '../theme/weft_tokens.dart';

/// 「我的」Tab：个人数据（追剧/历史/收藏）+ 设置入口。
///
/// 设置本身是二级页，这里只放入口——原先把设置当一级 Tab 会让「改一个开关」
/// 和「看一部剧」同等权重，与四 Tab 的信息层级不符。站源/插件/缓存等功能
/// 统一收敛到设置页，避免与这里的入口重复（本轮精简）。
class MeScreen extends StatelessWidget {
  const MeScreen({
    super.key,
    required this.store,
    required this.onOpenSettings,
    required this.onOpenFollow,
    required this.onOpenHistory,
    required this.onOpenFavorites,
    this.embedded = false,
  });

  final LocalStore store;
  final VoidCallback onOpenSettings;

  /// 三个独立功能入口：追剧 / 历史记录 / 收藏，各自 push 独立页。
  final VoidCallback onOpenFollow;
  final VoidCallback onOpenHistory;
  final VoidCallback onOpenFavorites;

  /// 作为底部 Tab 内嵌时只返回内容区。
  final bool embedded;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final body = ListView(
      padding: const EdgeInsets.fromLTRB(
        WeftDimens.pagePadding,
        WeftDimens.screenTopPad,
        WeftDimens.pagePadding,
        WeftDimens.screenBottomPad,
      ),
      children: [
        Text('我的', style: WeftType.h1.copyWith(color: theme.colorScheme.onSurface)),
        const SizedBox(height: WeftDimens.sectionGap),
        // E5：设计稿 g4 双列宫格。入口集合由 profileEntryLabels 单一派生，
        // 计数（历史/收藏）放进角标 detail，信息层级与单列一致。
        ProfileGrid(
          entries: [
            for (final label in profileEntryLabels)
              _entryFor(label),
          ],
        ),
        const SizedBox(height: 16),
        Center(
          child: Text(
            '版本 ${AppLayout.versionOf(context)} · GPL-3.0',
            style: WeftType.label.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      ],
    );
    if (embedded) return body;
    return Scaffold(body: SafeArea(child: body));
  }

  /// 按 [profileEntryLabels] 的标签分发图标/角标/回调，保证 UI 与测试契约同源。
  /// 新增入口时须同步此表与 profileEntryLabels，否则会走 assert 兜底。
  ProfileEntry _entryFor(String label) => switch (label) {
    '追剧' => ProfileEntry(
        icon: Icons.bookmark_border_rounded,
        label: label,
        detail: '${store.library?.favorites.length ?? 0}',
        onTap: onOpenFollow,
      ),
    '历史记录' => ProfileEntry(
        icon: Icons.history_rounded,
        label: label,
        detail: '${store.library?.history.length ?? 0}',
        onTap: onOpenHistory,
      ),
    '收藏' => ProfileEntry(
        icon: Icons.star_border_rounded,
        label: label,
        detail: '${store.starredCount}',
        onTap: onOpenFavorites,
      ),
    '设置' => ProfileEntry(
        icon: Icons.settings_outlined,
        label: label,
        onTap: onOpenSettings,
      ),
    _ => ProfileEntry(
        icon: Icons.chevron_right_rounded,
        label: label,
        onTap: onOpenSettings,
      ),
  };
}

/// E5 我的页一个宫格入口的数据。
class ProfileEntry {
  const ProfileEntry({
    required this.icon,
    required this.label,
    required this.onTap,
    this.detail,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final String? detail;
}

/// E5 我的页 g4 双列宫格（设计稿 `.g4`）。
///
/// 抽成公开组件接收 [ProfileEntry] 列表，既供 MeScreen 复用，也可独立 widget
/// 测试双列布局与点击回调，不依赖真实 store/repository。
class ProfileGrid extends StatelessWidget {
  const ProfileGrid({super.key, required this.entries});

  final List<ProfileEntry> entries;

  @override
  Widget build(BuildContext context) {
    const gap = 11.0;
    return LayoutBuilder(
      builder: (context, constraints) {
        final cellWidth = (constraints.maxWidth - gap) / 2;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final entry in entries)
              _GridCell(
                width: cellWidth,
                icon: entry.icon,
                label: entry.label,
                detail: entry.detail,
                onTap: entry.onTap,
              ),
          ],
        );
      },
    );
  }
}

/// 宫格单元格（设计稿 g4 .cell）：图标 22px + 标题 13px/600，计数放右上角。
class _GridCell extends StatelessWidget {
  const _GridCell({
    required this.width,
    required this.icon,
    required this.label,
    required this.onTap,
    this.detail,
  });

  final double width;
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final String? detail;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SizedBox(
      width: width,
      child: Material(
        color: theme.colorScheme.surface,
        borderRadius: BorderRadius.circular(WeftDimens.cardRadius),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(WeftDimens.cardRadius),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 18),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(WeftDimens.cardRadius),
              border: Border.all(color: DramaX.line),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(icon, size: 22, color: theme.colorScheme.primary),
                    if (detail != null && detail!.isNotEmpty) ...[
                      const Spacer(),
                      Text(
                        detail!,
                        style: WeftType.small.copyWith(color: WeftTokens.muted),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 9),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: WeftType.body.copyWith(
                    color: theme.colorScheme.onSurface,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
