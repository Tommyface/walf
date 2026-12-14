import 'package:flutter_test/flutter_test.dart';
import 'package:weft/core/failure.dart';
import 'package:weft/core/guard.dart';
import 'package:weft/core/log.dart';
import 'package:weft/core/result.dart';
// 转发导出路径仍可用（旧 import 不破）。
import 'package:weft/data/bridge_errors.dart' as legacy;

void main() {
  group('G1 failure 迁移', () {
    test('module 先于 schema：模块错误码不被误判为数据结构错误', () {
      // 一个模块脚本错误，消息里同时含 module 与 schema 字样。
      expect(
        NativeFailureKind.fromCode('module_schema_invalid'),
        NativeFailureKind.module,
      );
      expect(
        NativeFailureKind.fromCode('js type mismatch'),
        NativeFailureKind.module,
      );
      // 纯 schema 错误（不含 module/js/capability 关键词）仍归 schema。
      expect(NativeFailureKind.fromCode('schema_invalid'), NativeFailureKind.schema);
    });

    test('八类映射与呈现强度保持', () {
      expect(NativeFailureKind.values.length, 8);
      expect(NativeFailureKind.fromCode('timeout').severity, FailureSeverity.retryable);
      expect(NativeFailureKind.fromCode('parse_failed').severity, FailureSeverity.blocking);
      expect(NativeFailureKind.fromCode('storage_full').severity, FailureSeverity.degraded);
      expect(NativeFailureKind.fromCode(null), NativeFailureKind.unknown);
    });

    test('AppFailure 旧构造签名不破', () {
      final f = legacy.AppFailure('旧写法', code: 'network');
      expect(f.message, '旧写法');
      expect(f.kind, NativeFailureKind.network);
      expect(f.toString(), '旧写法');
      expect(identical(legacy.AppFailure, AppFailure), isTrue);
    });
  });

  group('G1 result 基础件', () {
    test('AppOk 与 AppError 的 fold/访问器', () {
      const ok = AppOk<int>(7);
      final err = AppError<int>(AppFailure('x', code: 'timeout'));
      expect(ok.isOk, isTrue);
      expect(ok.valueOrNull, 7);
      expect(ok.errorOrNull, isNull);
      expect(ok.fold((v) => v + 1, (_) => -1), 8);
      expect(err.isFailed, isTrue);
      expect(err.valueOrNull, isNull);
      expect(err.errorOrNull, isNotNull);
      expect(err.fold((v) => v + 1, (_) => -1), -1);
    });
  });

  group('G1 guard 基础件', () {
    test('requireOrThrow 条件满足无副作用，否则抛 AppFailure', () {
      expect(() => requireOrThrow(true, '不应抛'), returnsNormally);
      expect(
        () => requireOrThrow(false, '缺少源', code: 'missing_source'),
        throwsA(isA<AppFailure>()
            .having((e) => e.message, 'message', '缺少源')
            .having((e) => e.code, 'code', 'missing_source')),
      );
    });

    test('requireNonEmpty 返回原值或抛', () {
      expect(requireNonEmpty('  abc  ', 'x'), '  abc  ');
      expect(() => requireNonEmpty('  ', '空值'), throwsA(isA<AppFailure>()));
    });
  });

  group('G1 log 基础件', () {
    test('coreLogLine 生成统一前缀', () {
      expect(coreLogLine('core', 'hello'), '[core] hello');
    });
  });
}
