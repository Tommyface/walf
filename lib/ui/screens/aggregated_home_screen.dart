import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/page_route.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/core_bridge.dart';
import '../../ui/screens/detail_screen.dart';
import '../../ui/components/dramax_card.dart';
import '../../data/local/local_store.dart';
import '../../domain/models.dart';
import '../../state/aggregate_feed_notifier.dart';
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
      _kind = kind;

  bool _adultView;
  String _kind;
  /// 最近一次变更的类型。视图切换与数据范围变化要用不同策略处理：
  /// 前者只重排已有数据，后者才需要重新取数据。
  AggregateChange _lastChange = AggregateChange.sources;
  /// 用户勾选进入聚合的站源；空集合表示"全部按当前视图分类"。
  Set<String> _selectedSources = <String>{};

  bool get adultView => _adultView;
  String get kind => _kind;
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

  @override
  void initState() {
    super.initState();
    _ctl.addListener(_onControllerChanged);
    widget.store.addListener(_onStoreChanged);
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
    return Column(
      children: [
        SizedBox(
          height: 46,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
            itemCount: ContentKind.labels.length,
            separatorBuilder: (_, __) => const SizedBox(width: 8),
            itemBuilder: (context, index) {
              final entry = ContentKind.labels.entries.elementAt(index);
              return ChoiceChip(
                key: ValueKey('aggregate-kind-${entry.key}'),
                label: Text(entry.value),
                selected: entry.key == _ctl.kind,
                onSelected: (_) => _ctl.setKind(entry.key),
              );
            },
          ),
        ),
        if (_loading && _items.isNotEmpty)
          const LinearProgressIndicator(minHeight: 2),
        Expanded(
          child: RefreshIndicator(onRefresh: () => _load(), child: _body(theme)),
        ),
      ],
    );
  }

}

/// 独立打开用的聚合页（自带 Scaffold 与顶栏「切换」按钮）。
class AggregatedHomeScreen extends StatefulWidget {
  const AggregatedHomeScreen({
    super.key,
    required this.repository,
    required this.store,
    this.sources = const [],
  });

  final AppRepository repository;
  final LocalStore store;
  final List<SourceSite> sources;

  @override
  State<AggregatedHomeScreen> createState() => _AggregatedHomeScreenState();
}

class _AggregatedHomeScreenState extends State<AggregatedHomeScreen> {
  final _controller = AggregateController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _toggle() async {
    if (!_controller.adultView) {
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
    _controller.toggleView();
  }

  @override
  Widget build(BuildContext context) {
    final body = AggregatedHomeView(
      repository: widget.repository,
      store: widget.store,
      controller: _controller,
      sources: widget.sources,
    );
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) => Scaffold(
        appBar: AppBar(
          title: Text(_controller.adultView ? '聚合 · 成人' : '聚合'),
          actions: [
            TextButton.icon(
              key: const ValueKey('aggregate-toggle-view'),
              onPressed: _toggle,
              icon: Icon(
                _controller.adultView ? Icons.visibility_off_outlined : Icons.swap_horiz,
                size: 18,
              ),
              label: Text(_controller.adultView ? '切回' : '切换'),
            ),
            const SizedBox(width: 8),
          ],
        ),
        body: body,
      ),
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

  @override
  Widget build(BuildContext context) => IconButton(
    key: const ValueKey('aggregate-source-picker'),
    tooltip: '选择站源',
    icon: const Icon(Icons.filter_alt_rounded),
    onPressed: () async {
      final picked = await showModalBottomSheet<Set<String>>(
        context: context,
        isScrollControlled: true,
        builder: (context) => _AggregateSourcePicker(
          sources: sources,
          initial: controller.selectedSources,
        ),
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
