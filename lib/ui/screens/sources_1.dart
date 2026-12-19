part of 'sources_screen.dart';

extension Sources1 on _SourcesScreenState {



  Future<void> _syncModules() async {
    try {
      final modules = await widget.repository.modules();
      SourceSite.registerModules(
        modules
            .where((module) => module.installed)
            .map(
              (module) => SourceSite(
                module.id,
                module.name,
                module.description.isEmpty ? '站源模块' : module.description,
                capabilities: module.capabilities,
              ),
            ),
      );
      widget.store.notifySourcesChanged();
      if (mounted) setState(() {});
    } catch (error, stackTrace) {
      // 站源列表刷新失败时界面保持旧列表，用户无感；详情必须留痕。
      DiaryService.add('[Sources] 站源列表刷新失败: $error\n$stackTrace');
    }
  }

  Future<void> _disableAll() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('停用全部站源？'),
        content: const Text('停用后站源列表、搜索与同名换源都不再使用它们。可在「站源模块」里逐个重新启用。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('全部停用'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await widget.store.saveEnabledModules(<String>{});
    if (mounted) setState(() {});
  }

  Future<void> _syncSnapshot() async {
    final repo = widget.repository;
    final sources = widget.store.sources.map((s) => s.id).toList();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('正在同步远程剧集快照…')),
    );
    try {
      final changed = await repo.syncCatalogSnapshot(sources);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(changed ? '剧集快照已同步' : '已是最新快照')),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('快照同步失败：$error')),
      );
    }
  }

  /// 清掉某一站源的详情缓存（内存 + 磁盘）。
  ///
  /// 详情有 10 分钟热 / 6 小时冷的分档：站源改了剧集或分集结构后，
  /// 旧缓存会继续吐旧数据，得给用户一个手动清的入口。
  Future<void> _clearDetailCache(SourceSite source) async {
    try {
      final removed = await widget.repository.clearDetailCache(source.id);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            removed > 0
                ? '已清除「${source.name}」的 $removed 条详情缓存'
                : '「${source.name}」没有可清的详情缓存',
          ),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('清除详情缓存失败：$error')),
      );
    }
  }

  Future<void> _refresh() async {
    if (_polling) return;
    _polling = true;
    final sources = widget.store.sources;
    await _notifier.refresh(
      sources,
      epoch: widget.store.profileEpoch,
      currentEpoch: () => widget.store.profileEpoch,
    );
    _polling = false;
  }

  Future<void> _addSource({CustomSource? existing}) async {
    final cfg = await CustomSourceSheet.show(context, initial: existing);
    if (cfg == null || !mounted) return;
    final current = List<CustomSource>.from(widget.store.customSources);
    final idx = current.indexWhere((s) => s.effectiveId == cfg.effectiveId);
    if (idx >= 0) {
      current[idx] = cfg;
    } else {
      current.add(cfg);
    }
    try {
      await widget.store.saveCustomSources(current);
      // 旧版本遗留的非苹果CMS 配置不再注入原生侧，也不进可见列表：
      // 它们在原生侧会被拒绝，注册出来只是个点不动的空壳源。
      final usable = current.where((s) => !s.isLegacyUnsupported).toList();
      SourceSite.registerCustom(usable.map((s) => s.toSourceSite()));
      await widget.repository.registerCustomSources(
        usable.map((s) => s.toJson()).toList(),
      );
      if (!mounted) return;
      final skipped = current.length - usable.length;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            skipped > 0
                ? '已保存「${cfg.name}」；另有 $skipped 个旧版配置已失效，请删除'
                : '已保存「${cfg.name}」，可切到该源浏览',
          ),
        ),
      );
      unawaited(_refresh());
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('保存失败：$error')),
      );
    }
  }

  Future<void> _removeSource(CustomSource cfg) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text('删除「${cfg.name}」？'),
        content: const Text('该站源配置将从本机移除，不影响其他站源。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirm != true) return;
    final current = widget.store.customSources
        .where((s) => s.effectiveId != cfg.effectiveId)
        .toList();
    await widget.store.saveCustomSources(current);
    final usable = current.where((s) => !s.isLegacyUnsupported).toList();
    SourceSite.registerCustom(usable.map((s) => s.toSourceSite()));
    await widget.repository.registerCustomSources(
      usable.map((s) => s.toJson()).toList(),
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('已删除自定义站源')),
    );
  }

  int get _runningCount => _current.runningCount;

  Future<void> _runAll(String operation) async {
    final targets = [
      for (final source in widget.store.sources)
        if (!_pending.contains(source.id)) source,
    ];
    if (targets.isEmpty) return;
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('已排队 ${targets.length} 个站源，每次最多 3 个同时更新'),
        ),
      );
    }
    for (var index = 0; index < targets.length; index += 3) {
      final end = index + 3 < targets.length ? index + 3 : targets.length;
      await Future.wait([
        for (final source in targets.sublist(index, end))
          _run(source, operation),
      ]);
      if (!mounted) return;
    }
  }

  Future<void> _run(SourceSite source, String operation) async {
    if (_pending.contains(source.id)) return;
    await _notifier.run(
      source,
      operation,
      drama: source.id == widget.drama?.source ? widget.drama : null,
      epoch: widget.store.profileEpoch,
      currentEpoch: () => widget.store.profileEpoch,
    );
  }

  Future<void> _copy(SourceSite source, SourceStatus status) async {
    final text = StringBuffer('${source.name}\n');
    text.writeln(
      '缓存 ${status.count} 部，更新 ${sourceTimestamp(status.updatedAt)}',
    );
    final health = status.health;
    if (health != null) {
      text.writeln('${health.label} · ${sourceTimestamp(health.checkedAt)}');
      if (health.sample.isNotEmpty) text.writeln('检测剧集：${health.sample}');
      for (final step in health.steps) {
        text.writeln('${step.name}：${step.message}');
        text.writeln(
          '${step.host} HTTP ${step.httpStatus} · ${step.elapsedMs} ms',
        );
        if (step.cfRay.isNotEmpty) text.writeln('CF Ray: ${step.cfRay}');
      }
    }
    if (status.error.isNotEmpty) text.writeln(status.error);
    if (status.storageError.isNotEmpty) text.writeln(status.storageError);
    await Clipboard.setData(ClipboardData(text: text.toString()));
    if (mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('诊断信息已复制')));
    }
  }

  Future<void> _setTag(SourceSite source, String tag) async {
    await widget.store.setSourceTag(source.id, tag);
    if (!mounted) return;
    setState(() {});
  }
}
