import 'package:flutter/animation.dart';

/// 转场关键帧。与 `prototype-v3.html` 第 1300–1360 行逐值对应。
///
/// 三组时长不是随手定的：
/// - `push` 340ms：Material 3 的 `long2`（300ms）+ 40ms 缓出补偿，
///   让 `EASE` 的尾段有足够时间收敛，避免视觉上「突然停住」。
/// - `tabIn` 260ms：Tab 切换位移距离只有页面推入的三分之一，按比例减 40ms。
/// - `tabOut` 140ms：出场比入场快，`tabIn × 0.54`，0.5–0.6 区间实测最自然。
abstract final class WeftTransition {
  /// 推入 / 弹出的曲线。
  static const ease = Cubic(0.32, 0.72, 0, 1);

  static const push = Duration(milliseconds: 340);
  static const tabIn = Duration(milliseconds: 260);
  static const tabOut = Duration(milliseconds: 140);

  /// 转场期间摘除磨砂滤镜的保持时长。
  ///
  /// `push + 40`：转场本身 340ms，再加 40ms 余量确保最后一帧的
  /// `BackdropFilter` 重建不落进动画窗口。
  static const movingHold = Duration(milliseconds: 380);
}
