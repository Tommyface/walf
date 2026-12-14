import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:path/path.dart' as path;

import '../../data/follow_state.dart';
import '../../domain/models.dart';
import 'library_dao.dart';
import 'library_migration.dart';
import 'weft_database.dart';

/// drift 侧的本地库门面：内存镜像 + 落库。
///
/// 内存镜像让 UI 的同步 getter（`favorites` / `history` / `following`）不必等 IO，
/// 写操作先改镜像再落库；落库失败只回滚镜像并抛错，不吞。
class LibraryStore {
  LibraryStore._(this.dao, this._db);

  static Future<LibraryStore> open(
    QueryExecutor executor, {
    String? Function(String key)? readKey,
    bool migrate = true,
  }) async {
    final db = WeftDatabase(executor);
    final store = LibraryStore._(LibraryDao(db), db);
    if (migrate && readKey != null) {
      await store.migrate(readKey: readKey);
    } else {
      await store.load();
    }
    return store;
  }

  static Future<LibraryStore> openInMemory({
    String? Function(String key)? readKey,
  }) => open(
    NativeDatabase.memory(),
    readKey: readKey,
    migrate: readKey != null,
  );

  final LibraryDao dao;
  final WeftDatabase _db;

  final Map<String, Drama> _favorites = {};
  final Map<String, FollowState> _followStates = {};
  final Map<String, WatchEntry> _history = {};
  final Map<String, WatchEntry> _mediaHistory = {};
  List<String> _recentSearches = const [];

  String? migrationWarning;

  List<Drama> get favorites => List.unmodifiable(_favorites.values);

  List<WatchEntry> get history {
    final items = _history.values.toList()
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return items;
  }

  List<String> get recentSearches => List.unmodifiable(_recentSearches);

  bool isFavorite(String id) => _favorites.containsKey(id);

  FollowState? following(String id) => _followStates[id];

  WatchEntry? watched(String id) => _history[id];

  WatchEntry? mediaWatched(String id) => _mediaHistory[id];

  Map<String, Drama> get favoriteIndex => Map.unmodifiable(_favorites);

  Future<void> migrate({required String? Function(String key) readKey}) async {
    final warning = await LibraryMigration(
      dao: dao,
      readKey: readKey,
    ).run();
    migrationWarning = warning;
    await load();
  }

  Future<void> load() async {
    _favorites
      ..clear()
      ..addEntries((await dao.favorites()).map((d) => MapEntry(d.id, d)));
    _followStates
      ..clear()
      ..addAll(await dao.followStates());
    _history
      ..clear()
      ..addEntries((await dao.history()).map((e) => MapEntry(e.drama.id, e)));
    _mediaHistory.clear();
    for (final row in await _db.select(_db.watchProgress).get()) {
      if (!row.scope.startsWith('local:')) continue;
      for (final item in await dao.history(scope: row.scope)) {
        _mediaHistory[item.drama.id] = item;
      }
    }
    _recentSearches = await dao.recentSearches();
  }

  Future<void> toggleFavorite(Drama drama) async {
    if (_favorites.containsKey(drama.id)) {
      await dao.removeFavorite(drama.id);
      _favorites.remove(drama.id);
      _followStates.remove(drama.id);
      return;
    }
    final state = FollowState.initial(drama, _history[drama.id]);
    await dao.putFavorite(drama);
    await dao.putFollowState(drama.id, state);
    _favorites[drama.id] = drama;
    _followStates[drama.id] = state;
  }

  Future<void> putFavorite(Drama drama, FollowState state) async {
    await dao.putFavorite(drama);
    await dao.putFollowState(drama.id, state);
    _favorites[drama.id] = drama;
    _followStates[drama.id] = state;
  }

  Future<void> setFollowState(String id, FollowState state) async {
    await dao.putFollowState(id, state);
    _followStates[id] = state;
  }

  Future<void> saveWatch(WatchEntry entry, {String scope = 'online'}) async {
    await dao.putWatch(entry, scope: scope);
    if (scope == 'online') {
      _history[entry.drama.id] = entry;
      await dao.trimWatch();
      if (_history.length > 300) {
        final sorted = _history.values.toList()
          ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
        _history
          ..clear()
          ..addEntries(sorted.take(300).map((e) => MapEntry(e.drama.id, e)));
      }
    } else {
      _mediaHistory[entry.drama.id] = entry;
    }
  }

  Future<void> clearHistory() async {
    await dao.clearWatch();
    _history.clear();
  }

  Future<void> removeHistory(String id) async {
    await dao.removeWatch(id);
    _history.remove(id);
  }

  Future<void> rememberSearch(String keyword) async {
    await dao.putSearch(keyword);
    _recentSearches = await dao.recentSearches();
  }

  Future<void> clearSearch() async {
    await dao.clearSearch();
    _recentSearches = const [];
  }

  Future<int> get favoriteCount => dao.countFavorites();

  Future<int> get historyCount => dao.countHistory();

  Future<void> close() => _db.close();
}

/// 给 `LocalStore` 用：把 drift 的 executor 落到应用支持目录下的文件。
QueryExecutor openLibraryExecutor(String directory) => NativeDatabase.createInBackground(
  File(path.join(directory, 'library.sqlite')),
);
