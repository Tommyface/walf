import '../domain/models.dart';
import '../data/ranking_models.dart';

/// 目录、分类、榜单、推荐、聚合、快照。
///
/// 只读为主：唯一带副作用的是 [warmCatalogs]（预热）与 [flushCatalog]（落盘）。
abstract interface class CatalogGateway {
  Future<CatalogPage> catalog(
    String source, {
    int page = 1,
    String query = '',
    String category = '',
    bool force = false,
  });

  Future<CatalogPage> cached(String source, {String category = ''});

  Future<Map<String, CatalogPage>> cachedMany(List<String> sources);

  Future<void> flushCatalog();

  Future<List<CatalogCategory>> categories(
    String source, {
    bool force = false,
  });

  Future<void> warmCatalogs(List<String> sources);

  Future<void> cancelCatalog();

  /// 收回在途聚合读取（切分类/切 Tab 时用新代次覆盖旧结果）。
  Future<void> cancelAggregate();

  Future<Map<String, dynamic>> catalogSnapshotInfo();

  Future<bool> syncCatalogSnapshot(List<String> sources);

  Future<CatalogPage> recommendations(
    String genre, {
    bool more = false,
    bool force = false,
  });

  Future<void> cancelRecommendations();

  Future<List<RankingBoard>> rankingBoards();

  Future<RankingPage> rankings(
    String board, {
    int page = 1,
    bool force = false,
  });

  Future<AggregatePage> aggregateCatalog({
    List<String> sources = const [],
    int page = 1,
    String kind = '',
    String query = '',
    bool adultView = false,
    String groupId = '',
    bool refine = false,
    bool sourcesTagged = false,
  });

  Future<AggregatePage> aggregateCached({
    List<String> sources = const [],
    String kind = '',
    bool adultView = false,
    bool sourcesTagged = false,
  });

  Future<List<AggregatedDrama>> aggregateSources(
    AggregatedDrama item, {
    List<String> sources = const [],
    bool adultView = false,
  });

  Future<List<String>> suggestions(String query);

  Future<void> cancelSuggestions();

  Future<Drama?> supplementMetadata(Drama drama);
}
