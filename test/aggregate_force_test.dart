import 'package:flutter_test/flutter_test.dart';
import 'package:weft/domain/models.dart';
import 'package:weft/repository/app_repository.dart';
import 'package:weft/state/aggregate_feed_notifier.dart';

/// A3/A4 回归锁：用户主动切源/切分类时，聚合请求必须 force，
/// 以跳过 Go 侧 stale-while-revalidate 的旧快照短路（否则"切了不换内容"）。
class _CaptureRepository extends AppRepository {
  bool? lastForce;
  int calls = 0;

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
    return AggregatePage(const []);
  }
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
    final notifier = AggregateFeedNotifier(repo);
    await load(notifier, force: true);
    expect(repo.calls, 1);
    expect(repo.lastForce, isTrue);
  });

  test('load(force:false) 首屏路径不发 force', () async {
    final repo = _CaptureRepository();
    final notifier = AggregateFeedNotifier(repo);
    await load(notifier, force: false);
    expect(repo.calls, 1);
    expect(repo.lastForce, isFalse);
  });
}
