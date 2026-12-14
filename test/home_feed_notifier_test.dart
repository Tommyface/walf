import 'package:flutter_test/flutter_test.dart';
import 'package:weft/domain/models.dart';
import 'package:weft/state/home_feed_notifier.dart';

void main() {
  Drama drama(String id) =>
      Drama(id: id, source: 'hongguo', title: '剧$id');

  group('HomeFeedNotifier', () {
    test('初始态：loading 真、hasMore 真、列表空', () {
      final n = HomeFeedNotifier();
      expect(n.state.loading, isTrue);
      expect(n.state.hasMore, isTrue);
      expect(n.state.items, isEmpty);
      expect(n.state.generation, 0);
    });

    test('bumpGeneration 递增并返回新代次', () {
      final n = HomeFeedNotifier();
      expect(n.bumpGeneration(), 1);
      expect(n.bumpGeneration(), 2);
      expect(n.state.generation, 2);
    });

    test('patch 一次写多条只通知一次', () {
      final n = HomeFeedNotifier();
      var notified = 0;
      n.addListener((_) => notified++);
      notified = 0; // Riverpod 2.6 addListener 立即回放一次初始态，清零后只统计动作通知
      n.patch(
        items: [drama('a')],
        loading: false,
        hasMore: false,
        submittedQuery: '测试',
      );
      expect(notified, 1);
      expect(n.state.items.length, 1);
      expect(n.state.loading, isFalse);
      expect(n.state.hasMore, isFalse);
      expect(n.state.submittedQuery, '测试');
    });

    test('mergeItems 只替换命中 id，保留其余与顺序', () {
      final n = HomeFeedNotifier();
      n.setItems([drama('a'), drama('b'), drama('c')]);
      n.mergeItems({'b': const Drama(id: 'b', source: 'hongguo', title: '改过')});
      expect(n.state.items.map((d) => d.id).toList(), ['a', 'b', 'c']);
      expect(n.state.items[1].title, '改过');
      expect(n.state.items[0].title, '剧a');
    });

    test('mergeItems 空输入不触发通知', () {
      final n = HomeFeedNotifier();
      n.setItems([drama('a')]);
      var notified = 0;
      n.addListener((_) => notified++);
      notified = 0; // Riverpod 2.6 addListener 立即回放一次初始态，清零后只统计动作通知
      n.mergeItems(const {});
      expect(notified, 0);
    });

    test('setError(null) 清空错误', () {
      final n = HomeFeedNotifier();
      n.setError('炸了');
      expect(n.state.error, '炸了');
      n.setError(null);
      expect(n.state.error, isNull);
    });

    test('touch 不改数据但触发通知', () {
      final n = HomeFeedNotifier();
      n.setItems([drama('a')]);
      var notified = 0;
      n.addListener((_) => notified++);
      notified = 0; // Riverpod 2.6 addListener 立即回放一次初始态，清零后只统计动作通知
      n.touch();
      expect(notified, 1);
      expect(n.state.items.length, 1);
    });
  });
}
