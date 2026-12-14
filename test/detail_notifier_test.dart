import 'package:flutter_test/flutter_test.dart';
import 'package:weft/data/bridge_errors.dart';
import 'package:weft/domain/models.dart';
import 'package:weft/data/catalog_updates.dart';
import 'package:weft/repository/app_repository.dart';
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
      final n = DetailNotifier(repo);
      final result = await n.load(
        drama,
        watched: null,
        profileEpoch: 1,
        currentEpoch: () => 1,
        pageSize: 30,
      );
      expect(result, isNotNull);
      expect(n.state.loading, isFalse);
      expect(n.state.episodes.length, 60);
      expect(n.state.episodePage, 0);
    });

    test('有观看进度时落到对应页', () async {
      final repo = _Repo(detailResult: DramaDetail(drama, episodes));
      final n = DetailNotifier(repo);
      await n.load(
        drama,
        watched: watch(45),
        profileEpoch: 1,
        currentEpoch: () => 1,
        pageSize: 30,
      );
      expect(n.state.episodePage, 1);
    });

    test('用户切换后结果丢弃', () async {
      final repo = _Repo(detailResult: DramaDetail(drama, episodes));
      final n = DetailNotifier(repo);
      final result = await n.load(
        drama,
        watched: null,
        profileEpoch: 1,
        currentEpoch: () => 2,
        pageSize: 30,
      );
      expect(result, isNull);
      expect(n.state.loading, isTrue, reason: '应停留在初始 loading 态');
    });

    test('失败写 error 并发布重试封面', () async {
      final repo = _Repo(failure: AppFailure('详情解析失败', code: 'parse_failed'));
      final n = DetailNotifier(repo);
      final result = await n.load(
        drama,
        watched: null,
        profileEpoch: 1,
        currentEpoch: () => 1,
        pageSize: 30,
      );
      expect(result, isNull);
      expect(n.state.error, contains('详情解析失败'));
      expect(n.state.loading, isFalse);
      expect(repo.updates.count, 1);
    });

    test('replaceDrama 保留分集并广播', () async {
      final repo = _Repo(detailResult: DramaDetail(drama, episodes));
      final n = DetailNotifier(repo);
      await n.load(
        drama,
        watched: null,
        profileEpoch: 1,
        currentEpoch: () => 1,
        pageSize: 30,
      );
      n.replaceDrama(Drama(id: drama.id, source: drama.source, title: '改过的标题'));
      expect(n.state.detail?.drama.title, '改过的标题');
      expect(n.state.episodes.length, 60);
      expect(repo.updates.count, 1);
    });

    test('setEpisodePage 相同值不触发更新', () async {
      final repo = _Repo(detailResult: DramaDetail(drama, episodes));
      final n = DetailNotifier(repo);
      await n.load(
        drama,
        watched: null,
        profileEpoch: 1,
        currentEpoch: () => 1,
        pageSize: 30,
      );
      var notified = 0;
      n.addListener((_) => notified++);
      notified = 0; // Riverpod 2.6 addListener 立即回放一次初始态，清零后只统计动作通知
      n.setEpisodePage(0);
      expect(notified, 0);
      n.setEpisodePage(2);
      expect(notified, 1);
      expect(n.state.episodePage, 2);
    });
  });
}
