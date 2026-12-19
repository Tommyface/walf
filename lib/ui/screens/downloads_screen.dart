import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../app/page_route.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart';

import '../../ui/components/app_layout.dart';
import '../../data/core_bridge.dart';
import '../../data/download_collections.dart';
import '../../data/local/local_store.dart';
import '../../ui/screens/local_media_screen.dart';
import '../../domain/models.dart';
import '../../ui/screens/player_screen.dart';
import '../../ui/screens/settings_screen.dart';
import '../../ui/components/widgets.dart';
import '../../state/async_action.dart';
import '../../state/list_notifier.dart';
import '../../repository/app_repository.dart';
import '../../data/format_bytes.dart';


part 'downloads_1.dart';
part 'downloads_2.dart';

class DownloadsScreen extends ConsumerStatefulWidget {
  const DownloadsScreen({
    super.key,
    required this.repository,
    required this.store,
    this.embedded = false,
    this.playerBuilder,
  });
  final AppRepository repository;
  final LocalStore store;
  final bool embedded;
  @visibleForTesting
  final Widget Function(DramaDetail, int, double)? playerBuilder;
  @override
  ConsumerState<DownloadsScreen> createState() => _DownloadsScreenState();
}

class _DownloadsScreenState extends ConsumerState<DownloadsScreen> {
  Timer? _timer;
  final _search = TextEditingController();
  final _selected = <String>{};
  final _expanded = <String>{};
  late final DownloadCollectionUpdater _updater;
  late final int _epoch;
  static final _listProvider =
      NotifierProvider.autoDispose<ListNotifier<DownloadJob>, List<DownloadJob>>(
        () => ListNotifier<DownloadJob>(),
      );

  ListNotifier<DownloadJob> get _list => ref.read(_listProvider.notifier);
  List<DownloadJob> get _jobs => ref.read(_listProvider);
  bool _loading = true,
      _refreshing = false,
      _opening = false,
      _selecting = false,
      _stopBatch = false;
  String? _retryCommand;

  static const _action = 'downloads';

  AsyncActionController get _ops => ref.read(asyncActionProvider(_action).notifier);
  AsyncActionStatus get _status => ref.watch(asyncActionProvider(_action));
  bool get _busy => _status.busy;
  String? get _error => _status.error;
  String _filter = 'all', _release = '', _operation = '';
  bool get _allowed =>
      widget.store.profileEpoch == _epoch && widget.store.canDownload;
  List<DownloadCollection> get _collections => downloadCollections(
    _jobs,
    query: _search.text,
    filter: _filter,
    release: _release,
  );

  @override
  void initState() {
    super.initState();
    _epoch = widget.store.profileEpoch;
    _updater = DownloadCollectionUpdater(widget.repository, widget.store)
      ..addListener(_changed);
    widget.store.addListener(_changed);
    _refresh();
    _timer = Timer.periodic(const Duration(seconds: 2), (_) => _refresh());
  }


  @override
  void dispose() {
    _stopBatch = true;
    _timer?.cancel();
    _search.dispose();
    widget.store.removeListener(_changed);
    _updater.removeListener(_changed);
    _updater.dispose();
    super.dispose();
  }












  @override
  Widget build(BuildContext context) {
    ref.watch(_listProvider);
    ref.watch(asyncActionProvider(_action));
    if (!_allowed) {
      return const StatusPanel(title: '当前用户无权访问下载', message: '请返回后重新操作。');
    }
    final collections = _collections;
    final rows = <Object>[
      for (final collection in collections) ...[
        collection,
        if (_expanded.contains(collection.drama.id)) ...collection.jobs,
      ],
    ];
    final title = _selecting ? '已选 ${_selected.length} 项' : '下载合集';
    final actions = _titleActions(collections);
    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.embedded)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 4, 0),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
                ...actions,
              ],
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: TextField(
            controller: _search,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              hintText: '搜索剧名、站源或分类',
              prefixIcon: const Icon(Icons.search_rounded),
              suffixIcon: _search.text.isEmpty
                  ? null
                  : IconButton(
                      tooltip: '清空搜索',
                      onPressed: () => setState(_search.clear),
                      icon: const Icon(Icons.close_rounded),
                    ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 4),
          child: Text(
            '${collections.length} 部 · ${collections.fold<int>(0, (sum, c) => sum + c.jobs.length)} 集'
            '${_filter == 'archived' ? ' · 已清理任务，视频仍保留' : ''}',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
        if (_updater.busy || _busy) LinearProgressIndicator(minHeight: 2),
        if (_updater.busy || _busy)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    _busy ? _operation : _updater.status,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (_updater.busy)
                  TextButton(
                    onPressed: _updater.cancel,
                    child: const Text('停止'),
                  ),
              ],
            ),
          ),
        if (_error != null && _jobs.isNotEmpty)
          Padding(padding: const EdgeInsets.all(12), child: Text(_error!)),
        Expanded(
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : _error != null && _jobs.isEmpty
              ? StatusPanel(
                  title: '无法读取下载记录',
                  message: _error!,
                  onRetry: _refresh,
                )
              : rows.isEmpty
              ? StatusPanel(
                  title: _jobs.isEmpty ? '还没有下载任务' : '暂无符合条件的任务',
                  message: '在剧集详情选择下载，或调整筛选查看已保留的视频。',
                  icon: Icons.download_outlined,
                )
              : ListView.builder(
                  padding: const EdgeInsets.fromLTRB(12, 4, 12, 20),
                  itemCount: rows.length,
                  // rows 是「合集 + 单集」混排的 Object 列表，切筛选/展开折叠
                  // 时长度与顺序都会变。不给 key 的话，_expanded 里按 drama.id
                  // 存的展开态会显示到别的剧上。
                  itemBuilder: (_, index) {
                    final row = rows[index];
                    final key = switch (row) {
                      DownloadCollection collection =>
                        'download-collection-${collection.drama.id}',
                      DownloadJob job => 'download-job-${job.id}',
                      _ => 'download-row-$index',
                    };
                    return KeyedSubtree(
                      key: ValueKey(key),
                      child: switch (row) {
                        DownloadCollection collection => _collection(collection),
                        DownloadJob job => _episode(job),
                        _ => const SizedBox.shrink(),
                      },
                    );
                  },
                ),
        ),
        if (_selecting) _batchBar(),
      ],
    );
    if (widget.embedded) return body;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            Navigator.of(context).maybePop(),
        const SingleActivator(LogicalKeyboardKey.goBack): () =>
            Navigator.of(context).maybePop(),
      },
      child: Scaffold(
        appBar: AppBar(title: Text(title), actions: actions),
        body: SafeArea(top: false, child: body),
      ),
    );
  }
}
