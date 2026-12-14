import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:weft/data/local/local_store.dart';
import 'package:weft/domain/models.dart';

import 'fixtures.dart';

/// C3 回归锁：收藏（星标）是独立于追剧中 favorites 的清单，
/// 加入/取消收藏不影响 favorites。
void main() {
  // v3 内置源已清空，注册测试模块源让 allowsSource('hongguo') 通过。
  SourceSite.registerModules([
    SourceSite('hongguo', 'hongguo', '测试模块源',
        capabilities: const ['catalog', 'detail', 'search']),
  ]);
  Future<LocalStore> store() async {
    SharedPreferences.setMockInitialValues({});
    return LocalStore(await SharedPreferences.getInstance());
  }

  const drama = Drama(id: 'hongguo:star-1', source: 'hongguo', title: '收藏测试剧');

  test('收藏与追剧数据互相独立', () async {
    final local = await store();
    expect(local.starredDramas, isEmpty);
    expect(local.isFavorite(drama.id), isFalse);

    await local.toggleStar(drama);
    expect(local.isStarred(drama.id), isTrue);
    expect(local.starredDramas.map((d) => d.id), contains(drama.id));
    // 收藏不应写入 favorites（追剧清单）。
    expect(local.isFavorite(drama.id), isFalse);
  });

  test('取消收藏后清单为空', () async {
    final local = await store();
    await local.toggleStar(drama);
    await local.toggleStar(drama);
    expect(local.isStarred(drama.id), isFalse);
    expect(local.starredDramas, isEmpty);
  });
}
