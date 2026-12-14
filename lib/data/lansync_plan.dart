part of 'lan_controller.dart';

extension LanSyncPlan on LanController {
  Future<void> beginManual() async {
    _manual = true;
    await cancelSync();
    _manual = true;
    _notify();
  }

  void endManual() {
    _manual = false;
    _notify();
    flush();
  }

  Future<void> cancelSync() async {
    _syncTicket++;
    if (_syncing) syncMessage = '正在取消，已经保存的记录会保留';
    _notify();
    final requests = _syncRequests.toList();
    for (final request in requests) {
      if (!receiving) break;
      await _native('cancel', {
        'requestId': request,
      }).catchError((Object _) => <String, dynamic>{});
    }
    if (_incomingSync != null) {
      final committing = _incomingSync!.committing;
      _incomingSync = null;
      syncMessage = committing
          ? '已取消后续同步，正在保存的记录可能已写入；再次合并可确认'
          : '已取消接收，未提交的记录已丢弃';
    }
    await _syncWork;
    _notify();
  }

  Future<T> _syncOperation<T>(Future<T> Function(int ticket) operation) async {
    if (_syncing || _incomingSync != null) throw StateError('正在同步，请稍候');
    _syncing = true;
    final ticket = ++_syncTicket;
    final run = _run;
    final epoch = store.profileEpoch;
    final completed = Completer<void>();
    _syncWork = completed.future;
    _notify();
    try {
      return await operation(ticket);
    } catch (failure) {
      if (run == _run && epoch == store.profileEpoch)
        syncMessage = failure.toString();
      rethrow;
    } finally {
      _syncing = false;
      _syncWork = null;
      completed.complete();
      _notify();
    }
  }

  Future<LanPreview> preview(LanSyncMode mode) =>
      _syncOperation((ticket) => _planSync(mode, ticket));

  Future<void> synchronize({bool automatic = false}) async {
    if (automatic &&
        (_manual || !autoSync || connection?.autoSync != true || syncing))
      return;
    await _syncOperation((ticket) async {
      final preview = await _planSync(LanSyncMode.merge, ticket);
      await _commitSync(preview, ticket, automatic: automatic);
    });
  }

  Future<void> applyPreview(LanPreview preview) => _syncOperation(
    (ticket) => _commitSync(preview, ticket, automatic: false),
  );
}
