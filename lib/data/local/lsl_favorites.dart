part of 'local_store.dart';

extension LocalStoreFavorites on LocalStore {
  WatchEntry? watched(String id) {
    WatchEntry? entry = _history[id];
    if (entry == null && isFavorite(id)) {
      try {
        entry = lanDocument.records[id]?.watch;
      } catch (_) {}
    }
    return entry != null && allowsSource(entry.drama.source) ? entry : null;
  }

  /// 永远先取当前源自己的记录；没有时按保守标题键回落到其他源的记录。
  WatchEntry? watchedFor(Drama drama) {
    final exact = watched(drama.id);
    if (exact != null) return exact;
    final key = dramaTitleKey(drama.title);
    if (key.isEmpty) return null;
    WatchEntry? best;
    void consider(WatchEntry? entry) {
      if (entry == null || entry.drama.id == drama.id) return;
      if (!allowsSource(entry.drama.source)) return;
      if (drama.episodes > 0 && entry.episode > drama.episodes) return;
      if (dramaTitleKey(entry.drama.title) != key) return;
      if (best == null || entry.updatedAt.isAfter(best!.updatedAt)) {
        best = entry;
      }
    }

    for (final entry in _history.values) {
      consider(entry);
    }
    try {
      for (final record in lanDocument.records.values) {
        if (isFavorite(record.id)) consider(record.watch);
      }
    } catch (_) {}
    return best;
  }

  bool isFavorite(String id) =>
      _favorites[id] != null && allowsSource(_favorites[id]!.source);

  FollowState? following(String id) =>
      isFavorite(id) ? _followStates[id] : null;

  List<Drama> seriesDramasFor(Drama anchor) {
    if (!allowsSource(SourceSite.hongguo.id) ||
        anchor.source != SourceSite.hongguo.id) {
      return const [];
    }
    final items = <String, Drama>{};
    for (final drama in _seriesCandidates.values) {
      if (allowsSource(drama.source)) items[drama.id] = drama;
    }
    for (final drama in _favorites.values) {
      if (allowsSource(drama.source)) items[drama.id] = drama;
    }
    for (final entry in _history.values) {
      if (allowsSource(entry.drama.source)) items[entry.drama.id] = entry.drama;
    }
    final notices = <SeriesSeasonNotice>[
      ...?_followStates[anchor.id]?.seriesSeasons.values,
      for (final state in _followStates.values)
        if (state.seriesSeasons.containsKey(anchor.id))
          state.seriesSeasons[anchor.id]!,
    ];
    for (final notice in notices) {
      items.putIfAbsent(
        notice.id,
        () => Drama(
          id: notice.id,
          source: SourceSite.hongguo.id,
          sourceId: notice.id.substring(SourceSite.hongguo.id.length + 1),
          title: notice.title,
        ),
      );
    }
    final current = items.remove(anchor.id) ?? anchor;
    final rest = items.values.toList()
      ..sort((a, b) => naturalTitleCompare(a.title, b.title));
    return [current, ...rest];
  }

  Future<void> toggleFavorite(Drama drama) {
    final epoch = _epoch;
    return _queue(() async {
      if (!allowsSource(drama.source) || epoch != _epoch) return;
      final entries = Map.of(_favorites);
      final states = Map.of(_followStates);
      if (entries.containsKey(drama.id)) {
        entries.remove(drama.id);
        states.remove(drama.id);
      } else {
        if (entries.length >= 20000) throw StateError('追剧数量已达上限，请先整理追剧');
        entries[drama.id] = drama;
        states[drama.id] = FollowState.initial(drama, _history[drama.id]);
      }
      await _commit({
        _key('favorites'): jsonEncode(
          entries.values.map((entry) => entry.toJson()).toList(),
        ),
        _key('followStates'): _encodeFollowStates(states),
      });
      await _mirrorFavorite(drama, entries.containsKey(drama.id));
      _loadLibrary();
      _notify();
    });
  }

  /// 双写 drift：迁移期两边都写，读优先 drift。
  Future<void> _mirrorFavorite(Drama drama, bool added) async {
    final store = _library;
    if (store == null) return;
    try {
      if (added) {
        await store.putFavorite(
          drama,
          _followStates[drama.id] ?? FollowState.initial(drama, _history[drama.id]),
        );
      } else {
        await store.toggleFavorite(drama);
      }
    } catch (_) {
      _failures++;
    }
  }

  String _encodeFollowStates(Map<String, FollowState> states) => jsonEncode({
    for (final entry in states.entries) entry.key: entry.value.toJson(),
  });

  Future<void> setFollowStatus(Drama drama, FollowStatus status) {
    final epoch = _epoch;
    return _queue(() async {
      if (!allowsSource(drama.source) || epoch != _epoch) return;
      if (!_favorites.containsKey(drama.id) && _favorites.length >= 20000) {
        throw StateError('追剧数量已达上限，请先整理追剧');
      }
      final current = _favorites[drama.id]?.merge(drama) ?? drama;
      final entries = Map.of(_favorites)..[drama.id] = current;
      final state =
          (_followStates[drama.id] ??
                  FollowState.initial(current, _history[drama.id]))
              .observe(current)
              .withStatus(status);
      final states = Map.of(_followStates)..[drama.id] = state;
      await _commit({
        _key('favorites'): jsonEncode(
          entries.values.map((entry) => entry.toJson()).toList(),
        ),
        _key('followStates'): _encodeFollowStates(states),
      });
      await _mirrorFavorite(current, true);
      _loadLibrary();
      _notify();
    });
  }

  Future<void> _mirrorFollowState(String id, FollowState state) async {
    final store = _library;
    if (store == null) return;
    try {
      await store.setFollowState(id, state);
    } catch (_) {
      _failures++;
    }
  }

  Future<void> markUpdatesRead(String id) {
    final epoch = _epoch;
    return _queue(() async {
      if (!isFavorite(id) || epoch != _epoch) return;
      final states = Map.of(_followStates)
        ..[id] = _followStates[id]!.markRead();
      await _commit({_key('followStates'): _encodeFollowStates(states)});
      await _mirrorFollowState(id, states[id]!);
      _loadLibrary();
      _notify();
    });
  }

  Future<void> markSeriesSeasonRead(String id, String seasonId) {
    final epoch = _epoch;
    return _queue(() async {
      if (!isFavorite(id) || epoch != _epoch) return;
      final current = _followStates[id]!;
      final updated = current.markSeriesSeasonRead(seasonId);
      if (identical(current, updated)) return;
      final states = Map.of(_followStates)..[id] = updated;
      await _commit({_key('followStates'): _encodeFollowStates(states)});
      await _mirrorFollowState(id, states[id]!);
      _loadLibrary();
      _notify();
    });
  }
}
