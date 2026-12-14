import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../app/page_route.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart';

import '../../data/core_bridge.dart';
import '../../data/diary_service.dart';
import '../../domain/custom_source.dart';
import '../../ui/components/custom_source_sheet.dart';
import '../../data/local/local_store.dart';
import '../../domain/models.dart';
import '../../data/source_status.dart';
import '../../state/sources_notifier.dart';
import '../../repository/app_repository.dart';


part 'sources_1.dart';
part 'sources_2.dart';

String sourceTimestamp(DateTime? value) {
  if (value == null) return '尚无记录';
  final local = value.toLocal();
  String two(int number) => number.toString().padLeft(2, '0');
  return '${local.month}/${local.day} ${two(local.hour)}:${two(local.minute)}';
}

class SourcesScreen extends ConsumerStatefulWidget {
  const SourcesScreen({
    super.key,
    required this.repository,
    required this.store,
    this.initialSource,
    this.drama,
  });

  final AppRepository repository;
  final LocalStore store;
  final String? initialSource;
  final Drama? drama;

  @override
  ConsumerState<SourcesScreen> createState() => _SourcesScreenState();
}

class _SourcesScreenState extends ConsumerState<SourcesScreen> {
  Timer? _timer;
  bool _polling = false;
  int _ticks = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_syncModules());
    unawaited(_refresh());
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      _ticks++;
      // 倒计时数字由 build 读 state 渲染；每秒触发一次重建只影响本页。
      if (_statuses.values.any((status) => status.retryAt != null)) {
        setState(() {});
      }
      if (_ticks % 2 == 0 &&
          (_statuses.values.any((status) => status.running) ||
              _ticks % 10 == 0)) {
        unawaited(_refresh());
      }
    });
  }

  static const _key = 'sources';

  SourcesNotifier get _notifier =>
      ref.read(sourcesProvider(_key).notifier);

  /// build 里订阅。
  SourcesState get _state => ref.watch(sourcesProvider(_key));

  /// 回调里只取值。
  SourcesState get _current => ref.read(sourcesProvider(_key));

  Map<String, SourceStatus> get _statuses => _current.statuses;
  Map<String, String> get _errors => _current.errors;
  Set<String> get _pending => _current.pending;
  Set<String> get _expandedHealth => _current.expandedHealth;

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  /// 站源管理页也要能看到模块源：进入页面时从原生读一次模块清单。

  /// 一键停用全部站源（便于只保留自己要用的几个）。









  @override
  Widget build(BuildContext context) {
    // 订阅 Notifier：状态字段经 getter 用 ref.read 读取，必须在这里建立依赖。
    ref.watch(sourcesProvider(_key));
    return AnimatedBuilder(
    animation: widget.store,
    builder: (context, _) {
      final sources = widget.store.sources.toList()
        ..sort((a, b) {
          final aFirst = a.id == widget.initialSource ? 0 : 1;
          final bFirst = b.id == widget.initialSource ? 0 : 1;
          return aFirst.compareTo(bFirst);
        });
      final viewPaddingBottom = MediaQuery.viewPaddingOf(context).bottom;
      final paddingBottom = MediaQuery.paddingOf(context).bottom;
      final bottomInset = viewPaddingBottom > paddingBottom
          ? viewPaddingBottom
          : paddingBottom;
      return Scaffold(
        appBar: AppBar(
          title: const Text('站源管理'),
          actions: [
            IconButton(
              tooltip: '同步远程剧集快照',
              icon: const Icon(Icons.cloud_download_rounded),
              onPressed: _syncSnapshot,
            ),
            IconButton(
              tooltip: '停用全部站源',
              icon: const Icon(Icons.block),
              onPressed: _disableAll,
            ),
            IconButton(
              tooltip: '添加自定义源',
              icon: const Icon(Icons.add),
              onPressed: () => _addSource(),
            ),
          ],
        ),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 960),
            child: RefreshIndicator(
              onRefresh: _refresh,
              child: ListView(
                padding: EdgeInsets.fromLTRB(16, 16, 16, 16 + bottomInset),
                children: [
                  const Padding(
                    padding: EdgeInsets.only(bottom: 12),
                    child: Text(
                      '各站源可分别更新和检测。更新会查找新剧、继续加载一页历史内容，并分批补齐资料；离开此页后任务继续。',
                    ),
                  ),
                  if (sources.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 16),
                      child: Row(
                        children: [
                          FilledButton.icon(
                            key: const ValueKey('update-all'),
                            onPressed: _runningCount > 0
                                ? null
                                : () => _runAll('update'),
                            icon: const Icon(Icons.playlist_add_check_rounded),
                            label: Text(
                              _runningCount > 0
                                  ? '更新中 $_runningCount / ${sources.length}'
                                  : '更新全部站源',
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              _runningCount > 0
                                  ? '每次最多 3 个同时更新，其余排队等待，完成一个补一个。'
                                  : '一次把全部站源排进队列，不需要逐个点。',
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ),
                        ],
                      ),
                    ),
                  if (sources.isEmpty)
                    const Padding(
                      padding: EdgeInsets.all(24),
                      child: Text('当前用户没有可用站源'),
                    ),
                  for (final group in SourceGroup.fromSources(sources))
                    if (group.id == 'huangguo')
                      Card(
                        clipBehavior: Clip.antiAlias,
                        child: ExpansionTile(
                          key: const PageStorageKey('source-group-huangguo'),
                          initiallyExpanded: group.sources.any(
                            (source) => source.id == widget.initialSource,
                          ),
                          leading: const Icon(Icons.hub_outlined),
                          title: const Text('黄果'),
                          subtitle: Text(
                            '${group.sources.length} 个入口 · ${group.sources.fold<int>(0, (count, source) => count + (_statuses[source.id]?.count ?? 0))} 部',
                          ),
                          childrenPadding: const EdgeInsets.all(8),
                          children: [
                            for (final source in group.sources)
                              _sourceCard(source),
                          ],
                        ),
                      )
                    else
                      for (final source in group.sources) _sourceCard(source),
                ],
              ),
            ),
          ),
        ),
      );
    },
  );
  }
}

class SourceDiagnosticsButton extends StatelessWidget {
  const SourceDiagnosticsButton({
    super.key,
    required this.repository,
    required this.store,
    required this.drama,
  });
  final AppRepository repository;
  final LocalStore store;
  final Drama drama;

  @override
  Widget build(BuildContext context) => TextButton.icon(
    onPressed: () => Navigator.push<void>(
      context,
      WeftPageRoute(
        builder: (_) => SourcesScreen(
          repository: repository,
          store: store,
          initialSource: drama.source,
          drama: drama,
        ),
      ),
    ),
    icon: const Icon(Icons.network_check),
    label: const Text('站源诊断'),
  );
}
