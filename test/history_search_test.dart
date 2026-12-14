import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:weft/domain/models.dart';
import 'package:weft/ui/screens/history_screen.dart';
import 'package:weft/ui/screens/search_screen.dart';

WatchEntry _entry(String id, DateTime at, {int episode = 1}) => WatchEntry(
  drama: Drama(id: id, source: 'dsd', title: '剧$id'),
  episode: episode,
  position: 0,
  duration: 100,
  updatedAt: at,
);

void main() {
  group('E4 历史分组 今天/昨天/更早', () {
    final now = DateTime(2026, 12, 11, 22, 0);

    test('按本地日历日分组并按时间倒序', () {
      final groups = groupWatchHistory([
        _entry('a', DateTime(2026, 12, 11, 20, 0)),
        _entry('b', DateTime(2026, 12, 10, 19, 0)),
        _entry('c', DateTime(2026, 12, 5, 18, 0)),
        _entry('d', DateTime(2026, 12, 11, 21, 0)),
      ], now: now);
      expect(groups.map((g) => g.title), ['今天', '昨天', '更早']);
      expect(groups[0].entries.map((e) => e.drama.id), ['d', 'a']); // 21点在前
      expect(groups[1].entries.single.drama.id, 'b');
      expect(groups[2].entries.single.drama.id, 'c');
    });

    test('空分组被剔除', () {
      final groups = groupWatchHistory([
        _entry('a', DateTime(2026, 12, 11, 20, 0)),
      ], now: now);
      expect(groups.map((g) => g.title), ['今天']);
    });

    test('进度文案区分看完与看到', () {
      final finished = WatchEntry(
        drama: Drama(id: 'x', source: 'dsd', title: 'x'),
        episode: 3,
        position: 100,
        duration: 100,
        updatedAt: now,
      );
      expect(watchProgressLabel(finished), '第 3 集 · 看完');
      final watching = WatchEntry(
        drama: Drama(id: 'y', source: 'dsd', title: 'y'),
        episode: 2,
        position: 92.7,
        duration: 100,
        updatedAt: now,
      );
      expect(watchProgressLabel(watching), '第 2 集 · 看到 01:32');
    });
  });

  group('E4 搜索源状态文案', () {
    test('正常与越界', () {
      expect(searchSourceStatus(4, 5), '4/5 个源已返回');
      expect(searchSourceStatus(6, 5), '5/5 个源已返回'); // 夹到 total
      expect(searchSourceStatus(0, 0), '等待站源返回');
    });
  });

  group('E4 独立屏可达性', () {
    testWidgets('历史屏渲染分组标题与条目，点击回调触发', (tester) async {
      final now = DateTime(2026, 12, 11, 22, 0);
      WatchEntry? opened;
      await tester.pumpWidget(
        MaterialApp(
          home: HistoryScreen(
            history: [
              _entry('a', DateTime(2026, 12, 11, 20, 0)),
              _entry('b', DateTime(2026, 12, 9, 20, 0)),
            ],
            now: now,
            onOpenDrama: (e) => opened = e,
          ),
        ),
      );
      expect(find.text('历史记录'), findsOneWidget);
      expect(find.text('今天'), findsOneWidget);
      expect(find.text('更早'), findsOneWidget);
      expect(find.text('昨天'), findsNothing); // 空组剔除
      await tester.tap(find.text('剧a'));
      expect(opened?.drama.id, 'a');
    });

    testWidgets('搜索屏渲染源状态、历史 chip 与结果', (tester) async {
      Drama? opened;
      await tester.pumpWidget(
        MaterialApp(
          home: SearchScreen(
            initialQuery: '长夜',
            returnedSources: 4,
            totalSources: 5,
            recentSearches: ['长夜', '漫长的季节'],
            results: [
              Drama(id: 'r1', source: 'dsd', title: '长夜难明', episodes: 24),
            ],
            onSearch: (_) async => const [],
            onOpenDrama: (d) => opened = d,
          ),
        ),
      );
      expect(find.text('4/5 个源已返回'), findsOneWidget);
      expect(find.text('长夜'), findsWidgets); // chip + 输入框
      expect(find.text('长夜难明'), findsOneWidget);
      await tester.tap(find.text('长夜难明'));
      expect(opened?.id, 'r1');
    });
  });
}
