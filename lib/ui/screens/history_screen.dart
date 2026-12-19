import 'package:material_ui/material_ui.dart';

import '../../domain/models.dart';
import '../components/app_layout.dart';
import '../theme/design_tokens.dart';
import '../theme/weft_dimens.dart';
import '../theme/weft_tokens.dart';

/// E4 历史分组：按本地日历日分成「今天 / 昨天 / 更早」。
///
/// 抽成纯函数便于单测：日期边界用调用方传入的 `now`，测试可固定时间，
/// 不依赖真实时钟。组内按 `updatedAt` 倒序（最近看的在上）。
List<HistoryGroup> groupWatchHistory(
  List<WatchEntry> history, {
  DateTime? now,
}) {
  final reference = now ?? DateTime.now();
  final today = DateTime(reference.year, reference.month, reference.day);
  final yesterday = today.subtract(const Duration(days: 1));

  bool isSameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  final groups = <String, List<WatchEntry>>{
    '今天': <WatchEntry>[],
    '昨天': <WatchEntry>[],
    '更早': <WatchEntry>[],
  };
  for (final entry in history) {
    if (isSameDay(entry.updatedAt, today)) {
      groups['今天']!.add(entry);
    } else if (isSameDay(entry.updatedAt, yesterday)) {
      groups['昨天']!.add(entry);
    } else {
      groups['更早']!.add(entry);
    }
  }
  return [
    for (final title in const ['今天', '昨天', '更早'])
      HistoryGroup(
        title: title,
        entries: groups[title]!
          ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt)),
      ),
  ]..removeWhere((g) => g.entries.isEmpty);
}

/// 一个历史分区（标题 + 条目）。
class HistoryGroup {
  const HistoryGroup({required this.title, required this.entries});
  final String title;
  final List<WatchEntry> entries;
}

/// 把 DateTime 格式化为「HH:mm」。
String historyTimeLabel(DateTime time) =>
    '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}';

/// 观看进度副标：「第 N 集 · 看到 MM:SS」或「看完」。
String watchProgressLabel(WatchEntry entry) {
  if (entry.finished) return '第 ${entry.episode} 集 · 看完';
  final seconds = entry.position.floor();
  final mm = (seconds ~/ 60).toString().padLeft(2, '0');
  final ss = (seconds % 60).toString().padLeft(2, '0');
  return '第 ${entry.episode} 集 · 看到 $mm:$ss';
}

/// E4 独立历史屏。数据经构造参数注入，与 store/provider 解耦，便于单测。
class HistoryScreen extends StatelessWidget {
  const HistoryScreen({
    super.key,
    required this.history,
    required this.onOpenDrama,
    this.onClear,
    this.now,
    this.embedded = false,
  });

  final List<WatchEntry> history;
  final ValueChanged<WatchEntry> onOpenDrama;
  final VoidCallback? onClear;
  final DateTime? now;
  final bool embedded;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final groups = groupWatchHistory(history, now: now);
    final body = CustomScrollView(
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              WeftDimens.pagePadding,
              WeftDimens.screenTopPad,
              WeftDimens.pagePadding,
              8,
            ),
            child: Row(
              children: [
                Text(
                  '历史记录',
                  style: WeftType.h1.copyWith(
                    color: theme.colorScheme.onSurface,
                  ),
                ),
                const Spacer(),
                if (onClear != null)
                  TextButton(
                    onPressed: onClear,
                    child: Text(
                      '清空',
                      style: WeftType.body.copyWith(color: WeftTokens.warn),
                    ),
                  ),
              ],
            ),
          ),
        ),
        if (groups.isEmpty)
          const SliverFillRemaining(
            hasScrollBody: false,
            child: Center(child: Text('还没有观看记录')),
          )
        else
          for (final group in groups) ...[
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(
                  WeftDimens.pagePadding,
                  WeftDimens.sectionGap - 12,
                  WeftDimens.pagePadding,
                  6,
                ),
                child: Text(
                  group.title,
                  style: WeftType.title.copyWith(color: WeftTokens.accent),
                ),
              ),
            ),
            SliverList.builder(
              itemCount: group.entries.length,
              itemBuilder: (context, index) {
                final entry = group.entries[index];
                // WatchEntry 没有自己的 id，但同一部剧只留一条历史，
                // drama.id 就是它的唯一标识。
                return _HistoryRow(
                  key: ValueKey('history-${entry.drama.id}'),
                  entry: entry,
                  onTap: () => onOpenDrama(entry),
                );
              },
            ),
          ],
      ],
    );
    if (embedded) return body;
    return Scaffold(body: SafeArea(child: body));
  }
}

class _HistoryRow extends StatelessWidget {
  const _HistoryRow({super.key, required this.entry, required this.onTap});

  final WatchEntry entry;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: WeftDimens.pagePadding,
          vertical: 10,
        ),
        child: Row(
          children: [
            Container(
              width: 56,
              height: 40,
              decoration: BoxDecoration(
                color: DramaX.posterFor(entry.drama.id).first,
                borderRadius: BorderRadius.circular(DramaX.rSm),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    entry.drama.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: WeftType.body.copyWith(
                      color: theme.colorScheme.onSurface,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    watchProgressLabel(entry),
                    style: WeftType.small.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            Text(
              historyTimeLabel(entry.updatedAt),
              style: WeftType.small.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
