import 'package:material_ui/material_ui.dart';

import '../../domain/entity_3.dart';
import '../theme/design_tokens.dart';
import '../theme/weft_dimens.dart';
import '../theme/weft_tokens.dart';

/// E2 缺集候选线路。
///
/// 设计稿 `ui.html` 的 `pickEp(seq, el)`：点一集发现当前源没有时，弹层列出
/// 「已按『延迟低 + 集数全』重算」的候选线路，三行；选到 warn 项（其它源也缺
/// 这一集）只弹提示，不切源。这里把判定抽成纯函数 [rankEpisodeCandidates]，
/// 让「延迟低 + 集数全」排序与 warn 标注可脱离 Flutter 单测。
///
/// 说明：当前数据模型 [AggregatedSource] 没有延迟/清晰度字段，设计稿里的
/// 「55ms / 1080P」是静态示意。本实现只用真实可得的集数、可播性排序，
/// 副标如实写集数，不编造延迟数字——真机接入延迟埋点后再补 delayMs。
class EpisodeCandidate {
  const EpisodeCandidate({
    required this.sourceId,
    required this.name,
    required this.episodes,
    this.delayMs,
    this.playable = true,
  });

  final String sourceId;
  final String name;
  final int episodes;

  /// 可选延迟（毫秒）。null 表示未知，排序时排在已知延迟之后。
  final int? delayMs;
  final bool playable;

  /// 该源是否覆盖目标集 [sequence]（集号从 1 起）。
  bool covers(int sequence) => episodes >= sequence;

  /// 由聚合源构造；延迟无数据，保持 null。
  factory EpisodeCandidate.fromAggregated(
    AggregatedSource src, {
    required String name,
  }) => EpisodeCandidate(
    sourceId: src.source,
    name: name,
    episodes: src.episodes,
    playable: src.playable,
  );
}

/// 按设计稿「延迟低 + 集数全」重算候选顺序。
///
/// 优先级：能覆盖目标集 > 可播 > 延迟低（未知垫底）> 集数多 > 名称稳定序。
/// 返回新列表，不改入参；[warnIds] 中的源即使排前面也标 warn（其它源也缺该集）。
List<EpisodeCandidate> rankEpisodeCandidates(
  List<EpisodeCandidate> candidates,
  int sequence, {
  Set<String>? warnIds,
}) {
  final warns = warnIds ?? <String>{};
  final sorted = [...candidates]
    ..sort((a, b) {
      // 1. 覆盖目标集的优先（能补缺的排前面）
      final ac = a.covers(sequence);
      final bc = b.covers(sequence);
      if (ac != bc) return ac ? -1 : 1;
      // 2. 可播优先
      if (a.playable != b.playable) return a.playable ? -1 : 1;
      // 3. 延迟低优先；未知延迟垫底
      final ad = a.delayMs;
      final bd = b.delayMs;
      if (ad != bd) {
        if (ad == null) return 1;
        if (bd == null) return -1;
        return ad.compareTo(bd);
      }
      // 4. 集数多优先
      if (a.episodes != b.episodes) return b.episodes.compareTo(a.episodes);
      // 5. 名称稳定序
      return a.name.compareTo(b.name);
    });
  return sorted;
}

///  warn 判定：该候选是否「也缺这一集」。
///
/// 两种情况：显式列入 [warnIds]，或自身集数覆盖不到目标集。
bool isWarnCandidate(
  EpisodeCandidate candidate,
  int sequence, {
  Set<String>? warnIds,
}) =>
    (warnIds?.contains(candidate.sourceId) ?? false) ||
    !candidate.covers(sequence);

/// 弹层副标：只用真实集数，不编造延迟。
String candidateSubtitle(EpisodeCandidate candidate) {
  if (!candidate.playable) return '${candidate.episodes} 集 · 暂不可播';
  return '共 ${candidate.episodes} 集 · 可播';
}

/// 展示缺集候选弹层。
///
/// 返回用户选中的 sourceId；选 warn 项时弹 toast 并返回 null（不切源）。
/// 取消返回 null。
Future<String?> showEpisodePickSheet({
  required BuildContext context,
  required int sequence,
  required String currentSourceName,
  required List<EpisodeCandidate> candidates,
  Set<String>? warnIds,
}) {
  final ranked = rankEpisodeCandidates(candidates, sequence, warnIds: warnIds);
  return showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (context) => _EpisodePickSheet(
      sequence: sequence,
      currentSourceName: currentSourceName,
      candidates: ranked,
      warnIds: warnIds,
    ),
  );
}

class _EpisodePickSheet extends StatelessWidget {
  const _EpisodePickSheet({
    required this.sequence,
    required this.currentSourceName,
    required this.candidates,
    this.warnIds,
  });

  final int sequence;
  final String currentSourceName;
  final List<EpisodeCandidate> candidates;
  final Set<String>? warnIds;

  void _pick(BuildContext context, EpisodeCandidate candidate) {
    final warn = isWarnCandidate(candidate, sequence, warnIds: warnIds);
    if (warn) {
      // warn 项：弹 toast 说明「也缺这一集」，不切源、不关闭弹层。
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text('$currentSourceName 也缺第 $sequence 集，建议选覆盖该集的线路'),
            duration: const Duration(seconds: 2),
          ),
        );
      return;
    }
    Navigator.of(context).pop(candidate.sourceId);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: EdgeInsets.only(
        left: WeftDimens.pagePadding,
        right: WeftDimens.pagePadding,
        bottom:
            MediaQuery.of(context).viewInsets.bottom + WeftDimens.pagePadding,
      ),
      child: FrostBox(
        radius: WeftDimens.cardRadius,
        padding: const EdgeInsets.fromLTRB(16, 18, 16, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '第 $sequence 集在 $currentSourceName 缺失',
              style: WeftType.title.copyWith(
                color: theme.colorScheme.onSurface,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              '已按「延迟低 + 集数全」重算候选线路',
              style: WeftType.small.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: WeftDimens.sectionGap),
            for (final candidate in candidates)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: _CandidateRow(
                  candidate: candidate,
                  sequence: sequence,
                  warnIds: warnIds,
                  onTap: () => _pick(context, candidate),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _CandidateRow extends StatelessWidget {
  const _CandidateRow({
    required this.candidate,
    required this.sequence,
    this.warnIds,
    required this.onTap,
  });

  final EpisodeCandidate candidate;
  final int sequence;
  final Set<String>? warnIds;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final warn = isWarnCandidate(candidate, sequence, warnIds: warnIds);
    final titleColor = warn ? WeftTokens.warn : theme.colorScheme.onSurface;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(DramaX.rMd),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        decoration: BoxDecoration(
          color: theme.colorScheme.surfaceContainerHighest.withValues(
            alpha: 0.4,
          ),
          borderRadius: BorderRadius.circular(DramaX.rMd),
          border: Border.all(
            color: warn
                ? WeftTokens.warn.withValues(alpha: 0.4)
                : WeftTokens.line,
          ),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    candidate.name,
                    style: WeftType.body.copyWith(color: titleColor),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    candidateSubtitle(candidate),
                    style: WeftType.small.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            if (warn)
              Icon(
                Icons.warning_amber_rounded,
                size: 18,
                color: WeftTokens.warn,
              )
            else
              Icon(
                Icons.play_circle_outline_rounded,
                size: 18,
                color: WeftTokens.accent,
              ),
          ],
        ),
      ),
    );
  }
}
