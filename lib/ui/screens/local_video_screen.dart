import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../app/page_route.dart';

import '../../data/core_bridge.dart';
import '../../data/diary_service.dart';
import '../../data/local_file_repository.dart';
import '../../data/local/local_store.dart';
import '../../data/local_video.dart';
import '../../data/local_video_library.dart';
import '../../domain/models.dart';
import '../../ui/components/local_tabs.dart';
import '../../ui/screens/player_screen.dart';
import '../../repository/app_repository.dart';


part 'localvideo_1.dart';
part 'localvideo_2.dart';

/// 本地视频：全设备扫描结果 + 一键播放（复用 PlayerScreen）。
class LocalVideoScreen extends StatefulWidget {
  const LocalVideoScreen({
    super.key,
    required this.repository,
    required this.store,
    this.embedded = false,
  });

  final AppRepository repository;
  final LocalStore store;
  final bool embedded;

  @override
  State<LocalVideoScreen> createState() => _LocalVideoScreenState();
}

class _LocalVideoScreenState extends State<LocalVideoScreen> {
  LocalVideoSort _sort = LocalVideoSort.recent;
  String _folder = '';
  bool _grid = true;
  String _query = '';

  /// 0 = 本地视频，1 = 离线缓存。设计稿把本地内容分成两个来源：
  /// 「我手机里本来就有的」和「这个 App 下的」，混在一起用户分不清删了会丢什么。
  int _localTab = 0;

  /// 离线缓存的总字节数，用来算容量条。懒加载——只有切到缓存栏才查。
  int _cachedBytes = 0;
  bool _cachedLoaded = false;

  @override
  void initState() {
    super.initState();
    _library = LocalVideoLibrary.current ?? LocalVideoLibrary();
    _library.addListener(_onLibraryChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_library.ready) {
        _library.initialize();
      }
    });
  }

  late final LocalVideoLibrary _library;
  final _search = TextEditingController();
  final _scroll = ScrollController();

  /// 设备总容量（用于容量条分母）。取不到时给 0，容量条会显示空条而不是崩。
  int _deviceBytes = 0;

  /// 查离线缓存占用。`repository.downloads()` 是异步的，这里只累加已完成任务的字节。
  Future<void> _loadCachedSize() async {
    try {
      final jobs = await widget.repository.downloads();
      final total = jobs.fold<int>(0, (sum, job) => sum + job.bytes);
      if (!mounted) return;
      setState(() {
        _cachedBytes = total;
        _cachedLoaded = true;
      });
    } catch (error, stackTrace) {
      // 缓存字节数拿不到时按 0 展示，不阻断页面；详情留痕便于查存储权限。
      DiaryService.add('[LocalVideo] 下载任务汇总失败: $error\n$stackTrace');
      if (!mounted) return;
      setState(() => _cachedLoaded = true);
    }
  }

  @override
  void dispose() {
    _library.removeListener(_onLibraryChanged);
    _search.dispose();
    _scroll.dispose();
    super.dispose();
  }






  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final items = _visible;
    return Scaffold(
      appBar: widget.embedded
          ? null
          : AppBar(title: const Text('本地视频'), actions: _toolButtons()),
      body: SafeArea(
        top: false,
        child: Column(
          children: [
          if (widget.embedded)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 6, 8, 2),
              child: Row(
                children: [
                  const Expanded(
                    child: Text(
                      '本地视频',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  ..._toolButtons(),
                ],
              ),
            ),
          if (!widget.embedded)
            LocalTabs(
              selected: _localTab,
              localCount: _library.items.length,
              cachedCount: 0,
              onSelect: (index) {
                setState(() => _localTab = index);
                if (index == 1 && !_cachedLoaded) _loadCachedSize();
              },
            ),
          if (!widget.embedded && _localTab == 1 && _cachedLoaded)
            StorageMeter(usedBytes: _cachedBytes, totalBytes: _deviceBytes),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: TextField(
              controller: _search,
              onChanged: (value) => setState(() => _query = value),
              decoration: InputDecoration(
                isDense: true,
                hintText: '搜索文件名或文件夹',
                prefixIcon: const Icon(Icons.search, size: 20),
                suffixIcon: _query.isEmpty
                    ? null
                    : IconButton(
                        icon: const Icon(Icons.close, size: 18),
                        onPressed: () {
                          _search.clear();
                          setState(() => _query = '');
                        },
                      ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide(color: colors.outlineVariant),
                ),
              ),
            ),
          ),
          if (_folders.isNotEmpty)
            SizedBox(
              height: 40,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                children: [
                  for (final folder in _folders)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: FilterChip(
                        label: Text(folder),
                        selected: _folder == folder,
                        onSelected: (selected) =>
                            setState(() => _folder = selected ? folder : ''),
                      ),
                    ),
                ],
              ),
            ),
          if (_library.scanning) const LinearProgressIndicator(minHeight: 2),
          if (_library.partialAccess) _banner(
            colors,
            icon: Icons.info_outline,
            text: '当前仅显示已授权的部分视频 · 去允许全部',
            action: '设置',
            onTap: _rescan,
          ),
          if (_library.error.isNotEmpty) _banner(
            colors,
            icon: Icons.error_outline,
            text: _library.error,
            action: '重试',
            onTap: _library.scan,
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                Text(
                  _library.status.isEmpty
                      ? '准备中'
                      : '${_library.status} · 显示 ${items.length}',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
                const Spacer(),
                if (_folder.isNotEmpty || _query.isNotEmpty)
                  TextButton(
                    onPressed: () {
                      _search.clear();
                      setState(() {
                        _query = '';
                        _folder = '';
                      });
                    },
                    child: const Text('清除筛选'),
                  ),
              ],
            ),
          ),
          Expanded(child: _body(items, colors)),
        ],
        ),
      ),
    );
  }









}
