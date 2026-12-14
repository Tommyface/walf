import 'package:material_ui/material_ui.dart';
import '../../data/core_bridge.dart';
import '../../ui/theme/design_tokens.dart';
import '../../domain/models.dart';
import '../../repository/app_repository.dart';
import '../theme/weft_dimens.dart';

part 'sourcesheet_2.dart';

/// 智能选源面板：设计稿的底部弹层。
///
/// 数据来自现有 `crossSource` 接口（同名换源），但呈现方式改成"源列表 + 评分环"：
/// - 每行一个候选源，左侧排名、中间延迟/稳定性进度条、右侧评分环
/// - 顶部「智能选源」开关（默认开）
/// - 底部「添加播放源 / 管理播放源」
///
/// 与旧版 `showCrossSourceSheet` 的区别：旧版是 ListTile 列表，看不出源质量差异。
class SourceCandidate {
  const SourceCandidate({
    required this.id,
    required this.source,
    required this.sourceId,
    required this.title,
    required this.episodes,
    required this.vipEpisodes,
    required this.playable,
    required this.lastPlayable,
    required this.score,
    required this.error,
    required this.elapsedMs,
  });

  factory SourceCandidate.fromJson(Map<String, dynamic> json, int elapsed) =>
      SourceCandidate(
        id: json['id'] as String? ?? '',
        source: json['source'] as String? ?? '',
        sourceId: json['sourceId'] as String? ?? '',
        title: json['title'] as String? ?? '',
        episodes: _int(json['episodes']),
        vipEpisodes: _int(json['vipEpisodes']),
        playable: json['playable'] == true,
        lastPlayable: json['lastPlayable'] == true,
        score: _int(json['score']),
        error: json['error'] as String? ?? '',
        elapsedMs: elapsed,
      );

  final String id;
  final String source;
  final String sourceId;
  final String title;
  final int episodes;
  final int vipEpisodes;
  final bool playable;
  final bool lastPlayable;
  final int score;
  final String error;
  final int elapsedMs;

  bool get complete => playable && lastPlayable && vipEpisodes == 0;

  /// 归一化到 0–100，用于进度条与评分环。
  int get health {
    if (!playable) return 20;
    var value = 60;
    if (lastPlayable) value += 20;
    if (vipEpisodes == 0) value += 20;
    return value.clamp(0, 100);
  }

  String get tag {
    if (complete) return '全集';
    if (playable && lastPlayable) return '可播';
    if (playable) return '部分';
    return '不可用';
  }

  Color get tagColor => switch (tag) {
    '全集' => DramaX.ok,
    '可播' => DramaX.info,
    '部分' => DramaX.warn,
    _ => DramaX.t3,
  };

  String get sourceLabel => switch (source) {
    'huangguo-official' => '黄果官网',
    'huangguoai' => '黄果 AI',
    'huangdou' => '黄豆',
    'huanggua' => '黄瓜',
    'heitao' => '黑桃',
    'chengguo' => '橙果',
    'huangju' => '剧果',
    'guipian' => '鬼片',
    'hanxiaoquan' => '韩小圈',
    '51duanju' => '51短剧',
    _ => source,
  };

  Drama toDrama() => Drama(
    id: id,
    source: source,
    sourceId: sourceId,
    title: title,
    episodes: episodes,
    vip: vipEpisodes == 0 ? false : null,
  );

  static int _int(Object? value) =>
      value is int ? value : int.tryParse('${value ?? ''}') ?? 0;
}

/// 打开智能选源面板。选中返回对应 Drama，取消返回 null。
Future<Drama?> showSourceSheet(
  BuildContext context, {
  required AppRepository repository,
  required Drama drama,
  VoidCallback? onManage,
  /// 聚合视图已知的同名候选（来自首页聚合结果）。
  /// 传进来就先铺出来，用户不用等一轮跨源搜索。
  List<Drama> preset = const [],
}) => showModalBottomSheet<Drama>(
  context: context,
  isScrollControlled: true,
  builder: (_) => _SourceSheet(
    repository: repository,
    drama: drama,
    onManage: onManage,
    preset: preset,
  ),
);

class _SourceSheet extends StatefulWidget {
  const _SourceSheet({
    required this.repository,
    required this.drama,
    this.onManage,
    this.preset = const [],
  });

  final AppRepository repository;
  final Drama drama;
  final List<Drama> preset;
  final VoidCallback? onManage;

  @override
  State<_SourceSheet> createState() => _SourceSheetState();
}
