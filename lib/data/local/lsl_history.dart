part of 'local_store.dart';

extension LocalStoreHistory on LocalStore {
  Future<void> saveWatch(WatchEntry entry) {
    final epoch = _epoch;
    return _queue(() async {
      if (!allowsSource(entry.drama.source) || epoch != _epoch) return;
      final previous = _history[entry.drama.id]?.drama;
      final current = previous == null
          ? entry
          : WatchEntry(
              drama: previous.merge(entry.drama),
              episode: entry.episode,
              position: entry.position,
              duration: entry.duration,
              updatedAt: entry.updatedAt,
            );
      final entries = Map.of(_history)..[entry.drama.id] = current;
      final sorted = entries.values.toList()
        ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
      final following = _followStates[entry.drama.id];
      final states = Map.of(_followStates);
      final favorites = Map.of(_favorites);
      if (following != null) {
        states[entry.drama.id] = following.afterPlayback(current);
        favorites[entry.drama.id] = favorites[entry.drama.id]!.merge(
          current.drama,
        );
      }
      await _commit({
        _key('history'): jsonEncode(
          sorted.take(300).map((entry) => entry.toJson()).toList(),
        ),
        if (following != null) ...{
          _key('followStates'): _encodeFollowStates(states),
          _key('favorites'): jsonEncode(
            favorites.values.map((entry) => entry.toJson()).toList(),
          ),
        },
      }, syncUrgent: false);
      _history
        ..clear()
        ..addEntries(
          sorted.take(300).map((item) => MapEntry(item.drama.id, item)),
        );
      if (following != null) {
        _followStates[entry.drama.id] = states[entry.drama.id] as FollowState;
        _favorites[entry.drama.id] = favorites[entry.drama.id]!;
      }
      await _mirrorWatch(current);
      _lanDocumentCache = null;
      _notify();
    });
  }

  Future<void> _mirrorWatch(WatchEntry entry, {String scope = 'online'}) async {
    final store = _library;
    if (store == null) return;
    try {
      await store.saveWatch(entry, scope: scope);
    } catch (_) {
      _failures++;
    }
  }

  WatchEntry? mediaWatched(String id) {
    if (!canDownload) return null;
    try {
      final data = jsonDecode(_string(_key('mediaHistory')) ?? '{}') as Map;
      final entry = data[id] == null
          ? null
          : WatchEntry.fromJson(Map<String, dynamic>.from(data[id] as Map));
      return entry != null && allowsSource(entry.drama.source) ? entry : null;
    } catch (_) {
      return null;
    }
  }

  Future<void> saveMediaWatch(String id, WatchEntry entry) {
    final epoch = _epoch;
    return _queue(() async {
      if (!canDownload ||
          !allowsSource(entry.drama.source) ||
          epoch != _epoch) {
        return;
      }
      final data = jsonDecode(_string(_key('mediaHistory')) ?? '{}') as Map;
      data.remove(id);
      data[id] = entry.toJson();
      while (data.length > 300) {
        data.remove(data.keys.first);
      }
      await _commit({_key('mediaHistory'): jsonEncode(data)});
      await _mirrorWatch(entry, scope: 'local:$id');
    });
  }

  Future<void> clearHistory() {
    final epoch = _epoch;
    return _queue(() async {
      if (locked || epoch != _epoch) return;
      await _commit(
        {},
        remove: [_key('history')],
        clearSyncProgress: {..._history.keys, ...lanDocument.records.keys},
      );
      await _mirrorClearHistory();
      _loadLibrary();
      _notify();
    });
  }

  Future<void> removeHistory(String id) {
    final epoch = _epoch;
    return _queue(() async {
      if (watched(id) == null || epoch != _epoch) return;
      final entries = Map.of(_history)..remove(id);
      await _commit(
        {
          _key('history'): jsonEncode(
            entries.values.map((entry) => entry.toJson()).toList(),
          ),
        },
        clearSyncProgress: {id},
      );
      await _mirrorRemoveHistory(id);
      _loadLibrary();
      _notify();
    });
  }

  Future<void> _mirrorClearHistory() async {
    try {
      await _library?.clearHistory();
    } catch (_) {
      _failures++;
    }
  }

  Future<void> _mirrorRemoveHistory(String id) async {
    try {
      await _library?.removeHistory(id);
    } catch (_) {
      _failures++;
    }
  }

  Future<void> refreshDrama(Drama drama) =>
      _refreshDramas([drama], cacheSeriesCandidates: false);

  Future<void> refreshDramas(Iterable<Drama> dramas) =>
      _refreshDramas(dramas, cacheSeriesCandidates: true);

  Future<void> _refreshDramas(
    Iterable<Drama> dramas, {
    required bool cacheSeriesCandidates,
  }) {
    final epoch = _epoch;
    final updates = dramas.toList();
    if (updates.isEmpty) return Future<void>.value();
    // 快速预筛：首屏几十部剧里，通常只有追剧中的、看过的、红果系列候选
    // 这几类才需要更新。原实现不管有没有关系，先 `Map.of()` 拷贝四张表
    // （可能上千条）再逐条比对，最后还要 jsonEncode 两遍全量比较。
    // 这里先在队列外筛一遍，全都无关就直接返回，不进串行队列也不写盘。
    final relevant = updates.where(
      (drama) =>
          _favorites.containsKey(drama.id) ||
          _history.containsKey(drama.id) ||
          (cacheSeriesCandidates && drama.source == SourceSite.hongguo.id),
    );
    if (relevant.isEmpty) return Future<void>.value();
    return _queue(() async {
      if (locked || epoch != _epoch) return;
      final changes = <String, Object>{};
      PerfMark.wrap('refresh', () {
        final favorites = Map.of(_favorites);
        final history = Map.of(_history);
        final states = Map.of(_followStates);
        final seriesCandidates = Map.of(_seriesCandidates);
        for (final drama in updates) {
          if (!allowsSource(drama.source)) continue;
          if (cacheSeriesCandidates && drama.source == SourceSite.hongguo.id) {
            seriesCandidates[drama.id] = (seriesCandidates[drama.id] ?? drama)
                .merge(drama);
          }
          final favorite = favorites[drama.id];
          if (favorite != null) {
            favorites[drama.id] = favorite.merge(drama);
            states[drama.id] = states[drama.id]!.observe(favorites[drama.id]!);
          }
          final watched = history[drama.id];
          if (watched != null) {
            history[drama.id] = WatchEntry(
              drama: watched.drama.merge(drama),
              episode: watched.episode,
              position: watched.position,
              duration: watched.duration,
              updatedAt: watched.updatedAt,
            );
          }
        }
        final candidates = <String, Drama>{
          for (final entry in history.values) entry.drama.id: entry.drama,
          ...favorites,
          for (final drama in updates)
            if (allowsSource(drama.source)) drama.id: drama,
        };
        for (final state in states.values) {
          for (final notice in state.seriesSeasons.values) {
            candidates.putIfAbsent(
              notice.id,
              () => Drama(
                id: notice.id,
                source: SourceSite.hongguo.id,
                sourceId: notice.id.substring(SourceSite.hongguo.id.length + 1),
                title: notice.title,
              ),
            );
          }
        }
        final favoriteIds = favorites.keys.toSet();
        for (final favorite in favorites.values) {
          if (favorite.source != SourceSite.hongguo.id ||
              states[favorite.id] == null) {
            continue;
          }
          states[favorite.id] = observeHongguoSeriesSeasons(
            anchor: favorite,
            state: states[favorite.id]!,
            candidates: candidates.values,
            favoriteIds: favoriteIds,
          );
        }
        final favoriteJson = jsonEncode(
          favorites.values.map((entry) => entry.toJson()).toList(),
        );
        final historyJson = jsonEncode(
          history.values.map((entry) => entry.toJson()).toList(),
        );
        final statesJson = _encodeFollowStates(states);
        final seriesCandidateJson = cacheSeriesCandidates
            ? jsonEncode(
                (seriesCandidates.values.toList()
                      ..sort((a, b) => a.id.compareTo(b.id)))
                    .take(2000)
                    .map((entry) => entry.toJson())
                    .toList(),
              )
            : null;
        if (favoriteJson !=
            jsonEncode(
              _favorites.values.map((entry) => entry.toJson()).toList(),
            )) {
          changes[_key('favorites')] = favoriteJson;
        }
        if (historyJson !=
            jsonEncode(_history.values.map((entry) => entry.toJson()).toList())) {
          changes[_key('history')] = historyJson;
        }
        if (statesJson != _encodeFollowStates(_followStates)) {
          changes[_key('followStates')] = statesJson;
        }
        if (seriesCandidateJson != null &&
            seriesCandidateJson !=
                jsonEncode(
                  (_seriesCandidates.values.toList()
                        ..sort((a, b) => a.id.compareTo(b.id)))
                      .take(2000)
                      .map((entry) => entry.toJson())
                      .toList(),
                )) {
          changes[_key('seriesCandidates')] = seriesCandidateJson;
        }
      });
      if (changes.isEmpty) return;
      await _commit(changes);
      _loadLibrary();
      _notify();
    });
  }
}
