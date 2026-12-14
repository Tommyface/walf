import '../../data/player/weft_player.dart';
import '../../data/diary_service.dart';
import '../../domain/models.dart';
import '../../data/playback_preferences.dart';
import '../../data/video_enhancement.dart';
import '../../data/video_enhancement_preferences.dart';
import '../../ui/components/remote_widgets.dart';
import '../../ui/components/video_enhancement_settings.dart';
import '../../ui/components/widgets.dart';
import 'dart:async';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import './remote_1.dart';

export 'tv_dialogs.dart';
part 'tvcontrols_1.dart';


class TelevisionControls extends StatefulWidget {
  const TelevisionControls({
    super.key,
    required this.player,
    required this.title,
    required this.enabled,
    required this.showOnPlaybackReady,
    required this.onTogglePlayback,
    required this.onSeek,
    required this.onPrevious,
    required this.onNext,
    required this.onEpisodes,
    required this.onSettings,
    required this.onBack,
    this.enhancement,
  });
  final WeftPlayer player;
  final String title;
  final bool enabled;
  final bool showOnPlaybackReady;
  final VoidCallback onTogglePlayback;
  final ValueChanged<int> onSeek;
  final VoidCallback? onPrevious;
  final VoidCallback? onNext;
  final Future<void> Function() onEpisodes;
  final Future<void> Function() onSettings;
  final VoidCallback onBack;
  final VideoEnhancementController? enhancement;

  @override
  State<TelevisionControls> createState() => _TelevisionControlsState();
}

class _TelevisionControlsState extends State<TelevisionControls> {
  Timer? _hideTimer;
  Timer? _seekTimer;
  bool _visible = true;
  bool _panelOpen = false;
  bool _seekHint = false;

  @override
  void initState() {
    super.initState();
    _visible = widget.showOnPlaybackReady;
    for (final stream in [
      widget.player.stream.position,
      widget.player.stream.duration,
      widget.player.stream.buffer,
      widget.player.stream.playing,
      widget.player.stream.buffering,
    ]) {
      _subscriptions.add(
        stream.listen((_) {
          if (!mounted) return;
          setState(() {});
        }),
      );
    }
    _subscriptions.add(
      widget.player.stream.playing.listen((playing) {
        if (!mounted || !widget.enabled || _panelOpen) return;
        if (playing) {
          _scheduleHide();
        } else {
          _show();
        }
      }),
    );
    if (widget.enabled) {
      if (widget.showOnPlaybackReady || !widget.player.state.playing) {
        _show();
      } else {
        _visible = false;
        _focus(_surface);
      }
    }
  }

  final _surface = FocusNode(debugLabel: 'tv-player-surface');
  final _play = FocusNode(debugLabel: 'tv-player-play');
  final _episodes = FocusNode(debugLabel: 'tv-player-episodes');
  final _diary = FocusNode(debugLabel: 'tv-player-diary');
  final _settings = FocusNode(debugLabel: 'tv-player-settings');
  final _progress = FocusNode(debugLabel: 'tv-player-progress');
  final _subscriptions = <StreamSubscription<dynamic>>[];

  @override
  void didUpdateWidget(covariant TelevisionControls oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.enabled && !oldWidget.enabled) {
      if (widget.showOnPlaybackReady || !widget.player.state.playing) {
        _show();
      } else {
        setState(() => _visible = false);
        _hideTimer?.cancel();
        _focus(_surface);
      }
    } else if (!widget.enabled) {
      _hideTimer?.cancel();
    }
  }







  @override
  void dispose() {
    _hideTimer?.cancel();
    _seekTimer?.cancel();
    for (final subscription in _subscriptions) {
      subscription.cancel();
    }
    for (final node in [_surface, _play, _episodes, _diary, _settings, _progress]) {
      node.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.player.state;
    final duration = state.duration.inMilliseconds / 1000;
    final position = state.position.inMilliseconds / 1000;
    return ExcludeFocus(
      excluding: !widget.enabled,
      child: Focus(
        focusNode: _surface,
        onKeyEvent: _key,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.enabled ? _show : null,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (state.buffering && widget.enabled)
                const Center(child: CircularProgressIndicator()),
              if (_seekHint && !_visible)
                Center(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: Colors.black87,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: Text(
                        '${formatPosition(position)} / ${formatPosition(duration)}',
                        style: const TextStyle(fontSize: 26),
                      ),
                    ),
                  ),
                ),
              if (_visible && widget.enabled) ...[
                const DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Color(0xCC000000),
                        Colors.transparent,
                        Color(0xEE000000),
                      ],
                      stops: [0, .4, 1],
                    ),
                  ),
                ),
                Positioned(
                  top: 12,
                  left: 24,
                  right: 24,
                  child: Row(
                    children: [
                      RemoteButton(
                        key: const ValueKey('tv-player-back'),
                        label: '返回',
                        icon: Icons.arrow_back_rounded,
                        onPressed: widget.onBack,
                      ),
                      const SizedBox(width: 16),
                      Expanded(
                        child: Text(
                          widget.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 22,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                Positioned(
                  left: 28,
                  right: 28,
                  bottom: 18,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      RemoteTarget(
                        key: const ValueKey('tv-progress'),
                        label: '播放进度，左右键快进或后退十秒',
                        focusNode: _progress,
                        onPressed: widget.onTogglePlayback,
                        child: Column(
                          children: [
                            Stack(
                              children: [
                                LinearProgressIndicator(
                                  value: duration > 0
                                      ? (state.buffer.inMilliseconds /
                                                1000 /
                                                duration)
                                            .clamp(0, 1)
                                      : 0,
                                  minHeight: 5,
                                  color: Colors.white38,
                                  backgroundColor: Colors.white24,
                                ),
                                LinearProgressIndicator(
                                  value: duration > 0
                                      ? (position / duration).clamp(0, 1)
                                      : 0,
                                  minHeight: 5,
                                  backgroundColor: Colors.transparent,
                                ),
                              ],
                            ),
                            Row(
                              children: [
                                Text(
                                  '${formatPosition(position)} / ${formatPosition(duration)}',
                                  style: const TextStyle(fontSize: 16),
                                ),
                                const Spacer(),
                                const Text(
                                  '左右快进 · 确认暂停',
                                  style: TextStyle(
                                    fontSize: 14,
                                    color: Colors.white70,
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 8),
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            RemoteButton(
                              key: const ValueKey('tv-previous'),
                              label: '上一集',
                              icon: Icons.skip_previous_rounded,
                              onPressed: widget.onPrevious,
                            ),
                            RemoteButton(
                              key: const ValueKey('tv-play-pause'),
                              label: state.playing ? '暂停' : '播放',
                              icon: state.playing
                                  ? Icons.pause_rounded
                                  : Icons.play_arrow_rounded,
                              focusNode: _play,
                              onPressed: () {
                                widget.onTogglePlayback();
                                _scheduleHide();
                              },
                            ),
                            RemoteButton(
                              key: const ValueKey('tv-next'),
                              label: '下一集',
                              icon: Icons.skip_next_rounded,
                              onPressed: widget.onNext,
                            ),
                            RemoteButton(
                              key: const ValueKey('tv-episodes'),
                              label: '选集',
                              icon: Icons.grid_view_rounded,
                              focusNode: _episodes,
                              onPressed: () =>
                                  _openPanel(widget.onEpisodes, _episodes),
                            ),
                            RemoteButton(
                              key: const ValueKey('tv-diary'),
                              label: '播放日记',
                              icon: Icons.receipt_long_rounded,
                              focusNode: _diary,
                              onPressed: () async {
                                _hideTimer?.cancel();
                                setState(() => _panelOpen = true);
                                await DiaryService.showDiaryDialog(context);
                                if (mounted) {
                                  setState(() => _panelOpen = false);
                                  _focus(_diary);
                                  _scheduleHide();
                                }
                              },
                            ),
                            if (widget.enhancement != null)
                              AnimatedBuilder(
                                animation: widget.enhancement!,
                                builder: (_, _) {
                                  final enhancement = widget.enhancement!;
                                  if (!enhancement.canCompare) {
                                    return const SizedBox.shrink();
                                  }
                                  return RemoteButton(
                                    key: const ValueKey(
                                      'tv-enhancement-compare',
                                    ),
                                    label: enhancement.comparing
                                        ? '恢复增强'
                                        : '原画对比',
                                    icon: Icons.compare_rounded,
                                    onPressed: () {
                                      unawaited(enhancement.toggleCompare());
                                      _focus(_play);
                                      _scheduleHide();
                                    },
                                  );
                                },
                              ),
                            RemoteButton(
                              key: const ValueKey('tv-settings'),
                              label: '播放设置',
                              icon: Icons.tune_rounded,
                              focusNode: _settings,
                              onPressed: () =>
                                  _openPanel(widget.onSettings, _settings),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 6),
                      const Text(
                        '控制条隐藏后：左右快进 10 秒，上下或确认键显示控制条',
                        style: TextStyle(fontSize: 13, color: Colors.white70),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

