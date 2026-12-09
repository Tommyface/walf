import '../../domain/app_build.dart';
import '../../data/background_downloads.dart';
import '../../data/core_bridge.dart';
import '../../data/diary_service.dart';
import '../../data/local/local_store.dart';
import '../../ui/components/widgets.dart';
import '../../ui/theme/app_theme.dart';
import '../../ui/theme/design_tokens.dart';
import '../../ui/screens/lan_screen.dart';
import '../../ui/screens/modules_screen.dart';
import '../../ui/screens/profiles_screen.dart';
import '../../ui/screens/resource_settings_screen.dart';
import '../../ui/screens/sources_screen.dart';
import 'dart:convert';
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../../app/page_route.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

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
              if (widget.onOpenHistory != null)
                ListTile(
                  key: const ValueKey('settings-recent-watch-entry'),
                  leading: const Icon(Icons.history_rounded),
                  title: const Text('最近观看'),
                  subtitle: const Text('查看观看记录与继续播放'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: widget.onOpenHistory,
                ),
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
              ListTile(
                leading: const Icon(Icons.extension_outlined),
                title: const Text('站源模块'),
                subtitle: const Text('运行时加载的 JS 站源，安装后无需重装应用'),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => Navigator.push(
                  context,
                  WeftPageRoute<void>(
                    builder: (_) => ModulesScreen(
                      repository: widget.repository,
                      store: widget.store,
                    ),
                  ),
                ),
              ),
              ListTile(
                key: const ValueKey('theme-setting'),
                leading: const Icon(Icons.palette_outlined),
                title: const Text('外观主题'),
                subtitle: Text(AppTheme.label(widget.store.themeMode)),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: _chooseTheme,
              ),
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
