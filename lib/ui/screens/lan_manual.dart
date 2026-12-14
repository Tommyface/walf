part of 'lan_screen.dart';

class _LanManual extends ConsumerStatefulWidget {
  const _LanManual({required this.controller});
  final LanController controller;
  @override
  ConsumerState<_LanManual> createState() => _LanManualState();
}

class _LanManualState extends ConsumerState<_LanManual> {
  LanSyncMode _mode = LanSyncMode.merge;
  LanPreview? _preview;
  bool _cancelling = false;
  late final int _epoch;
  late final LanConnection? _connection;

  static const _action = 'lan-manual';

  AsyncActionController get _ops => ref.read(asyncActionProvider(_action).notifier);
  AsyncActionStatus get _status => ref.watch(asyncActionProvider(_action));
  bool get _busy => _status.busy;
  String? get _error => _status.error;
  LanController get link => widget.controller;

  @override
  void initState() {
    super.initState();
    _epoch = link.store.profileEpoch;
    _connection = link.connection;
  }

  Future<void> _cancel() async {
    if (_cancelling) return;
    setState(() => _cancelling = true);
    await _ops.run(() => link.cancelSync());
    if (mounted) setState(() => _cancelling = false);
  }

  @override
  void dispose() {
    if (_busy && _epoch == link.store.profileEpoch) {
      unawaited(link.cancelSync().catchError((Object _) {}));
    }
    super.dispose();
  }

  Future<void> _submit() async {
    final ok = await _ops.run(() async {
      if (_epoch != link.store.profileEpoch ||
          link.store.locked ||
          link.connection != _connection) {
        throw StateError('设备或用户已变更，请关闭面板后重新操作');
      }
      if (_preview == null) {
        final preview = await link.preview(_mode);
        if (mounted) setState(() => _preview = preview);
      } else {
        await link.applyPreview(_preview!);
        if (mounted) Navigator.pop(context);
      }
    });
    if (!ok && mounted) setState(() => _preview = null);
  }

  @override
  Widget build(BuildContext context) {
    final name = link.connection?.peer.name ?? '对方';
    return PopScope<void>(
      canPop: !_busy && !_cancelling,
      child: SafeArea(
        top: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 12, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '手动同步',
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                  IconButton(
                    tooltip: '关闭',
                    onPressed: _busy ? null : () => Navigator.pop(context),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  for (final mode in LanSyncMode.values)
                    Card(
                      color: _mode == mode
                          ? Theme.of(context).colorScheme.secondaryContainer
                          : null,
                      child: Semantics(
                        checked: _mode == mode,
                        inMutuallyExclusiveGroup: true,
                        child: ListTile(
                          autofocus: mode == LanSyncMode.merge,
                          minVerticalPadding: 16,
                          leading: Icon(
                            _mode == mode
                                ? Icons.radio_button_checked_rounded
                                : Icons.radio_button_unchecked_rounded,
                          ),
                          title: Text(mode.label),
                          subtitle: Text(switch (mode) {
                            LanSyncMode.merge => '本机 ↔ $name · 合并双方记录',
                            LanSyncMode.push => '本机 → $name · 以本机记录替换对方',
                            LanSyncMode.pull => '$name → 本机 · 以对方记录替换本机',
                          }),
                          onTap: _busy
                              ? null
                              : () => setState(() {
                                  _mode = mode;
                                  _preview = null;
                                }),
                        ),
                      ),
                    ),
                  if (_busy)
                    const Padding(
                      padding: EdgeInsets.all(16),
                      child: LinearProgressIndicator(),
                    ),
                  if (_preview case final preview?)
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '同步预览',
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                            const SizedBox(height: 12),
                            Text('本机 · ' + link.store.profile.name),
                            Text(preview.localCount.label),
                            const SizedBox(height: 12),
                            Text(name + ' · ' + preview.connection.user),
                            Text(preview.remoteCount.label),
                            if (preview.skipped > 0)
                              Padding(
                                padding: const EdgeInsets.only(top: 12),
                                child: Text(
                                  '双方范围外的 ' +
                                      preview.skipped.toString() +
                                      ' 条记录会保留',
                                ),
                              ),
                            if (_mode != LanSyncMode.merge)
                              Padding(
                                padding: const EdgeInsets.only(top: 16),
                                child: Text(
                                  _mode == LanSyncMode.push
                                      ? '将覆盖 $name 的当前用户记录；移除 ' +
                                            preview.remoteCount.removed
                                                .toString() +
                                            ' 部追剧。'
                                      : '将覆盖本机当前用户记录；移除 ' +
                                            preview.localCount.removed
                                                .toString() +
                                            ' 部追剧。',
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  if (_error != null)
                    Padding(
                      padding: const EdgeInsets.all(12),
                      child: Text(
                        _error!,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(16),
              child: _busy || _cancelling
                  ? OutlinedButton.icon(
                      onPressed: _cancelling ? null : _cancel,
                      icon: const Icon(Icons.close_rounded),
                      label: Text(_cancelling ? '正在取消' : '取消本次同步'),
                    )
                  : FilledButton(
                      onPressed: _submit,
                      child: Text(
                        _preview == null
                            ? '查看预览'
                            : _mode == LanSyncMode.merge
                            ? '开始同步'
                            : _mode.label,
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
