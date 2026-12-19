import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../domain/app_build.dart';
import '../../domain/custom_source.dart';
import './library_store.dart';
import '../../data/local_profiles.dart';
import '../../data/local_snapshot.dart';
import '../../data/storage_budget.dart';
import '../../domain/models.dart';
import '../../data/playback_preferences.dart';
import '../../data/download_preferences.dart';
import '../../domain/catalog_sort.dart';
import '../../domain/title_key.dart';
import '../../data/follow_state.dart';
import '../../data/hongguo_series.dart';
import '../../data/lan_sync_models.dart';
import '../../data/frame_timing_log.dart';

part 'local_store_backup.dart';
part 'local_store_library.dart';
part 'local_store_profile.dart';
part 'local_store_settings.dart';
part 'local_store_sources.dart';
part 'local_store_sync.dart';
part 'lsl_favorites.dart';
part 'lsl_history.dart';
part 'lsl_starred.dart';

class LocalStore extends ChangeNotifier {
  /// [pinHasher] 可注入，便于测试替换掉默认的 isolate 哈希实现。
  LocalStore(
    this.preferences, {
    Future<String> Function(String, String)? pinHasher,
  }) : _pinHasher = pinHasher ?? hashProfilePin {
    _initialize();
  }

  final SharedPreferences preferences;
  final Future<String> Function(String pin, String salt) _pinHasher;
  LocalSnapshot? _snapshot;

  /// drift 侧本地库。为空表示仍走 SharedPreferences 单一存储（迁移期默认）。
  /// 挂上之后：写操作双写（SP + drift），读优先 drift、drift 空则回退 SP。
  LibraryStore? _library;
  LibraryStore? get library => _library;

  static List<LocalProfile> _readProfiles(dynamic records) {
    final profiles = (records as List)
        .map(
          (row) => LocalProfile.fromJson(Map<String, dynamic>.from(row as Map)),
        )
        .toList();
    if (profiles.isEmpty ||
        profiles.length > 20 ||
        profiles.map((profile) => profile.id).toSet().length !=
            profiles.length ||
        profiles.where((profile) => profile.admin).length != 1 ||
        (profiles.length > 1 &&
            !profiles.firstWhere((profile) => profile.admin).protected)) {
      throw const FormatException('用户配置无效');
    }
    return profiles;
  }

  static const _customSourcesKey = 'app.custom_sources.v1';
  List<CustomSource>? _customSourcesCache;
  static const _sourceTagsKey = 'app.source_tags.v1';
  Map<String, String>? _sourceTagsCache;
  static const _enabledModulesKey = 'app.enabled_modules.v1';
  Set<String>? _enabledModulesCache;
  LanDocument? _lanDocumentCache;
  int _lanRevision = 0;
  int _lanUrgentRevision = 0;
  int get lanRevision => _lanRevision;
  int get lanUrgentRevision => _lanUrgentRevision;
  final Map<String, WatchEntry> _history = {};
  final Map<String, Drama> _favorites = {};
  // 收藏（星标）：独立于追剧（favorites+FollowState）的手动收藏清单。
  final Map<String, Drama> _starred = {};
  final Map<String, FollowState> _followStates = {};
  final Map<String, Drama> _seriesCandidates = {};
  Future<void> _writes = Future<void>.value();
  List<LocalProfile> _profiles = [];
  String _current = 'default';
  bool _locked = false;
  bool _disposed = false;
  String? _configurationError;
  int _epoch = 0;
  int _failures = 0;
  bool _sourcesUnlocked = false;
  bool _gateEnabled = false;
  bool _gateOff = false;
  String _gateSalt = '';
  String _gateHash = '';
  DateTime _retryAfter = DateTime(2000);

  void _initialize() {
    try {
      _snapshot = LocalSnapshot(preferences);
      final raw = _snapshot!.getString('profiles');
      if (raw == null &&
          (_snapshot!.getString('activeProfile') != null ||
              _snapshot!.values.keys.any(
                (key) => key.startsWith('profile.'),
              ))) {
        throw const FormatException('已有用户配置缺失');
      }
      _profiles = raw == null
          ? [const LocalProfile(id: 'default', name: '管理员', admin: true)]
          : _readProfiles(jsonDecode(raw));
      _current = _snapshot!.getString('activeProfile') ?? 'default';
      if (!_profiles.any((profile) => profile.id == _current)) {
        _current = _profiles.firstWhere((profile) => profile.admin).id;
      }
      _configurationError = null;
      _locked = forceLogin && profile.protected;
      _loadSourceGate();
      _loadLibrary();
    } catch (_) {
      _block('本地用户配置损坏，已锁定访问。原始记录已保留，请重新读取或从备份恢复。');
    }
  }


  void _block(String message) {
    _configurationError = message;
    _locked = true;
    _sourcesUnlocked = false;
    _profiles = [
      const LocalProfile(id: 'default', name: '配置待恢复', download: false),
    ];
    _current = 'default';
    _history.clear();
    _favorites.clear();
    _starred.clear();
    _followStates.clear();
    _seriesCandidates.clear();
    _epoch++;
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }
  void notifySourcesChanged() => _notify();
  String? _string(String key) => _snapshot?.getString(key);
  bool? _bool(String key) => _snapshot?.getBool(key);
  String _key(String key, [String? id]) =>
      (id ?? _current) == 'default' ? key : 'profile.${id ?? _current}.$key';

  Future<void> _commit(
    Map<String, Object> changes, {
    Iterable<String> remove = const [],
    bool replace = false,
    bool trackSync = true,
    bool syncUrgent = true,
    Set<String> clearSyncProgress = const {},
  }) async {
    final snapshot = _snapshot;
    if (snapshot == null) throw StateError('请先恢复本地配置');
    final values = replace ? <String, Object>{} : snapshot.values;
    for (final key in remove) {
      values.remove(key);
    }
    values.addAll(changes);
    if (trackSync && !replace) {
      _trackLanChanges(
        values,
        keys: {...changes.keys, ...remove},
        clearProgress: clearSyncProgress,
      );
    }
    values.putIfAbsent(
      'profiles',
      () => jsonEncode(_profiles.map((profile) => profile.toJson()).toList()),
    );
    values.putIfAbsent('activeProfile', () => _current);
    try {
      await snapshot.commit(values);
      if (trackSync &&
          !replace &&
          {...changes.keys, ...remove}.any(
            (key) =>
                key == _key('favorites') ||
                key == _key('history') ||
                key == _key('followStates'),
          )) {
        _lanRevision++;
        if (syncUrgent) _lanUrgentRevision++;
      }
    } on SnapshotRecoveryRequired catch (error) {
      _block(error.toString());
      _notify();
      rethrow;
    }
  }
  Future<void> _setting(String key, Object value, {bool admin = false}) {
    final epoch = _epoch;
    return _queue(() async {
      if (admin) _requireAdmin();
      if (locked || epoch != _epoch) throw StateError('当前用户已变更，请重试');
      await _commit({key: value});
      _notify();
    });
  }

  Future<void> _queue(Future<void> Function() action) {
    _writes = _writes.catchError((Object _) {}).then((_) => action());
    return _writes;
  }

  /// 同步挂载（供测试与 main 在构造后立即注入）。
  void attachLibraryNow(LibraryStore store) {
    _library = store;
    if (store.migrationWarning != null) _failures++;
    _loadLibrary();
  }

  /// 挂上 drift 本地库并跑一次性迁移；失败只记一条失败，不阻断启动。
  ///
  /// 迁移纪律见 `data/local/library_migration.dart`：先备份 3 份 SP 原始值，
  /// 每表幂等 flag，失败降级旧路径。
  Future<void> attachLibrary(LibraryStore store) async {
    _library = store;
    final warning = store.migrationWarning;
    if (warning != null) {
      _failures++;
    }
    _loadLibrary();
    _notify();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
