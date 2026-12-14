import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:weft/domain/models.dart';
import 'package:weft/state/home_feed_notifier.dart';

void main() {
  late ProviderContainer container;

  setUp(() {
    container = ProviderContainer();
    addTearDown(container.dispose);
  });

  Drama drama(String id) =>
      Drama(id: id, source: 'hongguo', title: '剧$id');
  HomeFeedNotifier feed() => container.read(homeFeedProvider.notifier);
  HomeFeedState state() => container.read(homeFeedProvider);

  group('HomeFeedNotifier', () {
    test('初始态：loading 真、hasMore 真、列表空', () {
      expect(state().loading, isTrue);
      expect(state().hasMore, isTrue);
      expect(state().items, isEmpty);
      expect(state().generation, 0);
    });

    test('bumpGeneration 递增并返回新代次', () {
      final n = feed();
      expect(n.bumpGeneration(), 1);
      expect(n.bumpGeneration(), 2);
      expect(state().generation, 2);
    });

    test('patch 一次写多条只通知一次', () {
      final n = feed();
      var notified = 0;
      final listen = container.listen(
        homeFeedProvider,
        (previous, next) => notified++,
      );
      addTearDown(listen.close);
      n.patch(
        items: [drama('a')],
        loading: false,
        hasMore: false,
        submittedQuery: '测试',
      );
      expect(notified, 1);
      expect(state().items.length, 1);
      expect(state().loading, isFalse);
      expect(state().hasMore, isFalse);
      expect(state().submittedQuery, '测试');
    });

    test('mergeItems 只替换命中 id，保留其余与顺序', () {
      final n = feed();
      n.setItems([drama('a'), drama('b'), drama('c')]);
      n.mergeItems({'b': const Drama(id: 'b', source: 'hongguo', title: '改过')});
      expect(state().items.map((d) => d.id).toList(), ['a', 'b', 'c']);
      expect(state().items[1].title, '改过');
      expect(state().items[0].title, '剧a');
    });

    test('mergeItems 空输入不触发通知', () {
      final n = feed();
      n.setItems([drama('a')]);
      var notified = 0;
      final listen = container.listen(
        homeFeedProvider,
        (previous, next) => notified++,
      );
      addTearDown(listen.close);
      n.mergeItems(const {});
      expect(notified, 0);
    });

    test('setError(null) 清空错误', () {
      final n = feed();
      n.setError('炸了');
      expect(state().error, '炸了');
      n.setError(null);
      expect(state().error, isNull);
    });

    test('touch 不改数据但触发通知', () {
      final n = feed();
      n.setItems([drama('a')]);
      var notified = 0;
      final listen = container.listen(
        homeFeedProvider,
        (previous, next) => notified++,
      );
      addTearDown(listen.close);
      n.touch();
      expect(notified, 1);
      expect(state().items.length, 1);
    });
  });
}
