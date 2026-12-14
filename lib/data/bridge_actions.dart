/// 与 Go 侧 `native/bridge` 信封一一对应的动作名、权限分层与超时表。
///
/// 这里只放纯数据与纯函数：不碰 FFI、不碰 isolate、不碰用户状态。
/// 权限判定的「要不要拦」在这一层定，拦成什么文案由调用方决定。
library;

part 'bridge_payload.dart';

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

