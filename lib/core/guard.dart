library;

import 'failure.dart';

/// 前置条件守卫（G1）：把散布在各处的「条件不满足就 throw AppFailure」
/// 收成可测试的纯函数，抛出的失败统一带 code 与呈现强度。

/// 条件不满足时抛出 AppFailure；满足时无副作用。
void requireOrThrow(
  bool condition,
  String message, {
  String code = 'invalid_state',
  FailureSeverity severity = FailureSeverity.blocking,
}) {
  if (!condition) {
    throw AppFailure(message, code: code, severity: severity);
  }
}

/// 字符串非空守卫，返回原值便于链式使用。
String requireNonEmpty(
  String value,
  String message, {
  String code = 'missing_value',
}) {
  if (value.trim().isEmpty) {
    throw AppFailure(message, code: code, severity: FailureSeverity.blocking);
  }
  return value;
}
