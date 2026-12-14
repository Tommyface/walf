import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// 回归：首页三项结构优化的约束。
///
/// 1. 聚合模式下勾选站源不能跑普通浏览的 load/categories 双链路：
///    那条链路写不可见的 homeFeedProvider，且 _load() 开头的 cancelAggregate()
///    可能把刚发起的聚合请求一起取消，正是「选了源列表却不变」的隐藏成因。
/// 2. 发现页视图模式（聚合 / 按站源浏览）必须是用户偏好：冷启动读回、搜索不冲掉。
/// 3. 聚合列表要能滚动自动翻页，不能只靠手点「加载更多」。
void main() {
  const lifecyclePath = 'lib/ui/screens/home_lifecycle.dart';
  const notifierPath = 'lib/state/home_feed_notifier.dart';
  const controllerPath = 'lib/ui/screens/home_controller.dart';
  const storePath = 'lib/data/local/local_store_settings.dart';
  const mainScreenPath = 'lib/ui/screens/home_screen.dart';
  const aggStatePath = 'lib/ui/screens/aggregated_home_screen.dart';
  const aggView1Path = 'lib/ui/screens/aggview_1.dart';

  group('双链路消除', () {
    test('_onAggregateChanged 在聚合模式下早返回，不再 load/loadCategories', () {
      final source = File(lifecyclePath).readAsStringSync();
      final start = source.indexOf('void _onAggregateChanged()');
      expect(start, greaterThanOrEqualTo(0));

      final method = source.substring(start, start + 900);
      final guard = method.indexOf('if (_feedState.aggregateFirst)');
      final change = method.indexOf('final change = _aggregate.lastChange');
      expect(
        guard,
        greaterThanOrEqualTo(0),
        reason: '聚合模式必须先判断视图模式',
      );
      expect(
        guard < change,
        isTrue,
        reason: '早返回必须发生在读取 change 与后续 load 之前',
      );
      // 早返回块内不能有这两句——它们正是重复请求。
      final guardBlock = method.substring(guard, change);
      expect(guardBlock.contains('_load('), isFalse, reason: '早返回块内不应 _load');
      expect(
        guardBlock.contains('_loadCategories('),
        isFalse,
        reason: '早返回块内不应 _loadCategories',
      );
    });
  });

  group('视图模式持久化', () {
    test('LocalStore 提供 aggregateFirst 读写', () {
      final source = File(storePath).readAsStringSync();
      expect(source.contains("bool get aggregateFirst"), isTrue);
      expect(
        source.contains("Future<void> setAggregateFirst(bool value)"),
        isTrue,
        reason: '必须落盘，否则重启又回默认聚合',
      );
    });

    test('provider 工厂从 store 读回视图模式', () {
      final source = File(notifierPath).readAsStringSync();
      final factory = source.substring(source.indexOf('final homeFeedProvider'));
      expect(factory.contains('store?.aggregateFirst'), isTrue);
    });

    test('搜索重置保留 aggregateFirst，不再 invalidate 整个 provider', () {
      final notifier = File(notifierPath).readAsStringSync();
      final reset = notifier.substring(notifier.indexOf('void resetForSearch()'));
      expect(
        reset.substring(0, 260).contains('aggregateFirst: state.aggregateFirst'),
        isTrue,
        reason: 'resetForSearch 必须保留视图模式',
      );

      final controller = File(controllerPath).readAsStringSync();
      final submit = controller.substring(
        controller.indexOf('void _submitSearch('),
      );
      final body = submit.substring(0, submit.indexOf('Future<void> _chooseCatalogView'));
      expect(
        body.contains('ref.invalidate(homeFeedProvider)'),
        isFalse,
        reason: 'invalidate 会把持久化的视图模式冲回默认',
      );
      expect(
        body.contains('_feed.resetForSearch()'),
        isTrue,
        reason: '改用精确重置',
      );
    });

    test('切换视图模式时落盘，且切回普通浏览主动加载', () {
      final source = File(mainScreenPath).readAsStringSync();
      final setter = source.substring(source.indexOf('void _setAggregateFirst(bool value)'));
      final block = setter.substring(0, setter.indexOf('HomeFeedNotifier get _feed'));
      expect(block.contains('setAggregateFirst(value)'), isTrue);
      expect(block.contains('_load(useCache: true)'), isTrue);
    });
  });

  group('聚合滚动翻页', () {
    test('滚动监听器已注册并在 dispose 解绑', () {
      final source = File(aggStatePath).readAsStringSync();
      expect(
        source.contains('_scroll.addListener(_onAggregateScroll)'),
        isTrue,
        reason: '必须监听聚合视图自己的 ScrollController',
      );
      expect(
        source.contains('_scroll.removeListener(_onAggregateScroll)'),
        isTrue,
        reason: 'dispose 必须解绑，避免内存泄漏',
      );
    });

    test('翻页判断排除 streaming 阶段，复用 hasMore 与去重闸门', () {
      final source = File(aggView1Path).readAsStringSync();
      final start = source.indexOf('void _onAggregateScroll()');
      expect(start, greaterThanOrEqualTo(0));
      final method = source.substring(start, start + 1100);
      expect(method.contains('current.streaming'), isTrue);
      expect(method.contains('current.hasMore'), isTrue);
      expect(method.contains('_aggregateLoadScheduled'), isTrue);
      expect(method.contains('_load(more: true)'), isTrue);
    });
  });
}
