import 'package:drift/drift.dart';

import 'weft_tables.dart';

part 'weft_database.g.dart';

@DriftDatabase(
  tables: [
    Dramas,
    Favorites,
    FollowStates,
    WatchProgress,
    SearchHistory,
    MigrationFlags,
  ],
)
class WeftDatabase extends _$WeftDatabase {
  WeftDatabase(super.e);

  @override
  int get schemaVersion => 1;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (m) async {
      await m.createAll();
      await customStatement('PRAGMA journal_mode = WAL');
      await customStatement('PRAGMA foreign_keys = ON');
    },
    beforeOpen: (details) async {
      await customStatement('PRAGMA journal_mode = WAL');
    },
  );
}
