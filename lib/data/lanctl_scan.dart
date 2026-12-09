part of 'lan_controller.dart';

extension LanctlScan on LanController {
  Future<void> rescan() async {
    if (!receiving) return;
    final run = _run;
    final previous = _discovery;
    _discovery = null;
    if (previous != null) {
      previous.removeListener(_discovered);
      await nsd.stopDiscovery(previous).catchError((Object _) {});
    }
    _scanStarted = DateTime.now();
    _retryAt = DateTime(2000);
    try {
      final discovery = await nsd.startDiscovery(
        serviceType,
        ipLookupType: nsd.IpLookupType.any,
      );
      if (_disposed || run != _run) {
        await nsd.stopDiscovery(discovery);
        return;
      }
      _discovery = discovery;
      discovery.addListener(_discovered);
      _discovered();
    } catch (_) {
      discoveryMessage = '未能自动发现设备。请检查局域网权限，或输入对方的本机地址';
      _notify();
    }
    _gather?.cancel();
    _gather = Timer(const Duration(seconds: 3), () => _autoConnect());
  }

  void _discovered() {
    final map = <String, LanPeer>{..._manualPeers};
    final conflicted = <String>{};
    for (final service in _discovery?.services.take(128) ?? <nsd.Service>[]) {
      try {
        String text(String key) =>
            utf8.decode(service.txt?[key] ?? [], allowMalformed: false);
        final addresses = <String>[];
        for (final address in service.addresses ?? <InternetAddress>[]) {
          final host = address.address;
          addresses.add(
            host.contains(':')
                ? '[$host]:' + service.port.toString()
                : '$host:' + service.port.toString(),
          );
        }
        if (addresses.isEmpty || text('caps') != 'sync,play') continue;
        final peer = LanPeer.fromJson({
          'deviceId': text('id'),
          'name': text('name'),
          'pin': text('pin'),
          'kind': text('kind'),
          'port': service.port,
          'protocol': int.tryParse(text('v')),
          'addresses': addresses,
        });
        if (peer.id == local?.id) continue;
        final previous = map[peer.id];
        if (previous != null && previous.pin != peer.pin) {
          conflicted.add(peer.id);
          continue;
        }
        map[peer.id] = peer.withAddresses([
          ...?previous?.addresses,
          ...peer.addresses,
        ]);
      } catch (_) {}
    }
    for (final id in conflicted) {
      map.remove(id);
    }
    _peers = map.values.toList()..sort((a, b) => a.name.compareTo(b.name));
    _notify();
    if (DateTime.now().difference(_scanStarted) >= const Duration(seconds: 3)) {
      _gather?.cancel();
      _gather = Timer(const Duration(milliseconds: 500), () => _autoConnect());
    }
  }

  Future<LanPeer> probe(String address) async {
    await ensureEnabled();
    final response = await _native('probe', {
      'address': address.trim(),
      'requestId': lanID(),
    });
    final peer = LanPeer.fromJson(response);
    if (peer.id == local?.id) throw StateError('这是本机地址，请输入另一台设备的地址');
    _checkPin(peer);
    _manualPeers[peer.id] = peer;
    _discovered();
    return peer;
  }

  void _checkPin(LanPeer peer) {
    final pins = lanMap(settings['pins'] ?? {});
    final pin = pins[peer.id];
    if (pin != null && pin != peer.pin) {
      throw StateError('此设备的身份已改变，请先核对设备，再从设备菜单忘记旧配对');
    }
  }

  Future<void> _remember(LanPeer peer, String account) async {
    final values = _checkedSettings;
    final pins = lanMap(values['pins'] ?? {});
    _checkPin(peer);
    if (!pins.containsKey(peer.id) && pins.length >= 64) {
      throw StateError('已记住 64 台设备，请先忘记不再使用的设备');
    }
    pins[peer.id] = peer.pin;
    await store.saveLanSettings({
      ...values,
      'pins': pins,
      'preferred': peer.toJson(),
      'remoteAccount': account,
    });
  }

  Future<void> forget(LanPeer peer) async {
    final epoch = store.profileEpoch;
    if (connection?.peer.id == peer.id || _selected == peer.id)
      await disconnect();
    _checkUser(epoch);
    final values = {..._checkedSettings};
    final pins = lanMap(values['pins'] ?? {})..remove(peer.id);
    values['pins'] = pins;
    if (remembered?.id == peer.id) {
      values.remove('preferred');
      values.remove('remoteAccount');
    }
    await store.saveLanSettings(values);
    _retryAt = DateTime.now().add(const Duration(seconds: 5));
    _notify();
  }

  Future<void> disconnect() async {
    _pushSequence++;
    _pushing = false;
    _syncTicket++;
    _selected = '';
    connection = null;
    _incomingSync = null;
    _retryAt = DateTime.now().add(const Duration(minutes: 5));
    await _cancelIncomingPlayback();
    if (receiving) await _native('disconnect');
    _notify();
  }
}
