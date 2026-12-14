part of 'local_store.dart';

extension LocalStoreLibrary on LocalStore {
  void _loadLibrary() {
    _lanDocumentCache = null;
    _history.clear();
    _favorites.clear();
    _followStates.clear();
    _seriesCandidates.clear();
    if (_configurationError != null) return;
    for (final row in readJsonList(_string(_key('history')))) {
      try {
        final entry = WatchEntry.fromJson(row);
        _history[entry.drama.id] = entry;
      } catch (_) {}
    }
    for (final row in readJsonList(_string(_key('favorites')))) {
      try {
        final drama = Drama.fromJson(row);
        _favorites[drama.id] = drama;
      } catch (_) {}
    }
    // 收藏（星标）独立于追剧，单独从 starred 键加载。
    _starred.clear();
    for (final row in readJsonList(_string(_key('starred')))) {
      try {
        final drama = Drama.fromJson(row);
        _starred[drama.id] = drama;
      } catch (_) {}
    }
    Map<String, dynamic> states = {};
    try {
      states = Map<String, dynamic>.from(
        jsonDecode(_string(_key('followStates')) ?? '{}') as Map,
      );
    } catch (_) {}
    for (final drama in _favorites.values) {
      try {
        _followStates[drama.id] = FollowState.fromJson(
          Map<String, dynamic>.from(states[drama.id] as Map),
        );
      } catch (_) {
        _followStates[drama.id] = FollowState.initial(
          drama,
          _history[drama.id],
        );
      }
    }
    for (final row in readJsonList(_string(_key('seriesCandidates')))) {
      try {
        final drama = Drama.fromJson(row);
        if (drama.source == SourceSite.hongguo.id) {
          _seriesCandidates[drama.id] = drama;
        }
      } catch (_) {}
    }
    _applyLibrary();
  }

  /// 读优先 drift：drift 有数据就覆盖 SP 的内存镜像，drift 为空则保留 SP 结果。
  ///
  /// 迁移期双写，两边应当一致；出现不一致时以 drift 为准（它是新的事实来源），
  /// 但**不清 SP**——回滚时旧路径还能读到完整数据。
  void _applyLibrary() {
    final store = _library;
    if (store == null) return;
    if (store.favoriteIndex.isNotEmpty) {
      _favorites
        ..clear()
        ..addAll(store.favoriteIndex);
      _followStates.clear();
      for (final drama in _favorites.values) {
        _followStates[drama.id] =
            store.following(drama.id) ??
            FollowState.initial(drama, store.watched(drama.id));
      }
    }
    final rows = store.history;
    if (rows.isNotEmpty) {
      _history
        ..clear()
        ..addEntries(rows.map((entry) => MapEntry(entry.drama.id, entry)));
    }
  }

  List<WatchEntry> get history =>
      _history.values
          .where((entry) => allowsSource(entry.drama.source))
          .toList()
        ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));

  List<Drama> get favorites => _favorites.values
      .where((drama) => allowsSource(drama.source))
      .toList()
      .reversed
      .toList();

}
