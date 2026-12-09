part of 'lan_controller.dart';

extension LanSyncReceive on LanController {
  Set<String> _receiveScope(Map<String, dynamic> body, LanConnection remote) {
    final sources = lanSources(body['sources']);
    if (sources.isEmpty || !_scope(remote).containsAll(sources)) {
      throw StateError('同步范围超出双方当前站源权限');
    }
    return sources;
  }

  Future<Map<String, dynamic>> _receiveSync(
    String path,
    Map<String, dynamic> body,
    LanConnection remote,
  ) async {
    final document = store.lanDocument;
    if (path == 'sync/summary') {
      final sources = _receiveScope(body, remote);
      final base = document.hashFor(sources);
      if (body['base'] != null && body['base'] != base)
        throw StateError('对方记录刚刚变化，请重新同步');
      final offset = body['offset'];
      final records =
          document.records.values
              .where((record) => sources.contains(record.drama.source))
              .toList()
            ..sort((a, b) => a.id.compareTo(b.id));
      if (offset is! int || offset < 0 || offset > records.length)
        throw const FormatException('同步分页无效');
      final end = min(offset + 128, records.length);
      return {
        'base': base,
        'items': {
          for (final record in records.sublist(offset, end))
            record.id: record.hash,
        },
        'next': end < records.length ? end : null,
        'skipped': document.records.length - records.length,
      };
    }
    if (path == 'sync/records') {
      final sources = _receiveScope(body, remote);
      if (document.hashFor(sources) != body['base'])
        throw StateError('对方记录刚刚变化，请重新同步');
      final ids = body['ids'];
      if (ids is! List ||
          ids.isEmpty ||
          ids.length > 16 ||
          ids.toSet().length != ids.length) {
        throw const FormatException('同步分批范围无效');
      }
      final records = <Map<String, dynamic>>[];
      var bytes = 0;
      for (final id in ids) {
        final record = document.records[id];
        if (record == null || !sources.contains(record.drama.source))
          throw StateError('分集记录已变化，请重新同步');
        final row = record.toJson();
        final size = utf8.encode(jsonEncode(row)).length + 1;
        if (size > 512 * 1024) throw StateError('单条同步记录过大，请先处理记录冲突');
        if (records.isNotEmpty && bytes + size > 640 * 1024) break;
        records.add(row);
        bytes += size;
      }
      return {'records': records};
    }
    final operation = lanText(body['operation'], 32);
    if (!RegExp(r'^[a-f0-9]{32}$').hasMatch(operation))
      throw const FormatException('同步操作标识无效');
    final receipt = store.lanReceipt(operation);
    if (path == 'sync/receipt') return {'receipt': receipt};
    if (path == 'sync/cancel') {
      if (_incomingSync?.operation == operation) {
        _incomingSync = null;
        syncMessage = '同步已取消，已保存的记录保留';
        _notify();
      }
      return {'receipt': receipt};
    }
    if (receipt != null) return {'receipt': receipt};
    if (path == 'sync/begin') {
      if (_syncing || _manual) throw StateError('对方正在操作同步，请稍后重试');
      if (_incomingSync != null && _incomingSync!.operation != operation)
        throw StateError('对方正在接收其他同步批次');
      final sources = _receiveScope(body, remote);
      final count = body['count'];
      final base = lanText(body['base'], 64);
      final finalHash = lanText(body['finalHash'], 64);
      if (count is! int ||
          count < 1 ||
          count > LanDocument.limit ||
          document.hashFor(sources) != base) {
        throw StateError('对方记录已变化或批次数量无效，请重新同步');
      }
      if (body['automatic'] == true && !autoSync) throw StateError('对方已暂停自动同步');
      _incomingSync ??= _LanIncomingSync(
        operation: operation,
        base: base,
        finalHash: finalHash,
        sources: sources,
        remote: remote,
        count: count,
        automatic: body['automatic'] == true,
      );
      syncMessage = '正在接收差异记录';
      _notify();
      return {'ready': true};
    }
    final pending = _incomingSync;
    if (pending == null ||
        pending.operation != operation ||
        pending.remote != remote) {
      throw StateError('接收批次已失效，请重新同步');
    }
    pending.updated = DateTime.now();
    if (pending.automatic && !autoSync) {
      _incomingSync = null;
      throw StateError('自动同步已暂停');
    }
    if (path == 'sync/chunk') {
      final rows = body['records'];
      final offset = body['offset'];
      if (rows is! List ||
          rows.isEmpty ||
          rows.length > 16 ||
          offset is! int ||
          offset < 0 ||
          offset > pending.records.length) {
        throw const FormatException('同步分批顺序无效');
      }
      final records = rows.map(LanRecord.fromJson).toList();
      if (offset < pending.records.length) {
        if (records.any(
          (record) => pending.records[record.id]?.hash != record.hash,
        )) {
          throw const FormatException('重复同步的内容不一致');
        }
        return {'received': pending.records.length};
      }
      for (final record in records) {
        if (!pending.sources.contains(record.drama.source) ||
            pending.records.containsKey(record.id)) {
          throw const FormatException('同步记录重复或超出范围');
        }
        pending.records[record.id] = record;
      }
      pending.bytes += utf8.encode(jsonEncode(rows)).length;
      if (pending.bytes > 12 * 1024 * 1024 ||
          pending.records.length > pending.count) {
        _incomingSync = null;
        throw StateError('接收记录超过保存上限，原记录已保留');
      }
      syncMessage =
          '正在接收 ' +
          pending.records.length.toString() +
          ' / ' +
          pending.count.toString();
      _notify();
      return {'received': pending.records.length};
    }
    if (path == 'sync/commit') {
      if (pending.records.length != pending.count ||
          document.hashFor(pending.sources) != pending.base ||
          !_scope(remote).containsAll(pending.sources)) {
        _incomingSync = null;
        throw StateError('本机记录已变化或批次不完整，原记录已保留');
      }
      final next = document.copy();
      for (final record in pending.records.values) {
        final old = document.records[record.id];
        if (old != null) {
          for (final field in old.fields.entries) {
            final incoming = record.fields[field.key]!;
            if (lanJSON(field.value.merge(incoming).toJson()) !=
                lanJSON(incoming.toJson())) {
              throw StateError('同步版本未包含本机的最新修改，请重新合并');
            }
          }
        }
        next.records[record.id] = record;
      }
      if (next.hashFor(pending.sources) != pending.finalHash)
        throw StateError('同步结果与预览版本不一致');
      final count = LanChangeCount.between(document.records, next.records);
      pending.committing = true;
      await store.applyLanRecords(
        operation: operation,
        base: pending.base,
        sources: pending.sources,
        records: pending.records.values,
        epoch: _sessionEpoch,
        isCurrent: () =>
            identical(_incomingSync, pending) &&
            connection == remote &&
            (!pending.automatic || autoSync),
      );
      if (connection != remote || store.profileEpoch != _sessionEpoch)
        throw StateError('记录已保存，连接状态已变更');
      if (identical(_incomingSync, pending)) _incomingSync = null;
      lastSync = DateTime.now();
      lastLocalCount = count;
      syncMessage = '本机已保存，等待双方同步完成';
      _notify();
      return {'receipt': store.lanReceipt(operation)};
    }
    throw StateError('不支持此同步操作');
  }
}
