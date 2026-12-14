import 'package:flutter_test/flutter_test.dart';
import 'package:weft/data/bridge_errors.dart';
import 'package:weft/data/ranking_models.dart';
import 'package:weft/repository/catalog_gateway.dart';
import 'dart:async';
import 'package:weft/state/rankings_notifier.dart';

class _Catalog implements CatalogGateway {
  _Catalog({this.boards = const [], this.page, this.failure});

  final List<RankingBoard> boards;
  final RankingPage? page;
  final Object? failure;
  int rankingCalls = 0;
  Completer<void>? gate;

  @override
  Future<List<RankingBoard>> rankingBoards() async => boards;

  @override
  Future<RankingPage> rankings(
    String board, {
    int page = 1,
    bool force = false,
  }) async {
    rankingCalls++;
    if (gate != null) await gate!.future;
    if (failure != null) throw failure!;
    return this.page!;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  final boards = [
    const RankingBoard(id: 'r1', name: '热播', source: 'hongguo', description: '日榜'),
    const RankingBoard(id: 'r2', name: '新剧', source: 'hongguo', description: '周榜'),
  ];

  group('RankingsNotifier', () {
    test('初始化按 groupId 选中榜单并加载第一页', () async {
      final catalog = _Catalog(
        boards: boards,
        page: const RankingPage(
          items: [],
          page: 1,
          hasMore: true,
          updatedText: '刚刚更新',
          warning: '',
        ),
      );
      final n = RankingsNotifier(catalog, allowsSource: (_) => true, hideVip: () => false);
      await n.initialize('g1');
      expect(n.state.boards.length, 2);
      expect(n.state.board?.id, 'r1');
      expect(n.state.loading, isFalse);
      expect(n.state.hasMore, isTrue);
      expect(n.state.updated, '刚刚更新');
      expect(n.state.error, isNull);
    });

    test('切榜单调 select 后清空条目与分页', () async {
      final catalog = _Catalog(boards: boards, page: const RankingPage(
        items: [], page: 1, hasMore: false, updatedText: '', warning: '',
      ));
      final n = RankingsNotifier(catalog, allowsSource: (_) => true, hideVip: () => false);
      await n.initialize('g1');
      n.select(boards[1]);
      expect(n.state.board?.id, 'r2');
      expect(n.state.items, isEmpty);
      expect(n.state.page, 1);
      expect(n.state.hasMore, isFalse);
    });

    test('代次隔离：旧请求结果不覆盖新状态', () async {
      final catalog = _Catalog(
        boards: boards,
        page: const RankingPage(
          items: [], page: 1, hasMore: false, updatedText: '', warning: '',
        ),
      );
      final n = RankingsNotifier(catalog, allowsSource: (_) => true, hideVip: () => false);
      await n.initialize('g1');
      catalog.gate = Completer<void>();
      final first = n.load(force: true);   // 挂起
      n.select(boards[1]);                 // 新代次
      catalog.gate!.complete();
      await first;
      expect(n.state.board?.id, 'r2', reason: '旧请求不应把 board 改回 r1');
    });

    test('silent 级失败不冒泡到 error', () async {
      final catalog = _Catalog(
        boards: boards,
        failure: AppFailure('榜单解析失败', code: 'parse_failed',
            severity: FailureSeverity.silent),
      );
      final n = RankingsNotifier(catalog, allowsSource: (_) => true, hideVip: () => false);
      await n.initialize('g1');
      expect(n.state.error, isNull);
      expect(n.state.loading, isFalse);
    });

    test('blocking 级失败写入 error', () async {
      final catalog = _Catalog(
        boards: boards,
        failure: AppFailure('榜单解析失败', code: 'parse_failed'),
      );
      final n = RankingsNotifier(catalog, allowsSource: (_) => true, hideVip: () => false);
      await n.initialize('g1');
      expect(n.state.error, contains('榜单解析失败'));
    });
  });
}
