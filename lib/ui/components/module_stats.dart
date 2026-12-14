import 'package:material_ui/material_ui.dart';

import '../theme/design_tokens.dart';
import '../theme/weft_dimens.dart';
import '../theme/weft_tokens.dart';

/// 插件中心顶部统计：「3 个启用 · 1 个异常」。
///
/// 设计稿把「有多少在跑、有多少坏了」放在最上面一行，因为用户进这个页面
/// 最先想知道的就是「我的插件现在什么状态」，而不是看一长串列表。
///
/// 异常数用 `warn` 而不是红：红色在这个界面里留给「不可恢复」，而插件异常
/// 大多重试就能好。用 `warn` 提示但不制造恐慌。
class ModuleStats extends StatelessWidget {
  const ModuleStats({
    super.key,
    required this.enabled,
    required this.broken,
  });

  final int enabled;
  final int broken;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        WeftDimens.pagePadding,
        12,
        WeftDimens.pagePadding,
        4,
      ),
      child: Row(
        children: [
          Text(
            '$enabled 个启用',
            style: WeftType.body.copyWith(color: theme.colorScheme.onSurface),
          ),
          if (broken > 0) ...[
            Text(
              ' · ',
              style: WeftType.body.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            Text(
              '$broken 个异常',
              style: WeftType.body.copyWith(color: WeftTokens.warn),
            ),
          ],
        ],
      ),
    );
  }
}

/// 导入体检结果。
///
/// 设计稿的关键创新：把「导入插件」从「扔个 zip 进去，不知道成不成」
/// 变成「导入前先体检」——站点总数、可用、跳过、域名检出。
///
/// 用户看到「14 跳过 · 跳过项均为脚本型插件」时，就知道失败原因不在自己，
/// 而不是反复重试一个注定失败的包。
class ImportHealthCard extends StatelessWidget {
  const ImportHealthCard({
    super.key,
    required this.sites,
    required this.usable,
    required this.skipped,
    this.detail = '',
  });

  final int sites;
  final int usable;
  final int skipped;
  final String detail;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      margin: const EdgeInsets.fromLTRB(
        WeftDimens.pagePadding,
        10,
        WeftDimens.pagePadding,
        4,
      ),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        borderRadius: BorderRadius.circular(WeftDimens.cardRadius),
        border: Border.all(color: DramaX.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.fact_check_outlined,
                size: WeftDimens.iconSize - 2,
                color: theme.colorScheme.primary,
              ),
              const SizedBox(width: 8),
              Text(
                '导入体检',
                style: WeftType.title.copyWith(
                  color: theme.colorScheme.onSurface,
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              _Metric(value: sites, label: '站点'),
              const SizedBox(width: 28),
              _Metric(
                value: usable,
                label: '可用',
                color: theme.colorScheme.primary,
              ),
              const SizedBox(width: 28),
              _Metric(
                value: skipped,
                label: '跳过',
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ],
          ),
          if (detail.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(
              detail,
              style: WeftType.small.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
                height: 1.5,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _Metric extends StatelessWidget {
  const _Metric({required this.value, required this.label, this.color});

  final int value;
  final String label;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tone = color ?? theme.colorScheme.onSurface;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '$value',
          style: WeftType.h1.copyWith(
            fontSize: 24,
            height: 1.1,
            color: tone,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          label,
          style: WeftType.label.copyWith(color: theme.colorScheme.onSurfaceVariant),
        ),
      ],
    );
  }
}
