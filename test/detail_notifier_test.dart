import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:weft/data/bridge_errors.dart';
import 'package:weft/domain/models.dart';
import 'package:weft/data/catalog_updates.dart';
import 'package:weft/repository/app_repository.dart';
import 'package:weft/state/app_providers.dart';
import 'package:weft/state/detail_notifier.dart';

class _Updates extends CatalogUpdates {
  final _published = <Drama>[];
  @override
  void publish(Drama drama, {bool retryCover = false}) {
    _published.add(drama);
    super.publish(drama, retryCover: retryCover);
  }
  int get count => _published.length;
}

class _Repo implements AppRepository {
  _Repo({this.detailResult, this.failure});

  final DramaDetail? detailResult;
  final Object? failure;
  int calls = 0;
  final updates = _Updates();
  CatalogUpdates get catalogUpdates => updates;

  @override
  Future<DramaDetail> detail(Drama drama) async {
    calls++;
    if (failure != null) throw failure!;
    return detailResult!;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  const drama = Drama(id: 'hongguo:1', source: 'hongguo', title: '测试剧');
  final episodes = [
    for (var i = 1; i <= 60; i++)
      Episode({'id': 'e$i', 'title': '第$i集', 'currentEpisode': i}, i),
  ];
  WatchEntry watch(int episode) => WatchEntry(
    drama: drama,
    episode: episode,
    position: 0,
    duration: 0,
    updatedAt: DateTime(2026, 12, 9),
  );

  group('DetailNotifier', () {
    test('加载成功后按进度定位分集页', () async {
      final repo = _Repo(
        detailResult: DramaDetail(drama, episodes),
      );
      final h = _Harness(repo, drama.id);
      final result = await h.notifier.load(
        drama,
        watched: null,
        profileEpoch: 1,
        currentEpoch: () => 1,
        pageSize: 30,
      );
      expect(result, isNotNull);
      expect(h.state.loading, isFalse);
      expect(h.state.episodes.length, 60);
      expect(h.state.episodePage, 0);
    });

    test('有观看进度时落到对应页', () async {
      final repo = _Repo(detailResult: DramaDetail(drama, episodes));
      final h = _Harness(repo, drama.id);
      await h.notifier.load(
        drama,
        watched: watch(45),
        profileEpoch: 1,
        currentEpoch: () => 1,
        pageSize: 30,
      );
      expect(h.state.episodePage, 1);
    });

    test('用户切换后结果丢弃', () async {
      final repo = _Repo(detailResult: DramaDetail(drama, episodes));
      final h = _Harness(repo, drama.id);
      final result = await h.notifier.load(
        drama,
        watched: null,
        profileEpoch: 1,
        currentEpoch: () => 2,
        pageSize: 30,
      );
      expect(result, isNull);
      expect(h.state.loading, isTrue, reason: '应停留在初始 loading 态');
    });

    test('失败写 error 并发布重试封面', () async {
      final repo = _Repo(failure: AppFailure('详情解析失败', code: 'parse_failed'));
      final h = _Harness(repo, drama.id);
      final result = await h.notifier.load(
        drama,
        watched: null,
        profileEpoch: 1,
        currentEpoch: () => 1,
        pageSize: 30,
      );
      expect(result, isNull);
      expect(h.state.error, contains('详情解析失败'));
      expect(h.state.loading, isFalse);
      expect(repo.updates.count, 1);
    });

    test('replaceDrama 保留分集并广播', () async {
      final repo = _Repo(detailResult: DramaDetail(drama, episodes));
      final h = _Harness(repo, drama.id);
      await h.notifier.load(
        drama,
        watched: null,
        profileEpoch: 1,
        currentEpoch: () => 1,
        pageSize: 30,
      );
      h.notifier.replaceDrama(
        Drama(id: drama.id, source: drama.source, title: '改过的标题'),
      );
      expect(h.state.detail?.drama.title, '改过的标题');
      expect(h.state.episodes.length, 60);
      expect(repo.updates.count, 1);
    });

    test('setEpisodePage 相同值不触发更新', () async {
      final repo = _Repo(detailResult: DramaDetail(drama, episodes));
      final h = _Harness(repo, drama.id);
      await h.notifier.load(
        drama,
        watched: null,
        profileEpoch: 1,
        currentEpoch: () => 1,
        pageSize: 30,
      );
      var notified = 0;
      final listen = h.container.listen(
        detailStateProvider(drama.id),
        (previous, next) => notified++,
      );
      addTearDown(listen.close);
      h.notifier.setEpisodePage(0);
      expect(notified, 0);
      h.notifier.setEpisodePage(2);
      expect(notified, 1);
      expect(h.state.episodePage, 2);
    });

    test('加载未完成时页面退出：结果丢弃且不抛异常', () async {
      final repo = _Repo(detailResult: DramaDetail(drama, episodes));
      final h = _Harness(repo, drama.id);
      final pending = h.notifier.load(
        drama,
        watched: null,
        profileEpoch: 1,
        currentEpoch: () => 1,
        pageSize: 30,
      );
      h.container.dispose();
      expect(await pending, isNull);
      expect(h.notifier.alive, isFalse);
    });
  });
}

class _Harness {
  _Harness(_Repo repo, this.dramaId) {
    container = ProviderContainer(
      overrides: [repositoryProvider.overrideWithValue(repo)],
    );
    addTearDown(container.dispose);
    container.listen(detailStateProvider(dramaId), (previous, next) {});
    notifier = container.read(detailStateProvider(dramaId).notifier);
  }

  final String dramaId;
  late final ProviderContainer container;
  late final DetailNotifier notifier;

  DetailState get state => container.read(detailStateProvider(dramaId));
}
