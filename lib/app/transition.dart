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

  // ---------- 关键帧（设计稿 line 1336–1345，批次 D3）----------
  /// push：新屏从 +34% / opacity .35 滑入到 0 / 1。
  static const double pushEnterOffset = 0.34;
  static const double pushEnterOpacity = 0.35;

  /// push：旧屏从 0 / 1 退到 -28% / opacity .5。
  static const double pushExitOffset = -0.28;
  static const double pushExitOpacity = 0.5;

  /// pop：新屏（返回目标）从 -28% / .5 滑入到 0 / 1（复用 pushExit*）。
  /// pop：旧屏（当前页）从 0 / 1 退到 +100% / 1。
  static const double popExitOffset = 1.0;

  /// tab：新屏纵向 +14px / opacity 0 → 0 / 1；旧屏纯淡出。
  static const double tabEnterOffsetY = 14;

  /// 转场期间摘除磨砂滤镜的保持时长。
  ///
  /// `push + 40`：转场本身 340ms，再加 40ms 余量确保最后一帧的
  /// `BackdropFilter` 重建不落进动画窗口。
  static const movingHold = Duration(milliseconds: 380);

  /// 滚动期间摘除磨砂的保持时长。
  ///
  /// 比 [movingHold] 长很多：手指停下后滚动惯性还在跑，列表仍在每帧重绘；
  /// 只留 380ms 会在惯性末段把 `BackdropFilter` 重建回来，
  /// 实测 raster 尖刺 87–93ms 就在这里。720ms 覆盖常见 fling 尾巴。
  static const scrollHold = Duration(milliseconds: 720);

  // ---------- 侧滑返回（批次 E3，设计稿 line ~1420）----------
  /// 左缘可触发侧滑的命中宽度（逻辑像素）。只有从屏幕左缘这一段起手才响应，
  /// 避免与列表横向滚动、播放器手势冲突。
  static const double edgeSwipeWidth = 28;

  /// 松手提交返回的位移阈值 `p = dx / 屏宽`：超过则 pop，否则回弹。
  /// 设计稿 `p > .32`；这里用同一数字。
  static const double edgeSwipeCommit = 0.32;
}

/// E3 侧滑提交判定（纯函数，便于单测）。
///
/// `progress` 为拖动位移占屏宽比例；只有进度超过 [WeftTransition.edgeSwipeCommit]
/// 才提交返回。等于阈值不提交（严格大于），与设计稿 `p > .32` 一致。
bool shouldCommitEdgeSwipe(double progress) =>
    progress > WeftTransition.edgeSwipeCommit;

/// 把水平拖动像素换算成屏宽占比，并夹到 [0,1]。
double edgeSwipeProgress(double dragPixels, double screenWidth) =>
    screenWidth <= 0 ? 0 : (dragPixels / screenWidth).clamp(0.0, 1.0);
