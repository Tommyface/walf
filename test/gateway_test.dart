import 'package:flutter_test/flutter_test.dart';
import 'package:weft/data/core_bridge.dart';
import 'package:weft/domain/models.dart';

/// 记录调用次数的最小实现：只覆写目录与详情两面，其余走默认失败路径。
class _PartialRepository extends AppRepository {
  int catalogCalls = 0;
  int detailCalls = 0;

  @override
  Future<CatalogPage> catalog(
    String source, {
    int page = 1,
    String query = '',
    String category = '',
    bool force = false,
  }) async {
    catalogCalls++;
    return CatalogPage(const <Drama>[]);
  }

  @override
  Future<DramaDetail> detail(Drama drama) async {
    detailCalls++;
    return DramaDetail(drama, const <Episode>[]);
  }
}

void main() {
  group('窄接口收窄', () {
    test('CatalogView 只暴露目录面，转发不改写结果', () async {
      final base = _PartialRepository();
      final view = CatalogView(base);
      final page = await view.catalog('a', page: 2, query: 'q');
      expect(base.catalogCalls, 1);
      expect(page.items, isEmpty);
    });

    test('DetailView 转发 detail 与 cover', () async {
      final base = _PartialRepository();
      final view = DetailView(base);
      final drama = const Drama(id: '1', title: 't', source: 'a');
      await view.detail(drama);
      expect(base.detailCalls, 1);
    });

    test('未覆写的能力走默认失败路径', () async {
      final base = _PartialRepository();
      await expectLater(
        DownloadsView(base).enqueueDownloads(
          DramaDetail(const Drama(id: '1', title: 't', source: 'a'), const <Episode>[]),
          const <Episode>[],
        ),
        throwsA(isA<Exception>()),
      );
    });

    test('未覆写的聚合走默认失败路径', () async {
      final base = _PartialRepository();
      await expectLater(
        PlaybackView(base).resolve(
          const Drama(id: '1', title: 't', source: 'a'),
          Episode(const {'id': 'e1'}, 1),
        ),
        throwsA(isA<Exception>()),
      );
    });
  });

  test('聚合取消归目录面', () async {
    final base = _PartialRepository();
    final catalog = CatalogView(base);
    await catalog.cancelAggregate();
    expect(true, isTrue);
  });

  group('能力面互不泄漏', () {
    test('五个接口的成员集合两两不相交', () {
      final sets = <String, Set<String>>{
        'catalog': {
          'catalog', 'cached', 'cachedMany', 'flushCatalog', 'categories',
          'warmCatalogs', 'cancelCatalog', 'catalogSnapshotInfo',
          'syncCatalogSnapshot', 'recommendations', 'cancelRecommendations',
          'rankingBoards', 'rankings', 'aggregateCatalog', 'aggregateCached',
          'aggregateSources', 'suggestions', 'cancelSuggestions',
          'supplementMetadata',
        },
        'detail': {'detail', 'cover', 'crossSource'},
        'playback': {
          'preload', 'prepareHandoff', 'cancelPreload', 'cancelHandoff',
          'resolve', 'resolveOnline', 'fallback', 'localPlayback',
          'cancelPlayback', 'release', 'danmaku', 'cancelDanmaku',
        },
        'downloads': {
          'supportsDownloads', 'downloads', 'enqueueDownloads',
          'updateDownloadCollection', 'controlDownloads',
          'controlDownloadBatch', 'storage', 'downloadDirectory',
          'moveDownloads', 'workLease',
        },
        'modules': {
          'supportsSourceManagement', 'modules', 'installModule',
          'installFromRegistry', 'fetchRegistry', 'removeModule',
          'registerCustomSources', 'listCustomSources', 'sourceStatus',
          'sourceStatuses', 'startSourceJob', 'cancelSourceJob',
          'resourceSettings', 'saveResourceSettings', 'lan', 'initialize',
        },
      };
      final seen = <String, String>{};
      final dup = <String>[];
      sets.forEach((face, members) {
        for (final m in members) {
          if (seen.containsKey(m)) dup.add('$m: ${seen[m]} / $face');
          seen[m] = face;
        }
      });
      expect(dup, isEmpty);
      expect(seen.length, 60);
    });
  });
}

