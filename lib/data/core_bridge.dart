import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import './background_downloads.dart';
import './bridge_actions.dart';
import './bridge_channel.dart';
import './bridge_errors.dart';
import './cover_decoder.dart';
import './danmaku_models.dart';
import './download_collections.dart';
import './local/local_store.dart';
import '../domain/models.dart';
import './ranking_models.dart';
import '../repository/app_repository.dart';
import './resource_settings.dart';
import './source_module.dart';
import './module_update.dart';
import './source_status.dart';

export './bridge_errors.dart';
export '../repository/app_repository.dart';
export '../repository/views.dart';
part 'native_actions.dart';


/// 五个窄接口的聚合 + 默认实现。
///
/// 默认实现全部走「当前环境不支持」的失败路径，离线仓库（本地文件、设备夹具）
/// 只覆写真正用得上的那几面即可，不必实现 60 个方法。
final coverDecoder = CoverDecoder();

String shortErrorText(Object error) {
  final text = error.toString();
  return text.length > 120 ? '${text.substring(0, 120)}…' : text;
}

class NativeRepository extends AppRepository with NativeActions {
  NativeRepository({this.background = false});
  final bool background;
  LocalStore? access;
  final readOwner = DateTime.now().microsecondsSinceEpoch.toString();
  int readSequence = 0;
  final activeReads = <String, int>{};

  @override
  Future<Map<String, dynamic>> lan(
    String command,
    Map<String, dynamic> payload,
  ) => bridgeCall(BridgePayload.lan(command, payload));

  @override
  Future<PlaybackPlan?> prepareHandoff(
    Drama drama,
    Episode episode, {
    int quality = 0,
  }) async {
    final data = await bridgeRead('handoff', {
      ...BridgePayload.prepareHandoff(
        drama.toJson(),
        episode.raw,
        episode.number,
        quality,
      ),
      'force': access != null && !access!.canDownload,
    });
    return PlaybackPlan.fromJson(data);
  }

  @override
  Future<void> cancelHandoff() => cancelReads('handoff');

  void adminPermission() {
    if (access != null && (access!.locked || !access!.profile.admin)) {
      throw AppFailure('仅管理员可修改本机资源设置', severity: FailureSeverity.blocking);
    }
  }

  @override
  Future<ResourceSettings> resourceSettings() async {
    adminPermission();
    return ResourceSettings.fromJson(
      await bridgeCall(BridgePayload.resourceSettings()),
    );
  }

  @override
  Future<ResourceSettings> saveResourceSettings(
    ResourceSettings settings,
  ) async {
    adminPermission();
    return ResourceSettings.fromJson(
      await bridgeCall(BridgePayload.saveResourceSettings(settings.toJson())),
    );
  }

  Future<Map<String, dynamic>> bridgeRead(
    String scope,
    Map<String, dynamic> input,
  ) async {
    final sequence = ++readSequence;
    activeReads[scope] = sequence;
    try {
      return await bridgeCall({
        ...input,
        'session': '$readOwner:$scope',
        'sequence': sequence,
      });
    } finally {
      if (activeReads[scope] == sequence) activeReads.remove(scope);
    }
  }

  Future<void> cancelReads(String prefix) async {
    final reads = activeReads.entries
        .where((entry) => entry.key.startsWith(prefix))
        .toList();
    await Future.wait(
      reads.map((entry) async {
        try {
          await bridgeCall(
            BridgePayload.cancelRead('$readOwner:${entry.key}', entry.value),
          );
        } catch (_) {}
      }),
    );
  }

  @override
  Future<void> cancelDanmaku() => cancelReads('danmaku');

  @override
  Future<void> cancelPreload() => cancelReads('preload');

  @override
  Future<PlaybackPlan?> preload(
    Drama drama,
    Episode episode, {
    int quality = 0,
    bool online = false,
  }) async => PlaybackPlan.fromJson(
    await bridgeRead('preload', {
      ...BridgePayload.preload(
        drama.toJson(),
        episode.raw,
        episode.number,
        quality,
      ),
      'force': online || access?.canDownload == false,
    }),
  );

  @override
  Future<DanmakuPage> danmaku(
    PlaybackPlan plan, {
    required int startMs,
    required int durationMs,
  }) async {
    authorize('hongguo');
    if (plan.local || plan.session.isEmpty || plan.danmakuId.isEmpty) {
      throw AppFailure('本集暂不支持弹幕', severity: FailureSeverity.silent);
    }
    return DanmakuPage.fromJson(
      await bridgeRead(
        'danmaku',
        BridgePayload.danmaku(plan.session, startMs, durationMs),
      ),
      episodeId: plan.danmakuId,
      startMs: startMs,
      durationMs: durationMs,
    );
  }

  @override
  Future<void> cancelCatalog() => cancelReads('catalog-');

  @override
  Future<void> warmCatalogs(List<String> sources) async {
    if (sources.isEmpty) return;
    try {
      await bridgeCall(BridgePayload.warmCatalogs(sources));
    } catch (_) {}
  }

  @override
  Future<void> cancelSuggestions() => cancelReads('suggestions');

  @override
  Future<void> cancelRecommendations() => cancelReads('recommendations-');

  @override
  Future<CatalogPage> recommendations(
    String genre, {
    bool more = false,
    bool force = false,
  }) async {
    authorize('hongguo');
    return CatalogPage.fromJson(
      await bridgeRead(
        'recommendations-$genre',
        BridgePayload.recommendations(
          genre,
          command: more ? 'more' : '',
          force: force,
        ),
      ),
    );
  }

  @override
  Future<Drama?> supplementMetadata(Drama drama) async {
    if (!(drama.source == 'hongguo' && drama.onlineDate.isEmpty ||
        drama.source == 'huangdou' &&
            (drama.heat.isEmpty || drama.vipStatus == null))) {
      return null;
    }
    final result = await bridgeRead(
      'metadata',
      BridgePayload.metadata(drama.toJson()),
    );
    return Drama.fromJson(Map<String, dynamic>.from(result['drama'] as Map));
  }

  @override
  bool get supportsSourceManagement => true;

  @override
  Future<List<RankingBoard>> rankingBoards() async {
    final result = await bridgeCall(BridgePayload.rankingBoards());
    return [
          for (final row in result['items'] as List? ?? [])
            RankingBoard.fromJson(Map<String, dynamic>.from(row as Map)),
        ]
        .where(
          (board) =>
              SourceSite.isAvailable(board.source) &&
              (access?.allowsSource(board.source) ?? true),
        )
        .toList();
  }

  @override
  Future<RankingPage> rankings(
    String board, {
    int page = 1,
    bool force = false,
  }) async => RankingPage.fromJson(
    await bridgeCall(BridgePayload.rankings(board, page: page, force: force)),
  );

  @override
  Future<int> registerCustomSources(List<Map<String, dynamic>> sources) async {
    final result = await bridgeCall(BridgePayload.registerCustomSources(sources));
    return (result['count'] as num?)?.toInt() ?? 0;
  }

  @override
  Future<List<Map<String, dynamic>>> listCustomSources() async {
    final result = await bridgeCall(BridgePayload.listCustomSources());
    final raw = result['sources'];
    if (raw is! List) return const [];
    return raw
        .whereType<Map<dynamic, dynamic>>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
  }

  @override
  Future<SourceStatus> sourceStatus(String source) async =>
      SourceStatus.fromJson(
        await bridgeCall(BridgePayload.sourceStatus(source)),
      );

  @override
  Future<Map<String, SourceStatus>> sourceStatuses(List<String> sources) async {
    if (sources.isEmpty) return const <String, SourceStatus>{};
    final data = await bridgeCall(BridgePayload.sourceStatuses(sources));
    final out = <String, SourceStatus>{};
    data.forEach((key, value) {
      if (value is Map) {
        out[key] = SourceStatus.fromJson(Map<String, dynamic>.from(value));
      }
    });
    return out;
  }

  @override
  Future<SourceStatus> startSourceJob(
    String source,
    String operation, {
    Drama? drama,
  }) async {
    authorize(source);
    if (drama != null && drama.source != source) throw AppFailure('站源与剧集不匹配', severity: FailureSeverity.blocking);
    final epoch = access?.profileEpoch;
    await BackgroundDownloads.ensureStarted();
    if (epoch != access?.profileEpoch) throw AppFailure('用户已切换，请重新操作', severity: FailureSeverity.silent);
    return SourceStatus.fromJson(
      await bridgeCall(
        BridgePayload.sourceJob(source, operation, drama: drama?.toJson()),
      ),
    );
  }

  @override
  Future<SourceStatus> cancelSourceJob(String source) async =>
      SourceStatus.fromJson(
        await bridgeCall(BridgePayload.cancelSourceJob(source)),
      );

  /// 仅校验站源是否属于当前版本，不涉及用户权限。
  /// 供锁屏放行的离线读（catalogCache）在原生 I/O 前拦住未知/不可用站源，
  /// 避免把不可用源透传到 Go 侧再抛含糊的「本地核心调用失败」。
  void authorizeAvailability(String source) {
    if (!SourceSite.isAvailable(source)) {
      throw AppFailure('当前版本不包含此站源', severity: FailureSeverity.blocking);
    }
  }

  void authorize(String source, {bool download = false}) {
    authorizeAvailability(source);
    if (access == null) return;
    if (access!.locked ||
        !access!.allowsSource(source) ||
        download && !access!.canDownload) {
      throw AppFailure('当前用户没有此操作权限', severity: FailureSeverity.blocking);
    }
  }

  /// catalogCache 是锁屏放行的离线读：锁屏时允许读已缓存数据，但未锁屏时
  /// 仍须拒绝当前用户无权访问的源（否则透传到 Go 抛含糊的平台错误）。
  void authorizeCached(String source) {
    authorizeAvailability(source);
    if (access != null && !access!.locked && !access!.allowsSource(source)) {
      throw AppFailure('当前用户没有此操作权限', severity: FailureSeverity.blocking);
    }
  }

  void downloadPermission() {
    if (access != null && (access!.locked || !access!.canDownload)) {
      throw AppFailure('当前用户仅支持在线观看', severity: FailureSeverity.blocking);
    }
  }

  @override
  Future<List<String>> suggestions(String query) async {
    authorize('hongguo');
    final result = await bridgeRead(
      'suggestions',
      BridgePayload.suggestions(query),
    );
    return (result['items'] as List? ?? []).whereType<String>().toList();
  }

  @override
  Future<String> downloadDirectory() async {
    downloadPermission();
    return (await bridgeCall(BridgePayload.downloadDirectory()))['directory']
            as String? ??
        '';
  }

  @override
  Future<Map<String, dynamic>> storage() async {
    downloadPermission();
    return bridgeCall(BridgePayload.storage());
  }

  @override
  Future<void> moveDownloads(String directory) async {
    downloadPermission();
    if (access != null && !access!.profile.admin) {
      throw AppFailure('仅管理员可更改下载目录', severity: FailureSeverity.blocking);
    }
    await BackgroundDownloads.ensureStarted();
    await workLease('storage', 'start');
    try {
      await bridgeCall(BridgePayload.moveDownloads(directory));
    } finally {
      await workLease('storage', 'end');
    }
  }

  @override
  Future<int> workLease(String id, String command) async => intValue(
    (await bridgeCall(BridgePayload.workLease(id, command)))['count'],
  );

  int playbackSequence = DateTime.now().microsecondsSinceEpoch;

  List<Map<String, dynamic>> entries(List<Episode> episodes) => [
    for (final episode in episodes)
      {'chapter': episode.raw, 'index': episode.number},
  ];

  Future<Map<String, dynamic>> bridgeCall(Map<String, dynamic> input) async {
    try {
      final action = input['action'] as String;
      final command = input['command'] as String?;
      final unrestricted = isUnrestricted(action, command: command);
      final epoch = access?.profileEpoch;
      if (!unrestricted && access?.locked == true) throw AppFailure('请先解锁当前用户', severity: FailureSeverity.blocking);
      if (action == BridgeAction.rankings) {
        // 以内置映射为准；映射缺失时交给 Go 侧校验，不在这里拦成空源。
        final boardSource = RankingBoard.sourceForID(
          input['board'] as String? ?? '',
        );
        if (boardSource.isNotEmpty) authorize(boardSource);
      }
      if (sourceScopedActions.contains(action)) {
        final scopedSource = input['source'];
        // 门面 action 在批量 stage 下可能没有单源 source（如旧版 sourceJob+
        // statuses）。缺失时交给下面的 sources 批量分支，不再对 null 强转。
        if (scopedSource is String) authorize(scopedSource);
      }
      // catalogCache 是锁屏放行的离线读（unrestrictedActions），不在
      // sourceScopedActions 里；但其 get/many stage 仍带 source/sources，
      // 后台请求必须在原生 I/O 前拦住不可用源，只校验可用性、不校验权限。
      if (action == BridgeAction.catalogCache) {
        final scopedSource = input['source'];
        if (scopedSource is String) authorizeCached(scopedSource);
        for (final source in (input['sources'] as List? ?? const [])) {
          if (source is String) authorizeCached(source);
        }
      }
      if (hongguoActions.contains(action)) {
        authorize('hongguo');
      }
      if (action == BridgeAction.sourceStatuses ||
          action == BridgeAction.cachedMany ||
          action == BridgeAction.warmCatalogs) {
        for (final source in (input['sources'] as List? ?? const [])) {
          if (source is String) authorize(source);
        }
      }
      if (dramaScopedActions.contains(action)) {
        final dramaSource = sourceOfDrama(input['drama']);
        if (dramaSource != null) {
          authorize(
            dramaSource,
            download:
                action == BridgeAction.enqueueDownloads ||
                action == BridgeAction.localPlayback,
          );
        }
      }
      if (!unrestricted && downloadScopedActions.contains(action)) {
        downloadPermission();
      }
      if (action == BridgeAction.stream &&
          access != null &&
          !access!.canDownload) {
        input['force'] = true;
      }
      final body = jsonEncode(input);
      final encoded = await NativeWorkers.request(
        body,
        dedicated: dedicatedActions.contains(action),
        timeout: timeoutFor(action),
      );
      final response = jsonDecode(encoded) as Map<String, dynamic>;
      if (response['ok'] != true) {
        throw AppFailure(
          response['error'] as String? ?? '读取失败，请重试',
          code: response['code'] as String? ?? '',
          severity: FailureSeverity.retryable,
        );
      }
      final data = response['data'];
      if (!unrestricted && epoch != access?.profileEpoch) {
        if (data is Map && data['session'] is String) {
          await release(data['session'] as String);
        }
        if (action == BridgeAction.workLease && command == 'start') {
          await workLease(input['jobId'] as String, 'end');
        }
        throw AppFailure('用户已切换，请重新操作', severity: FailureSeverity.silent);
      }
      return data is Map ? Map<String, dynamic>.from(data) : {};
    } on AppFailure {
      rethrow;
    } on TimeoutException {
      if (input['session'] is String &&
          input['sequence'] is int &&
          cancellableReadActions.contains(input['action'])) {
        unawaited(
          bridgeCall(
            BridgePayload.cancelRead(
              input['session'] as String,
              input['sequence'] as int,
            ),
          ).catchError((Object _) => <String, dynamic>{}),
        );
      }
      throw AppFailure('站源响应超时，请重试', severity: FailureSeverity.retryable);
    } on Object catch (error) {
      // 保留原始异常文本：模块解析、后台服务、JSON 解码、SO 加载失败都会落到
      // 这里，笼统提示会掩盖真实原因，也无法在真机上定位。把异常摘要拼进 message
      // 让它直接显示在诊断卡片上；同时降级为 retryable，避免首页永久转圈。
      final reason = error.toString();
      throw AppFailure(
        reason.isEmpty ? '本地核心调用失败' : '本地核心调用失败：$reason',
        detail: reason,
        severity: FailureSeverity.retryable,
      );
    }
  }
}
