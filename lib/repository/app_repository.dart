import '../data/bridge_errors.dart';
import '../data/catalog_updates.dart';
import '../data/danmaku_models.dart';
import '../data/download_collections.dart';
import '../domain/models.dart';
import '../data/ranking_models.dart';
import '../data/resource_settings.dart';
import '../data/source_module.dart';
import '../data/module_update.dart';
import '../data/source_status.dart';

import 'catalog_gateway.dart';
import 'detail_gateway.dart';
import 'downloads_gateway.dart';
import 'modules_gateway.dart';
import 'playback_gateway.dart';

export 'catalog_gateway.dart';
export 'detail_gateway.dart';
export 'downloads_gateway.dart';
export 'modules_gateway.dart';
export 'playback_gateway.dart';

/// 五个窄接口的聚合 + 默认实现。
///
/// 默认实现全部走「当前环境不支持」的失败路径：离线仓库（本地文件、设备夹具）
/// 只覆写真正用得上的那几面，不必实现 60 个方法。
/// 需要能力隔离时把参数声明成对应的窄接口（如 [CatalogGateway]），
/// 调用方就拿不到另一面——「谁能做什么」写在类型上。
abstract class AppRepository
    implements
        CatalogGateway,
        DetailGateway,
        PlaybackGateway,
        DownloadsGateway,
        ModulesGateway {
  Future<Map<String, dynamic>> lan(
    String command,
    Map<String, dynamic> payload,
  ) async => throw AppFailure('当前环境不支持设备互联', severity: FailureSeverity.blocking);
  Future<PlaybackPlan?> prepareHandoff(
    Drama drama,
    Episode episode, {
    int quality = 0,
  }) => preload(drama, episode, quality: quality);
  Future<void> cancelHandoff() async {}
  Future<ResourceSettings> resourceSettings() async => const ResourceSettings();
  Future<ResourceSettings> saveResourceSettings(
    ResourceSettings settings,
  ) async => throw AppFailure('当前环境不支持资源设置', severity: FailureSeverity.blocking);
  final catalogUpdates = CatalogUpdates();
  Future<void> cancelPreload() async {}
  Future<PlaybackPlan?> preload(
    Drama drama,
    Episode episode, {
    int quality = 0,
    bool online = false,
  }) async => null;
  Future<void> cancelDanmaku() async {}
  Future<DanmakuPage> danmaku(
    PlaybackPlan plan, {
    required int startMs,
    required int durationMs,
  }) async => throw AppFailure('当前环境不支持弹幕', severity: FailureSeverity.blocking);
  Future<void> cancelCatalog() async {}

  /// 清掉某一站源的详情缓存（内存 + 磁盘）。没有缓存的实现返回 0。
  Future<int> clearDetailCache(String source) async => 0;

  /// 清空全部详情缓存（多站源同步之后 / 设置页手动清）。
  ///
  /// 返回被清掉的条数，界面用它给一句准确的反馈。
  Future<int> clearDetailCacheAll() async => 0;

  Future<void> cancelAggregate() async {}
  Future<void> warmCatalogs(List<String> sources) async {}
  Future<void> cancelSuggestions() async {}
  Future<void> cancelRecommendations() async {}
  Future<Drama?> supplementMetadata(Drama drama) async => null;
  Future<CatalogPage> recommendations(
    String genre, {
    bool more = false,
    bool force = false,
  }) async => throw AppFailure('当前环境不支持红果推荐', severity: FailureSeverity.blocking);
  Future<List<RankingBoard>> rankingBoards() async => const [];
  Future<RankingPage> rankings(
    String board, {
    int page = 1,
    bool force = false,
  }) async => throw AppFailure('当前环境不支持榜单', severity: FailureSeverity.blocking);
  Future<List<CatalogCategory>> categories(
    String source, {
    bool force = false,
  }) async => const [CatalogCategory.all];
  bool get supportsSourceManagement => false;

  /// 运行时注入自定义站源配置（全量替换）。返回生效的源数量。
  Future<int> registerCustomSources(List<Map<String, dynamic>> sources) async => 0;
  /// 读取当前已注入的自定义站源配置。
  Future<List<Map<String, dynamic>>> listCustomSources() async => const [];

  Future<SourceStatus> sourceStatus(String source) async =>
      SourceStatus.fromJson({'source': source});
  /// 一次取全部站源状态，替代 N 次串行 IPC。
  Future<Map<String, SourceStatus>> sourceStatuses(List<String> sources) async =>
      const <String, SourceStatus>{};
  Future<SourceStatus> startSourceJob(
    String source,
    String operation, {
    Drama? drama,
  }) async => throw AppFailure('当前环境不支持站源管理', severity: FailureSeverity.blocking);
  Future<SourceStatus> cancelSourceJob(String source) async =>
      throw AppFailure('当前环境不支持站源管理', severity: FailureSeverity.blocking);
  Future<List<String>> suggestions(String query) async => const [];
  Future<Map<String, dynamic>> storage() async => {};
  Future<String> downloadDirectory() async =>
      (await storage())['directory'] as String? ?? '';
  Future<void> moveDownloads(String directory) async =>
      throw AppFailure('当前环境不支持迁移', severity: FailureSeverity.blocking);
  Future<int> workLease(String id, String command) async => 0;
  bool get supportsDownloads => false;
  Future<List<DownloadJob>> downloads() async => [];
  Future<int> enqueueDownloads(
    DramaDetail detail,
    List<Episode> episodes, {
    int quality = 0,
  }) async => throw AppFailure('当前环境不支持下载', severity: FailureSeverity.blocking);
  Future<void> controlDownloads(String command, {String id = ''}) async {}
  Future<DownloadBatchResult> controlDownloadBatch(
    String command,
    List<String> ids, {
    Map<String, String> expectedVersions = const {},
  }) async {
    if (expectedVersions.isNotEmpty) throw AppFailure('当前环境不支持校验后清理原分集', severity: FailureSeverity.blocking);
    final completed = <String>[], failures = <String, String>{};
    for (final id in ids.toSet()) {
      try {
        await controlDownloads(command, id: id);
        completed.add(id);
      } catch (error) {
        failures[id] = error.toString();
      }
    }
    return DownloadBatchResult(completed: completed, failures: failures);
  }

  Future<int> updateDownloadCollection(
    DramaDetail detail,
    List<Episode> episodes, {
    int quality = 0,
  }) => enqueueDownloads(detail, episodes, quality: quality);
  Future<PlaybackPlan?> localPlayback(Drama drama, Episode episode) async =>
      null;
  Future<PlaybackPlan> resolveOnline(
    Drama drama,
    Episode episode, {
    int quality = 0,
  }) => resolve(drama, episode, quality: quality);
  Future<void> initialize() async {}
  Future<CatalogPage> catalog(
    String source, {
    int page = 1,
    String query = '',
    String category = '',
    bool force = false,
  }) async => throw AppFailure(
    '当前环境不支持目录浏览',
    severity: FailureSeverity.blocking,
  );
  Future<CatalogPage> cached(String source, {String category = ''}) async =>
      CatalogPage(const <Drama>[]);
  /// 让 Go 侧立刻把防抖窗口里的剧库写到磁盘。
  Future<void> flushCatalog() async {}
  /// 一次取多个站源的目录缓存，供首屏单 IPC 读取。
  Future<Map<String, CatalogPage>> cachedMany(List<String> sources) async =>
      const <String, CatalogPage>{};
  Future<String> cover(Drama drama, {bool force = false}) async =>
      throw AppFailure('当前环境不支持海报', severity: FailureSeverity.blocking);
  Future<DramaDetail> detail(Drama drama) async =>
      throw AppFailure('当前环境不支持详情', severity: FailureSeverity.blocking);
  Future<Map<String, dynamic>> crossSource(
    Drama drama, {
    bool cachedOnly = false,
    bool earlyReturn = false,
    String groupId = '',
  }) async => throw AppFailure('当前环境不支持同名换源', severity: FailureSeverity.blocking);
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
  }) async => throw AppFailure('当前环境不支持站源整合', severity: FailureSeverity.blocking);
  Future<AggregatePage> aggregateCached({
    List<String> sources = const [],
    String kind = '',
    bool adultView = false,
    bool sourcesTagged = false,
  }) async => throw AppFailure('当前环境不支持站源整合', severity: FailureSeverity.blocking);
  Future<List<AggregatedDrama>> aggregateSources(
    AggregatedDrama item, {
    List<String> sources = const [],
    bool adultView = false,
  }) async => throw AppFailure('当前环境不支持站源整合', severity: FailureSeverity.blocking);
  /// 远程剧集快照：只读远端索引，不下载站源文件。
  Future<Map<String, dynamic>> catalogSnapshotInfo() async =>
      throw AppFailure('当前环境不支持剧集快照', severity: FailureSeverity.blocking);
  /// 诊断快照：每源耗时/成功率、缓存命中率、VM 峰值、熔断状态。
  /// 只读内存埋点，不联网、不写盘。
  Future<Map<String, dynamic>> diagnostics() async =>
      throw AppFailure('当前环境不支持诊断', severity: FailureSeverity.blocking);
  /// 清空埋点累计值，用于「复现一次再对比」。不动熔断状态。
  Future<void> resetDiagnostics() async =>
      throw AppFailure('当前环境不支持诊断', severity: FailureSeverity.blocking);
  /// 按启用站源同步快照到本机剧库缓存。
  Future<bool> syncCatalogSnapshot(List<String> sources) async =>
      throw AppFailure('当前环境不支持剧集快照', severity: FailureSeverity.blocking);
  Future<List<SourceModule>> modules() async => const [];
  Future<String> rawModuleList() async => 'unsupported';
  Future<SourceModule> installModule(String path) async =>
      throw AppFailure('当前环境不支持站源模块', severity: FailureSeverity.blocking);
  Future<SourceModule> installFromRegistry(
    String url,
    String moduleId, {
    bool includeAdult = false,
  }) async => throw AppFailure('当前环境不支持从清单安装', severity: FailureSeverity.blocking);
  Future<RegistryFetch> fetchRegistry(String url) async =>
      throw AppFailure('当前环境不支持读取清单', severity: FailureSeverity.blocking);
  Future<void> removeModule(String id) async =>
      throw AppFailure('当前环境不支持站源模块', severity: FailureSeverity.blocking);
  Future<ModuleUpdateCheck> checkModuleUpdates() async =>
      throw AppFailure('当前环境不支持模块云更新', severity: FailureSeverity.blocking);
  Future<SourceModule> applyModuleUpdate(ModuleUpdate update) async =>
      throw AppFailure('当前环境不支持模块云更新', severity: FailureSeverity.blocking);
  Future<PlaybackPlan> resolve(
    Drama drama,
    Episode episode, {
    int quality = 0,
  }) async => throw AppFailure('当前环境不支持在线播放', severity: FailureSeverity.blocking);
  Future<PlaybackPlan> fallback(PlaybackPlan current) async =>
      throw AppFailure('当前环境不支持换线', severity: FailureSeverity.blocking);
  Future<void> cancelPlayback() async {}
  Future<void> release(String session) async {}
}
