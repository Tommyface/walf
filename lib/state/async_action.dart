import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/bridge_errors.dart';

/// 「一次异步动作」的状态：忙 + 错误。
///
/// 全应用里有十几处同样的 `_busy` / `_error` 字段对，全由 `setState` 驱动。
/// 收成一个对象后，屏幕里不再需要为「按钮禁用 + 错误展示」写 `setState`。
class AsyncActionStatus {
  const AsyncActionStatus({this.busy = false, this.error, this.silent = false});

  final bool busy;
  final String? error;

  /// 失败被判定为 `silent` 时只留日志，不展示给用户。
  final bool silent;
}

/// 动作控制器：把「置忙 → 执行 → 收错」这三步收进 `run`。
///
/// 代次语义与聚合、榜单一致：`run` 自增 `_generation`，旧动作的结果不覆盖新状态。
class AsyncActionController extends Notifier<AsyncActionStatus> {
  int _generation = 0;

  @override
  AsyncActionStatus build() {
    ref.onDispose(() => _generation++);
    return const AsyncActionStatus();
  }

  /// 执行一次动作。返回是否成功。
  ///
  /// 失败按 `AppFailure.severity` 分流：`silent` 只记 `silent: true`，`error` 留空。
  ///
  /// 首个 `state` 写入让出一个事件循环：多个屏幕在 `initState` 里直接调用 `run`，
  /// 若同步置 busy 就是在 widget 构建期修改 provider，Riverpod 会抛
  /// `Tried to modify a provider while the widget tree was building`。延迟一帧后
  /// 构建已结束，行为不变（动作本来就异步），但测试与真机都不再触发该错误。
  Future<bool> run(Future<void> Function() body) async {
    final generation = ++_generation;
    await Future<void>.delayed(Duration.zero);
    if (!ref.mounted || generation != _generation) return false;
    state = const AsyncActionStatus(busy: true);
    try {
      await body();
      if (ref.mounted && generation == _generation) {
        state = const AsyncActionStatus();
      }
      return true;
    } catch (error) {
      if (!ref.mounted || generation != _generation) return false;
      final silent =
          error is AppFailure && error.severity == FailureSeverity.silent;
      state = AsyncActionStatus(
        error: silent ? null : error.toString(),
        silent: silent,
      );
      return false;
    }
  }

  /// 直接写入一条失败（调用方已捕获异常、不在 `run` 里时用）。
  void fail(Object error) {
    final silent =
        error is AppFailure && error.severity == FailureSeverity.silent;
    state = AsyncActionStatus(
      error: silent ? null : error.toString(),
      silent: silent,
    );
  }

  /// 在错误文案后追加一条说明（如「核心连续无响应」）。
  void hint(String text) {
    final current = state.error;
    if (current == null || current.contains(text)) return;
    state = AsyncActionStatus(error: '$current\n\n$text', silent: state.silent);
  }

  void clear() {
    _generation++;
    state = const AsyncActionStatus();
  }
}

/// 按 key 分组的动作控制器。
///
/// `autoDispose`：离开页面即释放，重进是干净状态。
final asyncActionProvider = NotifierProvider.autoDispose
    .family<AsyncActionController, AsyncActionStatus, String>(
      (key) => AsyncActionController(),
    );
