part of 'media_library.dart';

/// 持久化：写文件、存盘、完整性校验。
///
/// 三个方法都不带 @override，也不实现任何 mixin 抽象成员，可安全搬进 extension。
extension MediaLibraryPersist on MediaLibrary {
  Future<void> _writeText(File target, String content) async {
    await target.parent.create(recursive: true);
    final temporary = File('${target.path}.writing');
    await temporary.writeAsString(content, flush: true);
    await temporary.rename(target.path);
  }

  Future<void> _save() async {
    final content = jsonEncode({
      'items': _items.map((item) => item.toJson()).toList(),
      'skipped': _skipped.toList(),
      'showFolders': _showFolders,
      'specialNumbers': _specialNumbers,
    });
    if (utf8.encode(content).length > 16 * 1024 * 1024) {
      throw AppFailure('本地媒体记录已满，请先整理成品记录', severity: FailureSeverity.degraded);
    }
    await _writeText(File(path.join(root!, 'media-library.json')), content);
  }

  void _check() {
    if (_disposed ||
        _cancelled ||
        suspended ||
        !store.canDownload ||
        _taskEpoch != null && _taskEpoch != store.profileEpoch ||
        _taskSources.any((source) => !store.allowsSource(source))) {
      throw AppFailure('本地媒体处理已停止，原分集和恢复记录保留', severity: FailureSeverity.degraded);
    }
  }
}
