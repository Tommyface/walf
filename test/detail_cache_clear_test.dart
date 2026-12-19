import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:weft/data/detail_cache.dart';

/// 回归：清除详情缓存的三条约束。
///
/// 1. `clearAll()` 必须真的清磁盘。曾经它调 `_writeOnce()`，而那个方法是
///    「读盘 → 合并内存 → 写回」——内存清空后它把磁盘旧条目原样合并回去
///    又写了一遍，磁盘一条没少。
/// 2. `clearAll()` 必须先 `_ensureDiskLoaded()` 再数条数，否则重启后
///    内存是空的，界面会误报「没有可清的缓存」。
/// 3. `clearAll()` 要返回条数，界面靠它给准确反馈。
void main() {
  Map<String, dynamic> raw(String id) => {
    'drama': {'id': id, 'title': 'T-$id', 'source': 'demo'},
    'chapters': const <dynamic>[],
  };

  group('DetailCache.clearAll', () {
    test('返回被清掉的条数，内存归零', () async {
      final cache = DetailCache();
      cache.store('demo|1', raw('1'));
      cache.store('demo|2', raw('2'));
      cache.store('other|3', raw('3'));
      expect(cache.length, 3);

      final removed = await cache.clearAll();

      expect(removed, 3, reason: '应报告 3 条');
      expect(cache.length, 0, reason: '内存必须清空');
      expect(cache.peek('demo|1'), isNull);
    });

    test('空缓存清完返回 0', () async {
      final cache = DetailCache();
      expect(await cache.clearAll(), 0);
    });

    test('清完再存能正常工作（清空不是把实例废掉）', () async {
      final cache = DetailCache();
      cache.store('demo|1', raw('1'));
      await cache.clearAll();
      cache.store('demo|9', raw('9'));
      expect(cache.length, 1);
      expect(cache.peek('demo|9'), isNotNull);
    });
  });

  group('DetailCache.clearSource', () {
    test('只清指定站源，别的站不动', () async {
      final cache = DetailCache();
      cache.store('demo|1', raw('1'));
      cache.store('demo|2', raw('2'));
      cache.store('other|3', raw('3'));

      final removed = await cache.clearSource('demo');

      expect(removed, 2);
      expect(cache.length, 1);
      expect(cache.peek('other|3'), isNotNull);
    });
  });

  group('源码约束', () {
    final src = File('lib/data/detail_cache.dart').readAsStringSync();

    test('clearAll 走 _rewriteDisk 而不是 _writeOnce', () {
      final start = src.indexOf('Future<int> clearAll()');
      expect(start, greaterThanOrEqualTo(0), reason: 'clearAll 应返回 int');
      final body = src.substring(start, start + 600);
      expect(
        body.contains("_rewriteDisk('')"),
        isTrue,
        reason: '必须用空前缀全删；_writeOnce 会把磁盘旧条目合并回来',
      );
      expect(
        body.contains('_writeOnce()'),
        isFalse,
        reason: '_writeOnce 是「合并写回」，清不干净磁盘',
      );
    });

    test('clearAll 先 _ensureDiskLoaded 再数条数', () {
      final start = src.indexOf('Future<int> clearAll()');
      final body = src.substring(start, start + 600);
      final load = body.indexOf('_ensureDiskLoaded()');
      final count = body.indexOf('_memory.length');
      expect(load, greaterThanOrEqualTo(0), reason: '必须先载入磁盘索引');
      expect(count, greaterThan(load), reason: '载入之后再数');
    });
  });

  group('设置页接线', () {
    test('缓存与存储段有入口，且接到 repository', () {
      final body = File('lib/ui/screens/settings_body.dart').readAsStringSync();
      expect(body.contains('清除全部详情缓存'), isTrue);
      expect(body.contains('_clearAllDetailCache'), isTrue);
      expect(
        body.indexOf('清除全部详情缓存') > body.indexOf("SectionHeader(title: '缓存与存储'"),
        isTrue,
        reason: '入口要落在「缓存与存储」段内',
      );

      final s1 = File('lib/ui/screens/settings_1.dart').readAsStringSync();
      expect(s1.contains('_clearAllDetailCache'), isTrue);
      expect(
        s1.contains('widget.repository.clearDetailCacheAll()'),
        isTrue,
        reason: '必须走仓库，不能直接摸 DetailCache',
      );
      expect(
        s1.contains('showDialog<bool>'),
        isTrue,
        reason: '破坏性动作必须有二次确认',
      );

      final repo =
          File('lib/repository/app_repository.dart').readAsStringSync();
      expect(
        repo.contains('Future<int> clearDetailCacheAll()'),
        isTrue,
        reason: '基类签名要返回条数',
      );
    });
  });
}
