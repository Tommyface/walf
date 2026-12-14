import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:weft/app/moving_scope.dart';
import 'package:weft/ui/components/app_bottom_navigation.dart';
import 'package:weft/ui/theme/weft_dimens.dart';

Widget _buildCapsule() => MovingScope(
      child: MaterialApp(
        home: Scaffold(
          body: AppBottomNavigation(
            selectedIndex: 0,
            onDestinationSelected: (_) {},
            destinations: const [
              NavigationDestination(icon: Icon(Icons.home), label: '发现'),
              NavigationDestination(icon: Icon(Icons.bookmark), label: '追剧'),
            ],
          ),
        ),
      ),
    );

/// 胶囊本体装饰：有 borderRadius 的 BoxDecoration（胶囊底衬）。
BoxDecoration _capsuleDecoration(WidgetTester tester) {
  final found = find.byWidgetPredicate((w) {
    if (w is! DecoratedBox || w.decoration is! BoxDecoration) return false;
    final box = w.decoration as BoxDecoration;
    // 胶囊本体高度 60 / 圆角 30；选中药丸圆角 19，靠 radius 区分。
    final radius = box.borderRadius?.resolve(TextDirection.ltr).topLeft.x;
    return radius == WeftDimens.capsuleRadius;
  });
  expect(found, findsOneWidget, reason: '应有一个圆角 30 的胶囊本体');
  final box = tester.widget<DecoratedBox>(found).decoration as BoxDecoration;
  return box;
}

void main() {
  testWidgets('浅色磨砂玻璃：静止态含 BackdropFilter，胶囊系数小于通用系数', (tester) async {
    await tester.pumpWidget(_buildCapsule());
    final filters = find.byWidgetPredicate((w) => w is BackdropFilter);
    expect(filters, findsOneWidget, reason: '悬浮胶囊应保留磨砂');
    // capsuleBlurSigma 必须显著小于通用 blurSigmaFull（24 太重）。
    expect(WeftDimens.capsuleBlurSigma, lessThan(WeftDimens.blurSigmaFull));
    // 且要比上一版 10 更浓，才能把下方内容磨成图二那样的柔和色块。
    expect(WeftDimens.capsuleBlurSigma, greaterThan(10));
  });

  testWidgets('浅色磨砂玻璃：白色低 alpha 填充、白描边、零阴影（去横贯长条）', (tester) async {
    await tester.pumpWidget(_buildCapsule());
    final box = _capsuleDecoration(tester);
    expect(box.gradient, isNull, reason: '不应有渐变底色');
    expect(box.color, isNotNull);
    // 关键契约：浅色半透明——白色且低 alpha，让下方彩色封面透出。
    expect(box.color!.computeLuminance(), greaterThan(0.8),
        reason: '胶囊填充必须是浅色（白磨砂），深色填充会成实心块');
    expect(box.color!.alpha, lessThan(100),
        reason: 'alpha 必须低（约 24%=0x3D），厚填充会盖死内容变白板');
    expect(box.color!.alpha, greaterThan(0), reason: '填充不能全透明，要有玻璃质感');
    expect(box.border, isNotNull, reason: '应有白色高光描边勾勒玻璃边缘');
    // 零阴影：旧版阴影向左右扩散压暗背景成「横贯长条」，必须移除。
    expect(box.boxShadow, isNull, reason: '不能有阴影，否则胶囊周围出现横贯长条');
  });

  testWidgets('图二效果：选中态是浅色半透明磨砂圆、白描边（非绿色实心药丸）',
      (tester) async {
    await tester.pumpWidget(_buildCapsule());
    final pills = find.byWidgetPredicate((w) {
      if (w is! DecoratedBox || w.decoration is! BoxDecoration) return false;
      return (w.decoration as BoxDecoration).borderRadius
              ?.resolve(TextDirection.ltr).topLeft.x ==
          WeftDimens.pillRadius;
    });
    expect(pills, findsOneWidget);
    final box = tester.widget<DecoratedBox>(pills).decoration as BoxDecoration;
    // 关键契约：选中高亮是浅色半透明白色磨砂圆，让下方内容透出（图二同款）。
    expect(box.color!.computeLuminance(), greaterThan(0.8),
        reason: '选中高亮必须是浅色（白磨砂），不能是深绿实心');
    expect(box.color!.alpha, lessThan(200),
        reason: '选中高亮必须半透明（约 42%），实心药丸会盖死下方内容');
    expect(box.color!.alpha, greaterThan(0), reason: '选中高亮不能全透明');
    expect(box.border, isNotNull, reason: '选中高亮应有白色描边勾边');
  });

  testWidgets('转场期降级：摘除磨砂但仍保留浅色胶囊形态', (tester) async {
    await tester.pumpWidget(_buildCapsule());
    final navContext = tester.element(find.byType(AppBottomNavigation));
    MovingScope.mark(navContext);
    await tester.pump();
    expect(find.byWidgetPredicate((w) => w is BackdropFilter), findsNothing,
        reason: '转场期不建滤镜');
    // 降级态用略浓白兜底，胶囊本体仍在且仍是浅色。
    final box = _capsuleDecoration(tester);
    expect(box.color!.computeLuminance(), greaterThan(0.8));
    expect(box.color!.alpha, greaterThan(0));
  });

  testWidgets('图二效果：所有项都有图标+标签，未选中项深色文字、无投影', (tester) async {
    await tester.pumpWidget(_buildCapsule());
    final projected = find.byWidgetPredicate((w) {
      if (w is! Transform) return false;
      final t = w.transform.getTranslation();
      return t.x == 0 && t.y == 1;
    });
    expect(projected, findsNothing, reason: '浅色玻璃底不应有黑色投影层');
    // 未选中图标用深色系（onSurface），不是白色。
    final iconTheme = tester.widget<IconTheme>(
      find.descendant(
        of: find.byKey(const ValueKey('bottom-nav-1')),
        matching: find.byType(IconTheme),
      ),
    );
    expect(iconTheme.data.color!.computeLuminance(), lessThan(0.8),
        reason: '未选中图标应为深色（图二同款）');
    // 图二同款：选中/未选中每一项都显示文字标签。
    expect(find.text('发现'), findsOneWidget, reason: '选中项显示标签');
    expect(find.text('追剧'), findsOneWidget, reason: '未选中项也显示标签（图二同款）');
  });

  testWidgets('按压反馈不改变胶囊结构（磨砂/描边仍在，始终无阴影）', (tester) async {
    await tester.pumpWidget(_buildCapsule());
    final tab = find.byKey(const ValueKey('bottom-nav-1'));
    await tester.startGesture(tester.getCenter(tab));
    await tester.pump(const Duration(milliseconds: 60));
    expect(find.byWidgetPredicate((w) => w is BackdropFilter), findsOneWidget);
    expect(_capsuleDecoration(tester).boxShadow, isNull);
    expect(_capsuleDecoration(tester).border, isNotNull);
    await tester.pumpAndSettle();
  });
}
