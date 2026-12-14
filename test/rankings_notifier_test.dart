import 'package:flutter_riverpod/flutter_riverpod.dart';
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

class _Harness {
  _Harness(_Catalog catalog) {
    container = ProviderContainer(
      overrides: [
        rankingsProvider.overrideWith(
          () => RankingsNotifier(
            catalog: catalog,
            allowsSource: (_) => true,
            hideVip: () => false,
          ),
        ),
      ],
    );
    addTearDown(container.dispose);
    container.listen(rankingsProvider, (previous, next) {});
    notifier = container.read(rankingsProvider.notifier);
  }

  late final ProviderContainer container;
  late final RankingsNotifier notifier;

  RankingsState get state => container.read(rankingsProvider);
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
      final h = _Harness(catalog);
      await h.notifier.initialize('g1');
      expect(h.state.boards.length, 2);
      expect(h.state.board?.id, 'r1');
      expect(h.state.loading, isFalse);
      expect(h.state.hasMore, isTrue);
      expect(h.state.updated, '刚刚更新');
      expect(h.state.error, isNull);
    });

    test('切榜单调 select 后清空条目与分页', () async {
      final catalog = _Catalog(boards: boards, page: const RankingPage(
        items: [], page: 1, hasMore: false, updatedText: '', warning: '',
      ));
      final h = _Harness(catalog);
      await h.notifier.initialize('g1');
      h.notifier.select(boards[1]);
      expect(h.state.board?.id, 'r2');
      expect(h.state.items, isEmpty);
      expect(h.state.page, 1);
      expect(h.state.hasMore, isFalse);
    });

    test('代次隔离：旧请求结果不覆盖新状态', () async {
      final catalog = _Catalog(
        boards: boards,
        page: const RankingPage(
          items: [], page: 1, hasMore: false, updatedText: '', warning: '',
        ),
      );
      final h = _Harness(catalog);
      await h.notifier.initialize('g1');
      catalog.gate = Completer<void>();
      final first = h.notifier.load(force: true);   // 挂起
      h.notifier.select(boards[1]);                 // 新代次
      catalog.gate!.complete();
      await first;
      expect(h.state.board?.id, 'r2', reason: '旧请求不应把 board 改回 r1');
    });

    test('silent 级失败不冒泡到 error', () async {
      final catalog = _Catalog(
        boards: boards,
        failure: AppFailure('榜单解析失败', code: 'parse_failed',
            severity: FailureSeverity.silent),
      );
      final h = _Harness(catalog);
      await h.notifier.initialize('g1');
      expect(h.state.error, isNull);
      expect(h.state.loading, isFalse);
    });

    test('blocking 级失败写入 error', () async {
      final catalog = _Catalog(
        boards: boards,
        failure: AppFailure('榜单解析失败', code: 'parse_failed'),
      );
      final h = _Harness(catalog);
      await h.notifier.initialize('g1');
      expect(h.state.error, contains('榜单解析失败'));
    });

    test('请求未完成时页面退出：结果丢弃且不抛异常', () async {
      final catalog = _Catalog(
        boards: boards,
        page: const RankingPage(
          items: [], page: 1, hasMore: false, updatedText: '', warning: '',
        ),
      );
      final h = _Harness(catalog);
      await h.notifier.initialize('g1');
      catalog.gate = Completer<void>();
      final pending = h.notifier.load(force: true);
      h.container.dispose();
      catalog.gate!.complete();
      await pending;
    });
  });
}
