import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../domain/models.dart';
import '../repository/catalog_gateway.dart';
import 'app_providers.dart';

/// 首页动态类型筛选条里的一项。
///
/// [label] 是显示名（已归一化，如「AI短剧」统一为「AI 短剧」）；
/// [categories] 是「显示名相同的各站源」各自原始 category id 的映射。
/// 聚合时把整张映射交给 Go，由它按源分别把对应 id 传给 catalogPage。
class AggregateCategoryOption {
  const AggregateCategoryOption(this.label, this.categories);

  /// 热播榜：不传分类，按站源默认首页序展示。
  static const hot = AggregateCategoryOption('热播榜', <String, String>{});

  final String label;

  /// sourceId -> 该源原始 category id。
  final Map<String, String> categories;

  bool get isHot => categories.isEmpty;

  @override
  bool operator ==(Object other) =>
      other is AggregateCategoryOption && other.label == label;

  @override
  int get hashCode => label.hashCode;
}

/// 把站源返回的分类名归一化成统一显示名。
/// 与 Go 侧 inferContentKind 的关键词保持一致，避免同义分类各显示一份。
String normalizeCategoryLabel(String raw) {
  final compact = raw.trim().replaceAll(RegExp(r'\s+'), '');
  if (compact.isEmpty || compact == '全部') return '';
  final lower = compact.toLowerCase();
  if (lower.contains('漫剧') ||
      lower.contains('动态漫') ||
      lower.contains('漫画') ||
      lower.contains('动漫') ||
      lower.contains('comic')) {
    return '动漫漫剧';
  }
  if (lower.contains('魔改') || lower.contains('mogai')) return 'AI 魔改';
  if (lower.contains('换脸') || lower.contains('huanlian')) return 'AI 换脸';
  if (lower.contains('ai短剧') ||
      lower.contains('ai剧') ||
      lower.contains('ai-drama') ||
      lower.contains('aidrama') ||
      lower.contains('aiduanju')) {
    return 'AI 短剧';
  }
  if (lower.contains('视频') ||
      lower.contains('vlog') ||
      lower.contains('video')) {
    return '视频';
  }
  // 只用强特征词判定真人剧；"都市/甜宠/悬疑"等也可能是自定义剧场名，
  // 归进去会把未知类型误吞，违背「站源有什么显示什么」。
  if (lower.contains('真人') || lower.contains('realdrama')) {
    return '真人剧';
  }
  // 其他站源自定义分类：去掉首尾空白后原样显示，尊重「站源有什么显示什么」。
  return raw.trim();
}

/// 拉取并合并所有启用站源的分类，生成首页动态筛选条。
///
/// - 第一项固定为「热播榜」（不传 category）。
/// - 其余按归一化显示名分组，记录每个源自己的 category id。
/// - 单个源拉取失败不影响其他源；全部失败时只剩「热播榜」。
final aggregateCategoriesProvider =
    FutureProvider.family<List<AggregateCategoryOption>, String>((ref, sourcesKey) async {
  // 分类条只需要「按源取分类」这一面能力。
  final CatalogBrowseGateway catalog = ref.watch(catalogProvider);
  final sources = sourcesKey.isEmpty
      ? const <String>[]
      : sourcesKey.split(',').where((s) => s.isNotEmpty).toList();
  if (sources.isEmpty) return const [AggregateCategoryOption.hot];

  final byLabel = <String, Map<String, String>>{};
  await Future.wait(sources.map((source) async {
    try {
      final cats = await catalog.categories(source);
      for (final cat in cats) {
        final label = normalizeCategoryLabel(cat.name);
        if (label.isEmpty) continue; // 「全部」等不生成筛选项。
        (byLabel[label] ??= <String, String>{})[source] = cat.id;
      }
    } catch (_) {
      // 单源分类拉取失败：该源不参与动态筛选，不影响其他源与热播榜。
    }
  }));

  final options = <AggregateCategoryOption>[AggregateCategoryOption.hot];
  final labels = byLabel.keys.toList()..sort();
  for (final label in labels) {
    options.add(AggregateCategoryOption(label, Map.unmodifiable(byLabel[label]!)));
  }
  return options;
});
