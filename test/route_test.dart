import 'package:flutter_test/flutter_test.dart';
import 'package:weft/app/route.dart';

void main() {
  group('WeftRoute 返回栈', () {
    test('十个页面各就位', () {
      expect(WeftRoute.values.length, 10);
      expect(WeftRoute.home.depth, 0);
      expect(WeftRoute.player.depth, 2);
    });

    test('player 的 parent 是 detail 而不是 home', () {
      expect(WeftRoute.player.parent, WeftRoute.detail);
      expect(WeftRoute.player.back(), WeftRoute.detail);
      expect(WeftRoute.detail.back(), WeftRoute.home);
    });

    test('Tab 页 back 返回 null，交给系统返回键', () {
      for (final route in WeftRoute.values.where((r) => r.isTab)) {
        expect(route.back(), isNull, reason: '$route');
      }
    });

    test('胶囊只在 Tab 页显示', () {
      for (final route in WeftRoute.values) {
        expect(route.showsCapsule, route.depth == 0 && !route.isMedia,
            reason: '$route');
      }
      expect(WeftRoute.home.showsCapsule, isTrue);
      expect(WeftRoute.detail.showsCapsule, isFalse);
      expect(WeftRoute.player.showsCapsule, isFalse);
    });
  });

  group('转场方向', () {
    test('推入', () {
      expect(directionOf(WeftRoute.home, WeftRoute.detail), TransDir.push);
      expect(directionOf(WeftRoute.detail, WeftRoute.player), TransDir.push);
    });

    test('弹出', () {
      expect(directionOf(WeftRoute.detail, WeftRoute.home), TransDir.pop);
      expect(directionOf(WeftRoute.player, WeftRoute.detail), TransDir.pop);
    });

    test('Tab 切换', () {
      expect(directionOf(WeftRoute.home, WeftRoute.follow), TransDir.tab);
      expect(directionOf(WeftRoute.me, WeftRoute.local), TransDir.tab);
    });

    test('同级二级页之间按深度比较', () {
      expect(directionOf(WeftRoute.detail, WeftRoute.settings), TransDir.pop);
    });
  });

}
