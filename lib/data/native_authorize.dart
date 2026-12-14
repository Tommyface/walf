part of 'core_bridge.dart';

/// 站源可用性校验（不含用户权限判定）。
///
/// 只搬这两个：authorize 与 downloadPermission 是 NativeActions mixin 的
/// 抽象成员，搬进 extension 会让 NativeRepository 不再满足 mixin 契约。
extension NativeRepositoryAvailability on NativeRepository {
  /// 仅校验站源是否属于当前版本，不涉及用户权限。
  /// 供锁屏放行的离线读（catalogCache）在原生 I/O 前拦住未知/不可用站源，
  /// 避免把不可用源透传到 Go 侧再抛含糊的「本地核心调用失败」。
  void authorizeAvailability(String source) {
    if (!SourceSite.isAvailable(source)) {
      throw AppFailure('当前版本不包含此站源', severity: FailureSeverity.blocking);
    }
  }


  /// catalogCache 是锁屏放行的离线读：锁屏时允许读已缓存数据，但未锁屏时
  /// 仍须拒绝当前用户无权访问的源（否则透传到 Go 抛含糊的平台错误）。
  void authorizeCached(String source) {
    authorizeAvailability(source);
    if (access != null && !access!.locked && !access!.allowsSource(source)) {
      throw AppFailure('当前用户没有此操作权限', severity: FailureSeverity.blocking);
    }
  }
}
