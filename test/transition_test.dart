import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:weft/app/page_route.dart';
import 'package:weft/app/transition.dart';

void main() {
  group('WeftTransition 常量', () {
    test('三组时长与原型一致', () {
      expect(WeftTransition.push.inMilliseconds, 340);
      expect(WeftTransition.tabIn.inMilliseconds, 260);
      expect(WeftTransition.tabOut.inMilliseconds, 140);
    });

    test('movingHold 比 push 长 40ms', () {
      expect(
        WeftTransition.movingHold.inMilliseconds -
            WeftTransition.push.inMilliseconds,
        40,
      );
    });

    test('tabOut 约为 tabIn 的 54%', () {
      final ratio =
          WeftTransition.tabOut.inMilliseconds /
          WeftTransition.tabIn.inMilliseconds;
      expect(ratio, closeTo(0.54, 0.02));
    });

    test('曲线在两端收敛到 0 和 1', () {
      expect(WeftTransition.ease.transform(0), closeTo(0, 0.01));
      expect(WeftTransition.ease.transform(1), closeTo(1, 0.01));
    });
  });

  group('WeftPageRoute', () {
    testWidgets('推入耗时等于 push 常量', (tester) async {
      final route = WeftPageRoute<void>(
        builder: (_) => const SizedBox.shrink(),
      );
      expect(route.transitionDuration, WeftTransition.push);
      expect(route.reverseTransitionDuration, WeftTransition.push);
    });

    testWidgets('推入后页面可见', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () => Navigator.of(context).push(
                WeftPageRoute<void>(
                  builder: (_) => const Scaffold(body: Text('第二页')),
                ),
              ),
              child: const Text('推入'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('推入'));
      await tester.pumpAndSettle();
      expect(find.text('第二页'), findsOneWidget);
    });
  });

  group('WeftTabSwitcher', () {
    testWidgets('切 index 时换内容', (tester) async {
      Widget build(int index) => MaterialApp(
        home: WeftTabSwitcher(index: index, child: Text('页$index')),
      );
      await tester.pumpWidget(build(0));
      expect(find.text('页0'), findsOneWidget);
      await tester.pumpWidget(build(1));
      await tester.pumpAndSettle();
      expect(find.text('页1'), findsOneWidget);
    });
  });
}
