import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:weft/data/bridge_errors.dart';
import 'package:weft/state/async_action.dart';

void main() {
  const key = 'test';
  late ProviderContainer container;

  setUp(() {
    container = ProviderContainer();
    addTearDown(container.dispose);
    // autoDispose provider 需要有监听者才能在多次操作之间保留状态。
    container.listen(asyncActionProvider(key), (previous, next) {});
  });

  AsyncActionController controller() =>
      container.read(asyncActionProvider(key).notifier);
  AsyncActionStatus state() => container.read(asyncActionProvider(key));

  group('AsyncActionController', () {
    test('成功路径：busy → 空闲，无 error', () async {
      final c = controller();
      final states = <AsyncActionStatus>[];
      final listen = container.listen(
        asyncActionProvider(key),
        (previous, next) => states.add(next),
      );
      addTearDown(listen.close);
      final ok = await c.run(() async {});
      expect(ok, isTrue);
      expect(states.any((s) => s.busy), isTrue, reason: 'run 期间应出现 busy 状态');
      expect(state().busy, isFalse);
      expect(state().error, isNull);
    });

    test('blocking 失败写入 error', () async {
      final c = controller();
      final ok = await c.run(() async {
        throw AppFailure('解析失败', code: 'parse_failed');
      });
      expect(ok, isFalse);
      expect(state().busy, isFalse);
      expect(state().error, contains('解析失败'));
      expect(state().silent, isFalse);
    });

    test('silent 失败不写 error，只标 silent', () async {
      final c = controller();
      final ok = await c.run(() async {
        throw AppFailure('海报解析失败', code: 'parse_failed',
            severity: FailureSeverity.silent);
      });
      expect(ok, isFalse);
      expect(state().error, isNull);
      expect(state().silent, isTrue);
    });

    test('代次隔离：旧动作失败不覆盖新动作成功', () async {
      final c = controller();
      final slow = c.run(() async {
        await Future<void>.delayed(const Duration(milliseconds: 30));
        throw AppFailure('旧动作失败');
      });
      await c.run(() async {});
      await slow;
      expect(state().error, isNull, reason: '旧代次的失败应被丢弃');
      expect(state().busy, isFalse);
    });

    test('clear 清空错误并提升代次', () async {
      final c = controller();
      await c.run(() async => throw AppFailure('错了', code: 'parse_failed'));
      expect(state().error, isNotNull);
      c.clear();
      expect(state().error, isNull);
      expect(state().busy, isFalse);
    });

    test('动作未完成时页面退出：结果静默丢弃且不抛异常', () async {
      final c = controller();
      final slow = c.run(() async {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      });
      // 模拟页面提前退出：autoDispose provider 销毁。
      container.dispose();
      expect(await slow, isFalse);
    });
  });
}
