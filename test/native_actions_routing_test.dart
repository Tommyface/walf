import 'package:flutter_test/flutter_test.dart';
import 'package:weft/data/core_bridge.dart';
import 'package:weft/data/bridge_channel.dart';
import 'package:weft/domain/models.dart';
import 'package:weft/domain/repository_factory.dart';

/// 回归防护：NativeActions 必须是 mixin（混入 NativeRepository），
/// 不能是 extension。
///
/// 历史 bug：AppRepository 基类为 catalog/cached/detail/... 提供了默认实现，
/// 而 Dart 中 extension 方法无法覆盖继承来的实例方法，导致这些方法的 bridgeCall
/// 实现被基类空实现遮蔽——生产环境目录浏览/详情/下载全部失效。
/// 用 mixin 混入后，这些方法才真正覆盖基类。
///
/// 判定依据：对不可用站源调用这些方法时，
///  - 修复后（mixin）：走 bridge 路径的 authorize，抛「当前版本不包含此站源」；
///  - 退化后（extension）：走基类默认实现，抛「当前环境不支持目录浏览」。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late NativeRepository repo;
  setUp(() {
    nativeRequestOverride = null;
    repo = createRepository();
  });
  tearDown(() => nativeRequestOverride = null);

  Future<String> pathError(Future<void> Function() call) async {
    try {
      await call();
      return 'NO_THROW';
    } catch (e) {
      return e.toString();
    }
  }

  test('catalog 走 bridge 校验而非基类空实现', () async {
    final msg = await pathError(() async {
      await repo.catalog('__definitely_unknown_source__');
    });
    expect(msg, contains('当前版本不包含此站源'),
        reason: 'catalog 应走 NativeActions 的 bridgeCall→authorize；'
            '若抛「当前环境不支持目录浏览」说明退化回了 extension 被基类遮蔽');
    expect(msg, isNot(contains('当前环境不支持目录浏览')));
  });

  test('detail 走 bridge 校验而非基类空实现', () async {
    final msg = await pathError(() async {
      await repo.detail(
        Drama(id: 'x', source: '__definitely_unknown_source__', title: 't'),
      );
    });
    expect(msg, contains('当前版本不包含此站源'));
    expect(msg, isNot(contains('当前环境不支持详情')));
  });
}
