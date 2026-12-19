import 'package:flutter/scheduler.dart';

/// 封面挂载闸门：限制每帧新挂载的封面数量，压掉「一页 20 张同时上传纹理」
/// 造成的 raster 尖刺（241–247 实测：单帧 raster 88–93ms 全来自新页首帧）。
///
/// 用法：卡片 build 时若尚未放行，调 [schedule] 排队并返回占位；
/// 每帧末尾放行 [perFrame] 个，被放行的 widget `setState` 后下一帧才真正挂
/// `Image.file`，纹理上传自然摊到多帧。
class CoverGate {
  CoverGate._();

  /// 每帧放行数量。一屏 3 列 × 6 行 ≈ 18 张，按 6/帧 摊 3 帧，单帧上传 ≤6 张。
  static const int perFrame = 6;

  /// 队列上限：超出直接放行，避免长列表滚动时排队无限增长（滚出屏幕的
  /// 卡片会被回收，队列里的回调在 unmounted 时自行 return）。
  static const int maxQueue = 240;

  static final List<void Function()> _queue = <void Function()>[];
  static bool _armed = false;

  static void schedule(void Function() release) {
    if (_queue.length >= maxQueue) {
      release();
      return;
    }
    _queue.add(release);
    _arm();
  }

  static void _arm() {
    if (_armed) return;
    _armed = true;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _armed = false;
      var budget = perFrame;
      while (budget > 0 && _queue.isNotEmpty) {
        final release = _queue.removeAt(0);
        budget -= 1;
        try {
          release();
        } catch (_) {
          // 单个卡片出错不影响其余放行。
        }
      }
      if (_queue.isNotEmpty) _arm();
    });
    SchedulerBinding.instance.scheduleFrame();
  }
}
