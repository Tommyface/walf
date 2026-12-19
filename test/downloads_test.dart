import 'package:weft/state/app_providers.dart';
import 'package:weft/data/player/mpv_weft_player.dart';
import 'package:weft/data/player/weft_player.dart';
import 'package:weft/data/core_bridge.dart';
import 'package:weft/ui/screens/detail_screen.dart';
import 'package:weft/ui/screens/downloads_screen.dart';
import 'package:weft/ui/screens/home_screen.dart';
import 'package:weft/data/local/local_store.dart';
import 'package:weft/domain/models.dart';
import 'package:weft/data/playback_loader.dart';
import 'package:weft/ui/screens/player_screen.dart';
import 'package:weft/ui/components/app_layout.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'test_sources.dart';
import 'package:media_kit/media_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fixtures.dart';
import 'player_fixtures.dart';
import 'remote_test_helpers.dart';

class DownloadRepository extends FixtureRepository {
  final commands = <String>[];
  List<DownloadJob> jobs = [];
  List<int> selected = [];
  int quality = 0;
  int added = 2;
  int localCalls = 0;
  int onlineCalls = 0;
  int alternateCalls = 0;
  bool missing = false;
  DramaDetail? detailOverride;

  Episode episode(int number) => Episode({
    'id': '$number',
    'currentEpisode': number,
    'vip': number == 3,
  }, number);

  DownloadJob job(int number, String state) => DownloadJob(
    id: '$number',
    drama: FixtureRepository.free,
    episode: episode(number),
    state: state,
    bytes: 1024,
    total: 2048,
    progress: .5,
    actualQuality: 1080,
  );

  @override
  bool get supportsDownloads => true;
  @override
  Future<List<DownloadJob>> downloads() async => List.of(jobs);
  @override
  Future<DramaDetail> detail(Drama drama) async {
    detailCalls++;
    if (detailOverride != null) return detailOverride!;
    return DramaDetail(drama, [episode(1), episode(2), episode(3)]);
  }

  @override
  Future<int> enqueueDownloads(
    DramaDetail detail,
    List<Episode> episodes, {
    int quality = 0,
  }) async {
    selected = episodes.map((episode) => episode.number).toList();
    this.quality = quality;
    return added;
  }

  @override
  Future<void> controlDownloads(String command, {String id = ''}) async {
    commands.add('$command:$id');
    jobs = [
      for (final entry in jobs)
        if (command != 'remove' || entry.id != id)
          if (entry.id == id && (command == 'pause' || command == 'resume'))
            job(entry.episode.number, command == 'pause' ? 'paused' : 'queued')
          else
            entry,
    ];
  }

  @override
  Future<PlaybackPlan?> localPlayback(Drama drama, Episode episode) async {
    localCalls++;
    return missing
        ? null
        : const PlaybackPlan(url: '/synthetic/local.mp4', local: true);
  }

  @override
  Future<PlaybackPlan> resolve(
    Drama drama,
    Episode episode, {
    int quality = 0,
  }) async {
    final plan = await localPlayback(drama, episode);
    if (plan == null) throw AppFailure('本地文件缺失', code: 'local_media');
    return plan;
  }

  @override
  Future<PlaybackPlan> resolveOnline(
    Drama drama,
    Episode episode, {
    int quality = 0,
  }) async {
    onlineCalls++;
    return const PlaybackPlan(url: 'https://synthetic.test/online.mp4');
  }

  @override
  Future<PlaybackPlan> fallback(PlaybackPlan current) async {
    alternateCalls++;
    throw AppFailure('本地视频不应该自动切线');
  }
}

void main() {
  // 应用 main() 在启动时会调用；测试点分集会导航到真实 PlayerScreen，同样需要。
  MediaKit.ensureInitialized();
  registerTestSources();
  Future<LocalStore> makeStore() async {
    // 站源门控已迁移：测试源以模块身份注册、默认受 gate 限制。注入已启用并解锁的
    // 门控偏好，让需要 allowsSource() 的交互（下载选集按钮等）在测试中可用。
    SharedPreferences.setMockInitialValues(await gatePreferences());
    final store = await testStore(await SharedPreferences.getInstance());
    await store.unlockSources(gatePin);
    addTearDown(store.dispose);
    return store;
  }

  void size(WidgetTester tester, Size value) {
    tester.view.physicalSize = value;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  Future<void> tick(WidgetTester tester) async {
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 10));
    }
  }

  /// v3 单集操作收进「分集操作」弹出菜单，旧测试直接 tap pause-N/remove-N 已不适用。
  Future<void> episodeAction(
    WidgetTester tester,
    String jobId,
    String menuLabel,
  ) async {
    final card = find.byKey(ValueKey('download-task-$jobId'));
    await tester.tap(
      find.descendant(of: card, matching: find.byTooltip('分集操作')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text(menuLabel).last);
    await tester.pumpAndSettle();
  }

  /// 屏幕已普遍改为 ConsumerWidget；用独立容器提供 ProviderScope，
  /// 并把 repositoryProvider 指向测试仓库，避免 createRepository() 触发原生桥。
  Future<void> pumpScreen(
    WidgetTester tester,
    Widget screen, {
    AppRepository? repository,
  }) async {
    final container = ProviderContainer(
      overrides: [
        if (repository != null) repositoryProvider.overrideWithValue(repository),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(theme: ThemeData.dark(), home: screen),
      ),
    );
  }

  test(
    'local-only loader never falls through to online; explicit online bypasses it',
    () async {
      final repository = DownloadRepository()..missing = true;
      final loader = PlaybackLoader(repository);
      await expectLater(
        loader.load(
          FixtureRepository.free,
          repository.episode(1),
          localOnly: true,
        ),
        throwsA(
          isA<AppFailure>().having(
            (error) => error.code,
            'code',
            'local_media',
          ),
        ),
      );
      expect(repository.onlineCalls, 0);
      final plan = await loader.load(
        FixtureRepository.free,
        repository.episode(1),
        localOnly: true,
        online: true,
      );
      expect(plan!.local, isFalse);
      expect(repository.localCalls, 1);
      expect(repository.onlineCalls, 1);
      await loader.close();
    },
  );

  for (final added in [2, 0]) {
    testWidgets(
      'detail download picker handles VIP, quality and added=$added',
      (tester) async {
        size(tester, const Size(390, 844));
        final repository = DownloadRepository()..added = added;
        final store = await makeStore();
        await pumpScreen(tester, DetailScreen(
              drama: FixtureRepository.free,
              repository: repository,
              store: store,
            ), repository: repository, );
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('下载选集'));
        await tester.pumpAndSettle();
        expect(find.text('加入下载 · 2 集'), findsOneWidget);
        expect(find.text('已选 VIP 集可能只能下载试看内容。'), findsNothing);
        await tester.tap(find.text('取消全选'));
        await tester.pumpAndSettle();
        expect(find.text('加入下载 · 0 集'), findsOneWidget);
        expect(
          tester
              .widget<FilledButton>(
                find.byKey(const ValueKey('enqueue-downloads')),
              )
              .onPressed,
          isNull,
        );
        await tester.tap(find.text('全选'));
        await tester.pumpAndSettle();
        expect(find.text('已选 VIP 集可能只能下载试看内容。'), findsOneWidget);
        await tester.tap(find.text('仅非 VIP'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('download-quality')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('720P').last);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('enqueue-downloads')));
        await tester.pumpAndSettle();
        expect(repository.selected, [1, 2]);
        expect(repository.quality, 720);
        expect(
          find.text(added == 0 ? '所选集数已在下载列表中' : '已加入 2 集，已有任务自动跳过'),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('mobile player moves download and follow into tabs', (
    tester,
  ) async {
    size(tester, const Size(390, 844));
    final repository = DownloadRepository();
    final player = ScriptedPlayer();
    final store = await makeStore();
    final detail = await repository.detail(FixtureRepository.free);
    await pumpScreen(tester, PlayerScreen(
          detail: detail,
          initialIndex: 0,
          repository: repository,
          store: store,
          playerFactory: () => MpvWeftPlayer(Player(platformPlayer: player)),
          videoBuilder: (controls) => controls,
        ), repository: repository, );
    await tick(tester);
    expect(find.byKey(const ValueKey('player-download')), findsNothing);
    expect(find.byKey(const ValueKey('player-favorite')), findsNothing);
    expect(find.byKey(const ValueKey('player-volume')), findsNothing);
    expect(find.text('选集'), findsOneWidget);
    expect(find.text('简介'), findsOneWidget);
    expect(find.text('下载'), findsOneWidget);
    expect(find.text('追剧'), findsNothing);
    expect(find.text('加入追剧'), findsNothing);
    expect(find.byKey(const ValueKey('player-follow-status')), findsNothing);
    await tester.tap(find.text('简介'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('player-follow-status')), findsOneWidget);
    expect(find.text('加入追剧'), findsOneWidget);
    await tester.tap(find.text('下载'));
    await tester.pumpAndSettle();
    expect(find.text('下载选集'), findsOneWidget);
    expect(find.byKey(const ValueKey('download-episode-1')), findsOneWidget);
    expect(find.text('清空'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('download-quality')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('720P').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('enqueue-downloads')));
    await tester.pumpAndSettle();
    expect(repository.selected, [1, 2]);
    expect(repository.quality, 720);
    await tester.pumpWidget(const SizedBox.shrink());
    await tick(tester);
    expect(player.disposed, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('DSD VIP episodes open playback without a confirmation dialog', (
    tester,
  ) async {
    if (!SourceSite.isAvailable(SourceSite.dsd.id)) return;
    size(tester, const Size(390, 844));
    final repository = DownloadRepository();
    final store = await makeStore();
    final drama = const Drama(
      id: 'dsd:100',
      source: 'dsd',
      title: '帝果合成剧',
      episodes: 1,
    );
    repository.detailOverride = DramaDetail(drama, [
      Episode({'id': '1', 'currentEpisode': 1, 'vip': true}, 1),
    ]);
    await pumpScreen(tester, DetailScreen(drama: drama, repository: repository, store: store), repository: repository, );
    await tester.pumpAndSettle();
    // v3 详情页剧集列表默认折叠，先点「展开」才露出分集按钮。
    await tester.tap(find.text('展开'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('episode-1')));
    await tester.pump();
    expect(find.text('这是一集 VIP 内容'), findsNothing);
    expect(find.text('正在准备播放'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('queue controls, filtering and deletion work on a narrow phone', (
    tester,
  ) async {
    size(tester, const Size(360, 760));
    final repository = DownloadRepository();
    repository.jobs = [
      repository.job(1, 'downloading'),
      repository.job(2, 'completed'),
    ];
    await pumpScreen(tester, DownloadsScreen(repository: repository, store: await makeStore()), repository: repository, );
    await tick(tester);
    // v3 下载列表按剧集分组为合集卡片，点开卡片才露出单集操作。
    await tester.tap(find.text('测试短剧'));
    await tick(tester);
    await episodeAction(tester, '1', '暂停');
    expect(repository.commands, ['pause:1']);
    await episodeAction(tester, '1', '继续 / 重试');
    expect(repository.commands.last, 'resume:1');
    // v3 筛选收进「筛选下载合集」弹窗：选状态 chip 后点「应用」。
    await tester.tap(find.byTooltip('筛选下载合集'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ChoiceChip, '已下载'));
    await tester.tap(find.text('应用'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('download-task-1')), findsNothing);
    // 删除走「分集操作 → 删除视频」，确认框按钮为「保留 / 确认删除」。
    await episodeAction(tester, '2', '删除视频');
    await tester.tap(find.text('保留'));
    await tester.pumpAndSettle();
    expect(repository.commands, isNot(contains('remove:2')));
    await episodeAction(tester, '2', '删除视频');
    await tester.tap(find.text('确认删除'));
    await tester.pumpAndSettle();
    expect(repository.commands.last, 'remove:2');
    expect(find.text('暂无符合条件的任务'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'downloaded episode playback uses saved metadata and progress without detail requests',
    (tester) async {
      final repository = DownloadRepository();
      repository.jobs = [
        repository.job(3, 'completed'),
        repository.job(2, 'paused'),
        repository.job(1, 'completed'),
      ];
      final store = await makeStore();
      await store.saveWatch(
        WatchEntry(
          drama: FixtureRepository.free,
          episode: 3,
          position: 28,
          duration: 100,
          updatedAt: DateTime.now(),
        ),
      );
      await pumpScreen(tester, DownloadsScreen(
            repository: repository,
            store: store,
            playerBuilder: (detail, index, position) {
              expect(detail.episodes.map((episode) => episode.number), [1, 3]);
              expect(index, 1);
              expect(position, 28);
              return const Scaffold(body: Text('offline player'));
            },
          ), repository: repository, );
      await tick(tester);
      // v3：展开合集 → 单集「本地播放」（旧 local-play-N key 已移除）。
      await tester.tap(find.text('测试短剧'));
      await tick(tester);
      await episodeAction(tester, '3', '本地播放');
      await tester.pumpAndSettle();
      expect(find.text('offline player'), findsOneWidget);
      expect(repository.detailCalls, 0);
      expect(repository.onlineCalls, 0);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  for (final localOnly in [true, false]) {
    testWidgets(
      'local failure requires manual online choice, retains progress; localOnly=$localOnly',
      (tester) async {
        size(tester, const Size(800, 720));
        final repository = DownloadRepository();
        final player = ScriptedPlayer();
        final detail = await repository.detail(FixtureRepository.free);
        await pumpScreen(tester, PlayerScreen(
              detail: detail,
              initialIndex: 0,
              initialPosition: 7,
              localOnly: localOnly,
              repository: repository,
              store: await makeStore(),
              playerFactory: () => MpvWeftPlayer(Player(platformPlayer: player)),
              videoBuilder: (controls) => controls,
            ), repository: repository, );
        await tick(tester);
        expect(player.opened.single.uri, contains('local.mp4'));
        await player.seek(const Duration(seconds: 28));
        await tester.pump();
        player.fail();
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        await tick(tester);
        expect(find.text('重试本地播放'), findsOneWidget);
        await tester.pump(const Duration(seconds: 25));
        expect(repository.onlineCalls, 0);
        expect(repository.alternateCalls, 0);
        expect(repository.localCalls, 1);
        await tester.ensureVisible(find.text('改为在线播放'));
        await tester.tap(find.text('改为在线播放'));
        await tick(tester);
        expect(repository.onlineCalls, 1);
        expect(player.opened.last.uri, contains('online.mp4'));
        expect(player.opened.last.start, const Duration(seconds: 28));
        await tester.tap(find.byTooltip('下一集').last);
        await tick(tester);
        expect(player.opened.last.uri, contains('local.mp4'));
        expect(repository.onlineCalls, 1);
        await tester.pumpWidget(const SizedBox.shrink());
        await tick(tester);
        expect(player.disposed, isTrue);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'missing local media exposes online choice without contacting the source',
    (tester) async {
      final repository = DownloadRepository()..missing = true;
      final player = ScriptedPlayer();
      final detail = await repository.detail(FixtureRepository.free);
      await pumpScreen(tester, PlayerScreen(
            detail: detail,
            initialIndex: 0,
            repository: repository,
            store: await makeStore(),
            playerFactory: () => MpvWeftPlayer(Player(platformPlayer: player)),
            videoBuilder: (controls) => controls,
          ), repository: repository, );
      await tick(tester);
      expect(find.text('改为在线播放'), findsOneWidget);
      expect(player.opened, isEmpty);
      expect(repository.onlineCalls, 0);
      await tester.pumpWidget(const SizedBox.shrink());
      await tick(tester);
    },
  );

  testWidgets(
    'TV download navigation and long queue remain usable with only the remote',
    skip: !kTelevisionSupported,
    (tester) async {
      size(tester, const Size(960, 540));
      final repository = DownloadRepository();
      repository.jobs = List.generate(
        20,
        (index) => repository.job(index + 1, 'paused'),
      );
      final tvContainer = ProviderContainer(
        overrides: [repositoryProvider.overrideWithValue(repository)],
      );
      addTearDown(tvContainer.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: tvContainer,
          child: televisionHost(
            child: HomeScreen(repository: repository, store: await makeStore()),
          ),
        ),
      );
      await tester.pumpAndSettle();
      focusRemote(tester, find.byKey(const ValueKey('tv-nav-3')));
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      focusRemote(tester, find.byKey(const ValueKey('download-task-1')));
      await tester.pumpAndSettle();
      for (var i = 0; i < 12; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      expect(find.text('测试短剧 · 第 13 集').last, findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tick(tester);
      expect(repository.commands.last, 'resume:13');
      await tester.pumpWidget(const SizedBox.shrink());
      expect(tester.takeException(), isNull);
    },
  );
}
