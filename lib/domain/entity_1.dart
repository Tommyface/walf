import 'dart:convert';

/// 站源元数据。
///
/// ## 过渡态声明（A3）
///
/// 本类目前同时承担两件事：**模块化的能力声明**与**内置/自定义源的遗留白名单**。
/// 遗留部分——[SourceSite] 的 14 个静态定义、[_legacyOnlineSearchIds]（13 项）、
/// [pagedSearch]（15 项）、[groupId]/[entryName] 的 id 硬编码分支——都是
/// 「站点知识写在宿主里」的残留，与 Go 侧已下沉的 manifest 字段属同一类问题。
///
/// **当前保留，不删**，原因：
/// - [primaryValues] / [restrictedValues] 已为空清单，不会预置任何站源，
///   遗留定义不会被用户看到，删除的收益有限；
/// - [byId] 兜底、[onlineSearch] 的 fallback 仍在被调用，直接删有回归风险；
/// - 真正解法依赖模块生态：改为从 manifest 的 `capabilities` 读取
///   （规范已定义 `moduleCapabilityNames`），需等批次二的分发闭环就位。
///
/// **清理前提**（全部满足后再删）：
/// 1. 私有模块仓库归属确认，所有站源均有对应模块；
/// 2. 模块 manifest 的 `capabilities` 覆盖 `search` / 翻页 / 搜索联想等能力；
/// 3. `groupId` / `entryName` 的分组信息下沉为 manifest 字段；
/// 4. `byId` 的兜底调用方全部迁移到「查已装模块清单」。
///
/// 详见 `docs/实测口径.md` 与 `docs/站源模块制作规范.md`。
class SourceSite {
  const SourceSite(
    this.id,
    this.name,
    this.description, {
    this.capabilities = const [],
  });
  final String id;
  final String name;
  final String description;
  final List<String> capabilities;
  /// 在线搜索能力：
  /// - 站源模块（JS 插件）以 manifest 的 `capabilities` 为准，声明了 `search`
  ///   才可在线搜索；未声明的同名模块不再被旧白名单强行打开。
  /// - 内置/自定义源没有 manifest，沿用下方旧白名单作为 fallback。
  bool get onlineSearch {
    if (capabilities.isNotEmpty || isModule(id)) {
      return capabilities.contains('search');
    }
    return _legacyOnlineSearchIds.contains(id) || pagedSearch;
  }

  /// 旧版内置/自定义源的在线搜索白名单，仅作 fallback。
  static const _legacyOnlineSearchIds = <String>{
    'hongguo',
    // 参考 zhenguojianTV v0.8.31 新增站源的在线搜索能力。
    '51duanju',
    'ezdmw',
    'hema',
    'huaguo',
    'faguo',
    'wuguo',
    'mxdm',
    'jcydm',
    'huakui',
    'huangdou',
    'huangguo-selected',
    'huangguo-welfare',
  };

  /// 该 id 是否为已安装的站源模块（有 manifest capabilities）。
  static bool isModule(String id) => _modules.containsKey(id);
  bool get pagedSearch =>
      id == 'huangju' ||
      id == 'chengguo' ||
      id == 'yeguo' ||
      id == 'dsd' ||
      id == 'sorani' ||
      id == 'guipian' ||
      id == 'hanxiaoquan' ||
      // 参考 zhenguojianTV v0.8.31：以下新源搜索支持翻页。
      id == '51duanju' ||
      id == 'ezdmw' ||
      id == 'hema' ||
      id == 'faguo' ||
      id == 'wuguo' ||
      id == 'jcydm';
  bool get searchSuggestions => id == 'hongguo';
  String get groupId => switch (id) {
    'huangguo-video' || 'huangguoai' || 'cloudfront' => 'huangguo',
    _ => id,
  };
  String get groupName => groupId == 'huangguo' ? '黄果' : name;
  String get entryName => switch (id) {
    'huangguo-video' => '视频',
    'huangguoai' => 'AI',
    'cloudfront' => '旧版',
    _ => name,
  };

  static const hongguo = SourceSite('hongguo', '红果', '短剧 · 漫剧 · AI 剧');
  static const dsd = SourceSite('dsd', '帝果', '分类视频 · 在线搜索');
  static const sorani = SourceSite('sorani', '青空', '番剧 · 剧场动画 · 特摄');
  static const guipian = SourceSite('guipian', '鬼片', '鬼片 · 电视剧 · 动漫');
  static const hanxiaoquan = SourceSite(
    'hanxiaoquan',
    '韩小圈',
    '韩剧 · 韩国电影 · 综艺动漫',
  );

  /// 参考 zhenguojianTV v0.8.31 新增站源。
  static const duanju51 = SourceSite('51duanju', '51', '短剧 · 首页 · 榜单');
  static const hema = SourceSite('hema', '河马', '短剧 · 全集合集');
  static const ezdmw = SourceSite('ezdmw', 'E站', '动漫 · 新番 · 完结');
  static const huaguo = SourceSite('huaguo', '花果', '短剧 · 花生短剧');
  static const wangguo = SourceSite('wangguo', '网果', '短剧 · 短剧网');
  static const faguo = SourceSite('faguo', '发果', '短剧 · 168 影院');
  static const wuguo = SourceSite('wuguo', '伍果', '短剧 · 五五短剧');
  static const mxdm = SourceSite('mxdm', 'MX动漫', '日漫 · 国漫 · 剧场版');
  static const jcydm = SourceSite('jcydm', '囧次元', '日漫 · 剧场 · 热搜榜');

  /// 主程序不预置任何站源：全部站源都由用户从「站源模块」导入 zip 后出现。
  /// 这里保留空清单，是为了让 [values]/[visibleValues] 的调用方无需判空。
  static const primaryValues = <SourceSite>[];

  /// 敏感站源同样不预置；导入的模块若带 adult 标记，由模块清单决定是否解锁。
  static const restrictedValues = <SourceSite>[];

  static const knownValues = [...primaryValues, ...restrictedValues];
  static const allValues = [...primaryValues, ...restrictedValues];
  static const values = knownValues;

  /// 运行时注册的自定义站源（由用户在「添加自定义源」入口配置）。
  /// 与内置源共用同一套 UI 与解析链路，仅来源不同。
  static final Map<String, SourceSite> _custom = {};

  /// 站源注册表版本号：registerCustom/registerModules 每次调用 +1。
  ///
  /// visibleValues() 的缓存按它失效（首页每帧会经 store.sources → visibleValues
  /// 重建一次映射表，没有缓存时一帧要重建几十次）。
  static int _revision = 0;
  static int get revision => _revision;

  /// 用配置注入一组自定义源；id 需以 custom_ 前缀开头。
  static void registerCustom(Iterable<SourceSite> sites) {
    _custom.clear();
    for (final site in sites) {
      if (site.id.startsWith('custom_')) _custom[site.id] = site;
    }
    _revision++;
  }

  static Iterable<SourceSite> get customValues => _custom.values;

  /// 运行时安装的站源模块（JS 插件），由设置页在启动与安装后注入。
  static final Map<String, SourceSite> _modules = {};

  /// 用模块清单注入一组站源；id 直接用模块 id。
  static void registerModules(Iterable<SourceSite> sites) {
    _modules.clear();
    for (final site in sites) {
      if (site.id.isNotEmpty) _modules[site.id] = site;
    }
    _revision++;
  }

  static Iterable<SourceSite> get moduleValues => _modules.values;

  static bool isAvailable(String id) =>
      values.any((site) => site.id == id) ||
      _custom.containsKey(id) ||
      _modules.containsKey(id);
  static bool isKnown(String id) =>
      allValues.any((site) => site.id == id) ||
      _custom.containsKey(id) ||
      _modules.containsKey(id);
  static bool isPrimary(String id) =>
      primaryValues.any((site) => site.id == id);
  static bool isRestricted(String id) =>
      restrictedValues.any((site) => site.id == id);

  /// 运行时可见站源：内置清单 + 已安装模块，按 [enabled] 过滤。
  /// [enabled] 为 null 表示未设置过，此时全部显示。
  ///
  /// 结果按 (revision, unlocked, enabled) 缓存：首页 `_group` → `store.sources`
  /// → `visibleValues` 的调用在一次 build 里会发生几十次，每次重建一个
  /// 20 项的 LinkedHashMap 会让首屏直接卡死几秒（ANR trace 实测）。
  static int _visibleRev = -1;
  static bool _visibleUnlocked = false;
  static String? _visibleEnabledKey;
  static List<SourceSite> _visibleCache = const <SourceSite>[];

  static List<SourceSite> visibleValues({
    required bool unlocked,
    Set<String>? enabled,
  }) {
    final enabledKey = enabled == null
        ? null
        : (enabled.toList()..sort()).join(',');
    if (_visibleRev == _revision &&
        _visibleUnlocked == unlocked &&
        _visibleEnabledKey == enabledKey) {
      return _visibleCache;
    }
    final all = <String, SourceSite>{};
    for (final site in values) {
      all[site.id] = site;
    }
    for (final site in _modules.values) {
      all[site.id] = site;
    }
    for (final site in _custom.values) {
      all[site.id] = site;
    }
    final result = <SourceSite>[
      for (final site in all.values)
        if (enabled == null || enabled.contains(site.id)) site,
    ];
    _visibleRev = _revision;
    _visibleUnlocked = unlocked;
    _visibleEnabledKey = enabledKey;
    _visibleCache = result;
    return result;
  }
  static SourceSite byId(String id) {
    for (final site in allValues) {
      if (site.id == id) return site;
    }
    final custom = _custom[id];
    if (custom != null) return custom;
    final module = _modules[id];
    if (module != null) return module;
    if (_modules.isNotEmpty) return _modules.values.first;
    if (_custom.isNotEmpty) return _custom.values.first;
    return hongguo;
  }
}

class SourceGroup {
  const SourceGroup(this.id, this.name, this.sources);
  final String id;
  final String name;
  final List<SourceSite> sources;

  static List<SourceGroup> fromSources(Iterable<SourceSite> sources) {
    final groups = <String, List<SourceSite>>{};
    for (final source in sources) {
      (groups[source.groupId] ??= []).add(source);
    }
    return [
      for (final group in groups.entries)
        SourceGroup(group.key, group.value.first.groupName, group.value),
    ];
  }
}

class CatalogCategory {
  const CatalogCategory(this.id, this.name, {this.local = false});
  static const all = CatalogCategory('', '全部');
  final String id;
  final String name;
  final bool local;
  factory CatalogCategory.fromJson(Map<String, dynamic> json) =>
      CatalogCategory(
        json['id'] as String? ?? '',
        json['name'] as String? ?? '全部',
      );
}

int intValue(Object? value) =>
    value is num ? value.toInt() : int.tryParse('$value') ?? 0;
