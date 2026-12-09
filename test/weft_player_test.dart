import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:weft/data/player/weft_player.dart';
import 'package:weft/domain/models.dart';

/// 最小假实现：只验证接口形状，不碰平台。
class _FakePlayer implements WeftPlayer {
  final positionC = StreamController<Duration>.broadcast();
  final durationC = StreamController<Duration>.broadcast();
  final bufferingC = StreamController<bool>.broadcast();
  final errorC = StreamController<String>.broadcast();
  final playingC = StreamController<bool>.broadcast();
  final completedC = StreamController<bool>.broadcast();
  final rateC = StreamController<double>.broadcast();
  final volumeC = StreamController<double>.broadcast();
  final videoParamsC = StreamController<VideoParams>.broadcast();
  final logC = StreamController<PlayerLog>.broadcast();

  final calls = <String>[];

  @override
  Future<void> load(
    PlaybackPlan plan, {
    required Duration start,
    required bool play,
  }) async => calls.add('load:${plan.url}:${start.inMilliseconds}:$play');

  @override
  Future<void> play() async => calls.add('play');

  @override
  Future<void> pause() async => calls.add('pause');

  @override
  Future<void> playOrPause() async => calls.add('playOrPause');

  @override
  Future<void> seek(Duration position) async => calls.add('seek');

  @override
  Future<void> setVolume(double volume) async => calls.add('setVolume');

  @override
  Future<void> setRate(double rate) async => calls.add('setRate');

  @override
  Future<void> stop() async => calls.add('stop');

  @override
  Future<void> dispose() async {
    calls.add('dispose');
    await Future.wait([
      positionC.close(), durationC.close(), bufferingC.close(), errorC.close(),
      playingC.close(), completedC.close(), rateC.close(), volumeC.close(),
      videoParamsC.close(), logC.close(),
    ]);
  }

  @override
  Stream<Duration> get position => positionC.stream;

  @override
  Stream<Duration> get duration => durationC.stream;

  @override
  Stream<bool> get buffering => bufferingC.stream;

  @override
  Stream<String> get error => errorC.stream;

  @override
  Stream<bool> get playing => playingC.stream;

  @override
  Stream<bool> get completed => completedC.stream;

  @override
  Stream<Duration> get buffer => durationC.stream;

  @override
  Stream<double> get rate => rateC.stream;

  @override
  Stream<double> get volume => volumeC.stream;

  @override
  Stream<VideoParams> get videoParams => videoParamsC.stream;

  @override
  Stream<PlayerLog> get log => logC.stream;

  @override
  PlayerState get state => const PlayerState();

  @override
  PlatformPlayer? get platform => null;

  @override
  bool get supportsEnhancement => false;

  @override
  Future<void> applyTelevisionProfile() async => calls.add('tv');

  @override
  Future<void> applyNetworkOptions(PlaybackPlan plan) async =>
      calls.add('network');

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
}

void main() {
  test('接口十四个成员都能被独立实现', () async {
    final player = _FakePlayer();
    final plan = PlaybackPlan(url: 'https://example.test/v.m3u8');
    await player.load(
      plan,
      start: const Duration(seconds: 3),
      play: true,
    );
    await player.play();
    await player.pause();
    await player.playOrPause();
    await player.seek(const Duration(seconds: 5));
    await player.setVolume(0.5);
    await player.setRate(1.5);
    await player.applyTelevisionProfile();
    await player.applyNetworkOptions(plan);
    await player.stop();
    await player.dispose();

    expect(player.calls, [
      'load:https://example.test/v.m3u8:3000:true',
      'play', 'pause', 'playOrPause', 'seek', 'setVolume', 'setRate',
      'tv', 'network', 'stop', 'dispose',
    ]);
  });

  test('复合流集合与单条流指向同一源', () async {
    final player = _FakePlayer();
    var seen = 0;
    final sub = player.stream.position.listen((_) => seen++);
    player.positionC.add(const Duration(seconds: 1));
    await Future<void>.delayed(Duration.zero);
    expect(seen, 1);
    await sub.cancel();
    await player.dispose();
  });

  test('state / platform / supportsEnhancement 都是接口成员', () {
    final WeftPlayer player = _FakePlayer();
    expect(player.state.position, Duration.zero);
    expect(player.platform, isNull);
    expect(player.supportsEnhancement, isFalse);
  });
}

