import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../app/page_route.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/core_bridge.dart';
import '../../data/diary_service.dart';
import '../../ui/screens/detail_screen.dart';
import '../../ui/components/dramax_card.dart';
import '../../ui/components/drama_grid_skeleton.dart';
import '../../data/local/local_store.dart';
import '../../domain/models.dart';
import '../../state/aggregate_feed_notifier.dart';
import '../../state/aggregate_categories.dart';
import '../../repository/app_repository.dart';


part 'aggview_1.dart';
part 'aggview_2.dart';

/// 聚合视图的共享状态：由宿主页面持有，喂给顶栏按钮与内容区。
///
/// 只存本页视图状态（普通/成人、当前类型），不落盘、不带解锁语义；
/// 杀掉 App 重进就回到普通视图。
/// 聚合视图里「什么变了」。
enum AggregateChange { kind, view, sources }

class AggregateController extends ChangeNotifier {
  AggregateController({bool adultView = false, String kind = ContentKind.all})
    : _adultView = adultView,
      _kind = kind,
      _category = AggregateCategoryOption.hot;

  bool _adultView;
  String _kind;
  /// 当前选中的动态分类（默认热播榜=不按分类过滤）。
  AggregateCategoryOption _category;
  /// 最近一次变更的类型。视图切换与数据范围变化要用不同策略处理：
  /// 前者只重排已有数据，后者才需要重新取数据。
  AggregateChange _lastChange = AggregateChange.sources;
  /// 用户勾选进入聚合的站源；空集合表示"全部按当前视图分类"。
  Set<String> _selectedSources = <String>{};

  bool get adultView => _adultView;
  String get kind => _kind;
  AggregateCategoryOption get category => _category;
  Set<String> get selectedSources => Set.unmodifiable(_selectedSources);
  AggregateChange get lastChange => _lastChange;

  void setSelectedSources(Iterable<String> ids) {
    _selectedSources = ids.toSet();
    _lastChange = AggregateChange.sources;
    notifyListeners();
  }

  void setKind(String value) {
    if (_kind == value) return;
    _kind = value;
    _lastChange = AggregateChange.kind;
    notifyListeners();
  }

  /// 切换动态分类条。热播榜=空分类映射，按站源默认序；其他按源 id 请求。
  void setCategory(AggregateCategoryOption value) {
    if (_category == value) return;
    _category = value;
    _lastChange = AggregateChange.kind;
    notifyListeners();
  }

  /// 可用分类变化时校正当前选中项：失效则回到热播榜。
  void reconcileCategories(List<AggregateCategoryOption> options) {
    if (options.any((option) => option == _category)) return;
    _category = AggregateCategoryOption.hot;
    _lastChange = AggregateChange.kind;
    notifyListeners();
  }

  void toggleView() {
    _adultView = !_adultView;
    _lastChange = AggregateChange.view;
    notifyListeners();
  }
}

/// 可嵌入的聚合内容区：类型 Tab + 作品网格。
///
/// 不自带 Scaffold，供首页「发现」标签页直接使用，保留底部导航；
/// 切换按钮由宿主放在顶栏（见 [AggregateController]）。
class AggregatedHomeView extends ConsumerStatefulWidget {
  const AggregatedHomeView({
    super.key,
    required this.repository,
    required this.store,
    required this.controller,
    this.sources = const [],
    this.catalogRevision = 0,
    this.query = '',
  });

  final AppRepository repository;
  final LocalStore store;
  final AggregateController controller;
  final List<SourceSite> sources;

  /// 非空时按关键词跨源搜索，结果直接铺在同一视图里，不切换界面。
  final String query;

  /// 剧库更新计数：外部「更新剧库」完成后 +1，这里先用新缓存重铺一遍。
  final int catalogRevision;

  @override
  ConsumerState<AggregatedHomeView> createState() => _AggregatedHomeViewState();
}

class _AggregatedHomeViewState extends ConsumerState<AggregatedHomeView> {
  String _groupId = '';
  final _scroll = ScrollController();
  bool _aggregateLoadScheduled = false;

  @override
  void initState() {
    super.initState();
    _ctl.addListener(_onControllerChanged);
    widget.store.addListener(_onStoreChanged);
    _scroll.addListener(_onAggregateScroll);
    _bootstrap();
  }

  Set<String> _adultSources = const {};
  (String, List<String>)? _sourceIdsCache;

  static const _feedKey = 'aggregated-home';

  AggregateFeedNotifier get _feed =>
      ref.read(aggregateFeedProvider(_feedKey).notifier);

  /// build 里订阅。
  AggregateFeedState get _state => ref.watch(aggregateFeedProvider(_feedKey));

  /// 回调里只取值。
  AggregateFeedState get _current => ref.read(aggregateFeedProvider(_feedKey));

  bool get _loading => _current.loading;
  bool get _loadingMore => _current.loadingMore;
  bool get _hasMore => _current.hasMore;
  String get _error => _current.error;
  String get _warning => _current.warning;
  List<AggregatedDrama> get _items => _current.items;
  int get _loadSeq => 0;
  DateTime get _lastNetworkAt => _feed.lastNetworkAt;


  @override
  void dispose() {
    _ctl.removeListener(_onControllerChanged);
    widget.store.removeListener(_onStoreChanged);
    _scroll.removeListener(_onAggregateScroll);
    _scroll.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant AggregatedHomeView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.catalogRevision != widget.catalogRevision) {
      unawaited(_reloadFromCache());
    }
    if (oldWidget.query != widget.query) {
      _feed.reset();
      unawaited(_load());
    }
  }

  /// 剧库刚更新完：先用缓存重铺（瞬时），再后台拉新数据。

  /// 站源分类标签变化后，成人/普通视图的源集合要跟着变。


  /// 缓存优先重排；必要时再联网。
  ///
  /// 之前的做法是任何控制器变更都 `_items = []` + 联网，切一次类型 Tab
  /// 就要等一轮网络。现在视图类变更（类型/普通成人）只重排已有数据。

  /// 成人源标记由「站源管理」手动打标（LocalStore.sourceTags），
  /// 不再依赖模块 manifest，用户想怎么分就怎么分。


  /// 当前参与聚合的站源。
  ///
  /// 这个列表每次 build、每次请求都要用，原来是个每次遍历全部站源 + 集合
  /// 判断的 getter。按「成人视图 / 选中集合 / 打标结果 / 站源列表」四项
  /// 做键缓存，键没变就直接返回上次结果。

  /// 用 Go 侧各源已有目录缓存拼首帧，单次 IPC、不联网。


  /// 后台补拉剩余站源；同组聚合只替换当前结果，不重复分页。

  /// 聚合卡片的「主源」：可播放优先，其次集数最多。
  ///
  /// 需求是「点进详情页自动加载剧集最多的站源」。原来这里进的是一个
  /// 中介列表页，用户还得自己挑一行 —— 既多一次点击，也把每个源的
  /// 详情都拉了一遍才罢休。
  /// 失败源提示：列出源名而不是只报个数，方便直接判断是谁没响应。



  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // 浏览态渲染链(_loading/_items/_error/_warning)全部走 ref.read，只有 _state
    // getter 内部是 ref.watch。这里必须读一次 _state 建立订阅，否则聚合
    // notifier 把 state 从 loading 更新成 N 条 items 后界面不会重建，
    // 表现就是"日志返回 items=24 但首页一直加载/0 部"。搜索态因 aggview_2
    // 里读了 _state 才正常，浏览态此前漏了这一步。
    final watched = _state; // 建立订阅：state 变化会触发本 build 重跑。
    final sourcesKey = _sourceIds.join(',');
    final categoryState = ref.watch(aggregateCategoriesProvider(sourcesKey));
    return Column(
      children: [
        SizedBox(
          height: 46,
          child: categoryState.when(
            data: (options) {
              // 可用分类变化后校正选中项（如站源被移除导致某分类消失）。
              if (options.isNotEmpty && !options.contains(_ctl.category)) {
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (!mounted) return;
                  _ctl.reconcileCategories(options);
                });
              }
              return ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                itemCount: options.length,
                separatorBuilder: (_, __) => const SizedBox(width: 8),
                itemBuilder: (context, index) {
                  final option = options[index];
                  return ChoiceChip(
                    key: ValueKey('aggregate-category-${option.label}'),
                    label: Text(option.label),
                    selected: option == _ctl.category,
                    onSelected: (_) => _ctl.setCategory(option),
                  );
                },
              );
            },
            loading: () => const Center(
              child: SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            ),
            error: (_, __) => const SizedBox.shrink(),
          ),
        ),
        if (watched.loading && watched.items.isNotEmpty)
          const LinearProgressIndicator(minHeight: 2),
        Expanded(
          child: RefreshIndicator(onRefresh: () => _load(), child: _body(theme)),
        ),
      ],
    );
  }

}

/// 顶栏「选择站源」按钮：打开多选面板，勾选要进入聚合的站源。
class AggregateSourcePickerButton extends StatelessWidget {
  const AggregateSourcePickerButton({
    super.key,
    required this.controller,
    required this.sources,
    required this.isAdult,
  });

  final AggregateController controller;
  final List<SourceSite> sources;
  final bool isAdult;

  /// 弹出多选面板，返回勾选的站源 id；点「取消」返回空集合，关闭面板返回 null。
  ///
  /// 抽成静态方法供首页 header 复用：手机/桌面端发现页没有 AppBar，
  /// 聚合模式的站源筛选入口只能放在 header 图标上，不能只挂在 AppBar。
  static Future<Set<String>?> pick(
    BuildContext context, {
    required List<SourceSite> sources,
    required Set<String> initial,
  }) => showModalBottomSheet<Set<String>>(
    context: context,
    isScrollControlled: true,
    builder: (context) => _AggregateSourcePicker(
      sources: sources,
      initial: initial,
    ),
  );

  @override
  Widget build(BuildContext context) => IconButton(
    key: const ValueKey('aggregate-source-picker'),
    tooltip: '选择站源',
    icon: const Icon(Icons.filter_alt_rounded),
    onPressed: () async {
      final picked = await pick(
        context,
        sources: sources,
        initial: controller.selectedSources,
      );
      if (picked != null) controller.setSelectedSources(picked);
    },
  );
}

class _AggregateSourcePicker extends StatefulWidget {
  const _AggregateSourcePicker({required this.sources, required this.initial});
  final List<SourceSite> sources;
  final Set<String> initial;
  @override
  State<_AggregateSourcePicker> createState() => _AggregateSourcePickerState();
}

class _AggregateSourcePickerState extends State<_AggregateSourcePicker> {
  late Set<String> _picked;

  @override
  void initState() {
    super.initState();
    _picked = Set<String>.from(widget.initial);
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 16, 4),
          child: Row(
            children: [
              const Expanded(
                child: Text('选择站源', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
              ),
              TextButton(
                onPressed: () => setState(() => _picked = widget.sources.map((s) => s.id).toSet()),
                child: const Text('全选'),
              ),
              TextButton(
                onPressed: () => setState(() => _picked.clear()),
                child: const Text('清空'),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Text(
              '已选 ${_picked.length}/${widget.sources.length} · 可同时勾选多个站源聚合浏览',
              style: const TextStyle(fontSize: 12, color: Colors.grey),
            ),
          ),
        ),
        const SizedBox(height: 8),
        Flexible(
          child: ListView(
            children: [
              for (final source in widget.sources)
                CheckboxListTile(
                  key: ValueKey('source-pick-${source.id}'),
                  value: _picked.contains(source.id),
                  onChanged: (checked) => setState(() {
                    if (checked == true) _picked.add(source.id); else _picked.remove(source.id);
                  }),
                  title: Text(source.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                  subtitle: Text(source.id, maxLines: 1, overflow: TextOverflow.ellipsis),
                ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
          child: Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: () => Navigator.pop(context, const <String>{}),
                  child: const Text('取消'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: FilledButton(
                  onPressed: () => Navigator.pop(context, Set<String>.from(_picked)),
                  child: const Text('确定'),
                ),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}

/// 顶栏「切换」按钮：普通 ⇄ 成人视图，进入前需要一次确认。
class AggregateToggleButton extends StatelessWidget {
  const AggregateToggleButton({super.key, required this.controller});

  final AggregateController controller;

  Future<void> _toggle(BuildContext context) async {
    if (!controller.adultView) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('切换到成人视图？'),
          content: const Text('成人视图只聚合标记为成人的站源，可随时切回普通视图。'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('切换'),
            ),
          ],
        ),
      );
      if (confirmed != true) return;
    }
    controller.toggleView();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: controller,
    builder: (context, _) => IconButton(
      key: const ValueKey('aggregate-toggle-view'),
      tooltip: controller.adultView ? '切回普通视图' : '切换到成人视图',
      onPressed: () => _toggle(context),
      color: controller.adultView ? Theme.of(context).colorScheme.error : null,
      icon: Icon(
        controller.adultView ? Icons.visibility_off_outlined : Icons.swap_horiz,
      ),
    ),
  );
}
