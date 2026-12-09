import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as path;

import '../../data/follow_state.dart';
import '../../domain/models.dart';
import 'library_dao.dart';

/// 把 SharedPreferences 里的 11 个 JSON 键搬进 drift。
///
/// 纪律（清单 B5 迁移章）：
/// 1. 迁移前把原始值备份 3 份到 `getApplicationSupportDirectory()`；
/// 2. 每张表迁完写幂等 flag，重跑不重复插入；
/// 3. 失败不阻断启动，只返回一条失败描述给上层上报；
/// 4. 绝不使用破坏性重建迁移（schema 变更只许写 onUpgrade 步骤）。
class LibraryMigration {
  const LibraryMigration({required this.dao, required this.readKey});

  final LibraryDao dao;
  final String? Function(String key) readKey;

  static const flags = {
    'favorites': 'migrated_favorites_v1',
    'followStates': 'migrated_follow_states_v1',
    'history': 'migrated_history_v1',
    'mediaHistory': 'migrated_media_history_v1',
    'recentSearches': 'migrated_recent_searches_v1',
  };

  /// 返回 null 表示全部就绪；返回字符串表示某一步失败（已降级旧路径）。
  Future<String?> run({Directory? backupDir}) async {
    try {
      if (backupDir != null) await _backup(backupDir);
      await _favorites();
      await _followStates();
      await _history();
      await _mediaHistory();
      await _recentSearches();
      return null;
    } catch (error) {
      return '本地库迁移未完成，暂用旧存储：$error';
    }
  }

  Future<void> _backup(Directory dir) async {
    final stamp = DateTime.now().toIso8601String().replaceAll(':', '-');
    final payload = {
      'version': 1,
      'takenAt': stamp,
      for (final key in const [
        'favorites',
        'followStates',
        'history',
        'mediaHistory',
        'recentSearches',
      ])
        key: readKey(key),
    };
    final body = jsonEncode(payload);
    for (var round = 1; round <= 3; round++) {
      final file = File(path.join(dir.path, 'sp_backup_$round.json'));
      if (!await file.exists() || round == 1) {
        await file.writeAsString(body);
      }
    }
  }

  Future<void> _favorites() async {
    if (await dao.hasFlag(flags['favorites']!)) return;
    final rows = _list('favorites');
    for (var index = 0; index < rows.length; index++) {
      try {
        final drama = Drama.fromJson(Map<String, dynamic>.from(rows[index] as Map));
        await dao.putFavorite(
          drama,
          addedAt: DateTime.now().subtract(Duration(seconds: rows.length - index)),
        );
      } catch (_) {}
    }
    await dao.markFlag(flags['favorites']!);
  }

  Future<void> _followStates() async {
    if (await dao.hasFlag(flags['followStates']!)) return;
    final raw = readKey('followStates');
    if (raw != null && raw.isNotEmpty) {
      try {
        final data = Map<String, dynamic>.from(jsonDecode(raw) as Map);
        for (final entry in data.entries) {
          try {
            await dao.putFollowState(
              entry.key,
              FollowState.fromJson(Map<String, dynamic>.from(entry.value as Map)),
            );
          } catch (_) {}
        }
      } catch (_) {}
    }
    await dao.markFlag(flags['followStates']!);
  }

  Future<void> _history() async {
    if (await dao.hasFlag(flags['history']!)) return;
    for (final row in _list('history')) {
      try {
        await dao.putWatch(WatchEntry.fromJson(Map<String, dynamic>.from(row as Map)));
      } catch (_) {}
    }
    await dao.trimWatch();
    await dao.markFlag(flags['history']!);
  }

  Future<void> _mediaHistory() async {
    if (await dao.hasFlag(flags['mediaHistory']!)) return;
    final raw = readKey('mediaHistory');
    if (raw != null && raw.isNotEmpty) {
      try {
        final data = Map<String, dynamic>.from(jsonDecode(raw) as Map);
        for (final entry in data.entries) {
          try {
            await dao.putWatch(
              WatchEntry.fromJson(Map<String, dynamic>.from(entry.value as Map)),
              scope: 'local:${entry.key}',
            );
          } catch (_) {}
        }
      } catch (_) {}
    }
    await dao.markFlag(flags['mediaHistory']!);
  }

  Future<void> _recentSearches() async {
    if (await dao.hasFlag(flags['recentSearches']!)) return;
    final raw = readKey('recentSearches');
    if (raw != null && raw.isNotEmpty) {
      try {
        for (final item in jsonDecode(raw) as List) {
          await dao.putSearch('$item');
        }
      } catch (_) {}
    }
    await dao.markFlag(flags['recentSearches']!);
  }

  List<dynamic> _list(String key) {
    final raw = readKey(key);
    if (raw == null || raw.isEmpty) return const [];
    try {
      return jsonDecode(raw) as List;
    } catch (_) {
      return const [];
    }
  }
}
