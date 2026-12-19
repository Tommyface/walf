import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:weft/data/local/local_store.dart';
import 'package:weft/domain/models.dart';
import 'package:weft/state/app_providers.dart';
import 'package:weft/state/home_feed_notifier.dart';

/// HomeFeedNotifier 的**行为契约**测试。
///
/// 与 home_feed_notifier_test.dart 的差别：那组只验少数几个动作；这里
/// 逐字段锁住「一次写入只改目标字段」，并把两个容易被重构改掉的隐藏语义
/// （clearCategoriesError / resetForSearch 保留视图模式）写成断言。
/// 目的：将来把 home_screen.dart 的 43 个转发访问器收敛到状态层时，
/// 只要有字段语义漂移，这里就会红，而不是等到真机上才发现。
void main() {
  Drama drama(String id) => Drama(id: id, source: 'hongguo', title: '剧$id');

  /// 与 HomeFeedState 字段一一对应的快照。
  /// 不用 copyWith 造期望值——copyWith 本身也在被测范围内。
  Map<String, Object?> snapshot(HomeFeedState s) => {
    'items': s.items.map((d) => d.id).toList(),
    'loading': s.loading,
    'loadingMore': s.loadingMore,
    'hasMore': s.hasMore,
    'error': s.error,
    'submittedQuery': s.submittedQuery,
    'generation': s.generation,
    'categoryGeneration': s.categoryGeneration,
    'categoriesLoading': s.categoriesLoading,
    'categoriesError': s.categoriesError,
    'searchVisible': s.searchVisible,
    'showRecommendations': s.showRecommendations,
    'selectionMode': s.selectionMode,
    'aggregateFirst': s.aggregateFirst,
  };

  group('单字段写入只改目标字段', () {
    final cases = <_FieldCase>[
      _FieldCase('setItems', (n) => n.setItems([drama('a')]), {
        'items': ['a'],
      }),
      _FieldCase('setLoading', (n) => n.setLoading(false), {'loading': false}),
      _FieldCase('setLoadingMore', (n) => n.setLoadingMore(true), {
        'loadingMore': true,
      }),
      _FieldCase('setHasMore', (n) => n.setHasMore(false), {'hasMore': false}),
      _FieldCase('setError', (n) => n.setError('boom'), {'error': 'boom'}),
      _FieldCase('setSubmittedQuery', (n) => n.setSubmittedQuery('测试'), {
        'submittedQuery': '测试',
      }),
      _FieldCase('bumpGeneration', (n) => n.bumpGeneration(), {'generation': 1}),
      _FieldCase('patch(searchVisible)', (n) => n.patch(searchVisible: true), {
        'searchVisible': true,
      }),
      _FieldCase('patch(categoriesLoading)',
          (n) => n.patch(categoriesLoading: true), {
        'categoriesLoading': true,
      }),
      _FieldCase('patch(categoriesError)',
          (n) => n.patch(categoriesError: '分类炸了'), {
        'categoriesError': '分类炸了',
      }),
      _FieldCase('patch(categoryGeneration)',
          (n) => n.patch(categoryGeneration: 4), {
        'categoryGeneration': 4,
      }),
      _FieldCase('patch(selectionMode)', (n) => n.patch(selectionMode: true), {
        'selectionMode': true,
      }),
      _FieldCase('patch(showRecommendations)',
          (n) => n.patch(showRecommendations: true), {
        'showRecommendations': true,
      }),
    ];

    for (final item in cases) {
      test(item.name, () {
        final h = _FeedHarness();
        final before = snapshot(h.state);
        item.act(h.notifier);
        expect(snapshot(h.state), {...before, ...item.changed},
            reason: '${item.name} 不应波及其它字段');
      });
    }
  });

  group('清空语义', () {
    test('setError(null) 清错误，且不改其它字段', () {
      final h = _FeedHarness();
      final n = h.notifier;
      n.setItems([drama('a')]);
      n.setError('炸了');
      final before = snapshot(h.state);
      n.setError(null);
      expect(snapshot(h.state), {...before, 'error': null});
    });

    test('patch(clearError: true) 与 setError(null) 等价', () {
      final h = _FeedHarness();
      final n = h.notifier;
      n.setError('炸了');
      n.patch(clearError: true);
      expect(h.state.error, isNull);
    });

    test('categoriesError 必须显式 clearCategoriesError 才能清空', () {
      // 这是 home_screen.dart 里 _categoriesError setter 的隐藏语义：
      // 它传的是 patch(categoriesError: value, clearCategoriesError: value == null)。
      // 收敛访问器时若漏掉后半句，「错误提示清不掉」会静默发生。
      final h = _FeedHarness();
      final n = h.notifier;
      n.patch(categoriesError: '分类炸了');
      n.setItems([drama('a')]);
      final before = snapshot(h.state);

      n.patch(categoriesError: null);
      expect(h.state.categoriesError, '分类炸了',
          reason: 'categoriesError:null 表示「不改」，不是「清空」');
      expect(snapshot(h.state), before);

      n.patch(clearCategoriesError: true);
      expect(snapshot(h.state), {...before, 'categoriesError': null});
    });
  });

  group('批量与会话语义', () {
    test('patch 写多字段只通知一次', () {
      final h = _FeedHarness();
      final n = h.notifier;
      var notified = 0;
      final listen = h.container.listen(
        homeFeedProvider,
        (previous, next) => notified++,
      );
      addTearDown(listen.close);
      n.patch(items: [drama('a')], loading: false, hasMore: false);
      expect(notified, 1);
    });

    test('resetForSearch 保留 aggregateFirst=false，其余会话态全部归默认', () {
      // 上一轮把搜索里的 ref.invalidate 换成这个精确重置，就是为了不把
      // 用户选的「按站源浏览」冲回默认。重构时若改用全量重建，这里会红。
      final h = _FeedHarness(aggregateFirst: false);
      final n = h.notifier;
      n.setItems([drama('a'), drama('b')]);
      n.patch(
        loading: false,
        loadingMore: true,
        hasMore: false,
        error: '炸了',
        submittedQuery: '搜索词',
        generation: 3,
        categoryGeneration: 5,
        categoriesLoading: true,
        categoriesError: '分类炸了',
        searchVisible: true,
        showRecommendations: true,
        selectionMode: true,
      );
      n.resetForSearch();

      expect(snapshot(h.state), {
        'items': <String>[],
        'loading': true,
        'loadingMore': false,
        'hasMore': true,
        'error': null,
        'submittedQuery': '',
        'generation': 0,
        'categoryGeneration': 0,
        'categoriesLoading': false,
        'categoriesError': null,
        'searchVisible': false,
        'showRecommendations': false,
        'selectionMode': false,
        'aggregateFirst': false,
      });
    });

    test('resetForSearch 在默认视图（本地海报墙）下保持 false', () {
      final h = _FeedHarness();
      final n = h.notifier;
      n.patch(selectionMode: true, submittedQuery: 'x');
      n.resetForSearch();
      expect(h.state.aggregateFirst, isFalse);
      expect(h.state.selectionMode, isFalse);
    });

    test('touch 触发通知但不改任何字段', () {
      final h = _FeedHarness();
      final n = h.notifier;
      n.setItems([drama('a')]);
      n.patch(submittedQuery: 'x', selectionMode: true);
      final before = snapshot(h.state);
      var notified = 0;
      final listen = h.container.listen(
        homeFeedProvider,
        (previous, next) => notified++,
      );
      addTearDown(listen.close);
      n.touch();
      expect(notified, 1);
      expect(snapshot(h.state), before);
    });

    test('mergeItems 只更新命中 id，不追加新 id', () {
      final h = _FeedHarness();
      final n = h.notifier;
      n.setItems([drama('a'), drama('b')]);
      n.mergeItems({
        'b': Drama(id: 'b', source: 'hongguo', title: '改过'),
        'z': drama('z'),
      });
      expect(snapshot(h.state)['items'], ['a', 'b']);
      expect(h.state.items[1].title, '改过');
    });
  });

  group('homeFeedProvider 工厂读取持久化偏好', () {
    setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

    test('store 未注入（测试隔离）时回退本地海报墙视图', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      expect(container.read(homeFeedProvider).aggregateFirst, isFalse);
    });

    test('从 LocalStore 读回用户选的「按站源浏览」', () async {
      final prefs = await SharedPreferences.getInstance();
      final store = LocalStore(prefs);
      addTearDown(store.dispose);
      await store.setAggregateFirst(false);
      expect(store.aggregateFirst, isFalse, reason: '偏好应写入 store');
      final container = ProviderContainer(
        overrides: [storeProvider.overrideWith((_) => store)],
      );
      addTearDown(container.dispose);
      expect(container.read(homeFeedProvider).aggregateFirst, isFalse);
    });

    test('store 显式 true 时保持聚合视图', () async {
      final prefs = await SharedPreferences.getInstance();
      final store = LocalStore(prefs);
      addTearDown(store.dispose);
      await store.setAggregateFirst(true);
      final container = ProviderContainer(
        overrides: [storeProvider.overrideWith((_) => store)],
      );
      addTearDown(container.dispose);
      expect(container.read(homeFeedProvider).aggregateFirst, isTrue);
    });

    test('偏好写入快照后可被新 LocalStore 读回（白名单回归）', () async {
      // aggregateFirst 曾在 LocalSnapshot 的 owns/_validate/布尔集合里全部缺位，
      // 导致 setAggregateFirst 直接抛「无效的本地配置字段」，冷启动永远回默认。
      final prefs = await SharedPreferences.getInstance();
      final store = LocalStore(prefs);
      addTearDown(store.dispose);
      await store.setAggregateFirst(false);

      final restored = LocalStore(prefs);
      addTearDown(restored.dispose);
      expect(restored.aggregateFirst, isFalse,
          reason: 'aggregateFirst 必须在 LocalSnapshot 白名单内，冷启动才读得回');
    });

    test('discoverSections 写入后可被新 LocalStore 读回（白名单回归）', () async {
      // 与 aggregateFirst 同一个坑：discoverSections 不在 LocalSnapshot 的
      // owns/正则里，保存时 commit 直接抛「无效的本地配置字段」，
      // 用户看到的却是「未能保存，请检查存储空间和权限后重试」。
      final prefs = await SharedPreferences.getInstance();
      final store = LocalStore(prefs);
      addTearDown(store.dispose);
      await store.setDiscoverSections(['都市', '逆袭', '都市']);
      expect(store.discoverSections, ['都市', '逆袭']);

      final restored = LocalStore(prefs);
      addTearDown(restored.dispose);
      expect(restored.discoverSections, ['都市', '逆袭'],
          reason: 'discoverSections 必须在 LocalSnapshot 白名单内，否则勾选保存必失败');
    });
  });
}

class _FieldCase {
  const _FieldCase(this.name, this.act, this.changed);

  final String name;
  final void Function(HomeFeedNotifier) act;
  final Map<String, Object?> changed;
}

class _FeedHarness {
  _FeedHarness({bool? aggregateFirst}) {
    container = ProviderContainer(
      overrides: [
        if (aggregateFirst != null)
          homeFeedProvider.overrideWith(
            () => HomeFeedNotifier(aggregateFirst: aggregateFirst),
          ),
      ],
    );
    addTearDown(container.dispose);
    notifier = container.read(homeFeedProvider.notifier);
  }

  late final ProviderContainer container;
  late final HomeFeedNotifier notifier;

  HomeFeedState get state => container.read(homeFeedProvider);
}
