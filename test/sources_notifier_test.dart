import 'package:flutter_test/flutter_test.dart';
import 'package:weft/data/source_status.dart';
import 'package:weft/domain/models.dart';
import 'package:weft/repository/app_repository.dart';
import 'package:weft/state/sources_notifier.dart';

class _Repo implements AppRepository {
  _Repo({this.statuses = const {}, this.failure});

  final Map<String, SourceStatus> statuses;
  final Object? failure;
  int startCalls = 0;

  @override
  Future<Map<String, SourceStatus>> sourceStatuses(List<String> ids) async {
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

void main() {
  final site = SourceSite('hongguo', '红果', '红果短剧');
  final status = SourceStatus.fromJson({'source': 'hongguo', 'count': 42});

  group('SourcesNotifier', () {
    test('refresh 写入状态并清掉对应错误', () async {
      final n = SourcesNotifier(_Repo(statuses: {'hongguo': status}));
      await n.refresh([site], epoch: 1, currentEpoch: () => 1);
      expect(n.state.statuses['hongguo']?.count, 42);
      expect(n.state.errors, isEmpty);
    });

    test('refresh 失败写 errors，不炸 UI', () async {
      final n = SourcesNotifier(_Repo(failure: StateError('超时')));
      await n.refresh([site], epoch: 1, currentEpoch: () => 1);
      expect(n.state.errors['hongguo'], contains('超时'));
    });

    test('用户切换后旧 refresh 结果丢弃', () async {
      final n = SourcesNotifier(_Repo(statuses: {'hongguo': status}));
      await n.refresh([site], epoch: 1, currentEpoch: () => 2);
      expect(n.state.statuses, isEmpty);
      expect(n.state.errors, isEmpty);
    });

    test('run 期间进 pending，结束移出', () async {
      final repo = _Repo();
      final n = SourcesNotifier(repo);
      final ok = await n.run(
        site, 'update',
        epoch: 1,
        currentEpoch: () => 1,
      );
      expect(ok, isTrue);
      expect(repo.startCalls, 1);
      expect(n.state.pending, isEmpty);
      expect(n.state.revisions['hongguo'], 1);
    });

    test('检测操作展开健康面板', () async {
      final n = SourcesNotifier(_Repo());
      await n.run(site, 'check', epoch: 1, currentEpoch: () => 1);
      expect(n.state.expandedHealth, contains('hongguo'));
      n.toggleHealth('hongguo');
      expect(n.state.expandedHealth, isEmpty);
    });
  });
}
