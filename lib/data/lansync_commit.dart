part of 'lan_controller.dart';

extension LanSyncCommit on LanController {
  Future<LanPreview> _planSync(LanSyncMode mode, int ticket) async {
    final remote = connection;
    if (remote == null) throw StateError('请先连接设备');
    final sources = _scope(remote);
    if (sources.isEmpty) throw StateError('两端当前用户没有共同可用的站源');
    _checkSync(ticket, remote);
    final localDocument = store.lanDocument;
    final localBase = localDocument.hashFor(sources);
    final localRecords = {
      for (final entry in localDocument.records.entries)
        if (sources.contains(entry.value.drama.source)) entry.key: entry.value,
    };
    final hashes = <String, String>{};
    var offset = 0;
    var remoteBase = '';
    var remoteSkipped = 0;
    syncMessage = '正在比较双方记录';
    _notify();
    while (true) {
      _checkSync(ticket, remote);
      final summary = await _request('sync/summary', {
        'sources': sources.toList(),
        'offset': offset,
        if (remoteBase.isNotEmpty) 'base': remoteBase,
      }, owner: 'sync');
      _checkSync(ticket, remote);
      final base = lanText(summary['base'], 64);
      if (remoteBase.isNotEmpty && remoteBase != base) {
        throw StateError('对方记录已更新，请重新同步');
      }
      remoteBase = base;
      final items = lanMap(summary['items']);
      if (items.length > 128 ||
          hashes.length + items.length > LanDocument.limit) {
        throw const FormatException('对方记录超过同步上限');
      }
      for (final entry in items.entries) {
        if (hashes.containsKey(entry.key))
          throw const FormatException('对方版本摘要重复');
        hashes[lanText(entry.key, 512)] = lanText(entry.value, 64);
      }
      remoteSkipped = intValue(summary['skipped']).clamp(0, LanDocument.limit);
      final next = summary['next'];
      if (next == null) break;
      if (next is! int || next != offset + items.length || next <= offset) {
        throw const FormatException('对方分页摘要无效');
      }
      offset = next;
    }
    final remoteRecords = <String, LanRecord>{};
    final fetch = <String>[];
    for (final entry in hashes.entries) {
      final local = localRecords[entry.key];
      if (local?.hash == entry.value) {
        remoteRecords[entry.key] = local!;
      } else {
        fetch.add(entry.key);
      }
    }
    for (var start = 0; start < fetch.length;) {
      _checkSync(ticket, remote);
      final keys = fetch.sublist(start, min(start + 16, fetch.length));
      final response = await _request('sync/records', {
        'base': remoteBase,
        'sources': sources.toList(),
        'ids': keys,
      }, owner: 'sync');
      _checkSync(ticket, remote);
      final rows = response['records'];
      if (rows is! List || rows.isEmpty || rows.length > keys.length)
        throw const FormatException('对方差异记录不完整');
      final returnedKeys = keys.take(rows.length).toSet();
      for (final row in rows) {
        final record = LanRecord.fromJson(row);
        if (!returnedKeys.contains(record.id) ||
            record.hash != hashes[record.id] ||
            remoteRecords.containsKey(record.id) ||
            !sources.contains(record.drama.source)) {
          throw const FormatException('对方记录与版本摘要不一致');
        }
        remoteRecords[record.id] = record;
      }
      start += rows.length;
    }
    final result = <String, LanRecord>{};
    final writer = localDocument.copy();
    for (final id in {...localRecords.keys, ...remoteRecords.keys}) {
      final a = localRecords[id], b = remoteRecords[id];
      var record = a == null
          ? b!
          : b == null
          ? a
          : a.merge(b);
      if (mode != LanSyncMode.merge) {
        final authority = mode == LanSyncMode.push ? a : b;
        final followed = authority?.followed == true;
        record = LanRecord(
          drama: authority?.drama ?? record.drama,
          member: writer.edit(record.member, followed),
          status: writer.edit(
            record.status,
            authority?.status.value ?? record.status.value,
          ),
          progress: writer.edit(
            record.progress,
            followed ? authority?.progress.value : null,
          ),
          known: max(record.known, authority?.known ?? 0),
          read: record.read == null && authority?.read == null
              ? null
              : max(record.read ?? 0, authority?.read ?? 0),
        );
      }
      result[id] = record;
    }
    if (result.length > LanDocument.limit ||
        result.values.where((record) => record.followed).length > 20000) {
      throw StateError('合并后的追剧记录超过保存上限，请先整理追剧');
    }
    _checkSync(ticket, remote);
    if (store.lanDocument.hashFor(sources) != localBase) {
      throw StateError('本机记录刚刚更新，请重新同步或预览');
    }
    return LanPreview(
      operation: lanID(),
      mode: mode,
      connection: remote,
      epoch: store.profileEpoch,
      sources: sources,
      localBase: localBase,
      remoteBase: remoteBase,
      result: result,
      localChanges: result.values
          .where((record) => localRecords[record.id]?.hash != record.hash)
          .toList(),
      remoteChanges: result.values
          .where((record) => hashes[record.id] != record.hash)
          .toList(),
      localCount: LanChangeCount.between(localRecords, result),
      remoteCount: LanChangeCount.between(remoteRecords, result),
      skipped:
          localDocument.records.length - localRecords.length + remoteSkipped,
    );
  }

  Future<void> _commitSync(
    LanPreview preview,
    int ticket, {
    required bool automatic,
  }) async {
    final remote = preview.connection;
    _checkSync(ticket, remote);
    if (preview.epoch != store.profileEpoch ||
        DateTime.now().difference(preview.created) >
            const Duration(minutes: 2) ||
        store.lanDocument.hashFor(preview.sources) != preview.localBase ||
        !_scope(remote).containsAll(preview.sources)) {
      throw StateError('预览已过期或记录已变化，请重新预览');
    }
    var remoteSaved = false;
    var remoteCommitRequested = false;
    var localSaved = false;
    var began = false;
    final operation = preview.operation;
    final finalHash = LanDocument(
      replica: store.lanDocument.replica,
      records: preview.result,
    ).hashFor(preview.sources);
    try {
      if (preview.remoteChanges.isNotEmpty) {
        syncMessage = '正在向对方发送差异';
        _notify();
        await _request('sync/begin', {
          'operation': operation,
          'base': preview.remoteBase,
          'finalHash': finalHash,
          'sources': preview.sources.toList(),
          'count': preview.remoteChanges.length,
          'automatic': automatic,
        }, owner: 'sync');
        began = true;
        var start = 0;
        for (final batch in _lanRecordBatches(preview.remoteChanges)) {
          _checkSync(ticket, remote);
          final end = start + batch.length;
          await _request('sync/chunk', {
            'operation': operation,
            'offset': start,
            'records': batch.map((record) => record.toJson()).toList(),
          }, owner: 'sync');
          syncMessage =
              '正在同步 ' +
              end.toString() +
              ' / ' +
              preview.remoteChanges.length.toString();
          _notify();
          start = end;
        }
        _checkSync(ticket, remote);
        if (store.lanDocument.hashFor(preview.sources) != preview.localBase) {
          throw StateError('本机记录已变化，本批未提交，请重新同步');
        }
        try {
          remoteCommitRequested = true;
          final saved = await _request('sync/commit', {
            'operation': operation,
          }, owner: 'sync');
          if (lanMap(saved['receipt'])['hash'] != finalHash)
            throw StateError('未能确认对方保存的版本');
          remoteSaved = true;
        } catch (_) {
          final saved = await _request('sync/receipt', {
            'operation': operation,
          }, owner: 'sync');
          if (saved['receipt'] == null ||
              lanMap(saved['receipt'])['hash'] != finalHash)
            rethrow;
          remoteSaved = true;
        }
      }
      _checkSync(ticket, remote);
      syncMessage = remoteSaved ? '对方已保存，正在保存本机' : '正在保存本机记录';
      _notify();
      if (preview.localChanges.isNotEmpty) {
        await store.applyLanRecords(
          operation: operation,
          base: preview.localBase,
          sources: preview.sources,
          records: preview.localChanges,
          epoch: preview.epoch,
          isCurrent: () =>
              ticket == _syncTicket &&
              connection == remote &&
              (!automatic || autoSync && remote.autoSync),
        );
      }
      localSaved = true;
      _checkSync(ticket, remote);
      lastSync = DateTime.now();
      lastLocalCount = preview.localCount;
      lastRemoteCount = preview.remoteCount;
      skipped = preview.skipped;
      final conflicts = preview.result.values.fold<int>(
        0,
        (count, record) => count + record.conflicts,
      );
      syncMessage = conflicts == 0 ? '双方记录已同步' : '记录已同步 · $conflicts 项冲突待处理';
      error = null;
      unawaited(
        _request('status', {
          'synced': operation,
          'hash': finalHash,
        }).catchError((Object _) => <String, dynamic>{}),
      );
    } catch (failure) {
      if (began && connection == remote) {
        await _request('sync/cancel', {
          'operation': operation,
        }).catchError((Object _) => <String, dynamic>{});
      }
      if (remoteSaved) {
        throw StateError(
          (localSaved ? '双方记录已保存，连接状态已变化。' : '对方已保存，本机尚未保存；再次合并可补齐。') +
              failure.toString(),
        );
      }
      if (remoteCommitRequested)
        throw StateError('尚未确认对方是否保存，重连后再次合并可补齐；本机原记录保留。' + failure.toString());
      rethrow;
    }
    _notify();
  }
}
