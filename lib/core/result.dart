library;

import 'failure.dart';

/// 通用结果类型（G1）：把「成功值或失败」显式化，避免上层用
/// `null`/异常混着表达失败。core 层内部与新代码优先使用。
sealed class AppResult<T> {
  const AppResult();

  bool get isOk => this is AppOk<T>;
  bool get isFailed => this is AppError<T>;

  T? get valueOrNull => switch (this) {
        AppOk<T>(:final value) => value,
        AppError<T>() => null,
      };

  AppFailure? get errorOrNull => switch (this) {
        AppOk<T>() => null,
        AppError<T>(:final error) => error,
      };

  R fold<R>(R Function(T value) onOk, R Function(AppFailure error) onError) =>
      switch (this) {
        AppOk<T>(:final value) => onOk(value),
        AppError<T>(:final error) => onError(error),
      };
}

final class AppOk<T> extends AppResult<T> {
  const AppOk(this.value);
  final T value;
}

final class AppError<T> extends AppResult<T> {
  const AppError(this.error);
  final AppFailure error;
}
