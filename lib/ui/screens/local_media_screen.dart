import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../app/page_route.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../state/app_providers.dart';
import '../../state/async_action.dart';
import '../../state/list_notifier.dart';
import 'package:flutter/services.dart';

import '../../data/core_bridge.dart';
import '../../data/local/local_store.dart';
import '../../data/media_library.dart';
import '../../domain/models.dart';
import '../../ui/screens/player_screen.dart';
import '../../ui/screens/settings_screen.dart';
import '../../ui/screens/merge_queue_screen.dart';
import '../../data/media_nfo.dart';
import '../../repository/app_repository.dart';
import '../../data/format_bytes.dart';

class LocalMediaScreen extends ConsumerStatefulWidget {
  const LocalMediaScreen({
    super.key,
    required this.repository,
    required this.store,
  });
  final AppRepository repository;
  final LocalStore store;
  @override
  ConsumerState<LocalMediaScreen> createState() => _LocalMediaScreenState();
}

class _LocalMediaScreenState extends ConsumerState<LocalMediaScreen> {
  late final MediaLibrary library =
      appContainer.read(libraryProvider) ??
      MediaLibrary(widget.repository, widget.store);
  static final _listProvider =
      NotifierProvider.autoDispose<ListNotifier<DownloadJob>, List<DownloadJob>>(
        () => ListNotifier<DownloadJob>(),
      );

  ListNotifier<DownloadJob> get _list => ref.read(_listProvider.notifier);
  List<DownloadJob> get _jobs => ref.read(_listProvider);
  bool _loading = true, _merged = true;

  static const _action = 'local-media';

  AsyncActionController get _ops => ref.read(asyncActionProvider(_action).notifier);
  AsyncActionStatus get _status => ref.watch(asyncActionProvider(_action));
  String? get _error => _status.error;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  @override
  void dispose() {
    if (library != appContainer.read(libraryProvider) && !library.busy) {
      library.dispose();
    }
    super.dispose();
  }

  Future<void> _refresh() async {
    await _ops.run(() async {
      final jobs = await widget.repository.downloads();
      await library.reload();
      if (mounted) _list.replace(jobs.where((job) => job.completed).toList());
    });
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _create(bool merge) async {
    if (merge) {
      await Navigator.push(
        context,
        WeftPageRoute<void>(
          builder: (_) => MergeQueueScreen(
            library: library,
            repository: widget.repository,
            store: widget.store,
            addOnOpen: true,
          ),
        ),
      );
      if (mounted) await _refresh();
      return;
    }
    final groups = <String, List<DownloadJob>>{};
    for (final job in _jobs) {
      (groups[job.drama.id] ??= []).add(job);
    }
    final selected = await showDialog<String>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('导出哪部剧到 Emby？'),
        children: [
          if (_jobs.isNotEmpty)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, '*'),
              child: Text('全部已下载 · ${_jobs.length} 集'),
            ),
          for (final entry in groups.entries)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, entry.key),
              child: Text(
                '${entry.value.first.drama.title} · 已下载 ${entry.value.length} 集',
              ),
            ),
          if (groups.isEmpty)
            const Padding(padding: EdgeInsets.all(20), child: Text('请先下载分集')),
        ],
      ),
    );
    if (selected == null || !mounted) return;
    final jobs = selected == '*' ? _jobs : groups[selected]!;
    setState(() => _merged = false);
    await _ops.run(() async {
      await library.exportJobs(jobs);
      if (mounted) await _refresh();
    });
  }

  Future<void> _play(LocalMediaItem item) async {
    final watch = widget.store.mediaWatched(item.id);
    final episode = Episode({
      'id': item.id,
      'title': item.merged ? '合并视频' : '第 ${item.episodes.first} 集',
      'currentEpisode': item.episodes.first,
    }, 1);
    await Navigator.push(
      context,
      WeftPageRoute<void>(
        builder: (_) => PlayerScreen(
          detail: DramaDetail(item.drama, [episode]),
          initialIndex: 0,
          initialPosition: watch == null || watch.finished ? 0 : watch.position,
          repository: _LocalFileRepository(
            widget.repository,
            widget.store,
            item,
            library.fileFor(item),
          ),
          store: widget.store,
          localOnly: true,
          allowOnlineFallback: false,
          mediaId: item.id,
        ),
      ),
    );
    if (mounted) await _refresh();
  }

  Future<void> _remove(LocalMediaItem item) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('删除此媒体文件？'),
        content: Text(
          '将删除此成品文件。已单独保存的原分集不受影响。${item.merged || item.special ? '' : '此分集不再自动导出，需要时可手动重新导出。'}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('保留'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (yes != true || !mounted) return;
    await _ops.run(() => library.remove(item));
  }

  Future<void> _exportMerged(LocalMediaItem item) async {
    setState(() => _merged = false);
    await _ops.run(() => library.exportMerged(item));
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: library,
    builder: (_, _) {
      final items = library.items
          .where((item) => item.merged == _merged)
          .toList();
      return Scaffold(
        appBar: AppBar(
          title: const Text('本地媒体'),
          actions: [
            IconButton(
              tooltip: '刷新',
              onPressed: library.busy ? null : _refresh,
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: Wrap(
                spacing: 12,
                runSpacing: 8,
                children: [
                  ChoiceChip(
                    label: const Text('合并成品'),
                    selected: _merged,
                    onSelected: (_) => setState(() => _merged = true),
                  ),
                  ChoiceChip(
                    label: const Text('Emby 导出'),
                    selected: !_merged,
                    onSelected: (_) => setState(() => _merged = false),
                  ),
                  FilledButton.icon(
                    onPressed: library.busy && !_merged
                        ? null
                        : () => _create(_merged),
                    icon: Icon(_merged ? Icons.merge : Icons.output),
                    label: Text(_merged ? '合并已下载分集' : '导出已下载分集'),
                  ),
                ],
              ),
            ),
            if (library.busy)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Column(
                  children: [
                    LinearProgressIndicator(
                      value: library.progress > 0 ? library.progress : null,
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(child: Text(library.status)),
                        TextButton(
                          onPressed: () => unawaited(library.cancel()),
                          child: const Text('取消'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            if (_error != null || library.error.isNotEmpty)
              Padding(
                padding: const EdgeInsets.all(16),
                child: Text(_error ?? library.error),
              ),
            if (!_merged)
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 8,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      '将 exports 目录加入 Emby 电视节目库，可读取分集名称和海报元数据。自动导出可在设置中开启。',
                    ),
                    if (library.root != null)
                      TextButton.icon(
                        onPressed: () => Clipboard.setData(
                          ClipboardData(
                            text:
                                '${library.root}${Platform.pathSeparator}exports',
                          ),
                        ),
                        icon: const Icon(Icons.copy),
                        label: const Text('复制 Emby 媒体目录'),
                      ),
                  ],
                ),
              ),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : items.isEmpty
                  ? Center(
                      child: Text(_merged ? '合并成品会显示在这里，可直接播放和续播。' : '暂未导出媒体'),
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
                      itemCount: items.length,
                      itemBuilder: (context, index) {
                        final item = items[index];
                        // 删除一条后列表整体前移、切 Tab 时整份换数据，
                        // 没 key 会让 Element 原地复用，按钮的 ripple /
                        // hover / focus 留在旧索引上，看起来像「按 A 亮 B」。
                        // id 三个来源前缀互不重叠（merged- / export- / special-）。
                        return Card(
                          key: ValueKey('local-media-${item.id}'),
                          child: Padding(
                            padding: const EdgeInsets.all(12),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  item.drama.title,
                                  style: Theme.of(
                                    context,
                                  ).textTheme.titleMedium,
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  '${item.merged
                                      ? '已合并 ${item.episodes.length} 集'
                                      : item.special
                                      ? '特别篇 ${item.specialNumber} · 第 ${item.episodes.first}–${item.episodes.last} 集'
                                      : '第 ${item.episodes.first} 集'} · ${storageSize(item.bytes)}',
                                ),
                                if (item.merged)
                                  Text(
                                    '视频转码 ${item.videoTranscodes} 集 · 音轨处理 ${item.audioTranscodes} 集',
                                    style: Theme.of(
                                      context,
                                    ).textTheme.bodySmall,
                                  ),
                                if (item.merged)
                                  TextButton.icon(
                                    onPressed: library.busy
                                        ? null
                                        : () => _exportMerged(item),
                                    icon: const Icon(Icons.output_rounded),
                                    label: const Text('导出到 Emby 特别篇'),
                                  ),
                                Row(
                                  children: [
                                    TextButton.icon(
                                      onPressed: () => _play(item),
                                      icon: const Icon(Icons.play_arrow),
                                      label: Text(
                                        item.merged &&
                                                item.episodes.length ==
                                                    item.drama.episodes
                                            ? '全集播放'
                                            : '本地播放',
                                      ),
                                    ),
                                    const Spacer(),
                                    IconButton(
                                      tooltip: '复制文件路径',
                                      onPressed: () => Clipboard.setData(
                                        ClipboardData(
                                          text: library.fileFor(item),
                                        ),
                                      ),
                                      icon: const Icon(Icons.copy),
                                    ),
                                    IconButton(
                                      tooltip: '删除成品',
                                      onPressed: library.busy
                                          ? null
                                          : () => _remove(item),
                                      icon: const Icon(Icons.delete_outline),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      );
    },
  );
}

class _LocalFileRepository extends AppRepository {
  _LocalFileRepository(this.parent, this.store, this.item, this.file);
  final AppRepository parent;
  final LocalStore store;
  final LocalMediaItem item;
  final String file;
  Future<PlaybackPlan> _plan() async {
    if (!store.canDownload || !store.allowsSource(item.drama.source)) {
      throw AppFailure('当前用户无权读取此视频', severity: FailureSeverity.blocking);
    }
    if (!await File(file).exists() || await File(file).length() == 0) {
      throw AppFailure('本地成品文件缺失，请重新生成。', code: 'local_media', severity: FailureSeverity.blocking);
    }
    return PlaybackPlan(url: file, local: true);
  }

  @override
  Future<void> initialize() async {}
  @override
  Future<CatalogPage> catalog(
    String source, {
    int page = 1,
    String query = '',
    String category = '',
    bool force = false,
  }) => parent.catalog(
    source,
    page: page,
    query: query,
    category: category,
    force: force,
  );
  @override
  Future<CatalogPage> cached(String source, {String category = ''}) =>
      parent.cached(source, category: category);
  @override
  Future<List<CatalogCategory>> categories(
    String source, {
    bool force = false,
  }) => parent.categories(source, force: force);
  @override
  Future<String> cover(Drama drama, {bool force = false}) =>
      parent.cover(drama, force: force);
  @override
  Future<DramaDetail> detail(Drama drama) => parent.detail(drama);
  @override
  Future<PlaybackPlan> resolve(
    Drama drama,
    Episode episode, {
    int quality = 0,
  }) => _plan();
  @override
  Future<PlaybackPlan?> localPlayback(Drama drama, Episode episode) => _plan();
  @override
  Future<PlaybackPlan> resolveOnline(
    Drama drama,
    Episode episode, {
    int quality = 0,
  }) => throw AppFailure('此成品仅支持本地播放', severity: FailureSeverity.blocking);
  @override
  Future<PlaybackPlan> fallback(PlaybackPlan current) => _plan();
  @override
  Future<void> cancelPlayback() async {}
  @override
  Future<void> release(String session) async {}
}
