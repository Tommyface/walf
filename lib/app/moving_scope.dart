import 'dart:async';

import 'package:flutter/widgets.dart';

import '../ui/theme/weft_dimens.dart';
import 'transition.dart';

/// 转场期间的「运动中」标记。
///
/// 磨砂玻璃（`BackdropFilter`）每帧都要重新采样一次背景位图。页面推入的 340ms 里
/// 背景一直在变，模糊采样就成了纯浪费——中低端机上这一项能吃掉十几帧。
///
/// 做法：转场开始时置 `moving = true`，[WeftTransition.movingHold]（380ms）后
/// 自动复位。`BackdropFilter` 侧读这个标记，运动中直接渲染半透明底色，跳过模糊。
///
/// 为什么是 380ms 而不是 340ms：转场 340ms 结束，但最后一帧的 `BackdropFilter`
/// 重建可能落在动画窗口边缘，留 40ms 余量。
class MovingScope extends StatefulWidget {
  const MovingScope({super.key, required this.child});

  final Widget child;

  static _MovingScopeState? _of(BuildContext context) =>
      context.findAncestorStateOfType<_MovingScopeState>();

  /// 是否处于转场中。没有 [MovingScope] 祖先时返回 false（视为静止）。
  static bool isMoving(BuildContext context) => _of(context)?._moving ?? false;

  /// 手动标记一次转场。页面推入 / Tab 切换时调它。
  static void mark(BuildContext context) => _of(context)?._mark();

  @override
  State<MovingScope> createState() => _MovingScopeState();
}

class _MovingScopeState extends State<MovingScope> {
  bool _moving = false;
  Timer? _timer;

  void _mark() {
    _timer?.cancel();
    if (!_moving) setState(() => _moving = true);
    _timer = Timer(WeftTransition.movingHold, () {
      if (mounted) setState(() => _moving = false);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return _MovingInherited(moving: _moving, child: widget.child);
  }
}

class _MovingInherited extends InheritedWidget {
  const _MovingInherited({required this.moving, required super.child});

  final bool moving;

  @override
  bool updateShouldNotify(_MovingInherited oldWidget) =>
      oldWidget.moving != moving;
}

/// 读「运动中」标记并在变化时重建。
///
/// 用 `InheritedWidget` 而不是 `setState` 往上冒：只有真正需要跳过滤镜的
/// 那几个 `BackdropFilter` 会重建，页面其余部分不动。
bool watchMoving(BuildContext context) =>
    context.dependOnInheritedWidgetOfExactType<_MovingInherited>()?.moving ??
    false;

/// 玻璃材质的三态（批次 D2）。
///
/// - [full]：静止、设备支持磨砂——真 `BackdropFilter`，sigma [WeftDimens.blurSigmaFull]。
/// - [degraded]：转场期——改半透明纯色叠加，**不建** `BackdropFilter`，
///   sigma [WeftDimens.blurSigmaDegraded] 仅作文档/降级强度标记。
/// - [solid]：低端兜底或用户主动关闭磨砂——完全不建滤镜，sigma [WeftDimens.blurSigmaSolid]。
///
/// 三态 sigma 此前零引用；本次通过 [sigmaFor] 接线启用。
enum GlassMode { full, degraded, solid }

/// 依据转场状态解算当前玻璃态。
///
/// [forceSolid] 供设置页「低端模式」显式关闭磨砂；未指定时只看转场状态。
GlassMode glassModeFor(BuildContext context, {bool forceSolid = false}) {
  if (forceSolid) return GlassMode.solid;
  return watchMoving(context) ? GlassMode.degraded : GlassMode.full;
}

/// 该状态是否应当建立 `BackdropFilter`。
///
/// 只有静止且未强制 solid 时才真正采样背景；转场期与 solid 一律跳过，
/// 与设计稿 `.phone.moving .tabbar { backdrop-filter:none }` 等价。
bool glassUsesFilter(GlassMode mode) => mode == GlassMode.full;

/// 三态对应的模糊强度，接线 [WeftDimens] 的三个 sigma 常量。
double sigmaFor(GlassMode mode) => switch (mode) {
  GlassMode.full => WeftDimens.blurSigmaFull,
  GlassMode.degraded => WeftDimens.blurSigmaDegraded,
  GlassMode.solid => WeftDimens.blurSigmaSolid,
};
