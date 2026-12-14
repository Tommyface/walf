import 'package:weft/data/core_bridge.dart';
import 'package:weft/state/app_providers.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:weft/data/local_profiles.dart';
import 'package:weft/data/local/local_store.dart';
import 'package:weft/domain/models.dart';

/// 站源密码锁测试夹具：为非管理员会话预先写入可解锁的密码锁配置。
const gateSalt = '0123456789abcdef0123456789abcdef';
const gatePin = '666666';

/// 测试用 pin 哈希：与 [hashProfilePin] 同格式（64 位十六进制），但不用 isolate。
/// flutter test 的 fake async 环境下 [Isolate.run] 永不完成，会让用例挂到超时。
Future<String> testPinHasher(String pin, String salt) async {
  var hash = 0;
  for (final unit in '$salt|$pin'.codeUnits) {
    hash = (hash * 31 + unit) & 0xffffffff;
  }
  return List.filled(8, hash.toRadixString(16).padLeft(8, '0')).join();
}

/// 构造注入测试哈希的 [LocalStore]。
LocalStore testStore(SharedPreferences preferences) =>
    LocalStore(preferences, pinHasher: testPinHasher);

/// 生产 main() 会把整个应用包在 UncontrolledProviderScope 里；任何直接 pump
/// ConsumerWidget（PlayerScreen / SourcesScreen / TelevisionScreen 等）的用例
/// 都必须自带 scope，否则报「No ProviderScope found」且整棵树构建失败。
/// 统一入口：注入仓库并包裹，ret 的 container 由调用方 addTearDown 释放。
ProviderContainer pumpedContainer(AppRepository repository) => ProviderContainer(
  overrides: [repositoryProvider.overrideWithValue(repository)],
);

Widget scopedWidget(Widget child, ProviderContainer container) =>
    UncontrolledProviderScope(container: container, child: child);

Future<Map<String, Object>> gatePreferences() async => {
  'sourceGateEnabled': true,
  'sourceGateSalt': gateSalt,
  'sourceGateHash': await testPinHasher(gatePin, gateSalt),
};

/// 解锁默认隐藏的站源，供需要访问全部站源的用例复用。
Future<void> unlockGate(LocalStore store) => store.unlockSources(gatePin);

class FixtureRepository extends AppRepository {
  int detailCalls = 0;
  bool fail = false;
  final requests = <String>[];
  final pages = <int>[];
  final forced = <bool>[];
  final cachedPages = <String, CatalogPage>{};
  static const free = Drama(
    id: 'hongguo:100',
    source: 'hongguo',
    title: '测试短剧',
    episodes: 2,
    category: '合成数据',
  );
  static const vip = Drama(
    id: 'huangdou:200',
    source: 'huangdou',
    title: '会员测试剧',
    episodes: 4,
    vip: true,
  );
  @override
  Future<void> initialize() async {}
  @override
  Future<CatalogPage> cached(String source, {String category = ''}) async =>
      cachedPages[source] ?? CatalogPage([]);

  @override
  Future<Map<String, CatalogPage>> cachedMany(List<String> sources) async => {
    for (final source in sources)
      source: cachedPages[source] ?? CatalogPage([]),
  };
  @override
  Future<String> cover(Drama drama, {bool force = false}) async =>
      // 合成剧集没有远程海报：返回空串让封面组件走占位图，避免在详情/聚合页
      // 导航时抛出未捕获异常（旧用例未进详情页，v3 聚合卡片会进入）。
      '';
  @override
  Future<CatalogPage> catalog(
    String source, {
    int page = 1,
    String query = '',
    String category = '',
    bool force = false,
  }) async {
    requests.add(source);
    pages.add(page);
    forced.add(force);
    if (fail) {
      throw AppFailure('合成网络错误');
    }
    return CatalogPage(
      [
        free,
        vip,
        Drama(
          id: '$source:auto-$page',
          source: source,
          title: '第$page页短剧',
          episodes: 1,
          category: '合成数据',
        ),
      ],
      page: page,
      hasMore: page < 5,
    );
  }

  /// 新首页默认走聚合视图（aggregateFirst=true），会调用 aggregateCatalog。
  /// 这里用同一份 catalog 夹具数据映射到聚合模型，让「按新布局重写」后的
  /// 用例仍能看到原有的合成剧集；不伪造行为——每条 AggregatedDrama 都由
  /// catalog() 的真实返回构造，请求追踪也沿用 requests/pages/forced。
  static AggregatedDrama _aggregate(Drama drama) => AggregatedDrama(
        key: drama.id,
        title: drama.title,
        cover: drama.cover,
        episodes: drama.episodes,
        sourceCount: 1,
        sources: [
          AggregatedSource(
            source: drama.source,
            sourceId: drama.source,
            dramaId: drama.id,
            title: drama.title,
            vip: drama.vip,
          ),
        ],
      );

  @override
  Future<AggregatePage> aggregateCatalog({
    List<String> sources = const [],
    int page = 1,
    String kind = '',
    String category = '',
    String query = '',
    bool adultView = false,
    String groupId = '',
    bool refine = false,
    bool sourcesTagged = false,
    bool force = false,
  }) async {
    final targets = sources.isEmpty ? const ['hongguo'] : sources;
    final failed = <String, String>{};
    final byKey = <String, AggregatedDrama>{};
    var hasMore = false;
    for (final source in targets) {
      try {
        // 真实 core 语义：fresh 磁盘缓存命中就不再联网（requests 不增加）；
        // 搜索/续页/强制刷新才绕过缓存。
        final cached = cachedPages[source];
        final useCache = !refine && !force &&
            query.isEmpty && category.isEmpty && page == 1 &&
            cached != null && cached.fresh;
        final result = useCache
            ? cached
            : await catalog(
              source,
              page: page,
              query: query,
              category: category,
              force: refine,
            );
        hasMore = hasMore || result.hasMore;
        for (final drama in result.items) {
          final aggregated = _aggregate(drama);
          final existing = byKey[aggregated.key];
          if (existing == null) {
            byKey[aggregated.key] = aggregated;
          } else {
            // 同名合并：与真实聚合一致，同一 key 只留一条，源数累加。
            byKey[aggregated.key] = AggregatedDrama(
              key: existing.key,
              title: existing.title,
              cover: existing.cover,
              episodes: existing.episodes,
              sourceCount: existing.sourceCount + 1,
              sources: [...existing.sources, ...aggregated.sources],
            );
          }
        }
      } on AppFailure catch (error) {
        // 网络失败但有本地缓存：Go 侧会返回 stale 数据而不是让整页空掉。
        final cached = cachedPages[source];
        if (cached != null && cached.items.isNotEmpty) {
          for (final drama in cached.items) {
            byKey.putIfAbsent(drama.id, () => _aggregate(drama));
          }
        } else {
          failed[source] = error.message;
        }
      }
    }
    final items = byKey.values.toList();
    // 全部源失败时抛错，让聚合视图走「聚合加载失败 + 重试」分支；
    // 部分源失败则返回 partial 页，走 stale 提示分支——与真实 Go 聚合一致。
    if (failed.length == targets.length && targets.isNotEmpty) {
      throw AppFailure(failed.values.first);
    }
    return AggregatePage(
      items,
      hasMore: hasMore,
      page: page,
      totalSources: targets.length,
      succeededSources: targets.length - failed.length,
      failedSources: failed,
      partial: failed.isNotEmpty,
      warning: failed.values.toSet().join('；'),
    );
  }

  @override
  Future<AggregatePage> aggregateCached({
    List<String> sources = const [],
    String kind = '',
    bool adultView = false,
    bool sourcesTagged = false,
  }) async {
    final targets = sources.isEmpty ? const ['hongguo'] : sources;
    final items = <AggregatedDrama>[];
    for (final source in targets) {
      items.addAll(
        (cachedPages[source]?.items ?? const <Drama>[]).map(_aggregate),
      );
    }
    return AggregatePage(items, totalSources: targets.length);
  }

  @override
  Future<DramaDetail> detail(Drama drama) async {
    detailCalls++;
    return DramaDetail(drama, [
      Episode({'id': '1', 'title': '第1集', 'currentEpisode': 1}, 1),
      Episode({'id': '2', 'title': '第2集', 'currentEpisode': 2}, 2),
    ]);
  }

  @override
  Future<PlaybackPlan> resolve(
    Drama drama,
    Episode episode, {
    int quality = 0,
  }) async => const PlaybackPlan(url: 'https://example.test/synthetic.mp4');
  @override
  Future<PlaybackPlan> fallback(PlaybackPlan current) async =>
      throw AppFailure('没有备用线路');
  @override
  Future<void> cancelPlayback() async {}
  @override
  Future<void> release(String session) async {}
}
