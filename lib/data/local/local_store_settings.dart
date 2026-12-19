part of 'local_store.dart';

extension LocalStoreSettings on LocalStore {
  bool get hideVip =>
      _configurationError == null ? _bool(_key('hideVip')) ?? true : true;

  /// 发现页默认视图：true=同名合并聚合，false=按站源浏览（本地海报墙）。
  ///
  /// 默认走本地海报墙：首屏直接读本机剧库缓存秒出，
  /// 联网增量交给后台 CatalogAutoUpdater，不再占首屏时间。
  bool get aggregateFirst => _configurationError == null
      ? _bool(_key('aggregateFirst')) ?? false
      : false;

  Future<void> setAggregateFirst(bool value) =>
      _setting(_key('aggregateFirst'), value);

  /// 界面模式只剩两档：auto（按设备）/ standard（强制手机布局）。
  ///
  /// 老用户的 LocalStore 里可能存着历史值 'television'（1.7.14 及之前的三档
  /// 时代）。这里把它归一到 'standard' —— 那台设备要么是电视（本包已不支持），
  /// 要么是手机但用户手动选了电视模式（现在只能退回手机布局）。
  String get displayMode {
    final value = _configurationError == null ? _string('displayMode') : null;
    if (value == 'standard') return 'standard';
    if (value == 'auto') return 'auto';
    if (value == 'television') return 'standard';
    return 'auto';
  }

  String get themeMode {
    final value = _configurationError == null ? _string('themeMode') : null;
    // 默认浅色（白色）；老用户已存偏好仍被尊重。
    return {'light', 'dark', 'system'}.contains(value) ? value! : 'light';
  }

  bool get autoExport => !locked && (_bool('autoExport') ?? false);

  bool get autoUpdateCatalog => !locked && (_bool('autoUpdateCatalog') ?? true);

  bool get exportPosters => !locked && (_bool('exportPosters') ?? false);

  String get source {
    if (locked) return '';
    final value = _string(_key('source')) ?? '';
    return sources.any((site) => site.id == value)
        ? value
        : sources.firstOrNull?.id ?? '';
  }

  DownloadPreferences get downloadPreferences {
    if (locked) return const DownloadPreferences();
    try {
      return DownloadPreferences.fromJson(
        jsonDecode(_string(_key('downloadPreferences')) ?? '{}')
            as Map<String, dynamic>,
      );
    } catch (_) {
      return const DownloadPreferences();
    }
  }

  PlaybackPreferences get playbackPreferences {
    if (locked) return const PlaybackPreferences();
    try {
      return PlaybackPreferences.fromJson(
        jsonDecode(_string(_key('playback')) ?? '{}') as Map<String, dynamic>,
      );
    } catch (_) {
      return const PlaybackPreferences();
    }
  }

  CatalogView get catalogView {
    if (locked) return const CatalogView();
    try {
      return CatalogView.fromJson(
        Map<String, dynamic>.from(
          jsonDecode(_string(_key('catalogView')) ?? '{}') as Map,
        ),
      );
    } catch (_) {
      return const CatalogView();
    }
  }

  List<String> get recentSearches {
    if (locked) return const [];
    try {
      return (jsonDecode(_string(_key('recentSearches')) ?? '[]') as List)
          .whereType<String>()
          .take(20)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Future<void> setCatalogView(CatalogView value) =>
      _setting(_key('catalogView'), jsonEncode(value.toJson()));


  Future<void> setCatalogSource(String source, {required bool allSources}) {
    final epoch = _epoch;
    return _queue(() async {
      if (!allowsSource(source) || epoch != _epoch) {
        throw StateError('当前用户没有此站源权限');
      }
      await _commit({
        _key('source'): source,
        _key('catalogView'): jsonEncode(
          catalogView.copyWith(allSources: allSources).toJson(),
        ),
      });
      _notify();
    });
  }

  Future<void> rememberSearch(String text) {
    final query = text.trim();
    if (query.isEmpty || query.runes.length > 80) return Future.value();
    final epoch = _epoch;
    return _queue(() async {
      if (locked || epoch != _epoch) return;
      final entries = [
        query,
        ...recentSearches.where(
          (entry) => normalizedSearchText(entry) != normalizedSearchText(query),
        ),
      ].take(20).toList();
      await _commit({_key('recentSearches'): jsonEncode(entries)});
      _notify();
    });
  }

  Future<void> clearRecentSearches() => _setting(_key('recentSearches'), '[]');

  /// 发现页舞台的分类入口：用户勾选的分类名。
  ///
  /// 存**名字**不存 id：分类 id 带站源前缀（`category:真人剧` / `local:都市`），
  /// 换站源后同一批名字还在，id 全变了。空表 = 没勾过（走自动挑选）。
  List<String> get discoverSections {
    if (locked) return const [];
    try {
      final raw = (jsonDecode(_string(_key('discoverSections')) ?? '[]') as List)
          .whereType<String>()
          .map((name) => name.trim())
          .where((name) => name.isNotEmpty);
      final out = <String>[];
      for (final name in raw) {
        if (out.contains(name)) continue;
        out.add(name);
        if (out.length >= 6) break;
      }
      return out;
    } catch (_) {
      return const [];
    }
  }

  /// 存一组分类展示名（去空白、去重、最多 6 个，按传入顺序）。
  Future<void> setDiscoverSections(Iterable<String> names) {
    final picks = <String>[];
    for (final name in names) {
      final trimmed = name.trim();
      if (trimmed.isEmpty || picks.contains(trimmed)) continue;
      picks.add(trimmed);
      if (picks.length >= 6) break;
    }
    return _setting(_key('discoverSections'), jsonEncode(picks));
  }

  Future<void> setExportPosters(bool value) =>
      _setting('exportPosters', value, admin: true);
  Future<void> setAutoExport(bool value) =>
      _setting('autoExport', value, admin: true);
  Future<void> setAutoUpdateCatalog(bool value) =>
      _setting('autoUpdateCatalog', value, admin: true);
  Future<void> setForceLogin(bool value) =>
      _setting('forceLogin', value, admin: true);
  Future<void> setHideVip(bool value) => _setting(_key('hideVip'), value);

  Future<void> setSource(String value) {
    if (!allowsSource(value)) return Future.error(StateError('当前用户没有此站源权限'));
    return _setting(_key('source'), value);
  }

  Future<void> setDisplayMode(String value) =>
      {'auto', 'standard'}.contains(value)
      ? _setting('displayMode', value)
      : Future.value();

  Future<void> setThemeMode(String value) =>
      {'light', 'dark', 'system'}.contains(value)
      ? _setting('themeMode', value)
      : Future.value();

  Future<void> setPlaybackPreferences(PlaybackPreferences value) {
    PlaybackPreferences.fromJson(value.toJson());
    return _setting(_key('playback'), jsonEncode(value.toJson()));
  }

  Future<void> setDownloadPreferences(DownloadPreferences value) {
    DownloadPreferences.fromJson(value.toJson());
    return _setting(_key('downloadPreferences'), jsonEncode(value.toJson()));
  }
}
