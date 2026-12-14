import 'dart:async';
import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../../app/page_route.dart';
import 'package:flutter/services.dart';

import '../../data/lan_controller.dart';
import '../../data/diary_service.dart';
import '../../data/local/local_store.dart';
import '../../ui/components/widgets.dart';
import '../../state/app_providers.dart';
import '../../state/async_action.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';


part 'lan_conflicts.dart';
part 'lan_devices.dart';
part 'lan_manual.dart';
part 'lan_push.dart';

IconData lanDeviceIcon(String kind) => switch (kind) {
  'tv' => Icons.tv_rounded,
  'computer' => Icons.computer_rounded,
  _ => Icons.smartphone_rounded,
};

Future<T?> _lanPanel<T>(
  BuildContext context,
  Widget child, {
  double maxHeight = 740,
  bool dismissible = true,
}) {
  final size = MediaQuery.sizeOf(context);
  final height = min(size.height * .88, maxHeight);
  if (size.width >= 800) {
    return showDialog<T>(
      context: context,
      barrierDismissible: dismissible,
      builder: (_) => Dialog(
        clipBehavior: Clip.antiAlias,
        child: SizedBox(width: 620, height: height, child: child),
      ),
    );
  }
  return showModalBottomSheet<T>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    isDismissible: dismissible,
    enableDrag: dismissible,
    showDragHandle: true,
    constraints: const BoxConstraints(maxWidth: 720),
    builder: (context) {
      final keyboard = MediaQuery.viewInsetsOf(context).bottom;
      final available = max(
        0.0,
        MediaQuery.sizeOf(context).height -
            keyboard -
            MediaQuery.paddingOf(context).top -
            24,
      );
      return Padding(
        padding: EdgeInsets.only(bottom: keyboard),
        child: SizedBox(height: min(height, available), child: child),
      );
    },
  );
}

Future<LanConnection?> chooseLanDevice(
  BuildContext context,
  LanController controller, {
  bool change = false,
}) async {
  if (!change && controller.connection != null) return controller.connection;
  return _lanPanel<LanConnection>(
    context,
    _LanDevices(controller: controller, change: change),
  );
}

void openLanSync(BuildContext context) {
  final controller = appContainer.read(lanProvider);
  if (controller == null) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('设备互联尚未就绪')));
    return;
  }
  Navigator.push(
    context,
    WeftPageRoute<void>(
      builder: (_) => LanSyncScreen(controller: controller),
    ),
  );
}

class LanSyncScreen extends ConsumerStatefulWidget {
  const LanSyncScreen({super.key, required this.controller});
  final LanController controller;
  @override
  ConsumerState<LanSyncScreen> createState() => _LanSyncScreenState();
}

class _LanSyncScreenState extends ConsumerState<LanSyncScreen> {
  static const _action = 'lan';

  AsyncActionController get _ops => ref.read(asyncActionProvider(_action).notifier);
  AsyncActionStatus get _status => ref.watch(asyncActionProvider(_action));
  bool get _busy => _status.busy;
  String? get _error => _status.error;
  bool _cancelling = false;
  LanController get link => widget.controller;

  Future<void> _perform(Future<void> Function() action) async {
    if (_busy) return;
    await _ops.run(() async {
    try {
      await action();
    } catch (error) {
      rethrow;
    }
    });
  }

  Future<void> _rename() async {
    final epoch = link.store.profileEpoch;
    final name = TextEditingController(text: link.deviceName);
    final value = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('设备名称'),
        content: TextField(
          controller: name,
          maxLength: 60,
          autofocus: true,
          decoration: const InputDecoration(labelText: '在其他设备上显示的名称'),
          onSubmitted: (_) => Navigator.pop(context, name.text),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, name.text),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    name.dispose();
    if (mounted &&
        value != null &&
        epoch == link.store.profileEpoch &&
        !link.store.locked) {
      await _perform(() => link.rename(value));
    }
  }

  Future<void> _cancel() async {
    if (_cancelling) return;
    setState(() => _cancelling = true);
    await _ops.run(() => link.cancelSync());
    if (mounted) setState(() => _cancelling = false);
  }

  Future<void> _manual() async {
    final epoch = link.store.profileEpoch;
    await _perform(() async {
      await link.beginManual();
      try {
        if (mounted && epoch == link.store.profileEpoch && !link.store.locked) {
          await _lanPanel<void>(
            context,
            _LanManual(controller: link),
            dismissible: false,
          );
        }
      } finally {
        if (epoch == link.store.profileEpoch) link.endManual();
      }
    });
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: link,
    builder: (context, _) {
      final remote = link.connection;
      int conflicts = 0;
      try {
        conflicts = link.conflictCount;
      } catch (_) {}
      final controlsEnabled =
          !_busy && !_cancelling && !link.syncing && !link.store.locked;
      return Scaffold(
        appBar: AppBar(title: const Text('追剧同步')),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
              children: [
                Card(
                  child: Column(
                    children: [
                      SwitchListTile.adaptive(
                        key: const ValueKey('lan-enabled'),
                        title: const Text('设备互联'),
                        subtitle: const Text('同一局域网直连，接收端无需点击确认'),
                        value: link.enabled,
                        onChanged: _busy || link.store.locked
                            ? null
                            : (value) => _perform(() => link.setEnabled(value)),
                      ),
                      ListTile(
                        leading: Icon(lanDeviceIcon(link.kind)),
                        title: Text(link.deviceName),
                        subtitle: Text('本机用户 · ' + link.store.profile.name),
                        trailing: IconButton(
                          tooltip: '修改设备名称',
                          onPressed: _busy ? null : _rename,
                          icon: const Icon(Icons.edit_outlined),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                Card(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      ListTile(
                        leading: Icon(
                          remote == null
                              ? Icons.devices_rounded
                              : lanDeviceIcon(remote.peer.kind),
                        ),
                        title: Text(
                          remote?.peer.name ?? link.connectionLabel,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(
                          remote == null
                              ? '仅发现一台设备时自动连接，多台时由发起端选择'
                              : '对方用户 · ' + remote.user,
                        ),
                        trailing: remote == null
                            ? null
                            : PopupMenuButton<String>(
                                tooltip: '设备操作',
                                onSelected: (value) => _perform(
                                  () => value == 'forget'
                                      ? link.forget(remote.peer)
                                      : link.disconnect(),
                                ),
                                itemBuilder: (_) => const [
                                  PopupMenuItem(
                                    value: 'disconnect',
                                    child: Text('断开连接'),
                                  ),
                                  PopupMenuItem(
                                    value: 'forget',
                                    child: Text('忘记配对'),
                                  ),
                                ],
                              ),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                        child: OutlinedButton.icon(
                          icon: const Icon(Icons.devices_other_rounded),
                          label: Text(remote == null ? '选择设备' : '切换设备'),
                          onPressed: _busy || link.store.locked
                              ? null
                              : () => chooseLanDevice(
                                  context,
                                  link,
                                  change: remote != null,
                                ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                Card(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SwitchListTile.adaptive(
                        key: const ValueKey('lan-auto-sync'),
                        title: const Text('自动同步'),
                        subtitle: const Text('同步追剧、观看状态和这些剧目的续播进度'),
                        value: link.autoSync,
                        onChanged: controlsEnabled
                            ? (value) => _perform(() => link.setAutoSync(value))
                            : null,
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 8,
                        ),
                        child: Semantics(
                          liveRegion: true,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              if (link.syncing) const LinearProgressIndicator(),
                              const SizedBox(height: 8),
                              Text(link.syncMessage),
                              if (link.lastSync != null)
                                Text(
                                  '最近同步 · ' +
                                      MaterialLocalizations.of(
                                        context,
                                      ).formatTimeOfDay(
                                        TimeOfDay.fromDateTime(link.lastSync!),
                                      ),
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                              if (link.lastLocalCount != null)
                                Text(
                                  '本机：' + link.lastLocalCount!.label,
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                              if (link.lastRemoteCount != null)
                                Text(
                                  '对方：' + link.lastRemoteCount!.label,
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                              if (link.skipped > 0)
                                Text(
                                  '保留范围外记录：' + link.skipped.toString(),
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                            ],
                          ),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.all(16),
                        child: FilledButton.icon(
                          icon: Icon(
                            link.syncing
                                ? Icons.close_rounded
                                : Icons.sync_rounded,
                          ),
                          label: Text(link.syncing ? '取消本次同步' : '立即同步'),
                          onPressed: link.syncing
                              ? _cancelling
                                    ? null
                                    : _cancel
                              : remote == null || _busy || _cancelling
                              ? null
                              : () => _perform(() => link.synchronize()),
                        ),
                      ),
                    ],
                  ),
                ),
                if (conflicts > 0)
                  Card(
                    child: ListTile(
                      leading: const Icon(Icons.compare_arrows_rounded),
                      title: Text('$conflicts 项记录待处理'),
                      subtitle: const Text('两端同时修改的内容已保留，选择要继续使用的记录'),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () => Navigator.push(
                        context,
                        WeftPageRoute<void>(
                          builder: (_) => _LanConflicts(controller: link),
                        ),
                      ),
                    ),
                  ),
                ListTile(
                  leading: const Icon(Icons.sync_alt_rounded),
                  title: const Text('手动同步'),
                  subtitle: const Text('双向合并、覆盖对方或覆盖本机'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  enabled: remote != null && controlsEnabled,
                  onTap: remote != null && controlsEnabled ? _manual : null,
                ),
                if (_error ?? link.error case final message?)
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(
                      message,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ),
                if (link.discoveryMessage.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(link.discoveryMessage),
                  ),
                if (link.local != null)
                  ExpansionTile(
                    leading: const Icon(Icons.info_outline_rounded),
                    title: const Text('本机地址与连接帮助'),
                    childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                    children: [
                      const Text(
                        '两台设备都需开启设备互联并保持前台。发现失败时，可在另一端输入下列地址；Windows 需允许本应用通过专用网络防火墙。',
                      ),
                      for (final address in link.local!.addresses)
                        ListTile(
                          title: SelectableText(address),
                          trailing: IconButton(
                            tooltip: '复制地址',
                            icon: const Icon(Icons.copy_rounded),
                            onPressed: () =>
                                Clipboard.setData(ClipboardData(text: address)),
                          ),
                        ),
                      if (link.local!.addresses.isEmpty)
                        const Text('尚未取得局域网地址，请检查 Wi-Fi 或网线连接。'),
                    ],
                  ),
              ],
            ),
          ),
        ),
      );
    },
  );
}
