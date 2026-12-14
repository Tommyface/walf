import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'test_sources.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:weft/data/local/library_store.dart';
import 'package:weft/data/local/local_store.dart';
import 'package:weft/domain/models.dart';

Drama drama(String id) => Drama(id: id, source: 'hongguo', title: '标题$id');

WatchEntry watch(Drama d, int ep, {int sec = 0}) => WatchEntry(
  drama: d,
  episode: ep,
  position: sec.toDouble(),
  duration: 100,
  updatedAt: DateTime(2026, 2, 1).add(Duration(seconds: sec)),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  registerTestSources();
  setUpAll(() {
    SourceSite.registerModules(const [
      SourceSite('hongguo', '红果', '测试源'),
      SourceSite('a', '甲源', '测试源'),
    ]);
  });

  group('LocalStore 双写 drift', () {
    late SharedPreferences sp;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      sp = await SharedPreferences.getInstance();
    });

    test('收藏同时落 SP 与 drift', () async {
      final store = LocalStore(sp);
      final library = await LibraryStore.openInMemory();
      store.attachLibraryNow(library);

      await store.toggleFavorite(drama('hongguo:1'));
      expect(store.isFavorite('hongguo:1'), isTrue);
      expect(library.isFavorite('hongguo:1'), isTrue);
      expect(await library.dao.countFavorites(), 1);

      await store.toggleFavorite(drama('hongguo:1'));
      expect(store.isFavorite('hongguo:1'), isFalse);
      expect(library.isFavorite('hongguo:1'), isFalse);
      await library.close();
    });

    test('播放进度双写，drift 侧可按时间排序', () async {
      final store = LocalStore(sp);
      final library = await LibraryStore.openInMemory();
      store.attachLibraryNow(library);

      await store.saveWatch(watch(drama('hongguo:1'), 2, sec: 10));
      await store.saveWatch(watch(drama('hongguo:2'), 3, sec: 40));

      expect(store.history.length, 2);
      final rows = library.history;
      expect(rows.length, 2);
      expect(rows.first.drama.id, 'hongguo:2');
      expect(rows.first.episode, 3);
      await library.close();
    });

    test('followState 双写', () async {
      final store = LocalStore(sp);
      final library = await LibraryStore.openInMemory();
      store.attachLibraryNow(library);

      await store.toggleFavorite(drama('hongguo:1'));
      await store.markUpdatesRead('hongguo:1');
      expect(library.following('hongguo:1'), isNotNull);
      await library.close();
    });

    test('清空历史两边同时清', () async {
      final store = LocalStore(sp);
      final library = await LibraryStore.openInMemory();
      store.attachLibraryNow(library);

      await store.saveWatch(watch(drama('hongguo:1'), 1, sec: 5));
      expect(library.history, isNotEmpty);
      await store.clearHistory();
      expect(store.history, isEmpty);
      expect(library.history, isEmpty);
      await library.close();
    });

    test('未挂 drift 时行为不变（迁移期可关闭）', () async {
      final store = LocalStore(sp);
      await store.toggleFavorite(drama('hongguo:1'));
      expect(store.isFavorite('hongguo:1'), isTrue);
      expect(store.library, isNull);
    });

    test('drift 有数据时读优先 drift', () async {
      final library = await LibraryStore.openInMemory();
      await library.toggleFavorite(drama('hongguo:9'));
      expect(library.isFavorite('hongguo:9'), isTrue);

      final store = LocalStore(sp);
      store.attachLibraryNow(library);
      expect(store.isFavorite('hongguo:9'), isTrue);
      await library.close();
    });

    test('SP 原始键保留，回滚可读', () async {
      final store = LocalStore(sp);
      final library = await LibraryStore.openInMemory();
      store.attachLibraryNow(library);
      await store.toggleFavorite(drama('hongguo:1'));
      final raw = sp.getString('localSnapshot.v1');
      expect(raw, isNotNull);
      final data = jsonDecode(raw!) as Map;
      final values = data['values'] as Map;
      final keys = values.keys.map((k) => '$k').toList();
      expect(
        keys.any((k) => k == 'favorites' || k.endsWith('.favorites')),
        isTrue,
        reason: '实际键：$keys',
      );
      await library.close();
    });
  });
}

