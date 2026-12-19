import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// 回归：本地媒体列表的 ValueKey。
///
/// 第 9 件（ValueKey 收尾）补了 12 处，`local_media_screen.dart` 是刻意留的
/// 第 13 处——理由是 `library.items` 按 `created` 倒序、增删只在导出/删除时
/// 发生，实际风险低。但它确实有风险：
///
/// 1. 删除一条后所有后续卡片前移一格，没 key 时 Element 原地复用，
///    IconButton 的 ripple/hover 与 TextButton 的 focus 会留在旧索引上。
/// 2. 顶部「已合并 / 单集」两个 Tab 切换时 `items` 整份换掉，
///    没 key 时新旧数据被当成同一批 Element，按钮态会串到另一个 kind。
void main() {
  const path = 'lib/ui/screens/local_media_screen.dart';

  test('列表 Card 带 local-media-<id> 的 key', () {
    final src = File(path).readAsStringSync();
    expect(
      src.contains("key: ValueKey('local-media-\${item.id}')"),
      isTrue,
      reason: '缺 key 会让按钮态在增删/Tab 切换时串位',
    );
  });

  test('key 落在 Card 上，且在 item 变量之后', () {
    final src = File(path).readAsStringSync();
    final itemAt = src.indexOf('final item = items[index];');
    final keyAt = src.indexOf("key: ValueKey('local-media-\${item.id}')");
    expect(itemAt, greaterThanOrEqualTo(0));
    expect(keyAt, greaterThan(itemAt), reason: 'key 必须在 item 取出来之后');
  });

  test('只给列表项加了一处，没有重复包 KeyedSubtree', () {
    final src = File(path).readAsStringSync();
    expect(
      src.contains('KeyedSubtree'),
      isFalse,
      reason: 'Card 自带 key 参数，不必像 downloads_screen 那样包一层',
    );
    expect(
      'local-media-'.allMatches(src).length,
      1,
      reason: '只应出现一次',
    );
  });

  test('id 三个来源前缀互不重叠（key 不会撞）', () {
    // merged / export / special 三个构造点，前缀各不相同。
    final merge = File('lib/data/media_merge.dart').readAsStringSync();
    expect(
      merge.contains("'merged-\${DateTime.now().microsecondsSinceEpoch}'"),
      isTrue,
      reason: 'merged 条目的 id 生成方式变了，key 唯一性要重新核对',
    );

    final library = File('lib/data/media_library.dart').readAsStringSync();
    expect(
      library.contains("'export-\${jobs[i].id}'"),
      isTrue,
      reason: 'export 条目的 id 生成方式变了',
    );

    final exports = File('lib/data/media_exports.dart').readAsStringSync();
    expect(
      exports.contains("id: 'special-\${source.id}'"),
      isTrue,
      reason: 'special 条目的 id 生成方式变了',
    );
  });
}
