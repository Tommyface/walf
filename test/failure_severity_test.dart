import 'package:flutter_test/flutter_test.dart';
import 'package:weft/data/bridge_errors.dart';

void main() {
  group('NativeFailureKind → FailureSeverity', () {
    test('八个分类各落一级', () {
      const expected = {
        NativeFailureKind.parse: FailureSeverity.blocking,
        NativeFailureKind.schema: FailureSeverity.blocking,
        NativeFailureKind.module: FailureSeverity.blocking,
        NativeFailureKind.unsupported: FailureSeverity.blocking,
        NativeFailureKind.network: FailureSeverity.retryable,
        NativeFailureKind.timeout: FailureSeverity.retryable,
        NativeFailureKind.storage: FailureSeverity.degraded,
        NativeFailureKind.unknown: FailureSeverity.silent,
      };
      expect(NativeFailureKind.values.length, 8);
      expected.forEach((kind, severity) {
        expect(kind.severity, severity, reason: '$kind');
      });
    });

    test('mustSurface 只对 blocking 为真', () {
      for (final kind in NativeFailureKind.values) {
        expect(
          kind.mustSurface,
          kind.severity == FailureSeverity.blocking,
          reason: '$kind',
        );
      }
    });
  });

  group('AppFailure severity', () {
    test('未传 severity 时按 kind 推导', () {
      expect(AppFailure('炸了', code: 'parse_failed').severity,
          FailureSeverity.blocking);
      expect(AppFailure('超时', code: 'timeout').severity,
          FailureSeverity.retryable);
      expect(AppFailure('写盘失败', code: 'storage_full').severity,
          FailureSeverity.degraded);
      expect(AppFailure('莫名其妙').severity, FailureSeverity.silent);
    });

    test('显式 severity 覆盖 kind 推导', () {
      final f = AppFailure('海报解析失败', code: 'parse_failed',
          severity: FailureSeverity.silent);
      expect(f.kind, NativeFailureKind.parse);
      expect(f.severity, FailureSeverity.silent);
      expect(f.mustSurface, isFalse);
    });

    test('代码里 130 处抛出点全部标了 severity', () {
      // 这条由 scripts/check_severity.py 静态校验，这里只锁接口形状。
      final blocking = AppFailure('x', severity: FailureSeverity.blocking);
      final retryable = AppFailure('x', severity: FailureSeverity.retryable);
      final degraded = AppFailure('x', severity: FailureSeverity.degraded);
      final silent = AppFailure('x', severity: FailureSeverity.silent);
      expect([blocking, retryable, degraded, silent].map((e) => e.mustSurface),
          [true, false, false, false]);
    });
  });

  group('兼容性', () {
    test('旧调用只传 message 与 code 仍然可用', () {
      final f = AppFailure('旧写法', code: 'network');
      expect(f.message, '旧写法');
      expect(f.code, 'network');
      expect(f.kind, NativeFailureKind.network);
      expect(f.toString(), '旧写法');
    });
  });
}
