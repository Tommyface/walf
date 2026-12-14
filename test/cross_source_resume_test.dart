import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:weft/data/local/local_store.dart';
import 'package:weft/domain/models.dart';

import 'test_sources.dart';

Drama drama(String id, String source, String title, {int episodes = 24}) =>
    Drama(
      id: id,
      source: source,
      sourceId: id.substring(source.length + 1),
      title: title,
      episodes: episodes,
    );

WatchEntry watch(Drama item, int episode, {int day = 1, double position = 0}) =>
    WatchEntry(
      drama: item,
      episode: episode,
      position: position,
      duration: 100,
      updatedAt: DateTime.utc(2026, 9, day),
    );

void main() {
  registerTestSources();
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<LocalStore> create([Map<String, Object> values = const {}]) async {
    SharedPreferences.setMockInitialValues(values);
    final store = LocalStore(await SharedPreferences.getInstance());
    addTearDown(store.dispose);
    return store;
  }

  test('精确记录永远优先于跨源回落', () async {
    final store = await create();
    final a = drama('hongguo:a1', 'hongguo', '恋爱时光');
    final b = drama('huangdou:b1', 'huangdou', '恋爱时光');
    await store.saveWatch(watch(a, 3, day: 1, position: 30));
    await store.saveWatch(watch(b, 7, day: 2, position: 70));
    expect(store.watchedFor(b)!.episode, 7);
    expect(store.watchedFor(b)!.position, 70);
  });

  test('换源后没有自己的记录时回落到其他源进度', () async {
    final store = await create();
    final a = drama('hongguo:a1', 'hongguo', '恋爱时光 第2季');
    final b = drama('huangdou:b1', 'huangdou', '恋爱时光');
    await store.saveWatch(watch(a, 5, position: 42));
    final entry = store.watchedFor(b);
    expect(entry, isNotNull);
    expect(entry!.episode, 5);
    expect(entry.position, 42);
    expect(store.watched('huangdou:b1'), isNull);
  });

  test('多个同类记录取最近更新的一条', () async {
    final store = await create();
    final a = drama('hongguo:a1', 'hongguo', '恋爱时光');
    final c = drama('dsd:c1', 'dsd', '恋爱时光');
    final b = drama('huangdou:b1', 'huangdou', '恋爱时光');
    await store.saveWatch(watch(a, 2, day: 1, position: 12));
    await store.saveWatch(watch(c, 8, day: 3, position: 80));
    final entry = store.watchedFor(b);
    expect(entry!.drama.id, c.id);
    expect(entry.episode, 8);
  });

  test('集号超出当前剧集数时不沿用', () async {
    final store = await create();
    final a = drama('hongguo:a1', 'hongguo', '恋爱时光', episodes: 30);
    final b = drama('huangdou:b1', 'huangdou', '恋爱时光', episodes: 12);
    await store.saveWatch(watch(a, 20));
    expect(store.watchedFor(b), isNull);
  });

  test('短标题与占位标题不跨源匹配', () async {
    final store = await create();
    final a = drama('hongguo:a1', 'hongguo', '正在更新');
    final b = drama('huangdou:b1', 'huangdou', '正在更新');
    await store.saveWatch(watch(a, 2));
    expect(store.watchedFor(b), isNull);
  });

  test('禁用或未注册的源不参与跨源回落', () async {
    final a = drama('disabled:a1', 'disabled', '恋爱时光');
    final store = await create({
      'history': jsonEncode([watch(a, 4, position: 40).toJson()]),
    });
    final b = drama('huangdou:b1', 'huangdou', '恋爱时光');
    expect(store.watchedFor(b), isNull);
  });

  test('标题不同不回落', () async {
    final store = await create();
    final a = drama('hongguo:a1', 'hongguo', '恋爱时光');
    final b = drama('huangdou:b1', 'huangdou', '另一部剧名');
    await store.saveWatch(watch(a, 4));
    expect(store.watchedFor(b), isNull);
  });
}
