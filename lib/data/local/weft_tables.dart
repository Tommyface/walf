import 'package:drift/drift.dart';

@DataClassName('DramaRow')
class Dramas extends Table {
  TextColumn get id => text()();
  TextColumn get title => text()();
  TextColumn get cover => text().withDefault(const Constant(''))();
  TextColumn get moduleId => text()();
  IntColumn get totalEpisodes => integer().withDefault(const Constant(0))();
  TextColumn get payload => text()();
  DateTimeColumn get updatedAt => dateTime()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

@DataClassName('FavoriteRow')
class Favorites extends Table {
  TextColumn get dramaId => text()();
  DateTimeColumn get addedAt => dateTime()();

  @override
  Set<Column<Object>> get primaryKey => {dramaId};
}

@DataClassName('FollowStateRow')
class FollowStates extends Table {
  TextColumn get dramaId => text()();
  TextColumn get status => text().withDefault(const Constant('planned'))();
  TextColumn get payload => text()();
  DateTimeColumn get updatedAt => dateTime()();

  @override
  Set<Column<Object>> get primaryKey => {dramaId};
}

@DataClassName('WatchProgressRow')
class WatchProgress extends Table {
  TextColumn get dramaId => text()();
  TextColumn get scope => text().withDefault(const Constant('online'))();
  TextColumn get episodeId => text().withDefault(const Constant(''))();
  IntColumn get positionMs => integer().withDefault(const Constant(0))();
  IntColumn get durationMs => integer().withDefault(const Constant(0))();
  IntColumn get episodeIndex => integer().withDefault(const Constant(0))();
  TextColumn get payload => text()();
  DateTimeColumn get watchedAt => dateTime()();

  @override
  Set<Column<Object>> get primaryKey => {dramaId, scope};
}

@DataClassName('SearchHistoryRow')
class SearchHistory extends Table {
  TextColumn get keyword => text()();
  DateTimeColumn get searchedAt => dateTime()();

  @override
  Set<Column<Object>> get primaryKey => {keyword};
}

@DataClassName('MigrationFlagRow')
class MigrationFlags extends Table {
  TextColumn get name => text()();
  DateTimeColumn get completedAt => dateTime()();

  @override
  Set<Column<Object>> get primaryKey => {name};
}
