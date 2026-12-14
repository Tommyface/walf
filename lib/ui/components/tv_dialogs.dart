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

class TelevisionEpisodeDialog extends StatelessWidget {
  const TelevisionEpisodeDialog({
    super.key,
    required this.episodes,
    required this.currentIndex,
  });
  final List<Episode> episodes;
  final int currentIndex;

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text('选集 · 共 ${episodes.length} 集'),
    content: SizedBox(
      width: 700,
      height: MediaQuery.sizeOf(context).height * .55,
      child: LayoutBuilder(
        builder: (context, constraints) => RemoteGrid(
          itemKeys: episodes.map((episode) => '${episode.number}').toList(),
          columns: ((constraints.maxWidth - 12) / 96).floor().clamp(1, 8),
          itemExtent: 64,
          initialIndex: currentIndex,
          autofocus: true,
          padding: const EdgeInsets.all(6),
          itemBuilder: (_, index, node, onFocus) => RemoteEpisodeButton(
            key: ValueKey('tv-select-episode-${episodes[index].number}'),
            number: episodes[index].number,
            vip: episodes[index].vip,
            current: index == currentIndex,
            focusNode: node,
            onFocus: onFocus,
            onPressed: () => Navigator.pop(context, index),
          ),
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('返回播放'),
      ),
    ],
  );
}

class TelevisionPlaybackSetting {
  const TelevisionPlaybackSetting({
    this.speed,
    this.quality,
    this.autoAdvance,
    this.danmaku,
    this.preload,
    this.enhancement,
  });
  final double? speed;
  final int? quality;
  final bool? autoAdvance;
  final bool? danmaku;
  final bool? preload;
  final VideoEnhancementPreferences? enhancement;
}

class TelevisionSettingsDialog extends StatelessWidget {
  const TelevisionSettingsDialog({
    super.key,
    required this.speed,
    required this.quality,
    required this.qualities,
    required this.favorite,
    required this.onFavorite,
    this.autoAdvance = true,
    this.danmaku = true,
    this.showDanmaku = false,
    this.danmakuStatus = '',
    this.onRetryDanmaku,
    this.preload = true,
    this.preloadStatus = '',
    this.enhancement,
    this.onCompareEnhancement,
  });
  final double speed;
  final int quality;
  final List<int> qualities;
  final bool favorite;
  final VoidCallback onFavorite;
  final bool autoAdvance;
  final bool danmaku;
  final bool showDanmaku;
  final String danmakuStatus;
  final VoidCallback? onRetryDanmaku;
  final bool preload;
  final String preloadStatus;
  final VideoEnhancementController? enhancement;
  final VoidCallback? onCompareEnhancement;

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('播放设置'),
    content: SizedBox(
      width: 640,
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('倍速', style: TextStyle(fontSize: 18)),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final value in playbackSpeeds)
                  RemoteButton(
                    key: ValueKey('tv-speed-$value'),
                    label: '${value}x',
                    autofocus: value == speed,
                    selected: value == speed,
                    onPressed: () => Navigator.pop(
                      context,
                      TelevisionPlaybackSetting(speed: value),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 20),
            const Text('清晰度', style: TextStyle(fontSize: 18)),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final value in [
                  0,
                  ...qualities.where((value) => value > 0).toSet(),
                ])
                  RemoteButton(
                    key: ValueKey('tv-quality-$value'),
                    label: value == 0 ? '自动（优先高清）' : '${value}P',
                    selected: value == quality,
                    onPressed: () => Navigator.pop(
                      context,
                      TelevisionPlaybackSetting(quality: value),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 20),
            if (enhancement != null)
              VideoEnhancementSettings(
                controller: enhancement!,
                television: true,
                onChanged: (value) => Navigator.pop(
                  context,
                  TelevisionPlaybackSetting(enhancement: value),
                ),
                onCompare: onCompareEnhancement ?? () {},
              ),
            if (showDanmaku) ...[
              RemoteButton(
                key: const ValueKey('tv-danmaku-enabled'),
                label: danmaku ? '弹幕：开' : '弹幕：关',
                onPressed: () => Navigator.pop(
                  context,
                  TelevisionPlaybackSetting(danmaku: !danmaku),
                ),
              ),
              const SizedBox(height: 8),
              Text(danmakuStatus, style: const TextStyle(fontSize: 14)),
              if (onRetryDanmaku != null)
                RemoteButton(
                  key: const ValueKey('tv-danmaku-retry'),
                  label: '重试弹幕',
                  onPressed: onRetryDanmaku,
                ),
              const SizedBox(height: 20),
            ],
            RemoteButton(
              key: const ValueKey('tv-auto-advance'),
              label: autoAdvance ? '自动连播：开' : '自动连播：关',
              onPressed: () => Navigator.pop(
                context,
                TelevisionPlaybackSetting(autoAdvance: !autoAdvance),
              ),
            ),
            const SizedBox(height: 16),
            RemoteButton(
              key: const ValueKey('tv-preload-enabled'),
              label: preload ? '下一集预加载：开' : '下一集预加载：关',
              onPressed: () => Navigator.pop(
                context,
                TelevisionPlaybackSetting(preload: !preload),
              ),
            ),
            const SizedBox(height: 8),
            Text(preloadStatus, style: const TextStyle(fontSize: 14)),
            const SizedBox(height: 20),
            RemoteButton(
              label: favorite ? '取消追剧' : '加入追剧',
              icon: favorite
                  ? Icons.bookmark_rounded
                  : Icons.bookmark_border_rounded,
              onPressed: () {
                onFavorite();
                Navigator.pop(context);
              },
            ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('返回播放'),
      ),
    ],
  );
}
