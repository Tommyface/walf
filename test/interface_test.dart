import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:weft/state/app_providers.dart';
import 'package:weft/state/home_feed_notifier.dart';
import 'package:weft/ui/theme/app_theme.dart';
import 'package:weft/data/core_bridge.dart';
import 'package:weft/ui/screens/downloads_screen.dart';
import 'package:weft/data/local/local_store.dart';
import 'package:weft/main.dart';
import 'package:weft/domain/models.dart';
import 'package:weft/ui/components/widgets.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'test_sources.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'interface_fixtures.dart';

void main() {
  registerTestSources();
  Future<LocalStore> localStore() async {
    SharedPreferences.setMockInitialValues({});
    final store = LocalStore(await SharedPreferences.getInstance());
    addTearDown(store.dispose);
    return store;
  }

  /// DuanjuApp 本身不含 ProviderScope（生产由 main() 外层提供）。
  /// 测试须自带 scope 并注入仓库，否则所有 ConsumerWidget 报 No ProviderScope。
  Future<void> pumpApp(
    WidgetTester tester,
    Widget app, {
    required AppRepository repository,
    bool browseView = false,
  }) async {
    final overrides = [
      repositoryProvider.overrideWithValue(repository),
    ];
    if (browseView) {
      // 这些用例验证「按站源浏览」视图的卡片布局与筛选（产品仍支持，靠切换
      // 进入）；让 provider 以 aggregateFirst=false 起步，保留原断言测真实路径。
      overrides.add(
        homeFeedProvider.overrideWith(
          () => HomeFeedNotifier(aggregateFirst: false),
        ),
      );
    }
    final container = ProviderContainer(overrides: overrides);
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: app),
    );
  }

  void viewport(WidgetTester tester, Size size, [double scale = 1]) {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  }

  testWidgets(
    'refresh rotates during a request and stops after success or failure',
    (tester) async {
      viewport(tester, const Size(390, 844));
      final repository = InterfaceRepository();
      await pumpApp(
        tester,
        DuanjuApp(repository: repository, store: await localStore()),
        repository: repository,
        browseView: true,
      );
      await tester.pumpAndSettle();
      final refresh = find.byKey(const ValueKey('catalog-refresh'));
      final rotation = find.descendant(
        of: refresh,
        matching: find.byType(RotationTransition),
      );
      final button = find.descendant(
        of: refresh,
        matching: find.byType(IconButton),
      );
      for (final fails in [false, true]) {
        final pending = Completer<CatalogPage>();
        repository.pendingCatalog = pending;
        final requests = repository.requests.length;
        await tester.tap(refresh);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 150));
        final firstAngle = tester
            .widget<RotationTransition>(rotation)
            .turns
            .value;
        await tester.pump(const Duration(milliseconds: 250));
        expect(
          tester.widget<RotationTransition>(rotation).turns.value,
          isNot(firstAngle),
        );
        expect(tester.widget<IconButton>(button).onPressed, isNull);
        expect(find.text('短标题'), findsOneWidget);
        await tester.tap(refresh);
        expect(repository.requests.length, requests + 1);
        repository.pendingCatalog = null;
        if (fails) {
          pending.completeError(AppFailure('合成更新失败'));
        } else {
          pending.complete(CatalogPage(repository.dramas('hongguo')));
        }
        await tester.pumpAndSettle();
        expect(tester.widget<RotationTransition>(rotation).turns.value, 0);
        expect(tester.widget<IconButton>(button).onPressed, isNotNull);
        expect(find.text('短标题'), findsOneWidget);
        if (fails) expect(find.text('合成更新失败'), findsOneWidget);
      }
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('only Huangdou exposes and applies the persistent VIP filter', (
    tester,
  ) async {
    viewport(tester, const Size(390, 844));
    final repository = InterfaceRepository();
    final store = await localStore();
    await pumpApp(
      tester,
      DuanjuApp(repository: repository, store: store),
      repository: repository,
      browseView: true,
    );
    await tester.pumpAndSettle();
    Future<void> select(String name) async {
      if (SourceGroup.fromSources(SourceSite.values).length <= 1) return;
      await tester.tap(find.byKey(const ValueKey('source-switch')));
      await tester.pumpAndSettle();
      await tester.tap(find.text(name).last);
      await tester.pumpAndSettle();
    }

    for (final group in SourceGroup.fromSources(SourceSite.values)) {
      await select(group.name);
      if (group.id == 'huangdou') {
        expect(find.text('会员合成剧'), findsNothing);
        await tester.tap(find.byTooltip('VIP：隐藏'));
        await tester.pumpAndSettle();
        expect(find.text('会员合成剧'), findsOneWidget);
      } else {
        expect(find.byTooltip('VIP：隐藏'), findsNothing);
        expect(find.byTooltip('VIP：显示'), findsNothing);
        expect(find.text('会员合成剧'), findsWidgets);
      }
    }
    await select('黄豆');
    expect(find.byTooltip('VIP：显示'), findsOneWidget);
    await tester.tap(find.byTooltip('VIP：显示'));
    await tester.pumpAndSettle();
    expect(store.hideVip, isTrue);
    await select('红果');
    expect(find.text('会员合成剧'), findsOneWidget);
    expect(find.textContaining('VIP：'), findsNothing);
  });

  for (final layout in [
    (const Size(390, 844), 1.0, false),
    (const Size(320, 844), 2.0, false),
    (const Size(1280, 800), 1.0, false),
    // 电视布局（960x540 + television=true）随电视模式一并移除：
    // kTelevisionSupported 为 false 时 tv-nav-* 不再渲染，该行只会白跑。
  ]) {
    testWidgets('posters align across catalog and saved pages at $layout', (
      tester,
    ) async {
      viewport(tester, layout.$1, layout.$2);
      final repository = InterfaceRepository();
      final store = await localStore();
      for (final drama in repository.dramas('hongguo')) {
        await store.toggleFavorite(drama);
        await store.saveWatch(
          WatchEntry(
            drama: drama,
            episode: 1,
            position: 15,
            duration: 60,
            updatedAt: DateTime.now(),
          ),
        );
      }
      await pumpApp(
        tester,
        DuanjuApp(repository: repository, store: store, television: layout.$3),
        repository: repository,
        browseView: true,
      );
      await tester.pumpAndSettle();
      Size? catalogSize;
      // v5：只比对「发现 / 追剧」两个网格页；tab2 榜单为独立榜单卡布局，不在此列。
      for (var tab = 0; tab < 2; tab++) {
        if (tab > 0) {
          final destination = layout.$3
              ? find.byKey(ValueKey('tv-nav-$tab'))
              : layout.$1.width < 840
              ? find.byKey(ValueKey('bottom-nav-$tab'))
              : find.descendant(
                  of: find.byType(NavigationRail),
                  matching: find.text('追剧'),
                );
          await tester.tap(destination);
          await tester.pumpAndSettle();
        }
        final covers = find.byType(DramaCover);
        final tiles = find.byType(DramaTile);
        expect(covers, findsNWidgets(3));
        final first = tester.getRect(covers.first);
        catalogSize ??= first.size;
        expect(first.width, closeTo(catalogSize.width, .01));
        expect(first.height, closeTo(catalogSize.height, .01));
        for (var index = 0; index < 3; index++) {
          final rect = tester.getRect(covers.at(index));
          // v3 DramaXCard 海报为 3:4（旧版 DramaTile 是 2:3）。
          expect(rect.width / rect.height, closeTo(3 / 4, .001));
          expect(rect.width, closeTo(first.width, .01));
          expect(rect.bottom, closeTo(first.bottom, .01));
          expect(
            tester.getSize(tiles.at(index)).height,
            tester.getSize(tiles.first).height,
          );
        }
        expect(tester.takeException(), isNull);
      }
    });
  }

  for (final layout in [
    (const Size(360, 760), 1.0),
    (const Size(320, 844), 2.0),
    (const Size(1280, 800), 1.0),
  ]) {
    testWidgets(
      'download actions stay above filters and control the whole queue at $layout',
      (tester) async {
        viewport(tester, layout.$1, layout.$2);
        final repository = InterfaceRepository();
        await pumpApp(
          tester,
          MaterialApp(
            theme: AppTheme.light,
            home: DownloadsScreen(
              repository: repository,
              store: await localStore(),
            ),
          ),
          repository: repository,
        );
        await tester.pumpAndSettle();
        final menu = find.byKey(const ValueKey('download-queue-actions'));
        final filters = find.byKey(const ValueKey('download-filters'));
        final local = find.byKey(const ValueKey('download-local-media'));
        expect(
          tester.getCenter(menu).dy,
          closeTo(tester.getCenter(find.text('下载任务')).dy, .01),
        );
        expect(tester.getRect(menu).left, greaterThan(layout.$1.width / 2));
        expect(
          tester.getRect(menu).bottom,
          lessThan(tester.getRect(filters).top),
        );
        expect(
          tester.getRect(local).bottom,
          lessThanOrEqualTo(tester.getRect(filters).top),
        );
        final completed = find.byKey(
          const ValueKey('download-filter-completed'),
        );
        final all = find.byKey(const ValueKey('download-filter-all'));
        expect(tester.getRect(completed).top, tester.getRect(all).top);
        await tester.ensureVisible(completed);
        await tester.tap(completed);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('download-task-task-0')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('download-task-task-2')),
          findsOneWidget,
        );
        await tester.tap(menu);
        await tester.pumpAndSettle();
        await tester.tap(find.text('全部暂停'));
        await tester.pumpAndSettle();
        expect(repository.commands, ['pauseAll:']);
        expect(repository.jobs.where((job) => job.active), isEmpty);
        await tester.tap(menu);
        await tester.pumpAndSettle();
        await tester.tap(find.text('全部继续'));
        await tester.pumpAndSettle();
        expect(repository.commands.last, 'resumeAll:');
        expect(repository.jobs.where((job) => job.active).length, 2);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }
}
