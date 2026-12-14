import 'package:flutter_test/flutter_test.dart';
import 'package:weft/domain/models.dart';

/// 多源聚合时 `Drama.merge` 的集数合并回归。
///
/// 缺陷背景：旧实现 `fresh.episodes > 0 ? fresh.episodes : episodes` 会让
/// 后到的残缺源（如只报 12 集）覆盖已聚合的完整源（24 集）。
Drama drama(String source, int episodes) => Drama(
      id: 'shared-id',
      source: source,
      title: '测试剧',
      episodes: episodes,
    );

void main() {
  group('Drama.merge 集数按多者胜', () {
    test('后到的残缺源不覆盖已聚合的完整源', () {
      final full = drama('sourceA', 24);
      final partial = drama('sourceB', 12);
      expect(full.merge(partial).episodes, 24);
    });

    test('后到的完整源覆盖先到的残缺源', () {
      final partial = drama('sourceA', 12);
      final full = drama('sourceB', 24);
      expect(partial.merge(full).episodes, 24);
    });

    test('新源集数为 0（未提供）时保留旧值', () {
      final full = drama('sourceA', 24);
      final unknown = drama('sourceB', 0);
      expect(full.merge(unknown).episodes, 24);
    });

    test('两侧都为 0 时结果为 0', () {
      expect(drama('a', 0).merge(drama('b', 0)).episodes, 0);
    });

    test('id 不同时直接取新源，不做集数合并', () {
      final other = Drama(
        id: 'other-id',
        source: 'b',
        title: '另一部',
        episodes: 8,
      );
      expect(drama('a', 24).merge(other).episodes, 8);
    });
  });
}
