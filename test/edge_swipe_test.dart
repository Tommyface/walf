import 'package:flutter_test/flutter_test.dart';
import 'package:weft/app/transition.dart';

void main() {
  group('E3 侧滑阈值 p > 0.32', () {
    test('严格大于阈值才提交', () {
      expect(shouldCommitEdgeSwipe(0.33), isTrue);
      expect(shouldCommitEdgeSwipe(0.5), isTrue);
      expect(shouldCommitEdgeSwipe(0.9), isTrue);
    });

    test('等于与小于阈值回弹', () {
      expect(shouldCommitEdgeSwipe(0.32), isFalse); // 严格大于
      expect(shouldCommitEdgeSwipe(0.31), isFalse);
      expect(shouldCommitEdgeSwipe(0.0), isFalse);
    });
  });

  group('E3 位移换算', () {
    test('按屏宽取比例并夹到 [0,1]', () {
      expect(edgeSwipeProgress(160, 500), closeTo(0.32, 1e-9));
      expect(edgeSwipeProgress(250, 500), 0.5);
      expect(edgeSwipeProgress(800, 500), 1.0); // 超屏宽夹到 1
      expect(edgeSwipeProgress(-10, 500), 0.0); // 负位移夹到 0
    });

    test('屏宽为 0 不除零', () {
      expect(edgeSwipeProgress(100, 0), 0.0);
    });

    test('阈值常量与设计稿一致', () {
      expect(WeftTransition.edgeSwipeCommit, 0.32);
      expect(WeftTransition.edgeSwipeWidth, 28);
    });
  });
}
