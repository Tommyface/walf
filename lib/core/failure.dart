library;

/// 应用失败类型的基础定义（G1）。
///
/// 从 data/bridge_errors.dart 迁入 core 层，让失败语义不再依赖具体的数据桥。
/// bridge_errors.dart 通过 export 转发，所有旧 import 路径继续可用。

enum NativeFailureKind {
  network,
  parse,
  schema,
  module,
  timeout,
  unsupported,
  storage,
  unknown;

  static NativeFailureKind fromCode(String? code) {
    if (code == null || code.isEmpty) return NativeFailureKind.unknown;
    final c = code.toLowerCase();
    if (c.contains('timeout') || c.contains('deadline')) {
      return NativeFailureKind.timeout;
    }
    if (c.contains('network') ||
        c.contains('http') ||
        c.contains('dial') ||
        c.contains('dns') ||
        c.contains('connection') ||
        c.contains('reset')) {
      return NativeFailureKind.network;
    }
    if (c.contains('parse') ||
        c.contains('selector') ||
        c.contains('regex') ||
        c.contains('html')) {
      return NativeFailureKind.parse;
    }
    // module 必须先于 schema：模块错误码里常带 "schema"/"type" 字样，
    // 反过来判会把模块脚本错误误分成数据结构错误。这个顺序由测试锁定。
    if (c.contains('module') ||
        c.contains('script') ||
        c.contains('js') ||
        c.contains('capabilit')) {
      return NativeFailureKind.module;
    }
    if (c.contains('schema') ||
        c.contains('invalid') ||
        c.contains('missing') ||
        c.contains('type')) {
      return NativeFailureKind.schema;
    }
    if (c.contains('unsupported') || c.contains('not_supported')) {
      return NativeFailureKind.unsupported;
    }
    if (c.contains('storage') ||
        c.contains('disk') ||
        c.contains('file') ||
        c.contains('database')) {
      return NativeFailureKind.storage;
    }
    return NativeFailureKind.unknown;
  }

  /// 呈现策略：决定这条失败要不要打断用户。
  FailureSeverity get severity {
    switch (this) {
      case NativeFailureKind.parse:
      case NativeFailureKind.schema:
      case NativeFailureKind.module:
      case NativeFailureKind.unsupported:
        return FailureSeverity.blocking;
      case NativeFailureKind.network:
      case NativeFailureKind.timeout:
        return FailureSeverity.retryable;
      case NativeFailureKind.storage:
        return FailureSeverity.degraded;
      case NativeFailureKind.unknown:
        return FailureSeverity.silent;
    }
  }

  bool get mustSurface => severity == FailureSeverity.blocking;
}

/// 失败呈现强度。
enum FailureSeverity {
  blocking,
  retryable,
  degraded,
  silent,
}

class AppFailure implements Exception {
  AppFailure(
    this.message, {
    this.code = '',
    this.detail = '',
    FailureSeverity? severity,
  }) : kind = NativeFailureKind.fromCode(code),
       severityOverride = severity;

  final String message;
  final String code;
  final String detail;
  final NativeFailureKind kind;
  FailureSeverity? severityOverride;

  FailureSeverity get severity => severityOverride ?? kind.severity;
  bool get mustSurface => severity == FailureSeverity.blocking;

  @override
  String toString() => message;
}
