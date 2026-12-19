import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import '../../data/frame_timing_log.dart';

/// 渲染阶段计时探针：包在整棵树（或某个子树）外面，
/// 把 `performLayout` / `paint` 的耗时分别记成 `<tag>L` / `<tag>P`。
///
/// 用来回答「build 段里 10ms 的 widget build 之外，110ms 到底在布局还是绘制」。
/// 只在诊断期开（`PerfMark.enabled`）；release 正常发布可整块删掉。
class PerfProbe extends SingleChildRenderObjectWidget {
  const PerfProbe({super.key, required this.tag, super.child});

  final String tag;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderPerfProbe(tag);

  @override
  void updateRenderObject(BuildContext context, RenderObject renderObject) {
    (renderObject as _RenderPerfProbe).tag = tag;
  }
}

class _RenderPerfProbe extends RenderProxyBox {
  _RenderPerfProbe(this.tag);

  String tag;

  @override
  void performLayout() {
    if (!PerfMark.enabled) {
      super.performLayout();
      return;
    }
    final sw = Stopwatch()..start();
    super.performLayout();
    PerfMark.add('${tag}L', sw.elapsedMicroseconds);
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (!PerfMark.enabled) {
      super.paint(context, offset);
      return;
    }
    final sw = Stopwatch()..start();
    super.paint(context, offset);
    PerfMark.add('${tag}P', sw.elapsedMicroseconds);
  }
}
