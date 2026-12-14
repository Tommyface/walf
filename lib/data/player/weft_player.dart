import 'dart:async';

import 'package:media_kit/media_kit.dart';

import '../../domain/models.dart';

/// 播控层唯一依赖的播放器契约。
///
/// 平台差异、私有 import、mpv 属性设置全部挡在实现后面；
/// `player_screen` 及三个播控组件只认这个接口。
abstract interface class WeftPlayer {
  Future<void> load(
    PlaybackPlan plan, {
    required Duration start,
    required bool play,
  });

  Future<void> play();

  Future<void> pause();

  Future<void> playOrPause();

  Future<void> seek(Duration position);

  Future<void> setVolume(double volume);

  Future<void> setRate(double rate);

  Future<void> stop();

  Future<void> dispose();

  /// 复合流集合，形状与 media_kit 的 `player.stream` 一致。
  WeftPlayerStreams get stream;

  Stream<Duration> get position;

  Stream<Duration> get duration;

  Stream<bool> get buffering;

  Stream<String> get error;

  /// 播控 UI 与画质增强还需要这几条流，一并纳入契约，
  /// 免得调用方为了拿 `videoParams` 回头 import 实现细节。
  Stream<bool> get playing;

  Stream<bool> get completed;

  Stream<Duration> get buffer;

  Stream<double> get rate;

  Stream<double> get volume;

  Stream<VideoParams> get videoParams;

  Stream<PlayerLog> get log;

  PlayerState get state;

  PlatformPlayer? get platform;

  /// 只有桌面实现支持画质增强；Android 返回 false。
  bool get supportsEnhancement;

  /// Android 电视的 mpv 属性预设，桌面实现是空操作。
  Future<void> applyTelevisionProfile();

  /// HLS AES / 协议白名单等网络参数，桌面实现落到 mpv，Android 由 Exo 自行处理。
  Future<void> applyNetworkOptions(PlaybackPlan plan);
}

/// 复合流集合。UI 里到处写 `player.stream.position`，保留这层形状，
/// 免得为了换播放器实现去改 200 多处调用。
class WeftPlayerStreams {
  const WeftPlayerStreams({
    required this.position,
    required this.duration,
    required this.buffer,
    required this.buffering,
    required this.playing,
    required this.completed,
    required this.rate,
    required this.volume,
    required this.videoParams,
    required this.log,
    required this.error,
  });

  final Stream<Duration> position;
  final Stream<Duration> duration;
  final Stream<Duration> buffer;
  final Stream<bool> buffering;
  final Stream<bool> playing;
  final Stream<bool> completed;
  final Stream<double> rate;
  final Stream<double> volume;
  final Stream<VideoParams> videoParams;
  final Stream<PlayerLog> log;
  final Stream<String> error;
}

/// 播放器的构造结果：播放器 + 桌面视频控制器（Android 为 null）。
class WeftPlayerBundle {
  const WeftPlayerBundle({required this.player, this.videoController});

  final WeftPlayer player;
  final Object? videoController;
}
