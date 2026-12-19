part of 'local_video_screen.dart';

extension Localvideo1 on _LocalVideoScreenState {



  void _onLibraryChanged() {
    if (mounted) setState(() {});
  }

  List<LocalVideoItem> get _visible {
    final filtered = filterLocalVideos(
      _library.items,
      query: _query,
      folder: _folder,
    );
    return sortLocalVideos(filtered, _sort);
  }

  void _play(LocalVideoItem item) {
    final drama = Drama(
      id: 'local:${item.path}',
      source: 'local',
      title: item.name,
      cover: _library.thumbFor(item),
      episodes: 1,
    );
    final detail = DramaDetail(drama, [
      Episode({
        'id': 'local:0',
        'title': item.name,
        'currentEpisode': 1,
      }, 1),
    ]);
    Navigator.of(context).push(
      WeftPageRoute(
        builder: (_) => PlayerScreen(
          detail: detail,
          initialIndex: 0,
          repository: LocalFileRepository(
            widget.repository,
            widget.store,
            item.path,
          ),
          store: widget.store,
          localOnly: true,
          allowOnlineFallback: false,
        ),
      ),
    );
  }

  Future<void> _rescan() async {
    final granted = await _library.ensurePermission();
    if (!mounted) return;
    if (!granted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('未获得视频权限，请到系统设置允许')),
      );
      return;
    }
    await _library.scan();
  }

  void _showSortSheet() {
    showModalBottomSheet<void>(
      context: context,
      builder: (sheet) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final sort in LocalVideoSort.values)
              ListTile(
                leading: Icon(
                  sort == _sort
                      ? Icons.radio_button_checked
                      : Icons.radio_button_unchecked,
                  color: sort == _sort
                      ? Theme.of(context).colorScheme.primary
                      : null,
                ),
                title: Text(sort.label),
                onTap: () {
                  setState(() => _sort = sort);
                  Navigator.of(sheet).pop();
                },
              ),
          ],
        ),
      ),
    );
  }

  List<Widget> _toolButtons() => [
    IconButton(
      tooltip: _grid ? '列表视图' : '网格视图',
      icon: Icon(_grid ? Icons.view_list_rounded : Icons.grid_view),
      onPressed: () => setState(() => _grid = !_grid),
    ),
    IconButton(
      tooltip: '排序',
      icon: const Icon(Icons.sort_rounded),
      onPressed: _showSortSheet,
    ),
    IconButton(
      tooltip: '重新扫描',
      icon: const Icon(Icons.refresh_rounded),
      onPressed: _library.scanning ? null : _rescan,
    ),
  ];

  List<String> get _folders {
    final list = _library.folders;
    return list.length <= 1 ? const [] : list;
  }

  Widget _banner(
    ColorScheme colors, {
    required IconData icon,
    required String text,
    required String action,
    required VoidCallback onTap,
  }) => Container(
    margin: const EdgeInsets.fromLTRB(16, 4, 16, 4),
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
    decoration: BoxDecoration(
      color: colors.surfaceContainerHighest,
      borderRadius: BorderRadius.circular(10),
    ),
    child: Row(
      children: [
        Icon(icon, size: 18, color: colors.primary),
        const SizedBox(width: 8),
        Expanded(
          child: Text(text, style: const TextStyle(fontSize: 12)),
        ),
        TextButton(onPressed: onTap, child: Text(action)),
      ],
    ),
  );

  Widget _body(List<LocalVideoItem> items, ColorScheme colors) {
    if (!_library.ready) {
      return const Center(child: CircularProgressIndicator());
    }
    if (items.isEmpty) {
      return _empty(colors);
    }
    if (_grid) {
      return GridView.builder(
        controller: _scroll,
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: 220,
          mainAxisSpacing: 12,
          crossAxisSpacing: 12,
          childAspectRatio: .78,
        ),
        itemCount: items.length,
        // 用 path 而不是 id：id 来自 MediaStore，文件系统补漏进来的条目
        // id 恒为 0，全用 0 做 key 等于没有 key。
        itemBuilder: (context, index) => KeyedSubtree(
          key: ValueKey('local-video-grid-${items[index].path}'),
          child: _gridCard(items[index], colors),
        ),
      );
    }
    return ListView.separated(
      controller: _scroll,
      padding: const EdgeInsets.only(bottom: 24),
      itemCount: items.length,
      separatorBuilder: (_, _) => const Divider(height: 1),
      itemBuilder: (context, index) => KeyedSubtree(
        key: ValueKey('local-video-row-${items[index].path}'),
        child: _listRow(items[index], colors),
      ),
    );
  }

  Widget _empty(ColorScheme colors) => Center(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.video_library_outlined, size: 48, color: colors.outline),
        const SizedBox(height: 12),
        Text(
          _library.granted ? '还没有扫描到本地视频' : '需要「照片和视频」权限',
          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 6),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 32),
          child: Text(
            _library.granted
                ? '检查设备里是否有视频文件，或点重新扫描'
                : '授予权限后才能发现本设备所有视频',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 12, color: colors.onSurfaceVariant),
          ),
        ),
        const SizedBox(height: 16),
        FilledButton(
          onPressed: _rescan,
          child: Text(_library.granted ? '重新扫描' : '授予权限'),
        ),
      ],
    ),
  );
}
