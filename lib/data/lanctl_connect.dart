part of 'lan_controller.dart';

extension LanctlConnect on LanController {
  Future<void> connect(LanPeer peer, {bool automatic = false}) async {
    final epoch = store.profileEpoch;
    await ensureEnabled();
    _checkUser(epoch);
    if (connection?.peer.id == peer.id && connection?.peer.pin == peer.pin)
      return;
    if (_connecting || _pairing != null) throw StateError('正在连接设备，请稍候');
    _checkPin(peer);
    if (connection != null) await disconnect();
    _checkUser(epoch);
    final run = _run;
    _selected = peer.id;
    _connecting = true;
    error = null;
    _notify();
    try {
      final grant = await _native('allow', {
        'deviceId': peer.id,
        'pin': peer.pin,
      });
      if (_disposed || run != _run || _selected != peer.id || !receiving)
        throw StateError('连接已取消');
      Object? lastError;
      for (final address in peer.addresses) {
        try {
          final data = await _native('request', {
            'deviceId': peer.id,
            'pin': peer.pin,
            'address': address,
            'path': 'pair',
            'requestId': lanID(),
            'payload': {
              ...local!.toJson(),
              ..._peerConfig(),
              'returnToken': grant['token'],
              'expectedAccount': automatic && remembered?.id == peer.id
                  ? settings['remoteAccount']
                  : null,
            },
          });
          if (_disposed || run != _run || _selected != peer.id)
            throw StateError('连接已取消');
          final remote = _connection(peer, address, data);
          await _remember(peer, remote.account);
          if (_disposed || run != _run || _selected != peer.id)
            throw StateError('连接已取消');
          connection = remote;
          syncMessage = autoSync && remote.autoSync
              ? '已连接，等待同步'
              : '已连接，自动同步已暂停';
          _retryAt = DateTime(2000);
          _lastAutomatic = DateTime(2000);
          _notify();
          flush();
          return;
        } catch (failure) {
          lastError = failure;
          if (_disposed || run != _run) rethrow;
        }
      }
      throw lastError ?? StateError('设备尚未解析出可用地址');
    } catch (failure) {
      if (run == _run) {
        error = failure.toString();
        if (connection?.peer.id != peer.id) {
          _selected = '';
          await _native(
            'disconnect',
          ).catchError((Object _) => <String, dynamic>{});
        }
        _retryAt = DateTime.now().add(const Duration(seconds: 15));
      }
      rethrow;
    } finally {
      if (run == _run) _connecting = false;
      _notify();
    }
  }

  LanConnection _connection(
    LanPeer peer,
    String address,
    Map<String, dynamic> data,
  ) {
    final token = lanText(data['token'], 64);
    final account = lanText(data['account'], 32);
    if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(token) ||
        !RegExp(r'^[a-f0-9]{32}$').hasMatch(account)) {
      throw const FormatException('连接会话无效');
    }
    return LanConnection(
      peer: peer,
      address: address,
      token: token,
      account: account,
      user: lanText(data['user'], 80),
      sources: lanSources(
        data['sourceOptions'] ?? data['sources'],
        advertised: true,
      ),
      autoSync: data['autoSync'] == true,
    );
  }

  Future<void> _autoConnect() async {
    if (_disposed ||
        !receiving ||
        connection != null ||
        _connecting ||
        DateTime.now().isBefore(_retryAt))
      return;
    try {
      final previous = remembered;
      final peer = previous == null
          ? (_peers.length == 1 ? _peers.single : null)
          : _peers.where((peer) => peer.id == previous.id).firstOrNull ??
                previous;
      if (peer == null) return;
      if (previous == null &&
          local!.id.compareTo(peer.id) > 0 &&
          DateTime.now().difference(_scanStarted) < const Duration(seconds: 7))
        return;
      await connect(peer, automatic: true);
    } catch (failure) {
      error = failure.toString();
      _retryAt = DateTime.now().add(const Duration(seconds: 15));
      _notify();
    }
  }

  Future<Map<String, dynamic>> _pair(Map<String, dynamic> event) async {
    if (_pairing != null) throw StateError('接收设备正在建立连接，请稍后重试');
    final ticket = Object();
    _pairing = ticket;
    try {
      return await _acceptPair(event);
    } finally {
      if (identical(_pairing, ticket)) _pairing = null;
    }
  }

  Future<Map<String, dynamic>> _acceptPair(Map<String, dynamic> event) async {
    final body = lanMap(event['payload']);
    final peer = LanPeer.fromJson(body);
    if (peer.id != event['peerId'] || peer.pin != event['pin'])
      throw StateError('设备身份不一致');
    _checkPin(peer);
    if (body['expectedAccount'] != null &&
        body['expectedAccount'] != store.lanDocument.replica) {
      throw StateError('对方切换了用户，请重新选择设备');
    }
    if (connection != null && connection!.peer.id != peer.id ||
        _connecting && _selected.isNotEmpty && _selected != peer.id) {
      throw StateError('接收设备已有其他连接，当前连接不会被抢占');
    }
    final port = peer.port;
    final host = lanText(event['host'], 128);
    final address = host.contains(':') ? '[$host]:$port' : '$host:$port';
    final resolved = peer.withAddresses([address, ...peer.addresses]);
    final reverse = _connection(resolved, address, {
      ...body,
      'token': body['returnToken'],
    });
    if (connection != null && connection!.account != reverse.account) {
      throw StateError('此设备已切换用户，请先断开旧连接');
    }
    final run = _run;
    final grant = await _native('allow', {
      'deviceId': peer.id,
      'pin': peer.pin,
    });
    if (run != _run || !receiving) throw StateError('当前用户已变更，请重新连接');
    await _remember(resolved, reverse.account);
    if (run != _run || !receiving) throw StateError('当前用户已变更，请重新连接');
    connection = reverse;
    _selected = peer.id;
    _lastAutomatic = DateTime(2000);
    syncMessage = autoSync && reverse.autoSync ? '已连接，等待同步' : '已连接，自动同步已暂停';
    _notify();
    _urgent?.cancel();
    _urgent = Timer(const Duration(seconds: 1), flush);
    return {..._peerConfig(), 'token': grant['token']};
  }
}
