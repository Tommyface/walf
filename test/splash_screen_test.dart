import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:weft/ui/components/splash_screen.dart';

void main() {
  testWidgets('SplashScreen 在 reveal 前停在 1000ms 定帧，reveal 后走完退场', (
    tester,
  ) async {
    var finished = false;
    Widget build(bool reveal) => Directionality(
      textDirection: TextDirection.ltr,
      child: SplashScreen(
        reveal: reveal,
        onFinished: () => finished = true,
      ),
    );

    await tester.pumpWidget(build(false));
    expect(find.text('澜影'), findsOneWidget);
    expect(find.text('聚合播放器'), findsNothing);

    // 未就绪：走到 1000ms 定帧后停住
    await tester.pump(const Duration(milliseconds: 1000));
    await tester.pump(const Duration(milliseconds: 500));
    expect(finished, isFalse);
    expect(find.text('澜影'), findsOneWidget);

    // 首页就绪：走完 1000→1360ms 退场
    await tester.pumpWidget(build(true));
    await tester.pump(const Duration(milliseconds: 400));
    expect(finished, isTrue);
  });
}
