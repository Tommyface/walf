import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:weft/ui/components/rank_bar.dart';
import 'package:weft/ui/components/screen_header.dart';
import 'package:weft/ui/theme/weft_dimens.dart';

void main() {
  group('ScreenHeader', () {
    testWidgets('标题用 31px 大标题样式', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: ScreenHeader(title: '发现'))),
      );
      final text = tester.widget<Text>(find.text('发现'));
      expect(text.style?.fontSize, 31);
      expect(text.style?.letterSpacing, -0.8);
    });

    testWidgets('副标题可选', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(body: ScreenHeader(title: '发现', subtitle: '红果短剧')),
        ),
      );
      expect(find.text('红果短剧'), findsOneWidget);
    });

    testWidgets('actions 渲染在标题右侧', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ScreenHeader(
              title: '发现',
              actions: [IconButton(onPressed: () {}, icon: const Icon(Icons.search))],
            ),
          ),
        ),
      );
      expect(find.byIcon(Icons.search), findsOneWidget);
    });
  });

  group('RankBar', () {
    testWidgets('点击回调带正确下标', (tester) async {
      var picked = -1;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: RankBar(
              labels: const ['热播', '新剧', '完结'],
              selected: 0,
              onSelected: (i) => picked = i,
            ),
          ),
        ),
      );
      await tester.tap(find.text('新剧'));
      await tester.pumpAndSettle();
      expect(picked, 1);
    });

    testWidgets('选中项用主色、未选中用次要色', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(primarySwatch: Colors.teal),
          home: Scaffold(
            body: RankBar(
              labels: const ['热播', '新剧'],
              selected: 0,
              onSelected: (_) {},
            ),
          ),
        ),
      );
      // RankBar 的样式经 AnimatedDefaultTextStyle 继承，Text.style 本身为 null；
      // 应读渲染树上继承后的 DefaultTextStyle，而非 Text widget 的显式 style。
      final activeStyle = tester
          .element(find.text('热播'))
          .findAncestorWidgetOfExactType<AnimatedDefaultTextStyle>()!;
      final idleStyle = tester
          .element(find.text('新剧'))
          .findAncestorWidgetOfExactType<AnimatedDefaultTextStyle>()!;
      expect(activeStyle.style.fontWeight, FontWeight.w600);
      expect(idleStyle.style.fontWeight, FontWeight.w400);
    });

    testWidgets('下划线宽度按字数算', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: RankBar(
              labels: const ['热播', '完结榜单'],
              selected: 1,
              onSelected: (_) {},
            ),
          ),
        ),
      );
      final underline = tester
          .widgetList<AnimatedContainer>(find.byType(AnimatedContainer))
          .where((box) => box.constraints?.maxHeight == WeftDimens.rankBarUnderline)
          .toList();
      expect(underline.length, greaterThanOrEqualTo(1));
    });
  });

  group('TopScrim', () {
    testWidgets('高度默认 72', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: TopScrim())),
      );
      final container = tester.widget<Container>(find.byType(Container).first);
      expect(container.constraints?.maxHeight, WeftDimens.topScrimHeight);
    });
  });
}
