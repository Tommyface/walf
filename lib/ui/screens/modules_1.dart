part of 'modules_screen.dart';

/// 模块清单的默认地址，编译期注入，默认留空。
///
/// 留空是刻意的：仓库里原先硬编码的 `tommyfac.ccwu.cc` 是第三方域名，
/// 归属、可用性与长期维护方都未经确认。发布版预置一个没人负责的地址，
/// 等于把「装包后有没有源可用」押在别人身上——地址一挂，新用户装完就是空壳。
///
/// 确认归属后由构建方注入，不必改代码：
///   flutter build apk --dart-define=WEFT_REGISTRY_URL=https://<已确认的地址>/registry.json
const defaultRegistryURL = String.fromEnvironment('WEFT_REGISTRY_URL');

extension Modules1 on _ModulesScreenState {



  /// 刷新模块列表，返回最新列表（失败返回 null）。
  ///
  /// 下拉刷新与操作后刷新会并发进来：普通刷新复用正在跑的那次，
  /// 操作后的强制刷新等它结束后再取一遍，否则刚装的模块不会出现在列表里。
  Future<List<SourceModule>?> _load({bool force = false}) async {
    final running = _pending;
    if (running != null) {
      final result = await running;
      if (!force) return result;
    }
    final future = _reload();
    _pending = future;
    try {
      return await future;
    } finally {
      if (identical(_pending, future)) _pending = null;
    }
  }

  Future<List<SourceModule>?> _reload() async {
    if (!mounted) return null;
    await _ops.run(() async {
      final modules = await widget.repository.modules().timeout(
        const Duration(seconds: 22),
        onTimeout: () => throw AppFailure('读取模块列表超时，请重试', severity: FailureSeverity.retryable),
      );
      if (!mounted) return;
      _list.replace(modules);
    });
    if (_status.error != null) {
      DiaryService.add('[站源模块] 读取列表失败: ${_status.error}');
      _timeouts = _status.error!.contains('超时') ? _timeouts + 1 : 0;
      if (_timeouts >= 2) {
        _ops.hint('核心连续无响应，请从最近任务里划掉应用后重新打开。');
      }
    }
    return _status.error == null ? _modules : null;
  }

  Future<void> _installFromUrl() async {
    final controller = TextEditingController(text: defaultRegistryURL);
    final formKey = GlobalKey<FormState>();
    final result = await showDialog<_RegistryInput>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('从清单地址安装'),
        content: Form(
          key: formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                controller: controller,
                autofocus: true,
                keyboardType: TextInputType.url,
                decoration: const InputDecoration(
                  labelText: '模块清单地址（HTTPS）',
                  hintText: 'https://example.com/tomguo/registry.json',
                ),
                validator: (value) {
                  final text = value?.trim() ?? '';
                  if (text.isEmpty) return '请填写模块清单地址';
                  if (!text.startsWith('https://')) return '必须使用 HTTPS 地址';
                  if (Uri.tryParse(text)?.host.isEmpty ?? true) return '地址无效';
                  return null;
                },
              ),
              const SizedBox(height: 8),
              Text(
                defaultRegistryURL.isEmpty
                    ? '请向模块发布方索取清单地址；主程序不预置任何站源。'
                    : '清单地址由构建方通过 --dart-define=WEFT_REGISTRY_URL 注入。',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () {
              if (formKey.currentState?.validate() ?? false) {
                Navigator.pop(
                  context,
                  _RegistryInput(
                    controller.text.trim(),
                    widget.store.sourcesUnlocked,
                  ),
                );
              }
            },
            child: const Text('读取并安装'),
          ),
        ],
      ),
    );
    if (result == null) return;
    try {
      final registry = await widget.repository.fetchRegistry(result.url);
      if (!mounted) return;
      final picked = await showDialog<String>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('选择要安装的模块'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final entry in registry.entries)
                  ListTile(
                    title: Text(entry.name),
                    subtitle: Text(
                      '${entry.id} · ${entry.version}'
                      '${entry.adult ? ' · 成人' : ''}'
                      '${entry.stateLabel.isEmpty ? '' : ' · ${entry.stateLabel}'}',
                    ),
                    enabled: entry.canInstall,
                    onTap: entry.canInstall
                        ? () => Navigator.pop(context, entry.id)
                        : null,
                  ),
              ],
            ),
          ),
        ),
      );
      if (picked == null) return;
      final module = await widget.repository.installFromRegistry(
        registry.url,
        picked,
        includeAdult: result.includeAdult,
      );
      await _adoptInstalled(module);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('安装失败：$error')));
    }
  }

  Future<void> _adoptInstalled(SourceModule module) async {
    final merged = _modules.where((item) => item.id != module.id).toList()
      ..add(module)
      ..sort((a, b) => a.id.compareTo(b.id));
    if (mounted) {
      _ops.clear();
      _list.replace(merged);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('已安装 ${module.name}，重启应用后生效')),
      );
    }
    // 新装模块必须默认启用：若用户此前设置过站源筛选（enabledModules 非 null），
    // 且新模块不在其中，store.sources 就不会包含它，首页聚合永远看不到这个源。
    final enabled = widget.store.enabledModules;
    if (enabled != null && !enabled.contains(module.id)) {
      await widget.store.saveEnabledModules({...enabled, module.id});
    }
    await _syncSourceSites(merged);
  }

  Future<void> _syncSourceSites([List<SourceModule>? loaded]) async {
    try {
      final modules = loaded ?? await widget.repository.modules();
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
    } catch (error, stackTrace) {
      DiaryService.add('[Modules] 模块列表刷新失败: $error\n$stackTrace');
    }
  }

  Future<void> _toggle(SourceModule module, bool value) async {
    final current = widget.store.enabledModules ?? await _allIds();
    final next = Set<String>.from(current);
    if (value) {
      next.add(module.id);
    } else {
      next.remove(module.id);
    }
    await widget.store.saveEnabledModules(next);
    await _syncSourceSites();
    if (mounted) _list.touch();
  }

  Future<Set<String>> _allIds() async {
    final modules = await widget.repository.modules();
    return {
      for (final module in modules)
        if (module.installed) module.id,
    };
  }

  Future<void> _remove(SourceModule module) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('卸载 ${module.name}？'),
        content: const Text('卸载后该站源的剧集不会出现在剧库中，已下载的视频保留。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('卸载'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await widget.repository.removeModule(module.id);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('卸载失败：$error')));
    }
    await _refreshAndSync();
  }
}
