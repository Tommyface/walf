import 'dart:async';
import 'dart:io';

import 'package:media_kit/media_kit.dart'
    show
        Media,
        NativePlayer,
        Player,
        PlayerState,
        VideoParams;
import 'package:media_kit/src/models/player_log.dart';
import 'package:media_kit/src/models/player_stream.dart';
import 'package:media_kit/src/player/platform_player.dart';

import '../../domain/models.dart';
import 'weft_player.dart';

/// 桌面播放器：包住 `media_kit.Player`。
///
/// `media_kit/src/` 的三个私有路径只允许在本文件出现。它们导出的是
/// `PlayerLog` / `PlayerStream` / `PlatformPlayer`，均已由 `media_kit.dart`
/// 公共转出，这里保留显式私有 import 只是为了锁定 1.2.6 的路径面。

class MpvWeftPlayer implements WeftPlayer {
  MpvWeftPlayer(this._inner);

  final Player _inner;

  Player get inner => _inner;

  @override
  WeftPlayerStreams get stream => WeftPlayerStreams(
    position: position,
    duration: duration,
    buffer: buffer,
    buffering: buffering,
    playing: playing,
    completed: completed,
    rate: rate,
    volume: volume,
    videoParams: videoParams,
    log: log,
    error: error,
  );

  @override
  Stream<Duration> get position => _inner.stream.position;

  @override
  Stream<Duration> get duration => _inner.stream.duration;

  @override
  Stream<bool> get buffering => _inner.stream.buffering;

  @override
  Stream<String> get error => _inner.stream.error;

  @override
  Stream<bool> get playing => _inner.stream.playing;

  @override
  Stream<bool> get completed => _inner.stream.completed;

  @override
  Stream<Duration> get buffer => _inner.stream.buffer;

  @override
  Stream<double> get rate => _inner.stream.rate;

  @override
  Stream<double> get volume => _inner.stream.volume;

  @override
  Stream<VideoParams> get videoParams => _inner.stream.videoParams;

  @override
  Stream<PlayerLog> get log => _inner.stream.log;

  /// 私有类型的唯一出口，供需要完整流集合的桌面增强模块使用。
  PlayerStream get streams => _inner.stream;

  @override
  PlayerState get state => _inner.state;

  @override
  PlatformPlayer? get platform => _inner.platform;

  @override
  bool get supportsEnhancement =>
      platform is NativePlayer && Platform.isWindows;

  @override
  Future<void> load(
    PlaybackPlan plan, {
    required Duration start,
    required bool play,
  }) => _inner.open(
    Media(
      plan.url,
      httpHeaders: plan.headers,
      start: start > Duration.zero ? start : null,
    ),
    play: play,
  );

  @override
  Future<void> play() => _inner.play();

  @override
  Future<void> pause() => _inner.pause();

  @override
  Future<void> playOrPause() => _inner.playOrPause();

  @override
  Future<void> seek(Duration position) => _inner.seek(position);

  @override
  Future<void> setVolume(double volume) => _inner.setVolume(volume);

  @override
  Future<void> setRate(double rate) => _inner.setRate(rate);

  @override
  Future<void> stop() => _inner.stop();

  @override
  Future<void> applyTelevisionProfile() async {}

  @override
  Future<void> applyNetworkOptions(PlaybackPlan plan) async {
    final platform = _inner.platform;
    if (platform is! NativePlayer) return;
    await platform.setProperty(
      'demuxer-lavf-o',
      [
        'seg_max_retry=3',
        'strict=experimental',
        'allowed_extensions=ALL',
        plan.local
            ? 'protocol_whitelist=[file,crypto,data]'
            : 'protocol_whitelist=[http,https,tcp,tls,crypto,data,file]',
        if (plan.decryptionKey.isNotEmpty)
          'decryption_key=${plan.decryptionKey}',
      ].join(','),
    );
    await platform.setProperty('network-timeout', '20');
  }

  @override
  Future<void> dispose() => _inner.dispose();
}
