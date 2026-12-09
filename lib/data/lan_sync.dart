part of 'lan_controller.dart';

Iterable<List<LanRecord>> _lanRecordBatches(Iterable<LanRecord> records) sync* {
  var batch = <LanRecord>[];
  var bytes = 0;
  for (final record in records) {
    final size = utf8.encode(jsonEncode(record.toJson())).length + 1;
    if (size > 512 * 1024) throw StateError('单条同步记录过大，请先处理记录冲突');
    if (batch.isNotEmpty && (batch.length == 16 || bytes + size > 640 * 1024)) {
      yield batch;
      batch = [];
      bytes = 0;
    }
    batch.add(record);
    bytes += size;
  }
  if (batch.isNotEmpty) yield batch;
}

class _LanIncomingSync {
  _LanIncomingSync({
    required this.operation,
    required this.base,
    required this.finalHash,
    required this.sources,
    required this.remote,
    required this.count,
    required this.automatic,
  });
  final String operation, base, finalHash;
  final Set<String> sources;
  final LanConnection remote;
  final int count;
  final bool automatic;
  final Map<String, LanRecord> records = {};
  DateTime updated = DateTime.now();
  int bytes = 0;
  bool committing = false;
}

extension LanSynchronization on LanController {
  Set<String> _scope(LanConnection remote) => remote.sources.intersection(
    store.sources.map((source) => source.id).toSet(),
  );

  void _checkSync(int ticket, LanConnection remote) {
    if (_disposed ||
        ticket != _syncTicket ||
        connection != remote ||
        !_foreground ||
        store.locked ||
        store.profileEpoch != _sessionEpoch) {
      throw StateError('同步已取消，已经保存的记录会保留');
    }
  }
}
