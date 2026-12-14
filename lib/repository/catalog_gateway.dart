import '../domain/models.dart';
import '../data/ranking_models.dart';

/// 目录浏览：单源目录、缓存、分类、预热与取消。
///
/// 从原 `CatalogGateway` 拆出：目录浏览是最高频的读路径，
/// 只需要这一面的调用方（如目录列表、分类条）不必拿到榜单/聚合/搜索能力。
abstract interface class CatalogBrowseGateway {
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
}

/// 榜单与推荐：两块都是「站点编排好的内容位」，与目录浏览无关。
abstract interface class CatalogRankingGateway {
  Future<List<RankingBoard>> rankingBoards();

  Future<RankingPage> rankings(
    String board, {
    int page = 1,
    bool force = false,
  });

  Future<CatalogPage> recommendations(
    String genre, {
    bool more = false,
    bool force = false,
  });

  Future<void> cancelRecommendations();
}

/// 跨源聚合：聚合首页的专属能力，含在途读取的取消。
abstract interface class CatalogAggregateGateway {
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

  /// 收回在途聚合读取（切分类/切 Tab 时用新代次覆盖旧结果）。
  Future<void> cancelAggregate();
}

/// 搜索与元数据补全：输入联想与详情页补全，与目录读取链路无关。
abstract interface class CatalogSearchGateway {
  Future<List<String>> suggestions(String query);

  Future<void> cancelSuggestions();

  Future<Drama?> supplementMetadata(Drama drama);
}

/// 剧库快照同步：冷启动与「更新剧库」用，低频但带副作用。
abstract interface class CatalogSnapshotGateway {
  Future<Map<String, dynamic>> catalogSnapshotInfo();

  Future<bool> syncCatalogSnapshot(List<String> sources);
}

/// 目录、分类、榜单、推荐、聚合、快照。
///
/// 保留为四个窄接口的组合，兼容既有调用方与测试夹具；
/// 新代码请按需声明 [CatalogBrowseGateway] / [CatalogRankingGateway] /
/// [CatalogAggregateGateway] / [CatalogSearchGateway] / [CatalogSnapshotGateway]，
/// 「谁能做什么」写在类型上。
///
/// 只读为主：唯一带副作用的是 `warmCatalogs`（预热）与 `flushCatalog`（落盘）。
abstract interface class CatalogGateway
    implements
        CatalogBrowseGateway,
        CatalogRankingGateway,
        CatalogAggregateGateway,
        CatalogSearchGateway,
        CatalogSnapshotGateway {}
