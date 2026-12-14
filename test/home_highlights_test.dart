import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:weft/ui/components/home_highlights.dart';

void main() {
  testWidgets('三榜 pill 渲染并响应切换', (tester) async {
    var selected = 0;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: HomeHighlights(
          boardLabels: const ['热播榜', '新剧榜', '口碑榜'],
          selectedBoard: selected,
          onBoardChanged: (i) => selected = i,
          continueWatching: 0,
          continueBuilder: (_, __) => const SizedBox.shrink(),
          onOpenContinue: (_) {},
          recentCount: 0,
          recentBuilder: (_, __) => const SizedBox.shrink(),
        ),
      ),
    ));

    expect(find.byKey(const ValueKey('rank-board-0')), findsOneWidget);
    expect(find.byKey(const ValueKey('rank-board-1')), findsOneWidget);
    expect(find.byKey(const ValueKey('rank-board-2')), findsOneWidget);
    expect(find.text('热播榜'), findsOneWidget);
    expect(find.text('新剧榜'), findsOneWidget);
    expect(find.text('口碑榜'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('rank-board-1')));
    expect(selected, 1);
  });

  testWidgets('连续观看与最近更新按数量渲染', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: HomeHighlights(
            boardLabels: const [],
            selectedBoard: 0,
            onBoardChanged: (_) {},
            continueWatching: 3,
            continueBuilder: (context, i) =>
                ColoredBox(color: Color(0xFF000000 + i)),
            onOpenContinue: (_) {},
            recentCount: 4,
            recentBuilder: (context, i) =>
                SizedBox(key: ValueKey('recent-$i')),
          ),
        ),
      ),
    ));

    expect(find.byKey(const ValueKey('continue-0')), findsOneWidget);
    expect(find.byKey(const ValueKey('continue-1')), findsOneWidget);
    expect(find.byKey(const ValueKey('continue-2')), findsOneWidget);
    expect(find.text('继续观看'), findsOneWidget);
    expect(find.text('最近更新'), findsOneWidget);
    expect(find.text('共 4 部'), findsOneWidget);
    for (var i = 0; i < 4; i++) {
      expect(find.byKey(ValueKey('recent-$i')), findsOneWidget);
    }
  });

  testWidgets('空数据时三榜仍可渲染但无横滑/网格', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: HomeHighlights(
          boardLabels: const ['热播榜'],
          selectedBoard: 0,
          onBoardChanged: (_) {},
          continueWatching: 0,
          continueBuilder: (_, __) => const SizedBox.shrink(),
          onOpenContinue: (_) {},
          recentCount: 0,
          recentBuilder: (_, __) => const SizedBox.shrink(),
        ),
      ),
    ));
    expect(find.byKey(const ValueKey('rank-board-0')), findsOneWidget);
    expect(find.text('继续观看'), findsNothing);
    expect(find.byKey(const ValueKey('continue-0')), findsNothing);
  });
}
