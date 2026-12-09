part of 'local_store.dart';

extension LocalStoreSources on LocalStore {

  /// 读取自定义站源配置（全局，与用户 profile 无关）。
  List<CustomSource> get customSources {
    final cached = _customSourcesCache;
    if (cached != null) return List.unmodifiable(cached);
    final raw = preferences.getString(LocalStore._customSourcesKey);
    var result = <CustomSource>[];
    if (raw != null) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          result = decoded
              .whereType<Map>()
              .map((e) => CustomSource.fromJson(Map<String, dynamic>.from(e)))
              .toList();
        }
      } catch (_) {
        result = <CustomSource>[];
      }
    }
    _customSourcesCache = result;
    return List.unmodifiable(result);
  }

  /// 保存自定义站源配置（全量替换）。
  Future<void> saveCustomSources(List<CustomSource> sources) => _queue(() async {
    final payload = jsonEncode(sources.map((s) => s.toJson()).toList());
    await preferences.setString(LocalStore._customSourcesKey, payload);
    _customSourcesCache = List.unmodifiable(sources);
    _notify();
  });


  /// 站源分类标签：id -> 'adult' | 'normal'。由「站源管理」手动打标，未打标视为普通。
  Map<String, String> get sourceTags {
    final cached = _sourceTagsCache;
    if (cached != null) return Map.unmodifiable(cached);
    final raw = preferences.getString(LocalStore._sourceTagsKey);
    if (raw == null) return const {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        final result = <String, String>{
          for (final entry in decoded.entries)
            if (entry.value == 'adult' || entry.value == 'normal')
              '${entry.key}': '${entry.value}',
        };
        _sourceTagsCache = result;
        return Map.unmodifiable(result);
      }
    } catch (_) {}
    return const {};
  }

  /// 该站源是否被手动标记为成人源；只有显式标记 adult 才算。
  bool sourceTaggedAdult(String id) => sourceTags[id] == 'adult';

  /// 设置站源分类；传空字符串表示清除标记（回到普通）。
  Future<void> setSourceTag(String id, String tag) => _queue(() async {
    final next = Map<String, String>.from(sourceTags);
    if (tag == 'adult' || tag == 'normal') {
      next[id] = tag;
    } else {
      next.remove(id);
    }
    await preferences.setString(LocalStore._sourceTagsKey, jsonEncode(next));
    _sourceTagsCache = next;
    _notify();
  });


  /// 已启用的站源 id 集合。null 表示「未设置过」，此时默认全部启用。
  Set<String>? get enabledModules {
    final cached = _enabledModulesCache;
    if (cached != null) return Set.unmodifiable(cached);
    final raw = preferences.getString(LocalStore._enabledModulesKey);
    if (raw == null) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        final result = decoded.whereType<String>().toSet();
        _enabledModulesCache = result;
        return Set.unmodifiable(result);
      }
    } catch (_) {}
    return null;
  }

  /// 保存启用的站源集合；传 null 表示恢复默认（全部启用）。
  Future<void> saveEnabledModules(Set<String>? ids) => _queue(() async {
    if (ids == null) {
      await preferences.remove(LocalStore._enabledModulesKey);
      _enabledModulesCache = null;
    } else {
      await preferences.setString(LocalStore._enabledModulesKey, jsonEncode(ids.toList()));
      _enabledModulesCache = Set.unmodifiable(ids);
    }
    _notify();
  });
}
