import 'dart:async';
import 'dart:convert';

import '../domain/models.dart';
import 'bridge_channel.dart';

/// 本地核心推送的进度事件。
///
/// 聚合与换源是「多路源陆续返回」的过程，但 IPC 是同步 JSON：调用方只能等
/// 全部源跑完才一次性拿到结果。50 个源时那是几分钟转圈、没有任何反馈。
/// Go 侧把每路源的完成情况排队，这里轮询取走，边到边铺卡。
class NativeProgressEvent {
  const NativeProgressEvent({
    required this.seq,
    required this.kind,
    this.groupId = '',
    this.source = '',
    this.ok = true,
    this.error = '',
    this.done = 0,
    this.total = 0,
    this.message = '',
    this.items = const [],
    this.candidates = const [],
  });

  factory NativeProgressEvent.fromJson(Map<String, dynamic> json) =>
      NativeProgressEvent(
        seq: intValue(json['seq']),
        kind: json['kind'] as String? ?? '',
        groupId: json['groupId'] as String? ?? '',
        source: json['source'] as String? ?? '',
        ok: json['ok'] == true,
        error: json['error'] as String? ?? '',
        done: intValue(json['done']),
        total: intValue(json['total']),
        message: json['message'] as String? ?? '',
        items: [
          for (final row in json['items'] as List? ?? const [])
            AggregatedDrama.fromJson(Map<String, dynamic>.from(row as Map)),
        ],
        // 换源候选保持原始 JSON：它由 UI 层的 CrossSourceCandidate 解析，
        // 数据层不该反向依赖界面类型。
        candidates: [
          for (final row in json['candidates'] as List? ?? const [])
            Map<String, dynamic>.from(row as Map),
        ],
      );

  final int seq;
  final String kind;
  final String groupId;
  final String source;
  final bool ok;
  final String error;
  final int done;
  final int total;

  /// 模块自定义进度附带的说明（`host.reportProgress` 的第三个参数）。
  ///
  /// 只有 kind=progress 时可能有值；source/candidate/done 一律为空。
  final String message;
  final List<AggregatedDrama> items;
  final List<Map<String, dynamic>> candidates;

  bool get isDone => kind == 'done';

  /// 「3/12 个源已返回」。total 为 0 时不展示比例。
  String get progressLabel => total > 0 ? '$done/$total' : '';
}

/// 事件来源：默认走 FFI，测试可注入假实现（不加载 SO 也能验证消费逻辑）。
typedef NativeEventDrain = String Function();

NativeEventDrain? nativeEventDrainOverride;

String _drainEvents() => (nativeEventDrainOverride ?? nativePollEvents)();

/// 解析一次轮询拿到的事件数组。格式异常时返回空列表：
/// 进度事件是锦上添花，解析失败不该让主流程崩掉。
List<NativeProgressEvent> decodeNativeEvents(String raw) {
  try {
    final decoded = jsonDecode(raw);
    if (decoded is! List) return const [];
    return [
      for (final row in decoded)
        if (row is Map)
          NativeProgressEvent.fromJson(Map<String, dynamic>.from(row)),
    ];
  } catch (_) {
    return const [];
  }
}

/// 合并增量卡片：先按 key 精确合并，再按 titleKeys 交集做二级归并。
///
/// 增量事件里的卡片是「单源成组」的结果，同一部剧会从多个源各来一次；
/// 翻页与最终全量结果也可能给同一部剧不同的代表键。只要 titleKeys 有交集
/// （或 key 命中对方 titleKeys），就按同一部合并：sources 取并集（按 dramaId
/// 去重）、episodes 取最大值、cover 取第一个非空、key 保留先到者。
List<AggregatedDrama> mergeAggregated(
  List<AggregatedDrama> base,
  List<AggregatedDrama> incoming,
) {
  if (incoming.isEmpty) return base;
  final result = <AggregatedDrama>[];
  final byKey = <String, int>{};
  final byTitleKey = <String, int>{};

  int? locate(AggregatedDrama item) {
    final exact = byKey[item.key];
    if (exact != null) return exact;
    for (final key in item.matchKeys) {
      final index = byTitleKey[key];
      if (index != null) return index;
    }
    return null;
  }

  void index(int position) {
    final card = result[position];
    if (card.key.isNotEmpty) byKey[card.key] = position;
    for (final key in card.matchKeys) {
      byTitleKey.putIfAbsent(key, () => position);
    }
  }

  for (final item in [...base, ...incoming]) {
    final position = locate(item);
    if (position == null) {
      result.add(item);
      index(result.length - 1);
      continue;
    }
    result[position] = _mergeOne(result[position], item);
    index(position);
  }
  return result;
}

AggregatedDrama _mergeOne(AggregatedDrama a, AggregatedDrama b) {
  final seen = <String>{for (final item in a.sources) item.dramaId};
  final sources = <AggregatedSource>[
    ...a.sources,
    for (final item in b.sources)
      if (seen.add(item.dramaId)) item,
  ];
  final titleKeys = {...a.matchKeys, ...b.matchKeys}.toList()..sort();
  return AggregatedDrama(
    key: a.key,
    titleKeys: titleKeys,
    title: a.title.isNotEmpty ? a.title : b.title,
    cover: a.cover.isNotEmpty ? a.cover : b.cover,
    contentKind: a.contentKind,
    episodes: a.episodes > b.episodes ? a.episodes : b.episodes,
    sourceCount: sources.length,
    sources: sources,
  );
}

/// 轮询本地核心的进度事件。
///
/// 用轮询而不是 FFI 回调：回调要从 Go 的后台 goroutine 跳进 Dart isolate，
/// 跨线程的注册与生命周期管理远比一个队列难验证。轮询的代价是每次一个
/// 空数组的 JSON，可忽略。
class NativeEventPoller {
  NativeEventPoller({this.interval = const Duration(milliseconds: 250)});

  final Duration interval;
  Timer? _timer;
  StreamController<NativeProgressEvent>? _controller;

  /// 开始轮询，只放行 [groupId] 这一轮的事件。
  ///
  /// [stopOnDone] 为真时，收到该轮的 `done` 事件后自动停止——换源是一轮
  /// 取数，适合自动收尾；聚合是「首屏 + 后台补拉」两轮共用一个 groupId，
  /// 自动停会掐掉第二轮，所以由调用方自己控制生命周期。
  Stream<NativeProgressEvent> start(String groupId, {bool stopOnDone = false}) {
    stop();
    final controller = StreamController<NativeProgressEvent>.broadcast();
    _controller = controller;
    _timer = Timer.periodic(interval, (_) {
      final events = decodeNativeEvents(_drainEvents());
      var finished = false;
      for (final event in events) {
        if (groupId.isNotEmpty && event.groupId != groupId) continue;
        if (controller.isClosed) continue;
        controller.add(event);
        if (event.isDone) finished = true;
      }
      if (finished && stopOnDone) stop();
    });
    return controller.stream;
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
    final controller = _controller;
    _controller = null;
    if (controller != null && !controller.isClosed) {
      unawaited(controller.close());
    }
  }
}
