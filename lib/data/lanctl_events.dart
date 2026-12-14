part of 'lan_controller.dart';

extension LanctlEvents on LanController {
  Future<void> _poll(int run, String generation) async {
    while (!_disposed && run == _run && _generation == generation) {
      try {
        final data = await repository.lan('poll', {'generation': generation});
        if (run != _run || _disposed) return;
        if (data['event'] != null) {
          unawaited(_event(lanMap(data['event']), run, generation));
        }
      } catch (failure) {
        if (_disposed || run != _run) return;
        error = failure.toString();
        _notify();
        await Future<void>.delayed(const Duration(seconds: 1));
      }
    }
  }

  Future<void> _event(
    Map<String, dynamic> event,
    int run,
    String generation,
  ) async {
    Object? result;
    String failure = '';
    try {
      if (run != _run ||
          store.locked ||
          store.profileEpoch != _sessionEpoch ||
          !_foreground) {
        throw StateError('接收已关闭或当前用户已变更');
      }
      final path = event['path'];
      if (path == 'pair') {
        result = await _pair(event);
      } else {
        final remote = connection;
        if (remote == null ||
            remote.peer.id != event['peerId'] ||
            remote.peer.pin != event['pin']) {
          throw StateError('请先连接此设备');
        }
        final body = lanMap(event['payload']);
        if (path == 'status') {
          if (body['flush'] == true) _queueAutomatic();
          final scope = _scope(remote);
          final hash = store.lanDocument.hashFor(scope);
          if (body['synced'] is String && body['hash'] == hash && !syncing) {
            lastSync = DateTime.now();
            final conflicts = conflictCount;
            syncMessage = conflicts == 0
                ? '双方记录已同步'
                : '记录已同步 · $conflicts 项冲突待处理';
            _notify();
          }
          result = {
            ..._peerConfig(),
            'manual': _manual,
            'syncing': syncing,
            'playing': playbackHost?.title ?? '',
            'hash': hash,
          };
        } else if (path is String && path.startsWith('sync/')) {
          final completer = Completer<Object?>();
          _inboundWrites = _inboundWrites.catchError((Object _) {}).then((
            _,
          ) async {
            try {
              if (run != _run || connection != remote)
                throw StateError('设备连接已变更');
              completer.complete(await _receiveSync(path, body, remote));
            } catch (error, stack) {
              completer.completeError(error, stack);
            }
          });
          result = await completer.future;
        } else if (path is String && path.startsWith('play/')) {
          result = await _receivePlayback(path, body, remote);
        } else {
          throw StateError('不支持此设备操作');
        }
      }
    } catch (error) {
      failure = error.toString();
    }
    await repository
        .lan('respond', {
          'generation': generation,
          'eventId': event['id'],
          'payload': result ?? {},
          'error': failure,
        })
        .catchError((Object _) => <String, dynamic>{});
  }

  Future<Map<String, dynamic>> _request(
    String path,
    Map<String, dynamic> payload, {
    String owner = '',
  }) async {
    final remote = connection;
    if (remote == null || !receiving) throw StateError('请先连接设备');
    final run = _run;
    final request = lanID();
    final requests = owner == 'sync'
        ? _syncRequests
        : owner == 'play'
        ? _playRequests
        : null;
    requests?.add(request);
    try {
      final result = await _native('request', {
        'deviceId': remote.peer.id,
        'pin': remote.peer.pin,
        'address': remote.address,
        'token': remote.token,
        'path': path,
        'payload': payload,
        'requestId': request,
      });
      if (_disposed ||
          run != _run ||
          connection != remote ||
          store.profileEpoch != _sessionEpoch) {
        throw StateError('设备或用户已变更，请重新操作');
      }
      return result;
    } finally {
      requests?.remove(request);
    }
  }

  void flush() {
    if (_disposed || !receiving || connection == null || !autoSync) return;
    if (_leader) {
      _queueAutomatic();
    } else {
      unawaited(
        _request('status', {
          'flush': true,
        }).catchError((Object _) => <String, dynamic>{}),
      );
    }
  }

  void _queueAutomatic() {
    if (!_leader ||
        !autoSync ||
        connection?.autoSync != true ||
        _manual ||
        syncing ||
        _disposed)
      return;
    _lastAutomatic = DateTime.now();
    final run = _run;
    unawaited(
      synchronize(automatic: true).catchError((Object failure) {
        if (run != _run || _disposed) return;
        syncMessage = '等待重试 · ' + failure.toString();
        _notify();
      }),
    );
  }

  Future<void> _tick() async {
    if (_disposed || !receiving) return;
    if (_incomingSync != null &&
        DateTime.now().difference(_incomingSync!.updated) >
            const Duration(minutes: 2)) {
      _incomingSync = null;
      syncMessage = '上次同步未提交，原记录已保留';
      _notify();
    }
    await _expireIncomingPlayback();
    if (connection == null) {
      await _autoConnect();
      return;
    }
    if (_pinging) return;
    _pinging = true;
    final remote = connection;
    try {
      final data = await _request('status', {});
      if (data['account'] != remote!.account)
        throw StateError('对方已切换用户，请重新选择设备');
      remote.autoSync = data['autoSync'] == true;
      if (data['manual'] != true &&
          DateTime.now().difference(_lastAutomatic) >=
              const Duration(seconds: 10)) {
        if (data['hash'] != store.lanDocument.hashFor(_scope(remote))) {
          _queueAutomatic();
        } else if (autoSync && remote.autoSync && !_manual && !syncing) {
          _lastAutomatic = DateTime.now();
          final conflicts = conflictCount;
          syncMessage = conflicts == 0
              ? '双方记录已同步'
              : '记录已同步 · $conflicts 项冲突待处理';
          lastSync ??= DateTime.now();
          _notify();
        }
      }
    } catch (failure) {
      if (connection == remote) {
        connection = null;
        _syncTicket++;
        error = failure.toString();
        syncMessage = '连接中断，重连后补齐';
        _retryAt = DateTime.now().add(const Duration(seconds: 5));
        _notify();
      }
    } finally {
      _pinging = false;
    }
  }
}
