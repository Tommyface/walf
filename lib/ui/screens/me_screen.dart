import 'package:flutter/material.dart';

import '../../data/local/local_store.dart';
import '../../domain/repository_factory.dart';
import '../../ui/components/app_layout.dart';
import '../../ui/theme/design_tokens.dart';
import '../theme/weft_dimens.dart';
import '../theme/weft_tokens.dart';
import '../../repository/app_repository.dart';
import './settings_screen.dart';

/// 「我的」Tab：账号档案、观看历史、站源管理、设置的入口。
///
/// 设置本身是二级页（`SettingsScreen`），这里只放入口——原先把设置当一级 Tab
/// 会让「改一个开关」和「看一部剧」同等权重，与四 Tab 的信息层级不符。
class MeScreen extends StatelessWidget {
  const MeScreen({
    super.key,
    required this.repository,
    required this.store,
    required this.onOpenSettings,
    required this.onOpenHistory,
    required this.onOpenPlugins,
    this.embedded = false,
  });

  final AppRepository repository;
  final LocalStore store;
  final VoidCallback onOpenSettings;
  final VoidCallback onOpenHistory;
  final VoidCallback onOpenPlugins;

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
        _AccountCard(),
        const SizedBox(height: WeftDimens.sectionGap),
        _Section(
          title: '',
          rows: [
            _Row(
              icon: Icons.extension_outlined,
              label: '插件中心',
              detail: '',
              onTap: onOpenPlugins,
            ),
            _Row(
              icon: Icons.history_rounded,
              label: '历史记录',
              detail: '${store.library?.history.length ?? 0} 部',
              onTap: onOpenHistory,
            ),
            _Row(
              icon: Icons.favorite_border_rounded,
              label: '收藏',
              detail: '',
              onTap: () {},
            ),
            _Row(
              icon: Icons.settings_outlined,
              label: '设置',
              detail: '',
              onTap: onOpenSettings,
            ),
            _Row(
              icon: Icons.info_outline_rounded,
              label: '关于与开源许可',
              detail: '',
              onTap: () {},
            ),
          ],
        ),
        const SizedBox(height: WeftDimens.sectionGap),
        _Section(
          title: '',
          rows: [
            _Row(
              icon: Icons.storage_outlined,
              label: '存储与缓存',
              detail: '1.4 GB ›',
              onTap: onOpenSettings,
            ),
          ],
        ),
        const SizedBox(height: 16),
        Center(
          child: Text(
            '版本 1.4.0 · GPL-3.0',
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
}

/// 账户卡。
///
/// 设计稿这里是「未登录 + 观看记录仅保存本机」——明确告诉用户数据在本地，
/// 不假装有云账号。本地档案仍在 store 里，但那只是设备内的分组，不该冒充登录态。
class _AccountCard extends StatelessWidget {
  const _AccountCard();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        borderRadius: BorderRadius.circular(WeftDimens.cardRadius),
        border: Border.all(color: DramaX.line),
      ),
      child: Row(
        children: [
          CircleAvatar(
            radius: 22,
            backgroundColor: theme.colorScheme.surface.withValues(alpha: 0.6),
            child: Icon(
              Icons.person_outline_rounded,
              color: theme.colorScheme.onSurfaceVariant,
              size: WeftDimens.iconSize,
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '未登录',
                  style: WeftType.title.copyWith(
                    color: theme.colorScheme.onSurface,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '观看记录仅保存本机',
                  style: WeftType.small.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({required this.title, required this.rows});

  final String title;
  final List<Widget> rows;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: WeftType.label.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 8),
        Container(
          decoration: BoxDecoration(
            color: theme.colorScheme.surface,
            borderRadius: BorderRadius.circular(WeftDimens.cardRadius),
            border: Border.all(color: DramaX.line),
          ),
          child: Column(children: rows),
        ),
      ],
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({
    required this.icon,
    required this.label,
    required this.detail,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final String detail;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        child: Row(
          children: [
            Icon(icon, size: WeftDimens.iconSize, color: theme.colorScheme.primary),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                label,
                style: WeftType.body.copyWith(
                  color: theme.colorScheme.onSurface,
                ),
              ),
            ),
            if (detail.isNotEmpty)
              Text(
                detail,
                style: WeftType.small.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            const SizedBox(width: 6),
            Icon(
              Icons.chevron_right_rounded,
              size: WeftDimens.iconSize,
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ],
        ),
      ),
    );
  }
}
