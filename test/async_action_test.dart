import 'package:flutter_test/flutter_test.dart';
import 'package:weft/data/bridge_errors.dart';
import 'package:weft/state/async_action.dart';

void main() {
  group('AsyncActionController', () {
    test('成功路径：busy → 空闲，无 error', () async {
      final c = AsyncActionController();
      final states = <AsyncActionStatus>[];
      c.addListener((s) => states.add(s));
      final ok = await c.run(() async {});
      expect(ok, isTrue);
      expect(states.any((s) => s.busy), isTrue, reason: 'run 期间应出现 busy 状态（首条为 addListener 回放的初始态）');
      expect(c.state.busy, isFalse);
      expect(c.state.error, isNull);
    });

    test('blocking 失败写入 error', () async {
      final c = AsyncActionController();
      final ok = await c.run(() async {
        throw AppFailure('解析失败', code: 'parse_failed');
      });
      expect(ok, isFalse);
      expect(c.state.busy, isFalse);
      expect(c.state.error, contains('解析失败'));
      expect(c.state.silent, isFalse);
    });

    test('silent 失败不写 error，只标 silent', () async {
      final c = AsyncActionController();
      final ok = await c.run(() async {
        throw AppFailure('海报解析失败', code: 'parse_failed',
            severity: FailureSeverity.silent);
      });
      expect(ok, isFalse);
      expect(c.state.error, isNull);
      expect(c.state.silent, isTrue);
    });

    test('代次隔离：旧动作失败不覆盖新动作成功', () async {
      final c = AsyncActionController();
      final slow = c.run(() async {
        await Future<void>.delayed(const Duration(milliseconds: 30));
        throw AppFailure('旧动作失败');
      });
      await c.run(() async {});
      await slow;
      expect(c.state.error, isNull, reason: '旧代次的失败应被丢弃');
      expect(c.state.busy, isFalse);
    });

    test('clear 清空错误并提升代次', () async {
      final c = AsyncActionController();
      await c.run(() async => throw AppFailure('错了', code: 'parse_failed'));
      expect(c.state.error, isNotNull);
      c.clear();
      expect(c.state.error, isNull);
      expect(c.state.busy, isFalse);
    });
  });
}
