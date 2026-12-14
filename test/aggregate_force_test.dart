import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:weft/domain/models.dart';
import 'package:weft/repository/app_repository.dart';
import 'package:weft/state/aggregate_feed_notifier.dart';
import 'package:weft/state/app_providers.dart';

/// A3/A4 回归锁：用户主动切源/切分类时，聚合请求必须 force，
/// 以跳过 Go 侧 stale-while-revalidate 的旧快照短路（否则"切了不换内容"）。
class _CaptureRepository extends AppRepository {
  bool? lastForce;
  int calls = 0;
  Completer<void>? gate;

  @override
  Future<AggregatePage> aggregateCatalog({
    List<String> sources = const [],
    int page = 1,
    String kind = '',
    String category = '',
    String query = '',
    bool adultView = false,
    String groupId = '',
    bool refine = false,
    bool sourcesTagged = false,
    bool force = false,
  }) async {
    calls++;
    lastForce = force;
    if (gate != null) await gate!.future;
    return AggregatePage(const []);
  }
}

class _Harness {
  _Harness(_CaptureRepository repo) {
    container = ProviderContainer(
      overrides: [catalogProvider.overrideWithValue(repo)],
    );
    addTearDown(container.dispose);
    container.listen(aggregateFeedProvider('sources'), (previous, next) {});
    notifier = container.read(aggregateFeedProvider('sources').notifier);
  }

  late final ProviderContainer container;
  late final AggregateFeedNotifier notifier;
}

void main() {
  Future<void> load(AggregateFeedNotifier notifier, {required bool force}) =>
      notifier.load(
        sources: const ['hongguo'],
        kind: ContentKind.all,
        category: '',
        query: '',
        adultView: false,
        warningText: (_) => '',
        force: force,
      );

  test('load(force:true) 把 force 透传给聚合网关', () async {
    final repo = _CaptureRepository();
    final h = _Harness(repo);
    await load(h.notifier, force: true);
    expect(repo.calls, 1);
    expect(repo.lastForce, isTrue);
  });

  test('load(force:false) 首屏路径不发 force', () async {
    final repo = _CaptureRepository();
    final h = _Harness(repo);
    await load(h.notifier, force: false);
    expect(repo.calls, 1);
    expect(repo.lastForce, isFalse);
  });

  test('请求未完成时页面退出：结果丢弃且不抛异常', () async {
    final repo = _CaptureRepository()..gate = Completer<void>();
    final h = _Harness(repo);
    final pending = load(h.notifier, force: false);
    h.container.dispose();
    repo.gate!.complete();
    await pending;
  });
}
