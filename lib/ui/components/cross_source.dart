import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/core_bridge.dart';
import '../../data/native_events.dart';
import '../../domain/models.dart';
import '../../state/async_action.dart';
import '../../repository/app_repository.dart';

/// 同名换源：某站源把正片锁在服务端时，用其他站源的同名条目拿到全集。
class CrossSourceCandidate {
  const CrossSourceCandidate({
    required this.id,
    required this.source,
    required this.sourceId,
    required this.title,
    required this.cover,
    required this.episodes,
    required this.vipEpisodes,
    required this.playable,
    required this.lastPlayable,
    required this.score,
    required this.error,
  });

  factory CrossSourceCandidate.fromJson(Map<String, dynamic> json) =>
      CrossSourceCandidate(
        id: json['id'] as String? ?? '',
        source: json['source'] as String? ?? '',
        sourceId: json['sourceId'] as String? ?? '',
        title: json['title'] as String? ?? '',
        cover: json['cover'] as String? ?? '',
        episodes: intValue(json['episodes']),
        vipEpisodes: intValue(json['vipEpisodes']),
        playable: json['playable'] == true,
        lastPlayable: json['lastPlayable'] == true,
        score: intValue(json['score']),
        error: json['error'] as String? ?? '',
      );

  final String id;
  final String source;
  final String sourceId;
  final String title;
  final String cover;
  final int episodes;
  final int vipEpisodes;
  final bool playable;
  final bool lastPlayable;
  final int score;
  final String error;

  bool get isComplete => playable && lastPlayable && vipEpisodes == 0;

  String get badge {
    if (isComplete) return '全集';
    if (playable && lastPlayable) return '可播';
    if (playable) return '部分';
    return '不可用';
  }

  Drama toDrama() => Drama(
    id: id,
    source: source,
    sourceId: sourceId,
    title: title,
    cover: cover,
    episodes: episodes,
    vip: vipEpisodes == 0 ? false : null,
  );
}

class CrossSourceResult {
  const CrossSourceResult({
    required this.query,
    required this.candidates,
    required this.errors,
    required this.elapsedMs,
  });

  factory CrossSourceResult.fromJson(Map<String, dynamic> json) =>
      CrossSourceResult(
        query: json['query'] as String? ?? '',
        candidates: (json['candidates'] as List? ?? const [])
            .whereType<Map<String, dynamic>>()
            .map(CrossSourceCandidate.fromJson)
            .toList(),
        errors: (json['errors'] as Map?)?.map(
              (key, value) => MapEntry('$key', '$value'),
            ) ??
            const {},
        elapsedMs: intValue(json['elapsedMs']),
      );

  final String query;
  final List<CrossSourceCandidate> candidates;
  final Map<String, String> errors;
  final int elapsedMs;

  bool get hasComplete => candidates.any((item) => item.isComplete);
}

/// 打开换源面板。用户选中一条后返回该站源的 Drama，取消返回 null。
Future<Drama?> showCrossSourceSheet(
  BuildContext context, {
  required AppRepository repository,
  required Drama drama,
}) => showModalBottomSheet<Drama>(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  builder: (_) => _CrossSourceSheet(repository: repository, drama: drama),
);

class _CrossSourceSheet extends ConsumerStatefulWidget {
  const _CrossSourceSheet({required this.repository, required this.drama});

  final AppRepository repository;
  final Drama drama;

  @override
  ConsumerState<_CrossSourceSheet> createState() => _CrossSourceSheetState();
}

class _CrossSourceSheetState extends ConsumerState<_CrossSourceSheet> {
  static const _action = 'cross-source';

  AsyncActionController get _ops =>
      ref.read(asyncActionProvider(_action).notifier);
  AsyncActionStatus get _status => ref.watch(asyncActionProvider(_action));
  bool get _loading => _status.busy || _loadingGate;
  String? get _error => _status.error;
  CrossSourceResult? _result;
  bool _refining = false;
  bool _loadingGate = true;

  /// 本轮换源的事件轮询：Go 侧每补完一个候选就推一条，这里接着往列表里铺。
  final NativeEventPoller _poller = NativeEventPoller();
  StreamSubscription<NativeProgressEvent>? _events;
  late final String _groupId = 'xs-${widget.drama.id}-'
      '${DateTime.now().microsecondsSinceEpoch}';

  @override
  void initState() {
    super.initState();
    _search();
  }

  @override
  void dispose() {
    _events?.cancel();
    _poller.stop();
    super.dispose();
  }

  void _startEvents() {
    _events?.cancel();
    _events = _poller.start(_groupId, stopOnDone: true).listen((event) {
      if (!mounted) return;
      if (event.candidates.isEmpty) {
        if (event.isDone) setState(() => _refining = false);
        return;
      }
      final incoming = event.candidates
          .map(CrossSourceCandidate.fromJson)
          .where((item) => item.id.isNotEmpty)
          .toList();
      if (incoming.isEmpty) return;
      setState(() {
        _result = _mergeCandidates(incoming);
        _loadingGate = false;
        _refining = !event.isDone;
      });
    });
  }

  /// 增量候选并入当前列表：同 id 覆盖，分数高的排前面。
  CrossSourceResult _mergeCandidates(List<CrossSourceCandidate> incoming) {
    final merged = <String, CrossSourceCandidate>{
      for (final item in _result?.candidates ?? const <CrossSourceCandidate>[])
        item.id: item,
      for (final item in incoming) item.id: item,
    };
    final list = merged.values.toList()
      ..sort((a, b) {
        if (a.score != b.score) return b.score.compareTo(a.score);
        return b.episodes.compareTo(a.episodes);
      });
    return CrossSourceResult(
      query: _result?.query ?? widget.drama.title,
      candidates: list,
      errors: _result?.errors ?? const {},
      elapsedMs: _result?.elapsedMs ?? 0,
    );
  }

  /// 先用缓存里的同名条目秒出候选，再后台跑完整搜索替换。
  Future<void> _search() async {
    _ops.clear();
    setState(() {
      _loadingGate = true;
      _refining = false;
    });
    try {
      final cached = await widget.repository.crossSource(
        widget.drama,
        cachedOnly: true,
      );
      if (!mounted) return;
      final quick = CrossSourceResult.fromJson(cached);
      setState(() {
        if (quick.candidates.isNotEmpty) {
          _result = quick;
          _loadingGate = false;
          _refining = true;
        }
      });
    } catch (_) {
      // 缓存不可用就直接走完整搜索。
    }
    await _searchFull();
  }

  Future<void> _searchFull() async {
    _startEvents();
    try {
      // earlyReturn：找到第一个完整候选就返回，其余候选后台继续补并推事件。
      final data = await widget.repository.crossSource(
        widget.drama,
        earlyReturn: true,
        groupId: _groupId,
      );
      if (!mounted) return;
      final full = CrossSourceResult.fromJson(data);
      setState(() {
        _result = full.candidates.isEmpty ? _result : _mergeCandidates(full.candidates);
        _loadingGate = false;
        // partial 表示后台还在补：保持「正在搜索」的细条，直到 done 事件。
        _refining = data['partial'] == true;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loadingGate = false;
        _refining = false;
      });
      if (_result == null) _ops.fail(error);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.82,
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text('同名换源', style: theme.textTheme.titleLarge),
                  ),
                  IconButton(
                    tooltip: '重新搜索',
                    onPressed: _loading ? null : _search,
                    icon: const Icon(Icons.refresh),
                  ),
                ],
              ),
              Text(
                '在其他站源里找《${widget.drama.title}》，优先无 VIP 且集数完整的版本。',
                style: theme.textTheme.bodySmall,
              ),
              if (_refining)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Row(
                    children: [
                      const Expanded(child: LinearProgressIndicator(minHeight: 2)),
                      const SizedBox(width: 12),
                      Text(
                        _result == null
                            ? '正在搜索'
                            : '已找到 ${_result!.candidates.length} 个，后台继续补',
                        style: theme.textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
              const SizedBox(height: 12),
              Flexible(child: _body(context)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _body(BuildContext context) {
    if (_loading && (_result?.candidates.isEmpty ?? true)) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CircularProgressIndicator(),
              SizedBox(height: 16),
              Text('正在逐个站源搜索，约 20–40 秒'),
            ],
          ),
        ),
      );
    }
    if (_error != null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('换源搜索失败：$_error', textAlign: TextAlign.center),
            const SizedBox(height: 12),
            FilledButton(onPressed: _search, child: const Text('重试')),
          ],
        ),
      );
    }
    final result = _result;
    if (result == null || result.candidates.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('没有找到同名条目'),
            const SizedBox(height: 8),
            Text(
              result == null || result.errors.isEmpty
                  ? '可以换个更短的剧名再试。'
                  : '失败站源：${result.errors.keys.join('、')}',
              style: Theme.of(context).textTheme.bodySmall,
              textAlign: TextAlign.center,
            ),
          ],
        ),
      );
    }
    return ListView.separated(
      itemCount: result.candidates.length,
      separatorBuilder: (_, __) => const SizedBox(height: 8),
      itemBuilder: (context, index) {
        final item = result.candidates[index];
        final theme = Theme.of(context);
        return Card(
          margin: EdgeInsets.zero,
          child: ListTile(
            enabled: item.playable,
            leading: CircleAvatar(
              backgroundColor: item.isComplete
                  ? theme.colorScheme.primaryContainer
                  : theme.colorScheme.surfaceContainerHighest,
              child: Text('${item.episodes}'),
            ),
            title: Text(item.title, overflow: TextOverflow.ellipsis),
            subtitle: Text(
              '${item.source} · ${item.badge}'
              '${item.vipEpisodes > 0 ? ' · VIP ${item.vipEpisodes} 集' : ''}'
              '${item.error.isEmpty ? '' : ' · ${item.error}'}',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: item.playable
                ? const Icon(Icons.chevron_right)
                : const Icon(Icons.block),
            onTap: item.playable
                ? () => Navigator.of(context).pop(item.toDrama())
                : null,
          ),
        );
      },
    );
  }
}
