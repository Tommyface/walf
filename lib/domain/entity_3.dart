import 'dart:convert';

import './entity_1.dart';
import './entity_2.dart';

class WatchEntry {
  WatchEntry({
    required this.drama,
    required this.episode,
    required this.position,
    required this.duration,
    required this.updatedAt,
  });
  final Drama drama;
  final int episode;
  final double position;
  final double duration;
  final DateTime updatedAt;
  bool get finished => duration > 1 && position >= duration - 1;
  Map<String, dynamic> toJson() => {
    'drama': drama.toJson(),
    'episode': episode,
    'position': position,
    'duration': duration,
    'updatedAt': updatedAt.toIso8601String(),
  };
  factory WatchEntry.fromJson(Map<String, dynamic> json) => WatchEntry(
    drama: Drama.fromJson(Map<String, dynamic>.from(json['drama'] as Map)),
    episode: intValue(json['episode']),
    position: (json['position'] as num?)?.toDouble() ?? 0,
    duration: (json['duration'] as num?)?.toDouble() ?? 0,
    updatedAt:
        DateTime.tryParse(json['updatedAt'].toString()) ?? DateTime(2000),
  );
}

class DownloadJob {
  const DownloadJob({
    required this.id,
    required this.drama,
    required this.episode,
    required this.state,
    this.bytes = 0,
    this.total = 0,
    this.progress = 0,
    this.quality = 0,
    this.actualQuality = 0,
    this.error = '',
    this.created = 0,
    this.revision = 0,
    this.archived = false,
  });
  final int created;
  final int revision;
  final bool archived;
  final String id;
  final Drama drama;
  final Episode episode;
  final String state;
  final int bytes;
  final int total;
  final double progress;
  final int quality;
  final int actualQuality;
  final String error;
  bool get completed => state == 'completed';
  bool get active => state == 'queued' || state == 'downloading';
  bool get resumable => state == 'paused' || state == 'failed';
  String get stateLabel => switch (state) {
    'queued' => '等待下载',
    'downloading' => '正在下载',
    'paused' => '已暂停',
    'failed' => '下载失败',
    'completed' => '已下载',
    'removing' => '正在取消',
    _ => '等待更新',
  };
  factory DownloadJob.fromJson(Map<String, dynamic> value) => DownloadJob(
    id: value['id'] as String? ?? '',
    drama: Drama.fromJson(Map<String, dynamic>.from(value['drama'] as Map)),
    episode: Episode(
      Map<String, dynamic>.from(value['chapter'] as Map),
      intValue(value['index']),
    ),
    state: value['state'] as String? ?? 'failed',
    bytes: intValue(value['bytes']),
    total: intValue(value['total']),
    progress: ((value['progress'] as num?)?.toDouble() ?? 0).clamp(0, 1),
    quality: intValue(value['quality']),
    actualQuality: intValue(value['actualQuality']),
    error: value['error'] as String? ?? '',
    created: intValue(value['created']),
    revision: intValue(value['revision']),
    archived: value['archived'] == true,
  );
}

List<Map<String, dynamic>> readJsonList(String? value) {
  try {
    return (jsonDecode(value ?? '[]') as List)
        .whereType<Map>()
        .map((row) => Map<String, dynamic>.from(row))
        .toList();
  } catch (_) {
    return [];
  }
}

/// 站源整合：同名作品在不同站源的一条来源。
class AggregatedSource {
  const AggregatedSource({
    required this.source,
    required this.dramaId,
    required this.title,
    this.sourceId = '',
    this.cover = '',
    this.episodes = 0,
    this.vip = false,
    this.playable = false,
    this.adult = false,
    this.category = '',
  });

  final String source;
  final String sourceId;
  final String dramaId;
  final String title;
  final String cover;
  final int episodes;
  final bool vip;
  final bool playable;
  final bool adult;
  final String category;

  factory AggregatedSource.fromJson(Map<String, dynamic> json) =>
      AggregatedSource(
        source: json['source'] as String? ?? '',
        sourceId: json['sourceId'] as String? ?? '',
        dramaId: json['dramaId'] as String? ?? '',
        title: json['title'] as String? ?? '',
        cover: json['cover'] as String? ?? '',
        episodes: intValue(json['episodes']),
        vip: json['vip'] == true,
        playable: json['playable'] == true,
        adult: json['adult'] == true,
        category: json['category'] as String? ?? '',
      );

  /// 转回普通 Drama，供详情页与播放链路复用。
  Drama toDrama(String fallbackTitle) => Drama(
    id: dramaId,
    source: source,
    sourceId: sourceId,
    title: title.isEmpty ? fallbackTitle : title,
    cover: cover,
    episodes: episodes,
    category: category,
    vip: vip,
  );
}

/// 站源整合：聚合后的一部作品。
class AggregatedDrama {
  const AggregatedDrama({
    required this.key,
    required this.title,
    required this.sources,
    this.titleKeys = const [],
    this.cover = '',
    this.contentKind = 'short_drama',
    this.episodes = 0,
    this.sourceCount = 0,
  });

  final String key;
  final List<String> titleKeys;
  final String title;
  final String cover;
  final String contentKind;
  final int episodes;
  final int sourceCount;
  final List<AggregatedSource> sources;

  bool get adult => sources.isNotEmpty && sources.every((item) => item.adult);

  Set<String> get matchKeys => {if (key.isNotEmpty) key, ...titleKeys};

  bool matches(AggregatedDrama other) =>
      key == other.key || matchKeys.any(other.matchKeys.contains);

  factory AggregatedDrama.fromJson(Map<String, dynamic> json) =>
      AggregatedDrama(
        key: json['key'] as String? ?? '',
        titleKeys: [
          for (final entry in json['titleKeys'] as List? ?? const [])
            if (entry is String && entry.isNotEmpty) entry,
        ],
        title: json['title'] as String? ?? '短剧',
        cover: json['cover'] as String? ?? '',
        contentKind: json['contentKind'] as String? ?? 'short_drama',
        episodes: intValue(json['episodes']),
        sourceCount: intValue(json['sourceCount']),
        sources: [
          for (final row in json['sources'] as List? ?? const [])
            AggregatedSource.fromJson(Map<String, dynamic>.from(row as Map)),
        ],
      );
}

/// 站源整合：聚合首页一页数据。
class AggregatePage {
  AggregatePage(
    this.items, {
    this.hasMore = false,
    this.page = 1,
    this.totalSources = 0,
    this.succeededSources = 0,
    this.failedSources = const {},
    this.partial = false,
    this.stale = false,
    this.warning = '',
    this.groupId = '',
  });

  final List<AggregatedDrama> items;
  final bool hasMore;
  final int page;
  final int totalSources;

  /// 这次聚合真正返回了内容的源数量。
  /// Go 侧统计，用于首页搜索框下方「4/5 个源已返回」——
  /// 前端自己算不准：失败数不等于「没返回」，空目录也是「返回了」。
  final int succeededSources;
  final Map<String, String> failedSources;
  final bool partial;

  /// 这批数据来自本地快照，Go 侧已在后台刷新。
  final bool stale;

  /// Go 侧给前端展示的一行提示（如「已显示本地快照，正在后台更新」）。
  final String warning;
  final String groupId;

  factory AggregatePage.fromJson(Map<String, dynamic> json) => AggregatePage(
    [
      for (final row in json['items'] as List? ?? const [])
        AggregatedDrama.fromJson(Map<String, dynamic>.from(row as Map)),
    ],
    hasMore: json['hasMore'] == true,
    page: intValue(json['page']) > 0 ? intValue(json['page']) : 1,
    totalSources: intValue(json['totalSources']),
    succeededSources: intValue(json['succeededSources']),
    failedSources:
        (json['failedSources'] as Map?)?.map(
          (key, value) => MapEntry('$key', '$value'),
        ) ??
        const {},
    partial: json['partial'] == true,
    stale: json['stale'] == true,
    warning: json['warning'] as String? ?? '',
    groupId: json['groupId'] as String? ?? '',
  );
}
