import 'package:flutter_test/flutter_test.dart';
import 'package:weft/ui/components/episode_pick_sheet.dart';

void main() {
  group('E2 rankEpisodeCandidates 「延迟低 + 集数全」', () {
    test('能覆盖目标集的线路排在前面，即使延迟更高', () {
      final candidates = [
        const EpisodeCandidate(
          sourceId: 'a',
          name: 'A站',
          episodes: 6,
          delayMs: 30,
        ),
        const EpisodeCandidate(
          sourceId: 'c',
          name: 'C站',
          episodes: 24,
          delayMs: 55,
        ),
      ];
      final ranked = rankEpisodeCandidates(candidates, 7);
      expect(ranked.first.sourceId, 'c'); // C 覆盖第7集，A 只有6集
    });

    test('同样覆盖时，延迟低者优先', () {
      final candidates = [
        const EpisodeCandidate(
          sourceId: 'd',
          name: 'D站',
          episodes: 24,
          delayMs: 180,
        ),
        const EpisodeCandidate(
          sourceId: 'c',
          name: 'C站',
          episodes: 24,
          delayMs: 55,
        ),
      ];
      final ranked = rankEpisodeCandidates(candidates, 7);
      expect(ranked.map((e) => e.sourceId), ['c', 'd']);
    });

    test('未知延迟排在已知延迟之后', () {
      final candidates = [
        const EpisodeCandidate(sourceId: 'x', name: 'X站', episodes: 24),
        const EpisodeCandidate(
          sourceId: 'c',
          name: 'C站',
          episodes: 24,
          delayMs: 55,
        ),
      ];
      final ranked = rankEpisodeCandidates(candidates, 7);
      expect(ranked.map((e) => e.sourceId), ['c', 'x']);
    });

    test('不改入参顺序', () {
      final candidates = [
        const EpisodeCandidate(
          sourceId: 'd',
          name: 'D站',
          episodes: 24,
          delayMs: 180,
        ),
        const EpisodeCandidate(
          sourceId: 'c',
          name: 'C站',
          episodes: 24,
          delayMs: 55,
        ),
      ];
      rankEpisodeCandidates(candidates, 7);
      expect(candidates.first.sourceId, 'd'); // 原列表未被排序改动
    });
  });

  group('E2 warn 判定：其它源也缺该集时不切源', () {
    const target = EpisodeCandidate(sourceId: 'b', name: 'B站', episodes: 23);

    test('集数覆盖不到目标集 → warn', () {
      expect(isWarnCandidate(target, 24), isTrue); // B 只有23集，缺第24集
      expect(isWarnCandidate(target, 7), isFalse); // 第7集覆盖
    });

    test('显式 warnIds 命中 → warn', () {
      const c = EpisodeCandidate(sourceId: 'c', name: 'C站', episodes: 24);
      expect(isWarnCandidate(c, 7, warnIds: {'c'}), isTrue);
      expect(isWarnCandidate(c, 7), isFalse);
    });
  });

  group('E2 副标不编造延迟', () {
    test('可播显示真实集数', () {
      expect(
        candidateSubtitle(
          const EpisodeCandidate(sourceId: 'c', name: 'C站', episodes: 24),
        ),
        '共 24 集 · 可播',
      );
    });

    test('不可播如实显示', () {
      expect(
        candidateSubtitle(
          const EpisodeCandidate(
            sourceId: 'x',
            name: 'X站',
            episodes: 12,
            playable: false,
          ),
        ),
        '12 集 · 暂不可播',
      );
    });
  });
}
