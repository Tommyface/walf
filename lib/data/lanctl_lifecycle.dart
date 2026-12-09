part of 'lan_controller.dart';

extension LanctlLifecycle on LanController {
  void _storeChanged() {
    if (_disposed) return;
    try {
      final configuration = lanJSON([
        store.profileEpoch,
        store.locked,
        enabled,
        store.locked ? '' : deviceName,
        store.sources.map((source) => source.id).toList(),
        _foreground,
      ]);
      if (configuration != _configuration) {
        final expired = _generation;
        if (expired.isNotEmpty) {
          unawaited(
            repository
                .lan('stop', {'generation': expired})
                .catchError((Object _) => <String, dynamic>{}),
          );
        }
        _configuration = configuration;
        _run++;
        _syncTicket++;
        _lifecycle = _lifecycle
            .catchError((Object _) {})
            .then((_) => _reconcile());
        unawaited(
          _lifecycle.catchError((Object failure) {
            error = failure.toString();
            _notify();
          }),
        );
        _notify();
        return;
      }
      if (_revision != store.lanRevision) {
        _revision = store.lanRevision;
        if (_urgentRevision != store.lanUrgentRevision) {
          _urgentRevision = store.lanUrgentRevision;
          _urgent?.cancel();
          _urgent = Timer(const Duration(milliseconds: 700), () => flush());
        }
      }
    } catch (failure) {
      error = failure.toString();
      _notify();
    }
  }

  Future<void> _stop() async {
    _pushSequence++;
    _pushing = false;
    _pairing = null;
    if (store.locked || store.profileEpoch != _sessionEpoch) {
      lastSync = null;
      lastLocalCount = null;
      lastRemoteCount = null;
      skipped = 0;
      syncMessage = '尚未同步';
      pushMessage = '';
      playbackHost = null;
    }
    final oldGeneration = _generation;
    _generation = '';
    connection = null;
    local = null;
    _connecting = false;
    _selected = '';
    _incomingSync = null;
    _manual = false;
    _syncTicket++;
    _peers = [];
    _manualPeers.clear();
    _gather?.cancel();
    _urgent?.cancel();
    if (oldGeneration.isNotEmpty) {
      await repository
          .lan('stop', {'generation': oldGeneration})
          .catchError((Object _) => <String, dynamic>{});
    }
    await _cancelIncomingPlayback();
    final discovery = _discovery;
    _discovery = null;
    final registration = _registration;
    _registration = null;
    if (discovery != null) {
      discovery.removeListener(_discovered);
      await nsd.stopDiscovery(discovery).catchError((Object _) {});
    }
    if (registration != null)
      await nsd.unregister(registration).catchError((Object _) {});
    _notify();
  }

  Future<void> _reconcile() async {
    final run = _run;
    await _stop();
    if (_disposed || run != _run || !_foreground || !enabled) return;
    await store.ensureLanRecords();
    if (_disposed || run != _run) return;
    _sessionEpoch = store.profileEpoch;
    final info = await repository.lan('start', {'config': _config()});
    if (_disposed || run != _run) {
      await repository.lan('stop', {'generation': info['generation']});
      return;
    }
    _generation = lanText(info['generation'], 32);
    local = LanPeer.fromJson(info);
    _scanStarted = DateTime.now();
    error = null;
    discoveryMessage = '';
    unawaited(_poll(run, _generation));
    try {
      final registration = await nsd.register(
        nsd.Service(
          name: 'Zgj-' + local!.id.substring(0, 12),
          type: serviceType,
          port: local!.port,
          txt: {
            for (final entry in {
              'id': local!.id,
              'name': deviceName,
              'pin': local!.pin,
              'kind': kind,
              'v': '1',
              'caps': 'sync,play',
            }.entries)
              entry.key: Uint8List.fromList(utf8.encode(entry.value)),
          },
        ),
      );
      if (_disposed || run != _run) {
        await nsd.unregister(registration);
        return;
      }
      _registration = registration;
    } catch (_) {
      discoveryMessage = '自动发现暂不可用，可用下方本机地址手动连接';
    }
    if (_disposed || run != _run) return;
    await rescan();
    _notify();
  }
}
