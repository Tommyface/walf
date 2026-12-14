part of 'modules_screen.dart';

extension Modules2 on _ModulesScreenState {
  Future<void> _refreshAndSync() async {
    final modules = await _load(force: true);
    if (modules == null) return;
    await _syncSourceSites(modules);
  }

  Widget _body(ThemeData theme) {
    if (_loading) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const CircularProgressIndicator(),
            const SizedBox(height: 16),
            const Text('正在读取模块列表…'),
            const SizedBox(height: 8),
            TextButton(
              onPressed: () => _load(force: true),
              child: const Text('再试一次'),
            ),
          ],
        ),
      );
    }
    if (_error != null) {
      return ListView(
        padding: const EdgeInsets.all(24),
        children: [
          Text('读取模块失败：$_error', textAlign: TextAlign.center),
          const SizedBox(height: 16),
          Center(child: FilledButton(onPressed: _load, child: const Text('重试'))),
        ],
      );
    }
    if (_modules.isEmpty) {
      return ListView(
        padding: const EdgeInsets.all(24),
        children: [
          Icon(
            Icons.extension_outlined,
            size: 56,
            color: theme.colorScheme.outline,
          ),
          const SizedBox(height: 16),
          Text(
            '还没有安装站源模块',
            textAlign: TextAlign.center,
            style: theme.textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          Text(
            '站源模块是运行时加载的 JS 脚本，安装后立即生效，不需要重新安装应用。\n'
            '模块压缩包内需包含 manifest.json 与 main.js。',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 20),
          Center(
            child: FilledButton.icon(
              onPressed: _installFromUrl,
              icon: const Icon(Icons.link),
              label: const Text('从清单地址安装'),
            ),
          ),
          const SizedBox(height: 8),
          Center(
            child: FilledButton.icon(
              onPressed: _install,
              icon: const Icon(Icons.add),
              label: const Text('选择模块压缩包'),
            ),
          ),
        ],
      );
    }
    final visible = _modules.where((module) => !module.disabled).toList();
    final hidden = _modules.where((module) => module.disabled).toList();
    final enabledCount = visible
        .where((m) => widget.store.enabledModules?.contains(m.id) ?? true)
        .length;
    final brokenCount = _modules.length - visible.length;
    return ListView.separated(
      itemCount: visible.length + 1 + (hidden.isEmpty ? 0 : 1),
      separatorBuilder: (_, __) => const Divider(height: 1),
      itemBuilder: (context, index) {
        // 头部：统计 + 导入体检。设计稿把「几个在跑、几个坏了」放最上面，
        // 因为用户进这个页面最先想知道的是插件状态，不是一长串列表。
        if (index == 0) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ModuleStats(enabled: enabledCount, broken: brokenCount),
              if (_lastHealth != null)
                ImportHealthCard(
                  sites: _lastHealth!.sites,
                  usable: _lastHealth!.usable,
                  skipped: _lastHealth!.skipped,
                  detail: _lastHealth!.detail,
                ),
            ],
          );
        }
        if (index == visible.length + 1) {
          return ListTile(
            leading: const Icon(Icons.visibility_off_outlined),
            title: Text('已停用 ${hidden.length} 个站源'),
            subtitle: Text(
              hidden
                  .map((m) => '${m.name}：${m.disabledReason.isEmpty ? '长期不可用' : m.disabledReason}')
                  .join('\n'),
              maxLines: 6,
              overflow: TextOverflow.ellipsis,
            ),
          );
        }
        final module = visible[index - 1];
        final enabled = widget.store.enabledModules?.contains(module.id) ?? true;
        return ListTile(
          leading: const Icon(Icons.extension_outlined),
          title: Text(module.name),
          subtitle: Text(
            [
              if (module.builtin) '内置',
              module.id,
              if (module.version.isNotEmpty) 'v${module.version}',
              if (module.capabilities.isNotEmpty)
                module.capabilities.map(moduleCapabilityLabel).join('、'),
              if (module.description.isNotEmpty) module.description,
            ].join(' · '),
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
          ),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Switch(
                value: enabled,
                onChanged: (value) => _toggle(module, value),
              ),
              if (!module.builtin)
                IconButton(
                  tooltip: '卸载',
                  onPressed: () => _remove(module),
                  icon: const Icon(Icons.delete_outline),
                ),
            ],
          ),
        );
      },
    );
  }
}
