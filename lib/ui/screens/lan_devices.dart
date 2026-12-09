part of 'lan_screen.dart';

class _LanDevices extends ConsumerStatefulWidget {
  const _LanDevices({required this.controller, required this.change});
  final LanController controller;
  final bool change;
  @override
  ConsumerState<_LanDevices> createState() => _LanDevicesState();
}

class _LanDevicesState extends ConsumerState<_LanDevices> {
  final _address = TextEditingController();
  bool _manual = false;
  bool _selected = false;
  LanPeer? _target;
  bool _closing = false;

  static const _action = 'lan-devices';

  AsyncActionController get _ops => ref.read(asyncActionProvider(_action).notifier);
  AsyncActionStatus get _status => ref.watch(asyncActionProvider(_action));
  bool get _busy => _status.busy;
  String? get _error => _status.error;
  late final int _epoch;
  LanController get link => widget.controller;

  @override
  void initState() {
    super.initState();
    _epoch = link.store.profileEpoch;
    link.addListener(_changed);
    unawaited(_start());
  }

  Future<void> _start() async {
    await _ops.run(() async {
      await link.ensureEnabled();
      if (widget.change) await link.rescan();
      _changed();
    });
  }

  void _changed() {
    if (!mounted) return;
    if (link.store.profileEpoch != _epoch || link.store.locked) {
      if (!_closing) {
        _closing = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) Navigator.pop(context);
        });
      }
      return;
    }
    final remote = link.connection;
    if (remote != null &&
        (_selected
            ? remote.peer.id == _target?.id && remote.peer.pin == _target?.pin
            : !widget.change) &&
        !_closing) {
      _closing = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) Navigator.pop(context, remote);
      });
    }
    setState(() {});
  }

  Future<void> _connect(LanPeer? peer) async {
    if (_busy) return;
    setState(() {
      _selected = true;
      _target = peer;
    });
    final ok = await _ops.run(() async {
      if (_epoch != link.store.profileEpoch || link.store.locked) {
        throw StateError('当前用户已变更');
      }
      final selected = peer ?? await link.probe(_address.text);
      if (!mounted || _epoch != link.store.profileEpoch || link.store.locked) {
        return;
      }
      _target = selected;
      await link.connect(selected);
      _changed();
    });
    if (!ok && mounted) {
      setState(() {
        _selected = false;
        _target = null;
      });
    }
  }

  Future<void> _forget(LanPeer peer) async {
    if (_busy || _epoch != link.store.profileEpoch || link.store.locked) return;
    await _ops.run(() => link.forget(peer));
  }

  @override
  void dispose() {
    link.removeListener(_changed);
    _address.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final peers = [...link.peers];
    final remembered = link.remembered;
    if (remembered != null && !peers.any((peer) => peer.id == remembered.id))
      peers.add(remembered);
    return SafeArea(
      top: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 12, 8),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    widget.change ? '切换设备' : '连接设备',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
                IconButton(
                  tooltip: '重新搜索',
                  onPressed: _busy ? null : link.rescan,
                  icon: const Icon(Icons.refresh_rounded),
                ),
                IconButton(
                  tooltip: '关闭',
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
          ),
          if (link.connecting || _busy) const LinearProgressIndicator(),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              children: [
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 8),
                  child: Text('只发现一台设备时自动连接；多台时选择接收设备，对方无需确认。'),
                ),
                if (peers.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 28),
                    child: Column(
                      children: [
                        const Icon(Icons.wifi_find_rounded, size: 48),
                        const SizedBox(height: 12),
                        Text(link.receiving ? '正在发现同一网络中的设备' : '正在开启设备互联'),
                        const SizedBox(height: 8),
                        const Text(
                          '请让另一台设备也开启设备互联并保持应用在前台。',
                          textAlign: TextAlign.center,
                        ),
                      ],
                    ),
                  ),
                for (final peer in peers)
                  Card(
                    child: ListTile(
                      autofocus: peers.length == 1,
                      minVerticalPadding: 16,
                      leading: Icon(lanDeviceIcon(peer.kind)),
                      title: Text(
                        peer.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(
                        link.connection?.peer.id == peer.id
                            ? '已连接'
                            : link.peers.any((found) => found.id == peer.id)
                            ? '可连接'
                            : '上次连接的设备',
                      ),
                      trailing: PopupMenuButton<String>(
                        tooltip: '设备操作',
                        enabled: !_busy && !link.connecting,
                        onSelected: (_) => _forget(peer),
                        itemBuilder: (_) => const [
                          PopupMenuItem(value: 'forget', child: Text('忘记配对')),
                        ],
                      ),
                      onTap: _busy || link.connecting
                          ? null
                          : () => _connect(peer),
                    ),
                  ),
                if (_error ?? link.error case final message?)
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: Text(
                      message,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ),
                if (link.discoveryMessage.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: Text(link.discoveryMessage),
                  ),
                TextButton.icon(
                  onPressed: () => setState(() => _manual = !_manual),
                  icon: const Icon(Icons.keyboard_rounded),
                  label: const Text('输入地址连接'),
                ),
                if (_manual) ...[
                  TextField(
                    controller: _address,
                    autocorrect: false,
                    enableSuggestions: false,
                    decoration: const InputDecoration(
                      labelText: '对方显示的本机地址',
                      hintText: '192.168.1.8:53120',
                    ),
                    onSubmitted: (_) => _connect(null),
                  ),
                  const SizedBox(height: 12),
                  FilledButton(
                    onPressed: _busy ? null : () => _connect(null),
                    child: const Text('连接'),
                  ),
                ],
                const SizedBox(height: 24),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
