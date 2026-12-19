part of 'core_bridge.dart';

/// 原生 core 的全部方法实现。
///
/// 必须是 mixin 而非 extension：AppRepository 基类为这些方法提供了默认实现，
/// 而 Dart 中 extension 方法无法覆盖继承来的实例方法——extension 版本会被
/// 基类默认实现遮蔽，导致 catalog/cached/detail 等全部错误地走空实现。
/// 改为 mixin 后这些方法才真正覆盖基类。依赖的字段/方法以抽象成员声明，
/// 由混入方 NativeRepository 实现。
mixin NativeActions {
  // ---- 由 NativeRepository 实现的依赖 ----
  bool get background;
  LocalStore? get access;
  set access(LocalStore? value);
  List<Map<String, dynamic>> entries(List<Episode> episodes);
  Future<Map<String, dynamic>> bridgeCall(Map<String, dynamic> input);
  Future<Map<String, dynamic>> bridgeRead(String scope, Map<String, dynamic> input);
  Future<void> cancelReads(String prefix);
  void authorize(String source, {bool download = false});
  void downloadPermission();
  int get playbackSequence;
  set playbackSequence(int value);
  DetailCache get detailCache;

  Future<void> initialize() async {
    final directory = await getApplicationSupportDirectory();
    final build = await bridgeCall(BridgePayload.initialize(directory.path));
    if (build['allSources'] != true) {
      throw AppFailure('应用与原生核心的站源版本不一致，请使用完整安装包重新安装', severity: FailureSeverity.blocking);
    }
    if (!background) await BackgroundDownloads.prepare();
    if (!background) {
      SystemProxyMonitor.start((value) async {
        await bridgeCall(BridgePayload.updateSystemProxy(value));
      });
    }
  }

  Future<List<CatalogCategory>> categories(
    String source, {
    bool force = false,
  }) async {
    final result = await bridgeRead(
      'categories-$source',
      BridgePayload.categories(source, force: force),
    );
    return [
      for (final row in result['items'] as List? ?? const [])
        CatalogCategory.fromJson(Map<String, dynamic>.from(row as Map)),
    ];
  }

  Future<CatalogPage> catalog(
    String source, {
    int page = 1,
    String query = '',
    String category = '',
    bool force = false,
  }) async {
    final raw = await bridgeRead(
      'catalog-$source',
      BridgePayload.catalog(
        source,
        page: page,
        query: query,
        category: category,
        force: force,
      ),
    );
    return PerfMark.wrap('page', () => CatalogPage.fromJson(raw));
  }

  Future<CatalogPage> cached(String source, {String category = ''}) async =>
      CatalogPage.fromJson(
        await bridgeCall(BridgePayload.cached(source, category)),
      );
  /// 让 Go 侧立刻把防抖窗口里的剧库写到磁盘。
  Future<void> flushCatalog() async {
    await bridgeCall(BridgePayload.flushCatalog());
  }

  Future<Map<String, CatalogPage>> cachedMany(List<String> sources) async {
    if (sources.isEmpty) return const <String, CatalogPage>{};
    final data = await bridgeCall(BridgePayload.cachedMany(sources));
    final out = <String, CatalogPage>{};
    data.forEach((key, value) {
      if (value is Map) {
        out[key] = CatalogPage.fromJson(Map<String, dynamic>.from(value));
      }
    });
    return out;
  }

  Future<String> cover(Drama drama, {bool force = false}) async {
    final epoch = access?.profileEpoch;
    final result = await bridgeCall(
      BridgePayload.cover(drama.toJson(), force: force),
    );
    final file = result['path'] as String? ?? '';
    if (file.isEmpty) {
      final failure = result['failure'] as String? ?? '';
      final message = result['message'] as String? ?? '';
      throw AppFailure(
        message.isNotEmpty ? message : coverFailureText(failure),
        code: failure,
        severity: FailureSeverity.silent,
      );
    }
    if (result['heic'] != true) return file;
    final converted = await coverDecoder.convert(
      file,
      () => bridgeCall(BridgePayload.prepareCover(drama.toJson())),
      force: force,
    );
    authorize(drama.source);
    if (epoch != access?.profileEpoch) throw AppFailure('用户已切换，请重新操作', severity: FailureSeverity.silent);
    return converted;
  }

  Future<DramaDetail> detail(Drama drama) async {
    // 详情三级兜底，目标是把「打开详情要等」降到接近无感：
    //   1. 内存缓存（10 分钟）：同一会话内反复进出 0 请求。
    //   2. 磁盘缓存（6 小时）：冷启动 / 切源回来立刻有内容。
    //   3. 网络：真正去站源抓取，结果回写上面两层。
    // 存的是原生原始响应，不是 DramaDetail：Episode 内部持有 raw，
    // 播放时要把 episode.raw 原样回传给原生侧定位分集，结构化会丢字段。
    final key = DetailCache.keyOf(drama);
    final cached = await detailCache.read(key);
    if (cached != null) {
      switch (detailCache.freshnessOf(cached)) {
        case DetailFreshness.hot:
          // 10 分钟内：直接返回，零请求。
          return cached.detail;
        case DetailFreshness.warm:
          // 10 分钟 ~ 6 小时：旧数据秒开，同时后台静默刷新。
          unawaited(_refreshDetail(key, drama));
          return cached.detail;
        case DetailFreshness.cold:
          // 超过 6 小时：走网络；失败时下面 catch 会拿它兼底。
          break;
      }
    }
    try {
      final raw = await bridgeCall(BridgePayload.detail(drama.toJson()));
      detailCache.store(key, raw);
      return DramaDetail.fromJson(raw);
    } catch (error) {
      // 网络失败时，磁盘里哪怕过期也比直接报错强（静默降级）。
      if (cached != null) return cached.detail;
      rethrow;
    }
  }

  /// 磁盘命中后的后台静默刷新：先把旧数据交给 UI，同时抓一份新的覆盖缓存。
  ///
  /// 失败完全静默 —— 用户手里已经有可用的旧数据，报错只会制造噪音。
  Future<void> _refreshDetail(String key, Drama drama) async {
    try {
      final raw = await bridgeCall(BridgePayload.detail(drama.toJson()));
      detailCache.store(key, raw);
    } catch (_) {
      // 静默：磁盘里那份还能用，下次进入再试。
    }
  }

  Future<Map<String, dynamic>> crossSource(
    Drama drama, {
    bool cachedOnly = false,
    bool earlyReturn = false,
    String groupId = '',
  }) => bridgeCall(
    BridgePayload.crossSource(
      drama.toJson(),
      query: drama.title,
      cachedOnly: cachedOnly,
      earlyReturn: earlyReturn,
      groupId: groupId,
    ),
  );

  @override
  Future<void> cancelAggregate() => cancelReads('aggregate-');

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
    // 缓存键必须带 category：不同站源分类走同一 bridgeRead 键会串结果。
    final data = await bridgeRead(
      'aggregate-$kind-$category-$page',
      BridgePayload.aggregate(
        sources: sources,
        page: page,
        contentKind: kind,
        category: category,
        query: query,
        adultView: adultView,
        groupId: groupId,
        refine: refine,
        sourcesTagged: sourcesTagged,
        // 用户主动切源/切分类时必须 force：Go 默认 refresh 会先回旧快照，
        // 导致"切换后内容不切换"。force 跳过 stale 短路，直接联网取新一批。
        mode: force ? 'force' : null,
      ),
    );
    return AggregatePage.fromJson(data);
  }

  Future<AggregatePage> aggregateCached({
    List<String> sources = const [],
    String kind = '',
    bool adultView = false,
    bool sourcesTagged = false,
  }) async => AggregatePage.fromJson(
    await bridgeCall(
      BridgePayload.aggregate(
        mode: 'instant',
        sources: sources,
        contentKind: kind,
        adultView: adultView,
        sourcesTagged: sourcesTagged,
      ),
    ),
  );

  Future<List<AggregatedDrama>> aggregateSources(
    AggregatedDrama item, {
    List<String> sources = const [],
    bool adultView = false,
  }) async {
    final data = await bridgeRead(
      'aggregate-sources',
      BridgePayload.aggregate(
        stage: 'sources',
        sources: sources,
        query: item.title,
        aggregateKey: item.key,
        adultView: adultView,
      ),
    );
    return [
      for (final row in data['items'] as List? ?? const [])
        AggregatedDrama.fromJson(Map<String, dynamic>.from(row as Map)),
    ];
  }

  Future<Map<String, dynamic>> catalogSnapshotInfo() async {
    final data = await bridgeCall(BridgePayload.catalogSnapshotInfo());
    return Map<String, dynamic>.from(data as Map);
  }

  /// 诊断快照：每源耗时/成功率、缓存命中率、VM 峰值、熔断状态。
  Future<Map<String, dynamic>> diagnostics() async {
    final data = await bridgeCall(BridgePayload.diagnostics());
    return Map<String, dynamic>.from(data as Map);
  }

  /// 清空埋点累计值，用于「复现一次再对比」。
  /// 不动熔断状态——熔断自愈有 2 分钟窗口，清掉会掩盖问题。
  Future<void> resetDiagnostics() async {
    await bridgeCall(BridgePayload.diagnostics(stage: 'reset'));
  }

  Future<bool> syncCatalogSnapshot(List<String> sources) async {
    final data = await bridgeCall(BridgePayload.syncCatalogSnapshot(sources));
    return data == true;
  }

  Future<List<SourceModule>> modules() async {
    final data = await bridgeCall(BridgePayload.moduleList());
    final items = data['items'] as List? ?? const [];
    return [
      for (final item in items)
        SourceModule.fromJson(Map<String, dynamic>.from(item as Map)),
    ];
  }

  /// 诊断用：返回模块清单原始 JSON 的首条与键名，定位 installed 解析失败。
  Future<String> rawModuleList() async {
    try {
      final data = await bridgeCall(BridgePayload.moduleList());
      final items = data['items'] as List? ?? const [];
      if (items.isEmpty) return 'items空';
      final first = items.first;
      if (first is Map) {
        return 'keys=${first.keys.toList()} installed=${first['installed']} '
            'id=${first['id']} raw=${jsonEncode(first).substring(0, first.toString().length.clamp(0, 300))}';
      }
      return 'type=${first.runtimeType}';
    } catch (error) {
      return 'err=$error';
    }
  }

  Future<SourceModule> installModule(String path) async {
    final data = await bridgeCall(BridgePayload.moduleInstall(path));
    return SourceModule.fromJson(data);
  }

  /// 依次尝试候选地址：先用用户填的，失败再走镜像，返回真正连通的那个。

  Future<RegistryFetch> fetchRegistry(String url) async {
    final candidates = <String>[url, ...registryMirrors(url)];
    final failures = <String>[];
    for (final candidate in candidates) {
      final parsed = Uri.tryParse(candidate);
      if (parsed == null || parsed.scheme != 'https' || parsed.host.isEmpty) {
        failures.add('$candidate（不是 HTTPS 地址）');
        continue;
      }
      try {
        final response = await http
            .get(parsed)
            .timeout(const Duration(seconds: 20));
        if (response.statusCode != 200) {
          failures.add('$candidate（HTTP ${response.statusCode}）');
          continue;
        }
        final body = jsonDecode(response.body);
        final plugins = (body['plugins'] ?? body['modules'] ?? <dynamic>[]) as List<dynamic>;
        return RegistryFetch(candidate, [
          for (final item in plugins)
            RegistryEntry.fromJson(Map<String, dynamic>.from(item as Map)),
        ]);
      } catch (error) {
        failures.add('$candidate（${shortErrorText(error)}）');
      }
    }
    throw AppFailure(
      '清单地址都连不上：${failures.join('；')}',
      severity: FailureSeverity.retryable,
    );
  }


  Future<SourceModule> installFromRegistry(
    String url,
    String moduleId, {
    bool includeAdult = false,
  }) async {
    final data = await bridgeCall(
      BridgePayload.moduleInstallRegistry(
        url,
        moduleId,
        includeAdult: includeAdult,
      ),
    );
    return SourceModule.fromJson(data);
  }

  Future<void> removeModule(String id) async {
    await bridgeCall(BridgePayload.moduleRemove(id));
  }

  /// 云更新：检查已安装模块是否有更新。未配置更新源时 enabled=false、items 为空。
  Future<ModuleUpdateCheck> checkModuleUpdates() async =>
      ModuleUpdateCheck.fromJson(
        await bridgeCall(BridgePayload.moduleCheckUpdates()),
      );

  /// 云更新：校验签名并覆盖安装一个候选版本。
  Future<SourceModule> applyModuleUpdate(ModuleUpdate update) async =>
      SourceModule.fromJson(
        await bridgeCall(BridgePayload.moduleApplyUpdate(update.toJson())),
      );

  Future<PlaybackPlan> resolve(
    Drama drama,
    Episode episode, {
    int quality = 0,
  }) async => PlaybackPlan.fromJson(
    await bridgeCall(
      BridgePayload.streamResolve(
        drama: drama.toJson(),
        chapter: episode.raw,
        index: episode.number,
        quality: quality,
        sequence: ++playbackSequence,
      ),
    ),
  );

  Future<PlaybackPlan> fallback(PlaybackPlan current) async =>
      PlaybackPlan.fromJson(
        await bridgeCall(
          BridgePayload.streamFallback(current.session, ++playbackSequence),
        ),
      );

  Future<void> cancelPlayback() async {
    await bridgeCall(BridgePayload.cancelPlayback(++playbackSequence));
  }

  bool get supportsDownloads => access?.canDownload ?? true;

  Future<List<DownloadJob>> downloads() async {
    final result = await bridgeCall(BridgePayload.downloads());
    return (result['jobs'] as List? ?? <dynamic>[])
        .whereType<Map<dynamic, dynamic>>()
        .map((value) => DownloadJob.fromJson(Map<String, dynamic>.from(value)))
        .where(
          (job) =>
              SourceSite.isAvailable(job.drama.source) &&
              (access == null || access!.allowsSource(job.drama.source)),
        )
        .toList();
  }

  Future<int> enqueueDownloads(
    DramaDetail detail,
    List<Episode> episodes, {
    int quality = 0,
  }) async {
    authorize(detail.drama.source, download: true);
    final epoch = access?.profileEpoch;
    await BackgroundDownloads.ensureStarted();
    if (epoch != access?.profileEpoch) throw AppFailure('用户已切换，请重新操作', severity: FailureSeverity.silent);
    final result = await bridgeCall(
      BridgePayload.enqueueDownloads(
        drama: detail.drama.toJson(),
        quality: quality,
        entries: entries(episodes),
      ),
    );
    return intValue(result['added']);
  }

  Future<int> updateDownloadCollection(
    DramaDetail detail,
    List<Episode> episodes, {
    int quality = 0,
  }) async {
    authorize(detail.drama.source, download: true);
    final epoch = access?.profileEpoch;
    await BackgroundDownloads.ensureStarted();
    if (epoch != access?.profileEpoch) throw AppFailure('用户已切换，请重新操作', severity: FailureSeverity.silent);
    final result = await bridgeCall(
      BridgePayload.enqueueDownloads(
        force: true,
        drama: detail.drama.toJson(),
        quality: quality,
        entries: entries(episodes),
      ),
    );
    return intValue(result['added']);
  }

  Future<DownloadBatchResult> controlDownloadBatch(
    String command,
    List<String> ids, {
    Map<String, String> expectedVersions = const {},
  }) async {
    downloadPermission();
    final epoch = access?.profileEpoch;
    if (ids.isEmpty || ids.length > 500) throw AppFailure('每批请选择 1 至 500 个任务', severity: FailureSeverity.blocking);
    final visible = (await downloads()).map((job) => job.id).toSet();
    if (ids.any((id) => !visible.contains(id))) {
      throw AppFailure('部分任务已删除或当前用户无权操作，请刷新', severity: FailureSeverity.retryable);
    }
    if (command == 'resume') await BackgroundDownloads.ensureStarted();
    if (epoch != access?.profileEpoch) throw AppFailure('用户已切换，请重新操作', severity: FailureSeverity.silent);
    return DownloadBatchResult.fromJson(
      await bridgeCall(
        BridgePayload.controlDownloadBatch(
          command: command,
          jobIds: ids,
          expectedVersions: expectedVersions,
        ),
      ),
    );
  }

  Future<void> controlDownloads(String command, {String id = ''}) async {
    downloadPermission();
    if (command == 'resume' || command == 'resumeAll') {
      await BackgroundDownloads.ensureStarted();
    }
    if (access != null && !access!.profile.admin) {
      final visible = await downloads();
      if (command == 'pauseAll' || command == 'resumeAll') {
        for (final job in visible.where(
          (job) => command == 'pauseAll' ? job.active : job.resumable,
        )) {
          await bridgeCall(
            BridgePayload.controlDownloads(
              command: command == 'pauseAll' ? 'pause' : 'resume',
              jobId: job.id,
            ),
          );
        }
        return;
      }
      if (!visible.any((job) => job.id == id)) {
        throw AppFailure('当前用户没有此下载任务权限', severity: FailureSeverity.blocking);
      }
    }
    await bridgeCall(BridgePayload.controlDownloads(command: command, jobId: id));
  }

  Future<PlaybackPlan?> localPlayback(Drama drama, Episode episode) async {
    final result = await bridgeCall(
      BridgePayload.localPlayback(drama: drama.toJson(), index: episode.number),
    );
    if ((result['url'] as String? ?? '').isEmpty) return null;
    return PlaybackPlan.fromJson(result);
  }

  Future<PlaybackPlan> resolveOnline(
    Drama drama,
    Episode episode, {
    int quality = 0,
  }) async => PlaybackPlan.fromJson(
    await bridgeCall(
      BridgePayload.streamResolve(
        drama: drama.toJson(),
        chapter: episode.raw,
        index: episode.number,
        quality: quality,
        force: true,
        sequence: ++playbackSequence,
      ),
    ),
  );

  Future<void> release(String session) async {
    if (session.isEmpty) {
      return;
    }
    try {
      await bridgeCall(BridgePayload.release(session));
    } catch (_) {}
  }
}
