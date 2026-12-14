import 'package:flutter_test/flutter_test.dart';
import 'package:weft/app/transition.dart';

void main() {
  group('D3 转场关键帧与设计稿逐值对应', () {
    test('push 新屏从 +34% / .35 进入', () {
      expect(WeftTransition.pushEnterOffset, 0.34);
      expect(WeftTransition.pushEnterOpacity, 0.35);
    });

    test('push 旧屏退到 -28% / .5', () {
      expect(WeftTransition.pushExitOffset, -0.28);
      expect(WeftTransition.pushExitOpacity, 0.5);
    });

    test('pop 旧屏退到 +100%', () {
      expect(WeftTransition.popExitOffset, 1.0);
    });

    test('tab 新屏纵向 +14px', () {
      expect(WeftTransition.tabEnterOffsetY, 14);
    });

    test('原 6% 单屏滑入已不存在于关键帧常量', () {
      // 防止回退到旧的 0.06 起点。
      expect(WeftTransition.pushEnterOffset, isNot(0.06));
    });
  });
}
