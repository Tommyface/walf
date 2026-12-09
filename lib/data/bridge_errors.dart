library;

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
  ///
  /// 四级而不是布尔，因为「必须让用户知道」有三种强度：
  /// 阻断（这条内容看不了）、可重试（再点一次可能好）、降级（少了一部分但不影响主体）。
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

  /// 兼容旧判据：只有阻断级才必须弹到用户面前。
  bool get mustSurface => severity == FailureSeverity.blocking;
}

/// 失败呈现强度。
enum FailureSeverity {
  /// 阻断：这条内容看不了，必须弹错并给「换源 / 返回」。
  blocking,

  /// 可重试：网络与超时，弹一条带「重试」的提示。
  retryable,

  /// 降级：少了一部分（存储写失败、单源挂掉），底部条提示即可。
  degraded,

  /// 静默：只进日志与播放日记，不打扰用户（海报、榜单空）。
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

  /// 显式覆盖呈现强度；为空时按 [kind] 推导。
  ///
  /// 用于「同类错误、不同场景」：海报解析失败属 parse（阻断级），
  /// 但海报只是列表装饰，应当静默，所以调用点传 `severity: silent`。
  FailureSeverity? severityOverride;

  FailureSeverity get severity => severityOverride ?? kind.severity;

  bool get mustSurface => severity == FailureSeverity.blocking;

  @override
  String toString() => message;
}

String coverFailureText(String failure) {
  switch (failure) {
    case 'missing_cover':
      return '本站没有这张海报';
    case 'timeout':
      return '海报加载超时，稍后重试';
    case 'invalid_response':
      return '海报数据异常，稍后重试';
    case 'request':
      return '海报请求失败，稍后重试';
  }
  return '海报暂不可用';
}
