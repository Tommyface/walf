import 'dart:convert';
import 'dart:math';
import 'package:crypto/crypto.dart';
import './follow_state.dart';
import '../domain/models.dart';
import './lanmodel_1.dart';

class LanRecord {
  LanRecord({
    required this.drama,
    required this.member,
    required this.status,
    required this.progress,
    this.known = 0,
    this.read,
  });
  final Drama drama;
  final LanCell member;
  final LanCell status;
  final LanCell progress;
  final int known;
  final int? read;
  String get id => drama.id;
  bool get followed => member.values.every((value) => value.value == true);
  int get conflicts =>
      [member, status, progress].where((cell) => cell.conflict).length;
  late final String hash = lanHash(toJson());
  Map<String, LanCell> get fields => {
    'member': member,
    'status': status,
    'progress': progress,
  };

  FollowState get following {
    final value = lanMap(status.value);
    return FollowState(
      status: FollowStatus.values.firstWhere(
        (status) => status.name == value['status'],
      ),
      manuallyWatched: value['manual'] == true,
      knownEpisodes: known,
      readEpisodes: read,
    );
  }

  WatchEntry? get watch => progress.value == null
      ? null
      : WatchEntry.fromJson({
          ...lanMap(progress.value),
          'drama': drama.toJson(),
        });

  factory LanRecord.fromJson(Object? value) {
    if (utf8.encode(jsonEncode(value)).length > 512 * 1024) {
      throw const FormatException('单条同步记录超过保存上限');
    }
    final row = lanMap(value);
    final drama = lanDrama(row['drama']);
    final member = LanCell.fromJson(row['member']);
    final status = LanCell.fromJson(row['status']);
    final progress = LanCell.fromJson(row['progress']);
    _validateCell('member', member);
    _validateCell('status', status);
    _validateCell('progress', progress);
    final known = row['known'];
    final read = row['read'];
    if (known is! int ||
        known < 0 ||
        known > 1000000 ||
        read != null && (read is! int || read < 0 || read > known)) {
      throw const FormatException('新集已读基准无效');
    }
    return LanRecord(
      drama: drama,
      member: member,
      status: status,
      progress: progress,
      known: known,
      read: read as int?,
    );
  }

  LanRecord withField(String field, LanCell cell) => LanRecord(
    drama: drama,
    member: field == 'member' ? cell : member,
    status: field == 'status' ? cell : status,
    progress: field == 'progress' ? cell : progress,
    known: known,
    read: read,
  );

  LanRecord merge(LanRecord other) {
    if (id != other.id) throw const FormatException('不能合并不同剧目');
    final a = lanJSON(drama.toJson()), b = lanJSON(other.drama.toJson());
    final metadata = a.compareTo(b) <= 0
        ? drama.merge(other.drama)
        : other.drama.merge(drama);
    return LanRecord(
      drama: lanCompactDrama(metadata),
      member: member.merge(other.member),
      status: status.merge(other.status),
      progress: progress.merge(other.progress),
      known: max(known, other.known),
      read: read == null && other.read == null
          ? null
          : max(read ?? 0, other.read ?? 0),
    );
  }

  Map<String, dynamic> toJson() => {
    'drama': drama.toJson(),
    'member': member.toJson(),
    'status': status.toJson(),
    'progress': progress.toJson(),
    'known': known,
    'read': read,
  };
}

class LanDocument {
  LanDocument({
    required this.replica,
    this.counter = 0,
    Map<String, LanRecord> records = const {},
  }) : records = Map.of(records);
  final String replica;
  int counter;
  final Map<String, LanRecord> records;
  static const limit = 25000;
  int get conflicts =>
      records.values.fold(0, (count, record) => count + record.conflicts);

  factory LanDocument.empty() => LanDocument(replica: lanID());
  factory LanDocument.fromJson(Object? value) {
    final row = lanMap(value);
    final replica = lanText(row['replica'], 32);
    final counter = row['counter'];
    final rows = row['records'];
    if (row['schema'] != 1 ||
        !RegExp(r'^[a-f0-9]{32}$').hasMatch(replica) ||
        counter is! int ||
        counter < 0 ||
        counter >= 9007199254740000 ||
        rows is! List ||
        rows.length > limit) {
      throw const FormatException('局域网同步记录损坏，原记录已保留');
    }
    final document = LanDocument(replica: replica, counter: counter);
    for (final raw in rows) {
      final record = LanRecord.fromJson(raw);
      if (document.records.containsKey(record.id)) {
        throw const FormatException('同步记录重复');
      }
      document.records[record.id] = record;
      for (final cell in record.fields.values) {
        document.counter = max(
          document.counter,
          cell.version.values[replica] ?? 0,
        );
      }
    }
    return document;
  }

  LanDocument copy() =>
      LanDocument(replica: replica, counter: counter, records: records);
  LanCell cell(Object? value) => LanCell([
    LanValue(LanVersion({replica: ++counter}), value),
  ]);
  LanCell edit(LanCell current, Object? value) {
    counter = max(counter, current.version.values[replica] ?? 0) + 1;
    return current.edit(replica, counter, value);
  }

  void reconcile({
    required Map<String, Drama> previous,
    required Map<String, Drama> favorites,
    required Map<String, FollowState> states,
    required Map<String, WatchEntry> history,
    required Map<String, WatchEntry> oldHistory,
    Set<String> clearProgress = const {},
  }) {
    for (final id in {...records.keys, ...favorites.keys}) {
      final old = records[id];
      final drama = favorites[id];
      if (old == null && drama != null) {
        final state = states[id] ?? FollowState.initial(drama, history[id]);
        records[id] = LanRecord(
          drama: lanCompactDrama(drama),
          member: cell(true),
          status: cell({
            'status': state.status.name,
            'manual': state.manuallyWatched,
          }),
          progress: cell(lanProgress(history[id])),
          known: state.knownEpisodes,
          read: state.readEpisodes,
        );
        continue;
      }
      if (old == null) continue;
      if (drama == null) {
        if (previous.containsKey(id)) {
          records[id] = old
              .withField('member', edit(old.member, false))
              .withField('progress', edit(old.progress, null));
        } else if (clearProgress.contains(id)) {
          records[id] = old.withField('progress', edit(old.progress, null));
        }
        continue;
      }
      final state = states[id] ?? old.following;
      var next = LanRecord(
        drama: lanCompactDrama(drama),
        member: !previous.containsKey(id) ? edit(old.member, true) : old.member,
        status: old.status,
        progress: old.progress,
        known: max(old.known, state.knownEpisodes),
        read: state.readEpisodes == null && old.read == null
            ? null
            : max(old.read ?? 0, state.readEpisodes ?? 0),
      );
      final status = {
        'status': state.status.name,
        'manual': state.manuallyWatched,
      };
      if (lanJSON(status) != lanJSON(old.status.value)) {
        next = next.withField('status', edit(old.status, status));
      }
      if (clearProgress.contains(id)) {
        next = next.withField('progress', edit(old.progress, null));
      } else if (history[id] != null &&
          (!previous.containsKey(id) ||
              lanJSON(lanProgress(history[id])) !=
                  lanJSON(lanProgress(oldHistory[id])))) {
        next = next.withField(
          'progress',
          edit(old.progress, lanProgress(history[id])),
        );
      }
      records[id] = next;
    }
    if (records.length > limit) throw StateError('同步记录已达保存上限，请先整理设备记录');
  }

  String hashFor(Set<String> sources) {
    final entries =
        records.values
            .where((record) => sources.contains(record.drama.source))
            .toList()
          ..sort((a, b) => a.id.compareTo(b.id));
    return lanHash([
      for (final entry in entries) [entry.id, entry.hash],
    ]);
  }

  Map<String, dynamic> toJson() => {
    'schema': 1,
    'replica': replica,
    'counter': counter,
    'records': records.values.map((record) => record.toJson()).toList(),
  };
}

enum LanSyncMode {
  merge('双向合并'),
  push('覆盖对方'),
  pull('覆盖本机');

  const LanSyncMode(this.label);
  final String label;
}

class LanChangeCount {
  const LanChangeCount({
    this.added = 0,
    this.updated = 0,
    this.removed = 0,
    this.conflicts = 0,
  });
  final int added, updated, removed, conflicts;
  factory LanChangeCount.between(
    Map<String, LanRecord> old,
    Map<String, LanRecord> next,
  ) {
    var added = 0, updated = 0, removed = 0, conflicts = 0;
    for (final record in next.values) {
      final previous = old[record.id];
      if (record.followed && previous?.followed != true) {
        added++;
      } else if (!record.followed && previous?.followed == true) {
        removed++;
      } else if (record.followed && previous?.hash != record.hash) {
        updated++;
      }
      conflicts += record.conflicts;
    }
    return LanChangeCount(
      added: added,
      updated: updated,
      removed: removed,
      conflicts: conflicts,
    );
  }
  String get label => '新增 $added · 更新 $updated · 移除 $removed · 冲突 $conflicts';
}
