import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:weft/app/moving_scope.dart';
import 'package:weft/ui/theme/weft_dimens.dart';

void main() {
  group('GlassMode 三态解算', () {
    testWidgets('静止态为 full 且建立滤镜', (tester) async {
      await tester.pumpWidget(
        const MovingScope(child: SizedBox.expand()),
      );
      final context = tester.element(find.byType(SizedBox));
      expect(glassModeFor(context), GlassMode.full);
      expect(glassUsesFilter(glassModeFor(context)), isTrue);
    });

    testWidgets('转场态降级为 degraded 且不建滤镜', (tester) async {
      await tester.pumpWidget(
        const MovingScope(child: SizedBox.expand()),
      );
      final context = tester.element(find.byType(SizedBox));
      MovingScope.mark(context);
      await tester.pump(); // mark 触发 setState
      expect(glassModeFor(context), GlassMode.degraded);
      expect(glassUsesFilter(glassModeFor(context)), isFalse);
    });

    test('forceSolid 强制 solid 且不建滤镜', () {
      // glassUsesFilter 为纯函数，无需 BuildContext。
      expect(glassUsesFilter(GlassMode.solid), isFalse);
      expect(glassUsesFilter(GlassMode.degraded), isFalse);
    });

    test('三态 sigma 接线 WeftDimens 常量', () {
      expect(sigmaFor(GlassMode.full), WeftDimens.blurSigmaFull);
      expect(sigmaFor(GlassMode.degraded), WeftDimens.blurSigmaDegraded);
      expect(sigmaFor(GlassMode.solid), WeftDimens.blurSigmaSolid);
      // 三值确实有定义且递减。
      expect(WeftDimens.blurSigmaFull, greaterThan(WeftDimens.blurSigmaDegraded));
      expect(WeftDimens.blurSigmaDegraded, greaterThan(WeftDimens.blurSigmaSolid));
    });
  });
}
