import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';

import '../../data/luna_exo_player.dart';
import '../../domain/models.dart';
import 'weft_player.dart';
import '../luna_2.dart';

/// Android 播放器：包住 `LunaExoPlayer`（video_player / Media3 实现）。
class ExoWeftPlayer implements WeftPlayer {
  ExoWeftPlayer(this._inner) {
    _revisionListener = () {
      final value = _inner.revision.value;
      if (value == _lastRevision) return;
      _lastRevision = value;
      _state = _inner.state;
      final position = _state.position;
      final duration = _state.duration;
      if (position != _lastPosition) {
        _position.add(position);
        _lastPosition = position;
      }
      if (duration != _lastDuration) {
        _duration.add(duration);
        _lastDuration = duration;
      }
      if (_state.buffering != _lastBuffering) {
        _buffering.add(_state.buffering);
        _lastBuffering = _state.buffering;
      }
      _playing.add(_state.playing);
      _completed.add(_state.completed);
      _rate.add(_state.rate);
      _volume.add(_state.volume);
    };
    _inner.revision.addListener(_revisionListener);
  }

  final LunaExoPlayer _inner;
  late final VoidCallback _revisionListener;

  final _position = StreamController<Duration>.broadcast();
  final _duration = StreamController<Duration>.broadcast();
  final _buffering = StreamController<bool>.broadcast();
  final _error = StreamController<String>.broadcast();
  final _playing = StreamController<bool>.broadcast();
  final _completed = StreamController<bool>.broadcast();
  final _rate = StreamController<double>.broadcast();
  final _volume = StreamController<double>.broadcast();

  PlayerState _state = const PlayerState();
  Duration _lastPosition = Duration.zero;
  Duration _lastDuration = Duration.zero;
  bool _lastBuffering = false;
  int _lastRevision = -1;
  bool _disposed = false;

  LunaExoPlayer get inner => _inner;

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
  Stream<Duration> get position => _position.stream;

  @override
  Stream<Duration> get duration => _duration.stream;

  @override
  Stream<bool> get buffering => _buffering.stream;

  @override
  Stream<String> get error => _error.stream;

  @override
  Stream<bool> get playing => _playing.stream;

  @override
  Stream<bool> get completed => _completed.stream;

  @override
  Stream<Duration> get buffer => _inner.stream.buffer;

  @override
  Stream<double> get rate => _rate.stream;

  @override
  Stream<double> get volume => _volume.stream;

  @override
  Stream<VideoParams> get videoParams => _inner.stream.videoParams;

  @override
  Stream<PlayerLog> get log => _inner.stream.log;

  @override
  PlayerState get state => _state;

  @override
  PlatformPlayer? get platform => _inner.platform;

  @override
  bool get supportsEnhancement => false;

  StreamSubscription<String>? _errorSubscription;

  @override
  Future<void> load(
    PlaybackPlan plan, {
    required Duration start,
    required bool play,
  }) async {
    if (_disposed) return;
    await _errorSubscription?.cancel();
    _errorSubscription = _inner.stream.error.listen(_error.add);
    await _inner.open(
      Media(
        plan.url,
        httpHeaders: plan.headers,
        start: start > Duration.zero ? start : null,
      ),
      play: play,
    );
  }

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
  Future<void> applyNetworkOptions(PlaybackPlan plan) async {}

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await _errorSubscription?.cancel();
    _inner.revision.removeListener(_revisionListener);
    await Future.wait([
      _position.close(),
      _duration.close(),
      _buffering.close(),
      _error.close(),
      _playing.close(),
      _completed.close(),
      _rate.close(),
      _volume.close(),
    ]);
    await _inner.dispose();
  }
}
