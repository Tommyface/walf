import '../data/danmaku_models.dart';
import '../data/download_collections.dart';
import '../domain/models.dart';
import '../data/ranking_models.dart';
import '../data/resource_settings.dart';
import '../data/source_module.dart';
import '../data/module_update.dart';
import '../data/source_status.dart';
import 'app_repository.dart';

/// 把聚合仓库收窄成单一能力面。
///
/// 用途：调用方只声明它真正需要的接口，编译器替你把关。
/// 例如详情页只需要 `DetailGateway`，就不该能调到 `downloads`。
/// 五个视图都只是转发，不缓存、不改写、不吞异常。

class CatalogView implements CatalogGateway {
  const CatalogView(this._base);
  final CatalogGateway _base;

  @override
  Future<CatalogPage> catalog(
    String source, {
    int page = 1,
    String query = '',
    String category = '',
    bool force = false,
  }) => _base.catalog(
    source,
    page: page,
    query: query,
    category: category,
    force: force,
  );

  @override
  Future<CatalogPage> cached(String source, {String category = ''}) =>
      _base.cached(source, category: category);

  @override
  Future<Map<String, CatalogPage>> cachedMany(List<String> sources) =>
      _base.cachedMany(sources);

  @override
  Future<void> flushCatalog() => _base.flushCatalog();

  @override
  Future<List<CatalogCategory>> categories(
    String source, {
    bool force = false,
  }) => _base.categories(source, force: force);

  @override
  Future<void> warmCatalogs(List<String> sources) => _base.warmCatalogs(sources);

  @override
  Future<void> cancelCatalog() => _base.cancelCatalog();

  @override
  Future<void> cancelAggregate() => _base.cancelAggregate();

  @override
  Future<Map<String, dynamic>> catalogSnapshotInfo() =>
      _base.catalogSnapshotInfo();

  @override
  Future<bool> syncCatalogSnapshot(List<String> sources) =>
      _base.syncCatalogSnapshot(sources);

  @override
  Future<CatalogPage> recommendations(
    String genre, {
    bool more = false,
    bool force = false,
  }) => _base.recommendations(genre, more: more, force: force);

  @override
  Future<void> cancelRecommendations() => _base.cancelRecommendations();

  @override
  Future<List<RankingBoard>> rankingBoards() => _base.rankingBoards();

  @override
  Future<RankingPage> rankings(
    String board, {
    int page = 1,
    bool force = false,
  }) => _base.rankings(board, page: page, force: force);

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
  }) => _base.aggregateCatalog(
    sources: sources,
    page: page,
    kind: kind,
    category: category,
    query: query,
    adultView: adultView,
    groupId: groupId,
    refine: refine,
    sourcesTagged: sourcesTagged,
    force: force,
  );

  @override
  Future<AggregatePage> aggregateCached({
    List<String> sources = const [],
    String kind = '',
    bool adultView = false,
    bool sourcesTagged = false,
  }) => _base.aggregateCached(
    sources: sources,
    kind: kind,
    adultView: adultView,
    sourcesTagged: sourcesTagged,
  );

  @override
  Future<List<AggregatedDrama>> aggregateSources(
    AggregatedDrama item, {
    List<String> sources = const [],
    bool adultView = false,
  }) => _base.aggregateSources(
    item,
    sources: sources,
    adultView: adultView,
  );

  @override
  Future<List<String>> suggestions(String query) => _base.suggestions(query);

  @override
  Future<void> cancelSuggestions() => _base.cancelSuggestions();

  @override
  Future<Drama?> supplementMetadata(Drama drama) =>
      _base.supplementMetadata(drama);
}

class DetailView implements DetailGateway {
  const DetailView(this._base);
  final DetailGateway _base;

  @override
  Future<DramaDetail> detail(Drama drama) => _base.detail(drama);

  @override
  Future<String> cover(Drama drama, {bool force = false}) =>
      _base.cover(drama, force: force);

  @override
  Future<Map<String, dynamic>> crossSource(
    Drama drama, {
    bool cachedOnly = false,
    bool earlyReturn = false,
    String groupId = '',
  }) => _base.crossSource(
    drama,
    cachedOnly: cachedOnly,
    earlyReturn: earlyReturn,
    groupId: groupId,
  );
}

class PlaybackView implements PlaybackGateway {
  const PlaybackView(this._base);
  final PlaybackGateway _base;

  @override
  Future<PlaybackPlan?> preload(
    Drama drama,
    Episode episode, {
    int quality = 0,
    bool online = false,
  }) => _base.preload(drama, episode, quality: quality, online: online);

  @override
  Future<PlaybackPlan?> prepareHandoff(
    Drama drama,
    Episode episode, {
    int quality = 0,
  }) => _base.prepareHandoff(drama, episode, quality: quality);

  @override
  Future<void> cancelPreload() => _base.cancelPreload();

  @override
  Future<void> cancelHandoff() => _base.cancelHandoff();

  @override
  Future<PlaybackPlan> resolve(
    Drama drama,
    Episode episode, {
    int quality = 0,
  }) => _base.resolve(drama, episode, quality: quality);

  @override
  Future<PlaybackPlan> resolveOnline(
    Drama drama,
    Episode episode, {
    int quality = 0,
  }) => _base.resolveOnline(drama, episode, quality: quality);

  @override
  Future<PlaybackPlan> fallback(PlaybackPlan current) => _base.fallback(current);

  @override
  Future<PlaybackPlan?> localPlayback(Drama drama, Episode episode) =>
      _base.localPlayback(drama, episode);

  @override
  Future<void> cancelPlayback() => _base.cancelPlayback();

  @override
  Future<void> release(String session) => _base.release(session);

  @override
  Future<DanmakuPage> danmaku(
    PlaybackPlan plan, {
    required int startMs,
    required int durationMs,
  }) => _base.danmaku(plan, startMs: startMs, durationMs: durationMs);

  @override
  Future<void> cancelDanmaku() => _base.cancelDanmaku();
}

class DownloadsView implements DownloadsGateway {
  const DownloadsView(this._base);
  final DownloadsGateway _base;

  @override
  bool get supportsDownloads => _base.supportsDownloads;

  @override
  Future<List<DownloadJob>> downloads() => _base.downloads();

  @override
  Future<int> enqueueDownloads(
    DramaDetail detail,
    List<Episode> episodes, {
    int quality = 0,
  }) => _base.enqueueDownloads(detail, episodes, quality: quality);

  @override
  Future<int> updateDownloadCollection(
    DramaDetail detail,
    List<Episode> episodes, {
    int quality = 0,
  }) => _base.updateDownloadCollection(detail, episodes, quality: quality);

  @override
  Future<void> controlDownloads(String command, {String id = ''}) =>
      _base.controlDownloads(command, id: id);

  @override
  Future<DownloadBatchResult> controlDownloadBatch(
    String command,
    List<String> ids, {
    Map<String, String> expectedVersions = const {},
  }) => _base.controlDownloadBatch(
    command,
    ids,
    expectedVersions: expectedVersions,
  );

  @override
  Future<Map<String, dynamic>> storage() => _base.storage();

  @override
  Future<String> downloadDirectory() => _base.downloadDirectory();

  @override
  Future<void> moveDownloads(String directory) => _base.moveDownloads(directory);

  @override
  Future<int> workLease(String id, String command) =>
      _base.workLease(id, command);
}

class ModulesView implements ModulesGateway {
  const ModulesView(this._base);
  final ModulesGateway _base;

  @override
  bool get supportsSourceManagement => _base.supportsSourceManagement;

  @override
  Future<List<SourceModule>> modules() => _base.modules();

  @override
  Future<String> rawModuleList() => _base.rawModuleList();

  @override
  Future<SourceModule> installModule(String path) => _base.installModule(path);

  @override
  Future<SourceModule> installFromRegistry(
    String url,
    String moduleId, {
    bool includeAdult = false,
  }) => _base.installFromRegistry(url, moduleId, includeAdult: includeAdult);

  @override
  Future<RegistryFetch> fetchRegistry(String url) => _base.fetchRegistry(url);

  @override
  Future<void> removeModule(String id) => _base.removeModule(id);

  @override
  Future<ModuleUpdateCheck> checkModuleUpdates() => _base.checkModuleUpdates();

  @override
  Future<SourceModule> applyModuleUpdate(ModuleUpdate update) =>
      _base.applyModuleUpdate(update);

  @override
  Future<int> registerCustomSources(List<Map<String, dynamic>> sources) =>
      _base.registerCustomSources(sources);

  @override
  Future<List<Map<String, dynamic>>> listCustomSources() =>
      _base.listCustomSources();

  @override
  Future<SourceStatus> sourceStatus(String source) =>
      _base.sourceStatus(source);

  @override
  Future<Map<String, SourceStatus>> sourceStatuses(List<String> sources) =>
      _base.sourceStatuses(sources);

  @override
  Future<SourceStatus> startSourceJob(
    String source,
    String operation, {
    Drama? drama,
  }) => _base.startSourceJob(source, operation, drama: drama);

  @override
  Future<SourceStatus> cancelSourceJob(String source) =>
      _base.cancelSourceJob(source);

  @override
  Future<ResourceSettings> resourceSettings() => _base.resourceSettings();

  @override
  Future<ResourceSettings> saveResourceSettings(ResourceSettings settings) =>
      _base.saveResourceSettings(settings);

  @override
  Future<Map<String, dynamic>> lan(
    String command,
    Map<String, dynamic> payload,
  ) => _base.lan(command, payload);

  @override
  Future<void> initialize() => _base.initialize();
}
