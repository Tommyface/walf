import 'package:flutter_test/flutter_test.dart';
import 'package:weft/domain/models.dart';

/// 回归防护：新装模块若不被加入 enabledModules，就不会出现在 store.sources，
/// 首页聚合拿不到该源 → 站源管理能看到数据但首页 0 部。
///
/// 这里锁定底层机制：
///  - enabledModules 为 null（未设置过筛选）：所有已注册模块都可见；
///  - enabledModules 非 null：只有集合内的模块可见。
/// `_adoptInstalled` 的修复保证新装模块被加入集合，因此两种情况下新模块都可见。
void main() {
  const moduleId = 'hongguo';

  setUp(() {
    SourceSite.registerModules([
      SourceSite(moduleId, '红果短剧', '测试模块',
          capabilities: const ['catalog', 'detail', 'search']),
    ]);
  });

  test('未设置筛选时，已注册模块默认可见', () {
    final visible = SourceSite.visibleValues(enabled: null, unlocked: true);
    expect(visible.map((s) => s.id), contains(moduleId));
  });

  test('设置过筛选后，集合外的模块不可见——正是首页0部的根因', () {
    // 模拟用户此前 toggle 过站源：enabled_modules 已落盘且不含新模块。
    final enabled = {'faguo', 'huangdou'};
    final visible = SourceSite.visibleValues(enabled: enabled, unlocked: true);
    expect(visible.map((s) => s.id), isNot(contains(moduleId)),
        reason: '若新装模块未加入 enabled 集合，就从可见列表消失，首页聚合取不到');
  });

  test('修复后：新模块加入 enabled 集合即恢复可见', () {
    final enabled = {'faguo', 'huangdou'};
    final withNew = {...enabled, moduleId};
    final visible = SourceSite.visibleValues(enabled: withNew, unlocked: true);
    expect(visible.map((s) => s.id), contains(moduleId));
  });
}
