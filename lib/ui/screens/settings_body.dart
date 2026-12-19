part of 'settings_screen.dart';



class _SettingsScreenState extends State<SettingsScreen> {
  bool _busy = false;
  String? _message;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: widget.store,
    builder: (_, _) {
      final body = Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              // v5：内嵌为 tab 时补一个标题（非内嵌模式由 AppBar 提供）。
              if (widget.embedded)
                const Padding(
                  padding: EdgeInsets.only(bottom: 6),
                  child: Text(
                    '设置',
                    style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
                  ),
                ),
              // v5①：空态引导——无可用站源时把用户导向插件入口。
              if (widget.store.sources.isEmpty)
                Card(
                  key: const ValueKey('settings-empty-source-guide'),
                  color: DramaX.warn.withAlpha(28),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                    side: BorderSide(color: DramaX.warn.withAlpha(90)),
                  ),
                  child: ListTile(
                    leading: Icon(Icons.info_outline, color: DramaX.warn),
                    title: Text(
                      '暂无可用站源',
                      style: TextStyle(color: DramaX.warn, fontWeight: FontWeight.w700),
                    ),
                    subtitle: const Text('联系管理员，或从下方导入播放源插件'),
                    trailing: const Text('去导入', style: TextStyle(color: DramaX.warn)),
                    onTap: () => Navigator.push<void>(
                      context,
                      WeftPageRoute<void>(
                        builder: (_) => ModulesScreen(
                          repository: widget.repository,
                          store: widget.store,
                        ),
                      ),
                    ),
                  ),
                ),
              SectionHeader(title: '播放与站源', topGap: 4),
              // v5②：播放源插件入口首屏前置（核心差异化），保留原「站源模块」项作为详配。
              Card(
                key: const ValueKey('settings-plugin-entry'),
                clipBehavior: Clip.antiAlias,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(15),
                ),
                child: Ink(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: [
                        DramaX.ok.withAlpha(60),
                        DramaX.purple.withAlpha(50),
                      ],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                  ),
                  child: ListTile(
                    leading: Container(
                      width: 42,
                      height: 42,
                      decoration: BoxDecoration(
                        gradient: const LinearGradient(
                          colors: [DramaX.ok, Color(0xFF28A745)],
                        ),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Icon(Icons.extension_rounded, color: Colors.white),
                    ),
                    title: Row(
                      children: [
                        const Text(
                          '播放源插件',
                          style: TextStyle(fontWeight: FontWeight.w700),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: DramaX.brand,
                            borderRadius: BorderRadius.circular(5),
                          ),
                          child: const Text(
                            'NEW',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 9,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                      ],
                    ),
                    subtitle: const Text('导入 / 管理播放源插件，扩展可用片源与线路'),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () => Navigator.push<void>(
                      context,
                      WeftPageRoute<void>(
                        builder: (_) => ModulesScreen(
                          repository: widget.repository,
                          store: widget.store,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              // 「最近观看」原入口已删：与「我的」页的历史记录同源重复，
              // 观看记录统一从「我的 → 历史记录」进入。
              ListTile(
                key: const ValueKey('lan-settings'),
                leading: const Icon(Icons.devices_rounded),
                title: const Text('设备互联'),
                subtitle: const Text('局域网自动同步追剧与推送播放'),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => openLanSync(context),
              ),
              if (widget.repository.supportsSourceManagement)
                ListTile(
                  leading: const Icon(Icons.dns_outlined),
                  title: const Text('站源管理'),
                  subtitle: const Text('独立更新、连接与播放检测'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => Navigator.push(
                    context,
                    WeftPageRoute<void>(
                      builder: (_) => SourcesScreen(
                        repository: widget.repository,
                        store: widget.store,
                      ),
                    ),
                  ),
                ),
              // 「站源模块」原入口已删：它与上方「播放源插件」跳同一个
              // ModulesScreen，功能完全重复；导入/管理统一走醒目卡片入口。
              SectionHeader(title: '外观', topGap: 8),
              ListTile(
                key: const ValueKey('theme-setting'),
                leading: const Icon(Icons.palette_outlined),
                title: const Text('外观主题'),
                subtitle: Text(AppTheme.label(widget.store.themeMode)),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: _chooseTheme,
              ),
              SectionHeader(title: '其他', topGap: 8),
              ListTile(
                leading: const Icon(Icons.people_outline),
                title: const Text('用户管理'),
                subtitle: Text('当前：${widget.store.profile.name}'),
                onTap: () => Navigator.push(
                  context,
                  WeftPageRoute<void>(
                    builder: (_) => ProfilesScreen(store: widget.store),
                  ),
                ),
              ),
              ListTile(
                key: const ValueKey('diary-setting'),
                leading: const Icon(Icons.receipt_long_rounded),
                title: const Text('播放调试日记'),
                subtitle: const Text('查看并复制应用运行与播放器的详细事件日志'),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => DiaryService.showDiaryDialog(context),
              ),
              ListTile(
                key: const ValueKey('diagnostics-setting'),
                leading: const Icon(Icons.speed_rounded),
                title: const Text('聚合诊断'),
                subtitle: const Text('查看各站源耗时、成功率与缓存命中率'),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => Navigator.push(
                  context,
                  WeftPageRoute<void>(
                    builder: (_) =>
                        DiagnosticsScreen(repository: widget.repository),
                  ),
                ),
              ),
              SectionHeader(title: '缓存与存储', topGap: 8),
              if (widget.store.canDownload)
                ListTile(
                  leading: const Icon(Icons.download_outlined),
                  title: const Text('下载偏好'),
                  subtitle: Text(widget.store.downloadPreferences.qualityLabel),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => Navigator.push(
                    context,
                    WeftPageRoute<void>(
                      builder: (_) =>
                          DownloadPreferencesScreen(store: widget.store),
                    ),
                  ),
                ),
              if (widget.store.canDownload)
                ListTile(
                  leading: const Icon(Icons.folder_outlined),
                  title: const Text('下载目录与空间'),
                  subtitle: const Text('查看存储用量、迁移已下载文件'),
                  onTap: () => Navigator.push(
                    context,
                    WeftPageRoute<void>(
                      builder: (_) => StorageScreen(
                        repository: widget.repository,
                        store: widget.store,
                      ),
                    ),
                  ),
                ),
              // 详情缓存全清：站源改版后旧缓存会继续吐旧数据，
              // 按站源清在「站源管理」，这里是「一次全清」。
              ListTile(
                leading: const Icon(Icons.cleaning_services_outlined),
                title: const Text('清除全部详情缓存'),
                subtitle: const Text(
                  '详情缓存有 10 分钟热 / 6 小时冷两档；站源改版后旧缓存会吐旧数据',
                ),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: _busy ? null : _clearAllDetailCache,
              ),
              ListTile(
                key: const ValueKey('clear-cenc-cache'),
                leading: const Icon(Icons.movie_filter_outlined),
                title: const Text('清理解密缓存'),
                subtitle: const Text(
                  '红果等加密视频预解密后的临时 mp4；清了只是下次重播多等 3–5 秒',
                ),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: _busy ? null : _clearCencCache,
              ),
              if (widget.store.profile.admin) ...[
                ListTile(
                  leading: const Icon(Icons.settings_ethernet_rounded),
                  title: const Text('网络与资源'),
                  subtitle: const Text('代理、目录请求间隔、下载并发与站源目录'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => Navigator.push(
                    context,
                    WeftPageRoute<void>(
                      builder: (_) => ResourceSettingsScreen(
                        repository: widget.repository,
                        store: widget.store,
                      ),
                    ),
                  ),
                ),
                SwitchListTile(
                  value: widget.store.autoExport,
                  title: const Text('下载完成后自动导出 Emby'),
                  subtitle: const Text(
                    '在下载目录的 exports 中生成视频和海报 URL 元数据，可将该目录加入 Emby 媒体库。',
                  ),
                  onChanged: _busy
                      ? null
                      : (value) async {
                          try {
                            if (value) {
                              await BackgroundDownloads.ensureStarted();
                            }
                            await widget.store.setAutoExport(value);
                          } catch (error) {
                            if (mounted) {
                              setState(() => _message = error.toString());
                            }
                          }
                        },
                ),
                SwitchListTile(
                  value: widget.store.exportPosters,
                  title: const Text('同时导出海报文件'),
                  subtitle: const Text('默认只写海报 URL。源站海报需要解密或外部读取失败时可开启。'),
                  onChanged: _busy
                      ? null
                      : (value) => saveUserChange(
                          context,
                          () => widget.store.setExportPosters(value),
                        ),
                ),
                ListTile(
                  leading: const Icon(Icons.backup_outlined),
                  title: const Text('导出配置备份'),
                  subtitle: const Text('包含本地用户、追剧、历史和设置，不含视频文件'),
                  onTap: _busy ? null : () => _backup(false),
                ),
                ListTile(
                  leading: const Icon(Icons.restore),
                  title: const Text('恢复配置备份'),
                  onTap: _busy ? null : () => _backup(true),
                ),
              ],
              if (Platform.isIOS)
                const Padding(
                  padding: EdgeInsets.all(16),
                  child: Text('iOS 下载和媒体处理需要保持应用在前台；切到后台会暂停，回到前台后可继续。'),
                ),
              if (_busy) const LinearProgressIndicator(),
              if (_message != null)
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: SelectableText(_message!),
                ),
            ],
          ),
        ),
      );
      if (widget.embedded) return body;
      return Scaffold(
        appBar: AppBar(title: const Text('设置与备份')),
        body: body,
      );
    },
  );
}
