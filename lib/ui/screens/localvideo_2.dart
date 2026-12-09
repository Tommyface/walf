part of 'local_video_screen.dart';

extension Localvideo2 on _LocalVideoScreenState {
  Widget _gridCard(LocalVideoItem item, ColorScheme colors) {
    _library.loadThumbnails([item]);
    final thumb = _library.thumbFor(item);
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: () => _play(item),
      onLongPress: () => _actions(item),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Container(color: colors.surfaceContainerHighest),
                  if (thumb.isNotEmpty)
                    Image.file(
                      File(thumb),
                      fit: BoxFit.cover,
                      cacheWidth: 420,
                      errorBuilder: (_, _, _) => _placeholder(colors, item),
                    )
                  else
                    _placeholder(colors, item),
                  if (item.displayDuration.isNotEmpty)
                    Positioned(
                      right: 6,
                      bottom: 6,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 5,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: .68),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Text(
                          item.displayDuration,
                          style: const TextStyle(
                            fontSize: 10,
                            color: Colors.white,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            item.name,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 12, height: 1.25),
          ),
        ],
      ),
    );
  }

  Widget _placeholder(ColorScheme colors, LocalVideoItem item) => Center(
    child: Icon(
      Icons.movie_outlined,
      size: 28,
      color: colors.outlineVariant,
    ),
  );

  Widget _listRow(LocalVideoItem item, ColorScheme colors) {
    _library.loadThumbnails([item]);
    final thumb = _library.thumbFor(item);
    return ListTile(
      leading: ClipRRect(
        borderRadius: BorderRadius.circular(6),
        child: SizedBox(
          width: 64,
          height: 40,
          child: thumb.isNotEmpty
              ? Image.file(
                  File(thumb),
                  fit: BoxFit.cover,
                  cacheWidth: 160,
                  errorBuilder: (_, _, _) => _placeholder(colors, item),
                )
              : _placeholder(colors, item),
        ),
      ),
      title: Text(
        item.name,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontSize: 13),
      ),
      subtitle: Text(
        [
          if (item.displayDuration.isNotEmpty) item.displayDuration,
          if (item.displaySize.isNotEmpty) item.displaySize,
          if (item.folder.isNotEmpty) item.folder,
        ].join(' · '),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontSize: 11),
      ),
      trailing: const Icon(Icons.play_circle_outline, size: 22),
      onTap: () => _play(item),
      onLongPress: () => _actions(item),
    );
  }

  void _actions(LocalVideoItem item) {
    showModalBottomSheet<void>(
      context: context,
      builder: (sheet) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.play_arrow_rounded),
              title: const Text('播放'),
              onTap: () {
                Navigator.of(sheet).pop();
                _play(item);
              },
            ),
            ListTile(
              leading: const Icon(Icons.info_outline),
              title: const Text('文件信息'),
              subtitle: Text(
                '${item.path}\n'
                '${item.displaySize} · ${item.displayDuration} · '
                '${item.width}x${item.height}',
                maxLines: 4,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            ListTile(
              leading: const Icon(Icons.playlist_remove_rounded),
              title: const Text('从列表移除'),
              onTap: () {
                Navigator.of(sheet).pop();
                _library.removeAt(item);
              },
            ),
          ],
        ),
      ),
    );
  }
}
