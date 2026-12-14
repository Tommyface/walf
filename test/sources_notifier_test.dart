import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:weft/data/source_status.dart';
import 'package:weft/domain/models.dart';
import 'package:weft/repository/app_repository.dart';
import 'package:weft/state/app_providers.dart';
import 'package:weft/state/sources_notifier.dart';

class _Repo implements AppRepository {
  _Repo({this.statuses = const {}, this.failure});

  final Map<String, SourceStatus> statuses;
  final Object? failure;
  int startCalls = 0;
  Completer<void>? gate;

  @override
  Future<Map<String, SourceStatus>> sourceStatuses(List<String> ids) async {
    if (gate != null) await gate!.future;
    if (failure != null) throw failure!;
    return statuses;
  }

  @override
  Future<SourceStatus> startSourceJob(
    String source,
    String operation, {
    Drama? drama,
  }) async {
    startCalls++;
    return SourceStatus.fromJson({'source': source});
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Harness {
  _Harness(_Repo repo) {
    container = ProviderContainer(
      overrides: [repositoryProvider.overrideWithValue(repo)],
    );
    addTearDown(container.dispose);
    container.listen(sourcesProvider(key), (previous, next) {});
  }

  static const key = 'sources';
  late final ProviderContainer container;

  SourcesNotifier get notifier =>
      container.read(sourcesProvider(key).notifier);
  SourcesState get state => container.read(sourcesProvider(key));
}

void main() {
  final site = SourceSite('hongguo', '红果', '红果短剧');
  final status = SourceStatus.fromJson({'source': 'hongguo', 'count': 42});

  group('SourcesNotifier', () {
    test('refresh 写入状态并清掉对应错误', () async {
      final h = _Harness(_Repo(statuses: {'hongguo': status}));
      await h.notifier.refresh([site], epoch: 1, currentEpoch: () => 1);
      expect(h.state.statuses['hongguo']?.count, 42);
      expect(h.state.errors, isEmpty);
    });

    test('refresh 失败写 errors，不炸 UI', () async {
      final h = _Harness(_Repo(failure: StateError('超时')));
      await h.notifier.refresh([site], epoch: 1, currentEpoch: () => 1);
      expect(h.state.errors['hongguo'], contains('超时'));
    });

    test('用户切换后旧 refresh 结果丢弃', () async {
      final h = _Harness(_Repo(statuses: {'hongguo': status}));
      await h.notifier.refresh([site], epoch: 1, currentEpoch: () => 2);
      expect(h.state.statuses, isEmpty);
      expect(h.state.errors, isEmpty);
    });

    test('run 期间进 pending，结束移出', () async {
      final repo = _Repo();
      final h = _Harness(repo);
      final ok = await h.notifier.run(
        site, 'update',
        epoch: 1,
        currentEpoch: () => 1,
      );
      expect(ok, isTrue);
      expect(repo.startCalls, 1);
      expect(h.state.pending, isEmpty);
      expect(h.state.revisions['hongguo'], 1);
    });

    test('检测操作展开健康面板', () async {
      final h = _Harness(_Repo());
      await h.notifier.run(site, 'check', epoch: 1, currentEpoch: () => 1);
      expect(h.state.expandedHealth, contains('hongguo'));
      h.notifier.toggleHealth('hongguo');
      expect(h.state.expandedHealth, isEmpty);
    });

    test('刷新未完成时页面退出：结果丢弃且不抛异常', () async {
      final repo = _Repo(statuses: {'hongguo': status})
        ..gate = Completer<void>();
      final h = _Harness(repo);
      final pending = h.notifier.refresh(
        [site],
        epoch: 1,
        currentEpoch: () => 1,
      );
      h.container.dispose();
      repo.gate!.complete();
      await pending;
    });
  });
}
