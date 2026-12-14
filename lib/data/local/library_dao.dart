import 'dart:convert';

import 'package:drift/drift.dart';

import '../../data/follow_state.dart';
import '../../domain/models.dart';
import 'weft_database.dart';

class LibraryDao {
  const LibraryDao(this.db);

  final WeftDatabase db;

  Future<List<Drama>> favorites() async {
    final rows = await db.select(db.dramas).get();
    final order = await db.select(db.favorites).get();
    final rank = {for (final row in order) row.dramaId: row.addedAt};
    final items = <Drama>[];
    for (final row in rows) {
      if (!rank.containsKey(row.id)) continue;
      items.add(_drama(row));
    }
    items.sort((a, b) {
      final left = rank[a.id]!;
      final right = rank[b.id]!;
      return left.compareTo(right);
    });
    return items;
  }

  Future<List<WatchEntry>> history({String scope = 'online'}) async {
    final rows = await (db.select(
      db.watchProgress,
    )..where((t) => t.scope.equals(scope))).get();
    final items = <WatchEntry>[];
    for (final row in rows) {
      final entry = _watch(row);
      if (entry != null) items.add(entry);
    }
    items.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return items;
  }

  Future<Map<String, FollowState>> followStates() async {
    final rows = await db.select(db.followStates).get();
    final out = <String, FollowState>{};
    for (final row in rows) {
      try {
        out[row.dramaId] = FollowState.fromJson(
          Map<String, dynamic>.from(jsonDecode(row.payload) as Map),
        );
      } catch (_) {}
    }
    return out;
  }

  Future<List<String>> recentSearches({int limit = 10}) async {
    final rows =
        await (db.select(db.searchHistory)
              ..orderBy([(t) => OrderingTerm.desc(t.searchedAt)])
              ..limit(limit))
            .get();
    return [for (final row in rows) row.keyword];
  }

  Future<void> putFavorite(Drama drama, {DateTime? addedAt}) async {
    await db.transaction(() async {
      await db
          .into(db.dramas)
          .insertOnConflictUpdate(_dramaRow(drama, addedAt: addedAt));
      await db
          .into(db.favorites)
          .insertOnConflictUpdate(
            FavoritesCompanion.insert(
              dramaId: drama.id,
              addedAt: addedAt ?? DateTime.now(),
            ),
          );
    });
  }

  Future<void> removeFavorite(String id) async {
    await db.transaction(() async {
      await (db.delete(db.favorites)..where((t) => t.dramaId.equals(id))).go();
      await (db.delete(db.followStates)..where((t) => t.dramaId.equals(id))).go();
      final used = await (db.select(
        db.favorites,
      )..where((t) => t.dramaId.equals(id))).get();
      if (used.isEmpty) {
        await (db.delete(db.dramas)..where((t) => t.id.equals(id))).go();
      }
    });
  }

  Future<void> putFollowState(String id, FollowState state) async {
    await db
        .into(db.followStates)
        .insertOnConflictUpdate(
          FollowStatesCompanion.insert(
            dramaId: id,
            status: Value(state.status.name),
            payload: jsonEncode(state.toJson()),
            updatedAt: DateTime.now(),
          ),
        );
  }

  Future<void> removeFollowState(String id) async {
    await (db.delete(db.followStates)..where((t) => t.dramaId.equals(id))).go();
  }

  Future<void> putWatch(WatchEntry entry, {String scope = 'online'}) async {
    final drama = entry.drama;
    await db.transaction(() async {
      await db
          .into(db.dramas)
          .insertOnConflictUpdate(_dramaRow(drama, addedAt: entry.updatedAt));
      await db
          .into(db.watchProgress)
          .insertOnConflictUpdate(
            WatchProgressCompanion.insert(
              dramaId: drama.id,
              scope: Value(scope),
              episodeId: Value('${entry.episode}'),
              positionMs: Value((entry.position * 1000).round()),
              durationMs: Value((entry.duration * 1000).round()),
              episodeIndex: Value(entry.episode),
              payload: jsonEncode(entry.toJson()),
              watchedAt: entry.updatedAt,
            ),
          );
    });
  }

  Future<void> removeWatch(String id, {String scope = 'online'}) async {
    await (db.delete(db.watchProgress)..where(
          (t) => t.dramaId.equals(id) & t.scope.equals(scope),
        ))
        .go();
  }

  Future<void> clearWatch({String scope = 'online'}) async {
    await (db.delete(db.watchProgress)..where((t) => t.scope.equals(scope))).go();
  }

  Future<void> trimWatch({String scope = 'online', int keep = 300}) async {
    final rows =
        await (db.select(db.watchProgress)
              ..where((t) => t.scope.equals(scope))
              ..orderBy([(t) => OrderingTerm.desc(t.watchedAt)]))
            .get();
    if (rows.length <= keep) return;
    for (final row in rows.skip(keep)) {
      await (db.delete(db.watchProgress)..where(
            (t) => t.dramaId.equals(row.dramaId) & t.scope.equals(scope),
          ))
          .go();
    }
  }

  Future<void> putSearch(String keyword) async {
    final text = keyword.trim();
    if (text.isEmpty) return;
    await db
        .into(db.searchHistory)
        .insertOnConflictUpdate(
          SearchHistoryCompanion.insert(
            keyword: text,
            searchedAt: DateTime.now(),
          ),
        );
    final rows =
        await (db.select(db.searchHistory)
              ..orderBy([(t) => OrderingTerm.desc(t.searchedAt)]))
            .get();
    for (final row in rows.skip(20)) {
      await (db.delete(
        db.searchHistory,
      )..where((t) => t.keyword.equals(row.keyword))).go();
    }
  }

  Future<void> clearSearch() async {
    await db.delete(db.searchHistory).go();
  }

  Future<int> countFavorites() async {
    final rows = await db.select(db.favorites).get();
    return rows.length;
  }

  Future<int> countHistory({String scope = 'online'}) async {
    final rows = await (db.select(
      db.watchProgress,
    )..where((t) => t.scope.equals(scope))).get();
    return rows.length;
  }

  Future<bool> hasFlag(String name) async {
    final rows = await (db.select(
      db.migrationFlags,
    )..where((t) => t.name.equals(name))).get();
    return rows.isNotEmpty;
  }

  Future<void> markFlag(String name) async {
    await db
        .into(db.migrationFlags)
        .insertOnConflictUpdate(
          MigrationFlagsCompanion.insert(
            name: name,
            completedAt: DateTime.now(),
          ),
        );
  }

  Drama _drama(DramaRow row) {
    try {
      return Drama.fromJson(
        Map<String, dynamic>.from(jsonDecode(row.payload) as Map),
      );
    } catch (_) {
      return Drama(
        id: row.id,
        source: row.moduleId,
        title: row.title,
        cover: row.cover,
        episodes: row.totalEpisodes,
      );
    }
  }

  WatchEntry? _watch(WatchProgressRow row) {
    try {
      return WatchEntry.fromJson(
        Map<String, dynamic>.from(jsonDecode(row.payload) as Map),
      );
    } catch (_) {
      return null;
    }
  }

  DramasCompanion _dramaRow(Drama drama, {DateTime? addedAt}) =>
      DramasCompanion.insert(
        id: drama.id,
        title: drama.title,
        cover: Value(drama.cover),
        moduleId: drama.source,
        totalEpisodes: Value(drama.episodes),
        payload: jsonEncode(drama.toJson()),
        updatedAt: addedAt ?? DateTime.now(),
      );
}
