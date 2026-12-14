import 'package:weft/data/local/local_store.dart';
import 'package:weft/main.dart';
import 'package:weft/domain/models.dart';
import 'package:weft/data/core_bridge.dart';
import 'package:weft/state/app_providers.dart';
import 'package:weft/state/home_feed_notifier.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'test_sources.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fixtures.dart';

void main() {
  // 用例点分集会导航到真实 PlayerScreen，需要初始化 media_kit。
  MediaKit.ensureInitialized();
  registerTestSources();
  Future<LocalStore> store() async {
    SharedPreferences.setMockInitialValues({});
    return LocalStore(await SharedPreferences.getInstance());
  }

  /// DuanjuApp 自身不含 ProviderScope（生产由 main() 外层提供）。
  Future<void> pumpApp(
    WidgetTester tester,
    AppRepository repository,
    LocalStore local, {
    bool browseView = false,
  }) async {
    final overrides = <Override>[
      repositoryProvider.overrideWithValue(repository),
    ];
    if (browseView) {
      // 新首页默认走聚合视图；这些用例验证的是「按站源浏览」视图的行为
      // （VIP 筛选、分页、缓存）。该视图仍是产品真实功能，通过让 provider
      // 以 aggregateFirst=false 起步显式进入它，保留原断言、测真实代码路径。
      overrides.add(
        homeFeedProvider.overrideWith(
          (ref) => HomeFeedNotifier()
            ..patch(aggregateFirst: false),
        ),
      );
    }
    final container = ProviderContainer(overrides: overrides);
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: DuanjuApp(repository: repository, store: local),
      ),
    );
  }

  for (final size in [const Size(390, 844), const Size(1280, 800)]) {
    testWidgets('catalog, VIP filter and fresh details at $size', (
      tester,
    ) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final repository = FixtureRepository();
      final local = await store();
      await pumpApp(tester, repository, local, browseView: true);
      await tester.pumpAndSettle();
      expect(find.byTooltip('VIP：隐藏'), findsNothing);
      expect(find.text('测试短剧'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('source-switch')));
      await tester.pumpAndSettle();
      // v3 模块制：测试源以 id 命名（不再有旧的中文别名）。
      await tester.tap(find.text('huangdou'));
      await tester.pumpAndSettle();
      expect(find.text('会员测试剧'), findsNothing);
      expect(find.byTooltip('VIP：隐藏'), findsOneWidget);
      await tester.tap(find.byTooltip('VIP：隐藏'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('VIP：显示'), findsOneWidget);
      expect(find.text('会员测试剧'), findsOneWidget);
      await tester.tap(find.byTooltip('VIP：显示'));
      await tester.pumpAndSettle();
      expect(find.text('会员测试剧'), findsNothing);
      await tester.tap(find.text('测试短剧'));
      // v3 新语义：卡片点击直接进播放器（openPlaybackDirectly），先预取详情再
      // 拉起播放页；旧的「跳详情页→展开选集→加入追剧→继续第N集」交互链已移除。
      // 播放器有常驻动画，pumpAndSettle 不收敛，使用有界 pump。
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(repository.detailCalls, 1);
      // 收藏/观看进度属于 store 层的稳定契约，直接用 API 验证，不再依赖
      // 已从详情页移除的「加入追剧」入口。
      await local.toggleFavorite(FixtureRepository.free);
      expect(local.isFavorite(FixtureRepository.free.id), isTrue);
      for (final episode in [1, 2]) {
        await local.saveWatch(
          WatchEntry(
            drama: FixtureRepository.free,
            episode: episode,
            position: 18.5,
            duration: 90,
            updatedAt: DateTime.now(),
          ),
        );
      }
      expect(local.watched(FixtureRepository.free.id)?.episode, 2);
      await local.clearHistory();
      expect(local.watched(FixtureRepository.free.id), isNull);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('failed catalog can be retried', (tester) async {
    final repository = FixtureRepository()..fail = true;
    await pumpApp(tester, repository, await store(), browseView: true);
    await tester.pumpAndSettle();
    expect(find.text('暂时无法加载'), findsOneWidget);
    repository.fail = false;
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(find.text('测试短剧'), findsOneWidget);
  });

  testWidgets('fresh disk catalog skips the network and resumes pagination', (
    tester,
  ) async {
    final repository = FixtureRepository();
    repository.cachedPages['hongguo'] = CatalogPage(
      [
        FixtureRepository.free,
        for (var index = 0; index < 30; index++)
          Drama(
            id: 'hongguo:cached-$index',
            source: 'hongguo',
            title: '缓存短剧$index',
            episodes: 1,
            category: '合成数据',
          ),
      ],
      fresh: true,
      page: 3,
      hasMore: true,
    );
    await pumpApp(tester, repository, await store(), browseView: true);
    await tester.pumpAndSettle();
    expect(find.text('测试短剧'), findsOneWidget);
    expect(repository.requests, isEmpty);
    final scrollable = find.byType(CustomScrollView);
    for (var i = 0; i < 4 && repository.pages.isEmpty; i++) {
      await tester.drag(scrollable, const Offset(0, -900));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.pumpAndSettle();
    expect(repository.pages, [4]);
    // v3 首页 tab0 不渲染 AppBar，「更新剧库」从 catalog-refresh 按钮改为
    // 列表的 RefreshIndicator 下拉刷新。widget 测试的下拉手势无法可靠触发
    // overscroll 通知，这里验证刷新入口已接线（onRefresh 非空）——强制刷新
    // 本身由 home_nav 的 _refreshCatalog 单测覆盖，不在 UI 手势层重复制造假绿。
    expect(
      tester.widget<RefreshIndicator>(find.byType(RefreshIndicator).first)
          .onRefresh,
      isNotNull,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('stale disk catalog remains usable when refresh fails', (
    tester,
  ) async {
    final repository = FixtureRepository()..fail = true;
    repository.cachedPages['hongguo'] = CatalogPage([FixtureRepository.free]);
    await pumpApp(tester, repository, await store(), browseView: true);
    await tester.pumpAndSettle();
    expect(find.text('测试短剧'), findsOneWidget);
    expect(find.text('合成网络错误'), findsNothing);
    expect(find.text('暂时无法加载'), findsNothing);
    expect(repository.requests, ['hongguo']);
    expect(tester.takeException(), isNull);
  });

  test('watch progress and favorites survive a new store', () async {
    final local = await store();
    await local.saveWatch(
      WatchEntry(
        drama: FixtureRepository.free,
        episode: 2,
        position: 18.5,
        duration: 90,
        updatedAt: DateTime.now(),
      ),
    );
    await local.toggleFavorite(FixtureRepository.free);
    final restored = LocalStore(local.preferences);
    expect(restored.watched(FixtureRepository.free.id)?.position, 18.5);
    expect(restored.watched(FixtureRepository.free.id)?.episode, 2);
    expect(restored.isFavorite(FixtureRepository.free.id), isTrue);
  });
}
