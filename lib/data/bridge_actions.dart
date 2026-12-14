/// 与 Go 侧 `native/bridge` 信封一一对应的动作名、权限分层与超时表。
///
/// 这里只放纯数据与纯函数：不碰 FFI、不碰 isolate、不碰用户状态。
/// 权限判定的「要不要拦」在这一层定，拦成什么文案由调用方决定。
library;

abstract final class BridgeAction {
  static const lan = 'lan';
  static const prepareHandoff = 'prepareHandoff';
  static const resourceSettings = 'resourceSettings';
  static const saveResourceSettings = 'saveResourceSettings';
  static const cancelRead = 'cancelRead';
  static const preload = 'preload';
  static const danmaku = 'danmaku';
  static const warmCatalogs = 'warmCatalogs';
  static const recommendations = 'recommendations';
  static const cachedRecommendations = 'cachedRecommendations';
  static const metadata = 'metadata';
  static const rankingBoards = 'rankingBoards';
  static const rankings = 'rankings';
  static const registerCustomSources = 'registerCustomSources';
  static const listCustomSources = 'listCustomSources';
  static const sourceStatus = 'sourceStatus';
  static const sourceStatuses = 'sourceStatuses';
  static const sourceJob = 'sourceJob';
  static const cancelSourceJob = 'cancelSourceJob';
  static const suggestions = 'suggestions';
  static const storage = 'storage';
  static const downloadDirectory = 'downloadDirectory';
  static const moveDownloads = 'moveDownloads';
  static const workLease = 'workLease';
  static const initialize = 'initialize';
  static const release = 'release';
  static const updateSystemProxy = 'updateSystemProxy';
  static const categories = 'categories';
  static const catalog = 'catalog';
  static const cached = 'cached';
  static const cachedMany = 'cachedMany';
  static const flushCatalog = 'flushCatalog';
  static const cover = 'cover';
  static const prepareCover = 'prepareCover';
  static const detail = 'detail';
  static const crossSource = 'crossSource';
  static const aggregate = 'aggregate';
  static const module = 'module';
  static const download = 'download';
  static const catalogCache = 'catalogCache';
  static const sourceBatch = 'sourceBatch';
  static const ranking = 'ranking';
  static const diagnostics = 'diagnostics';
  static const catalogSnapshotInfo = 'catalogSnapshotInfo';
  static const syncCatalogSnapshot = 'syncCatalogSnapshot';
  static const modules = 'modules';
  static const installModule = 'installModule';
  static const installFromRegistry = 'installFromRegistry';
  static const removeModule = 'removeModule';
  static const stream = 'stream';
  static const cancelPlayback = 'cancelPlayback';
  static const downloads = 'downloads';
  static const enqueueDownloads = 'enqueueDownloads';
  static const controlDownloads = 'controlDownloads';
  static const controlDownloadBatch = 'controlDownloadBatch';
  static const localPlayback = 'localPlayback';
}

/// 锁屏状态下也放行的动作：解锁、释放、取消、模块管理、系统代理同步。
const Set<String> unrestrictedActions = {
  BridgeAction.initialize,
  BridgeAction.release,
  BridgeAction.cancelPlayback,
  BridgeAction.cancelRead,
  BridgeAction.updateSystemProxy,
  BridgeAction.module,
  BridgeAction.download,
  BridgeAction.catalogCache,
  BridgeAction.modules,
  BridgeAction.installModule,
  BridgeAction.installFromRegistry,
  BridgeAction.removeModule,
};

/// 只读单个 `source` 字段的动作。
const Set<String> sourceScopedActions = {
  BridgeAction.catalog,
  BridgeAction.cached,
  BridgeAction.categories,
  BridgeAction.sourceStatus,
  BridgeAction.sourceJob,
  BridgeAction.cancelSourceJob,
};

/// 带 `drama` 字段、按剧集所属站源授权的动作。
const Set<String> dramaScopedActions = {
  BridgeAction.crossSource,
  BridgeAction.cover,
  BridgeAction.prepareCover,
  BridgeAction.detail,
  BridgeAction.metadata,
  BridgeAction.stream,
  BridgeAction.preload,
  BridgeAction.prepareHandoff,
  BridgeAction.enqueueDownloads,
  BridgeAction.localPlayback,
};

/// 需要「下载权限」的动作。
const Set<String> downloadScopedActions = {
  BridgeAction.downloads,
  BridgeAction.controlDownloads,
  BridgeAction.controlDownloadBatch,
  BridgeAction.storage,
  BridgeAction.downloadDirectory,
  BridgeAction.moveDownloads,
  BridgeAction.workLease,
};

/// 固定走管理 worker 池的动作，避免被慢源数据拉取堵住。
const Set<String> dedicatedActions = {
  BridgeAction.module,
  BridgeAction.download,
  BridgeAction.catalogCache,
  BridgeAction.modules,
  BridgeAction.installModule,
  BridgeAction.installFromRegistry,
  BridgeAction.removeModule,
};

/// 固定授权到红果（推荐、建议、弹幕只有红果有）。
const Set<String> hongguoActions = {
  BridgeAction.recommendations,
  BridgeAction.cachedRecommendations,
  BridgeAction.suggestions,
  BridgeAction.danmaku,
};

/// 超时会话的动作：超时要主动发 `cancelRead` 收回 Go 侧读取。
const Set<String> cancellableReadActions = {
  BridgeAction.catalog,
  BridgeAction.categories,
  BridgeAction.suggestions,
  BridgeAction.recommendations,
  BridgeAction.metadata,
  BridgeAction.danmaku,
  BridgeAction.preload,
  BridgeAction.prepareHandoff,
  BridgeAction.aggregate,
};

/// 单次请求的超时。慢动作单独给，其余统一 70 秒。
Duration timeoutFor(String action) {
  if (action == BridgeAction.moveDownloads) return const Duration(seconds: 620);
  if (action == BridgeAction.crossSource || action.startsWith(BridgeAction.aggregate)) {
    return const Duration(seconds: 240);
  }
  if (action == BridgeAction.danmaku) return const Duration(seconds: 15);
  if (action == BridgeAction.preload) return const Duration(seconds: 20);
  if (action == BridgeAction.modules) return const Duration(seconds: 20);
  if (action == BridgeAction.installModule || action == BridgeAction.removeModule) {
    return const Duration(seconds: 30);
  }
  if (action == BridgeAction.installFromRegistry) {
    return const Duration(seconds: 180);
  }
  return const Duration(seconds: 70);
}

/// 当前用户被锁时，这个动作是否仍可执行。
bool isUnrestricted(String action, {String? command}) {
  if (unrestrictedActions.contains(action)) return true;
  if (action == BridgeAction.workLease && command == 'end') return true;
  if (action == BridgeAction.lan) {
    return const {'stop', 'respond', 'cancel', 'disconnect'}.contains(command);
  }
  return false;
}

/// 组装发给 Go 侧的信封。`session` 形如 `<owner>:<scope>`。
Map<String, dynamic> envelope(
  String action, {
  Map<String, dynamic> fields = const {},
  String? session,
  int? sequence,
}) => {
  'action': action,
  ...fields,
  if (session != null) 'session': session,
  if (sequence != null) 'sequence': sequence,
};

/// 每个动作的信封参数构造。键名与 Go 侧 `native/bridge` 的解析一一对应，
/// 改键名等于改协议，必须两边一起改。
abstract final class BridgePayload {
  static Map<String, dynamic> lan(String command, Map<String, dynamic> payload) =>
      {'action': BridgeAction.lan, 'command': command, 'lan': payload};

  static Map<String, dynamic> resourceSettings() =>
      {'action': BridgeAction.resourceSettings};

  static Map<String, dynamic> saveResourceSettings(Map<String, dynamic> settings) =>
      {'action': BridgeAction.saveResourceSettings, 'settings': settings};

  static Map<String, dynamic> cancelRead(String session, int sequence) => {
    'action': BridgeAction.cancelRead,
    'session': session,
    'sequence': sequence,
  };

  static Map<String, dynamic> warmCatalogs(List<String> sources) =>
      {'action': BridgeAction.sourceBatch, 'stage': 'warm', 'sources': sources};

  static Map<String, dynamic> recommendations(
    String category, {
    required String command,
    required bool force,
  }) => {
    'action': BridgeAction.ranking,
    'stage': 'recommend',
    'category': category,
    'command': command,
    'force': force,
  };

  static Map<String, dynamic> metadata(Map<String, dynamic> drama) =>
      {'action': BridgeAction.detail, 'stage': 'metadata', 'drama': drama};

  static Map<String, dynamic> rankingBoards() =>
      {'action': BridgeAction.ranking, 'stage': 'boards'};

  static Map<String, dynamic> rankings(
    String board, {
    required int page,
    required bool force,
  }) => {
    'action': BridgeAction.ranking,
    'stage': 'page',
    'board': board,
    'page': page,
    'force': force,
  };

  static Map<String, dynamic> registerCustomSources(
    List<Map<String, dynamic>> sources,
  ) => {'action': BridgeAction.registerCustomSources, 'customSources': sources};

  static Map<String, dynamic> listCustomSources() =>
      {'action': BridgeAction.listCustomSources};

  static Map<String, dynamic> sourceStatus(String source) =>
      {'action': BridgeAction.sourceJob, 'stage': 'status', 'source': source};

  // 批量读状态必须用独立 action：门面 sourceJob 落在 sourceScopedActions 里，
  // 授权层会对缺失的单源 `source` 字段做 `as String`，真机必崩。独立 action 命中
  // 批量授权分支，Go 侧 case "sourceStatuses" 读 sources，语义一致。
  static Map<String, dynamic> sourceStatuses(List<String> sources) =>
      {'action': BridgeAction.sourceStatuses, 'sources': sources};

  static Map<String, dynamic> sourceJob(
    String source,
    String command, {
    Map<String, dynamic>? drama,
  }) => {
    'action': BridgeAction.sourceJob,
    'stage': 'start',
    'source': source,
    'command': command,
    if (drama != null) 'drama': drama,
  };

  static Map<String, dynamic> cancelSourceJob(String source) =>
      {'action': BridgeAction.sourceJob, 'stage': 'cancel', 'source': source};

  static Map<String, dynamic> suggestions(String query) =>
      {'action': BridgeAction.ranking, 'stage': 'suggest', 'query': query};

  static Map<String, dynamic> storage() => {'action': BridgeAction.storage};

  static Map<String, dynamic> downloadDirectory() =>
      {'action': BridgeAction.download, 'stage': 'directory'};

  static Map<String, dynamic> moveDownloads(String directory) =>
      {
      'action': BridgeAction.download,
      'stage': 'move',
      'directory': directory,
    };

  static Map<String, dynamic> workLease(String jobId, String command) => {
    'action': BridgeAction.workLease,
    'jobId': jobId,
    'command': command,
  };

  static Map<String, dynamic> initialize(String directory) =>
      {'action': BridgeAction.initialize, 'directory': directory};

  static Map<String, dynamic> updateSystemProxy(
    Map<String, dynamic> systemProxy,
  ) => {'action': BridgeAction.updateSystemProxy, 'systemProxy': systemProxy};

  static Map<String, dynamic> categories(String source, {required bool force}) =>
      {'action': BridgeAction.categories, 'source': source, 'force': force};

  static Map<String, dynamic> catalog(
    String source, {
    required int page,
    required String query,
    required String category,
    required bool force,
  }) => {
    'action': BridgeAction.catalog,
    'source': source,
    'page': page,
    'query': query,
    'category': category,
    'force': force,
  };

  static Map<String, dynamic> cached(String source, String category) => {
    'action': BridgeAction.catalogCache,
    'stage': 'get',
    'source': source,
    'category': category,
  };

  static Map<String, dynamic> flushCatalog() =>
      {'action': BridgeAction.catalogCache, 'stage': 'flush'};

  static Map<String, dynamic> cachedMany(List<String> sources) =>
      {'action': BridgeAction.catalogCache, 'stage': 'many', 'sources': sources};

  static Map<String, dynamic> cover(
    Map<String, dynamic> drama, {
    required bool force,
  }) => {'action': BridgeAction.cover, 'drama': drama, 'force': force};

  static Map<String, dynamic> prepareCover(Map<String, dynamic> drama) =>
      {'action': BridgeAction.cover, 'stage': 'prepare', 'drama': drama};

  static Map<String, dynamic> detail(Map<String, dynamic> drama) =>
      {'action': BridgeAction.detail, 'drama': drama};

  static Map<String, dynamic> crossSource(
    Map<String, dynamic> drama, {
    required String query,
    required bool cachedOnly,
    bool earlyReturn = false,
    String groupId = '',
  }) => {
    'action': BridgeAction.crossSource,
    'cachedOnly': cachedOnly,
    // earlyReturn：找到第一个完整候选就返回，其余候选后台补并推事件。
    if (earlyReturn) 'earlyReturn': true,
    if (groupId.isNotEmpty) 'groupId': groupId,
    'query': query,
    'drama': drama,
  };

  static Map<String, dynamic> aggregate({
    required List<String> sources,
    required bool adultView,
    int? page,
    String? contentKind,
    String? category,
    String? query,
    String? groupId,
    bool? refine,
    bool? sourcesTagged,
    String? mode,
    String? stage,
    String? aggregateKey,
  }) => {
    'action': BridgeAction.aggregate,
    if (stage != null) 'stage': stage,
    if (mode != null) 'mode': mode,
    'sources': sources,
    if (page != null) 'page': page,
    if (contentKind != null) 'contentKind': contentKind,
    // 站源原始分类 id（如红果 real-drama / ai-drama）：透传给 Go，由它
    // 交给各站源 catalogPage(page, category) 真正按分类取数。空串表示热播榜。
    if (category != null) 'category': category,
    if (query != null) 'query': query,
    if (aggregateKey != null) 'aggregateKey': aggregateKey,
    'adultView': adultView,
    if (groupId != null) 'groupId': groupId,
    if (refine != null) 'refine': refine,
    if (sourcesTagged != null) 'sourcesTagged': sourcesTagged,
  };

  static Map<String, dynamic> catalogSnapshotInfo() =>
      {'action': BridgeAction.catalogCache, 'stage': 'info'};

  /// 诊断快照：只读内存埋点，不带 source、不联网、不写盘。
  static Map<String, dynamic> diagnostics({String stage = 'metrics'}) =>
      {'action': BridgeAction.diagnostics, 'stage': stage};

  static Map<String, dynamic> syncCatalogSnapshot(List<String> sources) => {
    'action': BridgeAction.catalogCache,
    'stage': 'sync',
    'sources': sources,
  };

  // ---- 模块门面（S6）----
  // 四个模块动作合进 `module` + `stage`。旧构造器保留一版兼容，
  // 等 Flutter 调用点全部迁完再删。
  static Map<String, dynamic> moduleList() => {
    'action': BridgeAction.module,
    'stage': 'list',
  };

  static Map<String, dynamic> moduleInstall(String modulePath) => {
    'action': BridgeAction.module,
    'stage': 'install',
    'modulePath': modulePath,
  };

  static Map<String, dynamic> moduleInstallRegistry(
    String registryUrl,
    String source, {
    required bool includeAdult,
  }) => {
    'action': BridgeAction.module,
    'stage': 'installRegistry',
    'registryUrl': registryUrl,
    'source': source,
    'includeAdult': includeAdult,
  };

  static Map<String, dynamic> moduleRemove(String source) => {
    'action': BridgeAction.module,
    'stage': 'remove',
    'source': source,
  };

  /// 云更新：检查已安装模块是否有更新版本。未配置更新源时返回空列表。
  static Map<String, dynamic> moduleCheckUpdates() => {
    'action': BridgeAction.module,
    'stage': 'checkupdates',
  };

  /// 云更新：校验签名并覆盖安装一个候选版本。
  static Map<String, dynamic> moduleApplyUpdate(
    Map<String, dynamic> candidate,
  ) => {
    'action': BridgeAction.module,
    'stage': 'applyupdate',
    'updateCandidate': candidate,
  };

  static Map<String, dynamic> modules() => {'action': BridgeAction.modules};

  static Map<String, dynamic> installModule(String modulePath) => {
    'action': BridgeAction.installModule,
    'modulePath': modulePath,
  };

  static Map<String, dynamic> installFromRegistry(
    String registryUrl,
    String source, {
    required bool includeAdult,
  }) => {
    'action': BridgeAction.installFromRegistry,
    'registryUrl': registryUrl,
    'source': source,
    'includeAdult': includeAdult,
  };

  static Map<String, dynamic> removeModule(String source) =>
      {'action': BridgeAction.removeModule, 'source': source};

  static Map<String, dynamic> streamResolve({
    required Map<String, dynamic> drama,
    required Object? chapter,
    required int index,
    required int quality,
    required int sequence,
    bool force = false,
  }) => {
    'action': BridgeAction.stream,
    'stage': 'resolve',
    'drama': drama,
    'chapter': chapter,
    'index': index,
    'quality': quality,
    if (force) 'force': true,
    'sequence': sequence,
  };

  static Map<String, dynamic> streamFallback(String session, int sequence) => {
    'action': BridgeAction.stream,
    'stage': 'fallback',
    'session': session,
    'sequence': sequence,
  };

  static Map<String, dynamic> cancelPlayback(int sequence) =>
      {'action': BridgeAction.stream, 'stage': 'cancel', 'sequence': sequence};

  static Map<String, dynamic> release(String session) =>
      {'action': BridgeAction.stream, 'stage': 'release', 'session': session};

  static Map<String, dynamic> downloads() => {
    'action': BridgeAction.download,
    'stage': 'list',
  };

  static Map<String, dynamic> enqueueDownloads({
    required Map<String, dynamic> drama,
    required int quality,
    required List<Map<String, dynamic>> entries,
    bool force = false,
  }) => {
    'action': BridgeAction.download,
    'stage': 'enqueue',
    if (force) 'force': true,
    'drama': drama,
    'quality': quality,
    'entries': entries,
  };

  static Map<String, dynamic> controlDownloadBatch({
    required String command,
    required List<String> jobIds,
    Map<String, String> expectedVersions = const {},
  }) => {
    'action': BridgeAction.download,
    'stage': 'batch',
    'command': command,
    'jobIds': jobIds,
    if (expectedVersions.isNotEmpty) 'expectedVersions': expectedVersions,
  };

  static Map<String, dynamic> controlDownloads({
    required String command,
    required String jobId,
  }) => {
    'action': BridgeAction.download,
    'stage': 'control',
    'command': command,
    'jobId': jobId,
  };

  static Map<String, dynamic> prepareHandoff(
    Map<String, dynamic> drama,
    Object? chapter,
    int index,
    int quality,
  ) => {
    'action': BridgeAction.prepareHandoff,
    'drama': drama,
    'chapter': chapter,
    'index': index,
    'quality': quality,
  };

  static Map<String, dynamic> preload(
    Map<String, dynamic> drama,
    Object? chapter,
    int index,
    int quality,
  ) => {
    'action': BridgeAction.preload,
    'drama': drama,
    'chapter': chapter,
    'index': index,
    'quality': quality,
  };

  static Map<String, dynamic> danmaku(
    String playbackSession,
    int startMs,
    int durationMs,
  ) => {
    'action': BridgeAction.danmaku,
    'playbackSession': playbackSession,
    'startMs': startMs,
    'durationMs': durationMs,
  };

  static Map<String, dynamic> localPlayback({
    required Map<String, dynamic> drama,
    required int index,
  }) => {'action': BridgeAction.localPlayback, 'drama': drama, 'index': index};
}

/// 从剧集载荷里安全提取站源。模块返回的 drama 可能没有 `source` 字段
/// （如红果模块），但 id 形如 `hongguo:<id>`，可据此推断；推断不出时返回
/// null，由调用方决定是否跳过授权，绝不对 null 做 `as String` 强转。
String? sourceOfDrama(Object? drama) {
  if (drama is! Map) return null;
  final source = drama['source'];
  if (source is String && source.isNotEmpty) return source;
  final id = drama['id'];
  if (id is String) {
    final i = id.indexOf(':');
    if (i > 0) return id.substring(0, i);
  }
  return null;
}

