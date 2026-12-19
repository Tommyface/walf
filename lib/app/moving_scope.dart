import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';

import '../data/frame_timing_log.dart';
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

  /// 滚动期间保持「运动中」：滚动每帧都发通知，这里只延长保持窗口，
  /// 不重建 widget（已经在 degraded 态就不动）。
  static void markHold(BuildContext context) => _of(context)?._markHold();

  @override
  State<MovingScope> createState() => _MovingScopeState();
}

class _MovingScopeState extends State<MovingScope> {
  bool _moving = false;
  Timer? _timer;
  DateTime? _holdUntil;

  void _mark() {
    _timer?.cancel();
    if (!_moving) setState(() => _moving = true);
    _timer = Timer(WeftTransition.movingHold, () {
      if (mounted) setState(() => _moving = false);
    });
  }

  /// 滚动通知专用：只延长 `_holdUntil`，已经在 moving 就不再 setState；
  /// 全生命周期只维持一个 Timer，不会每帧新建。
  void _markHold() {
    PerfMark.add('navhold', 0);
    _holdUntil = DateTime.now().add(WeftTransition.scrollHold);
    if (_moving) return;
    setState(() => _moving = true);
    _scheduleReset();
  }

  void _scheduleReset() {
    _timer?.cancel();
    _timer = Timer(WeftTransition.scrollHold, () {
      final left = _holdUntil?.difference(DateTime.now());
      if (left != null && left > Duration.zero) {
        _scheduleReset();
        return;
      }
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
  if (forceSolid || GlassTuning.forceSolid) return GlassMode.solid;
  return watchMoving(context) ? GlassMode.degraded : GlassMode.full;
}

/// 玻璃性能 A/B 开关（诊断用）。
///
/// - `files/noblur` → 全应用不建任何 `BackdropFilter`（`forceSolid`）。
/// - `files/capsuleblur` → 底部胶囊保留磨砂（默认关闭，见下）。
///
/// 胶囊默认不建滤镜：A/B 实测（同一 APK、各 6 次 fling）
/// 建滤镜 raster ≥ 16ms 65 帧（慢帧 10.2%），不建 10 帧（5.4%）。
/// 胶囊位置贴在屏幕底、叠在整张滚动列表上，任何背景变化（封面加载、
/// 轮播每 6 秒翻页、滚动）都要重采样一遍全宽背景位图（sigma 16），
/// 这是当前 raster 尖刺的最大单点。
class GlassTuning {
  GlassTuning._();

  static bool forceSolid = false;

  /// 底部胶囊是否建磨砂；默认 false（纯半透明白，无重采样）。
  static bool capsuleBlur = false;

  static const String probeDir = '/data/data/com.weft.player/files';

  static void probe() {
    try {
      forceSolid = File('$probeDir/noblur').existsSync();
      capsuleBlur = File('$probeDir/capsuleblur').existsSync();
    } catch (_) {
      forceSolid = false;
      capsuleBlur = false;
    }
  }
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
