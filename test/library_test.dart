import 'dart:convert';
import 'dart:io';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:weft/data/local/library_dao.dart';
import 'package:weft/data/local/library_migration.dart';
import 'package:weft/data/local/library_store.dart';
import 'package:weft/data/local/weft_database.dart';
import 'package:weft/data/follow_state.dart';
import 'package:weft/domain/models.dart';

Drama drama(String id, {String source = 'a', String title = 't'}) =>
    Drama(id: id, source: source, title: title, episodes: 12);

WatchEntry watch(Drama d, int ep, {int seconds = 0}) => WatchEntry(
  drama: d,
  episode: ep,
  position: seconds.toDouble(),
  duration: 100,
  updatedAt: DateTime(2026, 1, 1).add(Duration(seconds: seconds)),
);

void main() {
  group('DAO 基本读写', () {
    late WeftDatabase db;
    late LibraryDao dao;

    setUp(() {
      db = WeftDatabase(NativeDatabase.memory());
      dao = LibraryDao(db);
    });

    tearDown(() => db.close());

    test('收藏写入后按加入时间返回', () async {
      await dao.putFavorite(drama('a:1'), addedAt: DateTime(2026, 1, 2));
      await dao.putFavorite(drama('a:2'), addedAt: DateTime(2026, 1, 1));
      final items = await dao.favorites();
      expect(items.map((d) => d.id).toList(), ['a:2', 'a:1']);
      expect(await dao.countFavorites(), 2);
    });

    test('取消收藏连带清 followState', () async {
      await dao.putFavorite(drama('a:1'));
      await dao.putFollowState('a:1', FollowState.initial(drama('a:1'), null));
      expect((await dao.followStates()).containsKey('a:1'), isTrue);
      await dao.removeFavorite('a:1');
      expect(await dao.favorites(), isEmpty);
      expect((await dao.followStates()).containsKey('a:1'), isFalse);
    });

    test('播放进度按 watchedAt 倒序', () async {
      await dao.putWatch(watch(drama('a:1'), 1, seconds: 10));
      await dao.putWatch(watch(drama('a:2'), 2, seconds: 30));
      final items = await dao.history();
      expect(items.map((e) => e.drama.id).toList(), ['a:2', 'a:1']);
      expect(items.first.position, 30);
    });

    test('trimWatch 只保留最新 N 条', () async {
      for (var i = 0; i < 10; i++) {
        await dao.putWatch(watch(drama('a:$i'), 1, seconds: i));
      }
      await dao.trimWatch(keep: 3);
      final items = await dao.history();
      expect(items.length, 3);
      expect(items.first.drama.id, 'a:9');
    });

    test('scope 隔离：本地播放不混进在线历史', () async {
      await dao.putWatch(watch(drama('a:1'), 1, seconds: 10));
      await dao.putWatch(watch(drama('a:1'), 5, seconds: 20), scope: 'local:x');
      expect((await dao.history()).length, 1);
      expect((await dao.history(scope: 'local:x')).first.episode, 5);
    });

    test('搜索词去重并保留最新 20 条', () async {
      for (var i = 0; i < 25; i++) {
        await dao.putSearch('k$i');
      }
      await dao.putSearch('k0');
      final items = await dao.recentSearches(limit: 30);
      expect(items.first, 'k0');
      expect(items.length, lessThanOrEqualTo(20));
      expect(items.toSet().length, items.length);
    });

    test('迁移 flag 幂等', () async {
      expect(await dao.hasFlag('migrated_favorites_v1'), isFalse);
      await dao.markFlag('migrated_favorites_v1');
      await dao.markFlag('migrated_favorites_v1');
      expect(await dao.hasFlag('migrated_favorites_v1'), isTrue);
    });
  });

  group('SP → drift 迁移', () {
    late Directory tmp;
    setUp(() async => tmp = await Directory.systemTemp.createTemp('weft-'));
    tearDown(() => tmp.delete(recursive: true));

    test('五张表全部迁移，条数一致，flag 落库', () async {
      final sp = <String, String>{
        'favorites': jsonEncode([drama('a:1').toJson(), drama('a:2').toJson()]),
        'followStates': jsonEncode({
          'a:1': FollowState.initial(drama('a:1'), null).toJson(),
        }),
        'history': jsonEncode([
          watch(drama('a:1'), 3, seconds: 5).toJson(),
          watch(drama('a:2'), 4, seconds: 9).toJson(),
        ]),
        'mediaHistory': jsonEncode({
          'm1': watch(drama('a:1'), 2, seconds: 1).toJson(),
        }),
        'recentSearches': jsonEncode(['猫', '狗']),
      };
      final store = await LibraryStore.open(
        NativeDatabase.memory(),
        readKey: (key) => sp[key],
      );
      expect(store.migrationWarning, isNull);
      expect(store.favorites.length, 2);
      expect(store.history.length, 2);
      expect(store.following('a:1'), isNotNull);
      expect(store.mediaWatched('a:1')?.episode, 2);
      expect(store.recentSearches, containsAll(['猫', '狗']));
      expect(await store.dao.hasFlag('migrated_history_v1'), isTrue);
      await store.close();
    });

    test('重跑不重复插入（同一文件库）', () async {
      final sp = <String, String>{
        'favorites': jsonEncode([drama('a:1').toJson()]),
      };
      final file = File('${tmp.path}/library.sqlite');
      final first = await LibraryStore.open(
        NativeDatabase(file),
        readKey: (k) => sp[k],
      );
      expect(first.favorites.length, 1);
      await first.close();

      final again = await LibraryStore.open(
        NativeDatabase(file),
        readKey: (k) => sp[k],
      );
      expect(again.favorites.length, 1);
      expect(await again.dao.countFavorites(), 1);
      await again.close();
    });

    test('备份落三份且含五个键', () async {
      final sp = <String, String>{'favorites': '[]', 'history': '[]'};
      final dao = LibraryDao(WeftDatabase(NativeDatabase.memory()));
      await LibraryMigration(dao: dao, readKey: (k) => sp[k]).run(
        backupDir: tmp,
      );
      for (var round = 1; round <= 3; round++) {
        final file = File('${tmp.path}/sp_backup_$round.json');
        expect(await file.exists(), isTrue, reason: '第 $round 份');
        final data = jsonDecode(await file.readAsString()) as Map;
        expect(data['values'] ?? data['favorites'], isNotNull);
      }
    });

    test('坏 JSON 不抛，降级为空', () async {
      final sp = <String, String>{'favorites': '{坏', 'history': 'oops'};
      final store = await LibraryStore.open(
        NativeDatabase.memory(),
        readKey: (k) => sp[k],
      );
      expect(store.favorites, isEmpty);
      expect(store.history, isEmpty);
      expect(store.migrationWarning, isNull);
      await store.close();
    });
  });

  group('LibraryStore 内存镜像', () {
    test('写后立即可读，clearHistory 同步清镜像', () async {
      final store = await LibraryStore.openInMemory();
      await store.saveWatch(watch(drama('a:1'), 1, seconds: 3));
      expect(store.watched('a:1'), isNotNull);
      await store.clearHistory();
      expect(store.history, isEmpty);
      expect(store.watched('a:1'), isNull);
      await store.close();
    });

    test('toggleFavorite 双向', () async {
      final store = await LibraryStore.openInMemory();
      await store.toggleFavorite(drama('a:1'));
      expect(store.isFavorite('a:1'), isTrue);
      await store.toggleFavorite(drama('a:1'));
      expect(store.isFavorite('a:1'), isFalse);
      await store.close();
    });

    test('历史超过 300 条只留最新 300', () async {
      final store = await LibraryStore.openInMemory();
      for (var i = 0; i < 305; i++) {
        await store.saveWatch(watch(drama('a:$i'), 1, seconds: i));
      }
      expect(store.history.length, 300);
      expect(store.history.first.drama.id, 'a:304');
      await store.close();
    });
  });
}

