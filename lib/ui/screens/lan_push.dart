part of 'lan_screen.dart';

class LanPushButton extends StatelessWidget {
  const LanPushButton({super.key, required this.onPressed});
  final VoidCallback? onPressed;
  @override
  Widget build(BuildContext context) {
    final link = appContainer.read(lanProvider);
    if (link == null) return const SizedBox.shrink();
    return AnimatedBuilder(
      animation: link,
      builder: (context, _) => IconButton(
        tooltip: link.connection == null
            ? '推送'
            : '推送到 ' + link.connection!.peer.name,
        onPressed: onPressed,
        constraints: const BoxConstraints.tightFor(width: 36, height: 36),
        padding: EdgeInsets.zero,
        iconSize: 22,
        icon: link.pushing
            ? const SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : Icon(
                link.connection == null
                    ? Icons.cast_rounded
                    : Icons.cast_connected_rounded,
              ),
      ),
    );
  }
}

Future<void> showLanPush(
  BuildContext context,
  LanController link, {
  required LanPlaybackIntent Function() snapshot,
  required bool Function() stillCurrent,
  required Future<void> Function() onAccepted,
}) async {
  final remote = await chooseLanDevice(context, link);
  if (remote == null || !context.mounted || !stillCurrent()) return;
  await _lanPanel<void>(
    context,
    _LanPushPanel(
      controller: link,
      snapshot: snapshot,
      stillCurrent: stillCurrent,
      onAccepted: onAccepted,
    ),
    maxHeight: 560,
  );
  if (link.pushing) await link.cancelPush();
}

class _LanPushPanel extends StatefulWidget {
  const _LanPushPanel({
    required this.controller,
    required this.snapshot,
    required this.stillCurrent,
    required this.onAccepted,
  });
  final LanController controller;
  final LanPlaybackIntent Function() snapshot;
  final bool Function() stillCurrent;
  final Future<void> Function() onAccepted;
  @override
  State<_LanPushPanel> createState() => _LanPushPanelState();
}

class _LanPushPanelState extends State<_LanPushPanel> {
  bool _done = false;
  bool _success = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _start());
  }

  Future<void> _start() async {
    if (!mounted) return;
    try {
      await widget.controller.pushPlayback(
        snapshot: widget.snapshot,
        stillCurrent: () => mounted && widget.stillCurrent(),
        onAccepted: widget.onAccepted,
        confirmReplace: (title) async {
          if (!mounted) return false;
          return await showDialog<bool>(
                context: context,
                builder: (context) => AlertDialog(
                  title: const Text('切换对方正在播放的内容？'),
                  content: Text('对方正在播放“$title”，继续后将接续本机当前分集。'),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(context, false),
                      child: const Text('取消'),
                    ),
                    FilledButton(
                      onPressed: () => Navigator.pop(context, true),
                      child: const Text('推送播放'),
                    ),
                  ],
                ),
              ) ??
              false;
        },
      );
      _success = true;
    } catch (error, stackTrace) {
      // 推送失败时界面只显示图标变化与 pushMessage，异常详情必须留痕。
      DiaryService.add('[LAN] 推送播放失败: $error\n$stackTrace');
    } finally {
      if (mounted) setState(() => _done = true);
    }
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: widget.controller,
    builder: (context, _) => SafeArea(
      top: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.all(20),
            child: Text('推送播放', style: Theme.of(context).textTheme.titleLarge),
          ),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: Column(
                children: [
                  Icon(
                    _success
                        ? Icons.cast_connected_rounded
                        : Icons.cast_rounded,
                    size: 64,
                  ),
                  const SizedBox(height: 24),
                  Text(
                    widget.snapshot().drama.title,
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    '接收设备 · ' +
                        (widget.controller.connection?.peer.name ?? '连接已断开'),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 24),
                  if (!_done) const LinearProgressIndicator(),
                  const SizedBox(height: 16),
                  Semantics(
                    liveRegion: true,
                    child: Text(
                      widget.controller.pushMessage,
                      textAlign: TextAlign.center,
                    ),
                  ),
                  if (!_done)
                    const Padding(
                      padding: EdgeInsets.only(top: 16),
                      child: Text(
                        '对方实际开播后，本机自动暂停。',
                        textAlign: TextAlign.center,
                      ),
                    ),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: FilledButton(
              onPressed: () async {
                if (!_done) await widget.controller.cancelPush();
                if (context.mounted) Navigator.pop(context);
              },
              child: Text(_done ? '完成' : '取消推送'),
            ),
          ),
        ],
      ),
    ),
  );
}
