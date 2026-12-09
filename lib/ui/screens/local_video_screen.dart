import 'dart:io';

import 'package:flutter/material.dart';

import '../../app/page_route.dart';

import '../../data/core_bridge.dart';
import '../../data/local_file_repository.dart';
import '../../data/local/local_store.dart';
import '../../data/local_video.dart';
import '../../data/local_video_library.dart';
import '../../domain/models.dart';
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
