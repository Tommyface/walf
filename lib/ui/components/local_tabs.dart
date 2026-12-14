import 'package:material_ui/material_ui.dart';

import '../../data/format_bytes.dart';
import '../theme/design_tokens.dart';
import '../theme/weft_dimens.dart';
import '../theme/weft_tokens.dart';

/// 本地页顶部的「本地视频 / 离线缓存」双栏。
///
/// 设计稿把本地内容分成两个来源：设备上已有的视频文件，和应用自己下载的缓存。
/// 这两类在用户心里是分开的——一个是「我手机里本来就有的」，一个是「这个 App 下的」，
/// 混在一个列表里会让人分不清哪些删了会占我空间、哪些删了就没了。
///
/// 用下划线而非胶囊：这是「同一页面的两个视图」，不是两个独立页面，
/// 胶囊的重量暗示着切换层级，下划线只是筛选。
class LocalTabs extends StatelessWidget {
  const LocalTabs({
    super.key,
    required this.selected,
    required this.onSelect,
    required this.localCount,
    required this.cachedCount,
  });

  final int selected;
  final ValueChanged<int> onSelect;
  final int localCount;
  final int cachedCount;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        WeftDimens.pagePadding,
        8,
        WeftDimens.pagePadding,
        0,
      ),
      child: Row(
        children: [
          _Tab(
            label: '本地视频',
            count: localCount,
            active: selected == 0,
            accent: theme.colorScheme.primary,
            muted: theme.colorScheme.onSurfaceVariant,
            onTap: () => onSelect(0),
          ),
          const SizedBox(width: WeftDimens.rankBarGap),
          _Tab(
            label: '离线缓存',
            count: cachedCount,
            active: selected == 1,
            accent: theme.colorScheme.primary,
            muted: theme.colorScheme.onSurfaceVariant,
            onTap: () => onSelect(1),
          ),
        ],
      ),
    );
  }
}

class _Tab extends StatelessWidget {
  const _Tab({
    required this.label,
    required this.count,
    required this.active,
    required this.accent,
    required this.muted,
    required this.onTap,
  });

  final String label;
  final int count;
  final bool active;
  final Color accent;
  final Color muted;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              AnimatedDefaultTextStyle(
                duration: WeftDimens.durationSelection,
                style: WeftType.body.copyWith(
                  fontSize: WeftDimens.rankBarFont,
                  fontWeight: active ? FontWeight.w600 : FontWeight.w400,
                  color: active ? accent : muted,
                ),
                child: Text(label),
              ),
              const SizedBox(width: 5),
              Text(
                '$count',
                style: WeftType.label.copyWith(
                  color: active ? accent : muted,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          AnimatedContainer(
            duration: WeftDimens.durationSelection,
            height: WeftDimens.rankBarUnderline,
            width: active ? label.runes.length * WeftDimens.rankBarFont : 0,
            decoration: BoxDecoration(
              color: accent,
              borderRadius: BorderRadius.circular(WeftDimens.rankBarUnderline),
            ),
          ),
        ],
      ),
    );
  }
}

/// 存储容量条：「已用 8.4 GB / 32 GB」。
///
/// 设计稿在双栏下方放这条，让用户知道「离线缓存占了多少」。
/// 只在缓存栏显示——本地视频的占用归系统管，这个 App 报不准。
class StorageMeter extends StatelessWidget {
  const StorageMeter({
    super.key,
    required this.usedBytes,
    required this.totalBytes,
  });

  final int usedBytes;
  final int totalBytes;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final ratio = totalBytes <= 0
        ? 0.0
        : (usedBytes / totalBytes).clamp(0.0, 1.0).toDouble();
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        WeftDimens.pagePadding,
        12,
        WeftDimens.pagePadding,
        8,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                '已用 ${storageSize(usedBytes)}',
                style: WeftType.small.copyWith(
                  color: theme.colorScheme.onSurface,
                ),
              ),
              Text(
                ' / ${storageSize(totalBytes)}',
                style: WeftType.small.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          ClipRRect(
            borderRadius: BorderRadius.circular(2),
            child: LinearProgressIndicator(
              value: ratio,
              minHeight: 4,
              backgroundColor: DramaX.line,
              valueColor: AlwaysStoppedAnimation(theme.colorScheme.primary),
            ),
          ),
        ],
      ),
    );
  }
}
