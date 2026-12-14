part of 'local_store.dart';

/// 收藏（星标）：与「追剧」完全独立的手动收藏清单。
///
/// 追剧走 favorites + FollowState（详情页「加入追剧」，带更新提醒）；
/// 收藏只是"我喜欢这部剧"的标记，不涉及观看进度或更新状态。
/// 两者数据分开存（starred vs favorites），互不干扰。
extension LocalStoreStarred on LocalStore {
  static const _starredKey = 'starred';
  static const _maxStarred = 20000;

  bool isStarred(String id) =>
      _starred[id] != null && allowsSource(_starred[id]!.source);

  /// 收藏清单，按收藏时间倒序（Map 插入顺序：新加入的在前）。
  List<Drama> get starredDramas => [
    for (final entry in _starred.values.toList().reversed)
      if (allowsSource(entry.source)) entry,
  ];

  int get starredCount => starredDramas.length;

  Future<void> toggleStar(Drama drama) {
    final epoch = _epoch;
    return _queue(() async {
      if (!allowsSource(drama.source) || epoch != _epoch) return;
      final entries = Map<String, Drama>.of(_starred);
      if (entries.containsKey(drama.id)) {
        entries.remove(drama.id);
      } else {
        if (entries.length >= _maxStarred) {
          throw StateError('收藏数量已达上限，请先整理收藏');
        }
        entries[drama.id] = drama;
      }
      await _commit({
        _key(_starredKey): jsonEncode(
          entries.values.map((entry) => entry.toJson()).toList(),
        ),
      });
      _loadLibrary();
      _notify();
    });
  }

  Future<void> removeStar(String id) {
    final epoch = _epoch;
    return _queue(() async {
      if (epoch != _epoch || !_starred.containsKey(id)) return;
      final entries = Map<String, Drama>.of(_starred)..remove(id);
      await _commit({
        _key(_starredKey): jsonEncode(
          entries.values.map((entry) => entry.toJson()).toList(),
        ),
      });
      _loadLibrary();
      _notify();
    });
  }
}
