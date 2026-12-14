import 'dart:async';
import 'dart:io';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:video_player/video_player.dart';
import './diary_service.dart';

/// 模拟与 media_kit.PlayerStream 接口对齐的流集合
class LunaPlayerStreams implements PlayerStream {
  final StreamController<Duration> positionController = StreamController<Duration>.broadcast();
  final StreamController<Duration> durationController = StreamController<Duration>.broadcast();
  final StreamController<Duration> bufferController = StreamController<Duration>.broadcast();
  final StreamController<bool> playingController = StreamController<bool>.broadcast();
  final StreamController<bool> bufferingController = StreamController<bool>.broadcast();
  final StreamController<bool> completedController = StreamController<bool>.broadcast();
  final StreamController<String> errorController = StreamController<String>.broadcast();
  final StreamController<double> volumeController = StreamController<double>.broadcast();
  final StreamController<double> rateController = StreamController<double>.broadcast();
  final StreamController<VideoParams> videoParamsController = StreamController<VideoParams>.broadcast();
  final StreamController<PlayerLog> logController = StreamController<PlayerLog>.broadcast();
  final StreamController<double> pitchController = StreamController<double>.broadcast();

  @override
  Stream<Duration> get position => positionController.stream;

  @override
  Stream<Duration> get duration => durationController.stream;

  @override
  Stream<Duration> get buffer => bufferController.stream;

  @override
  Stream<bool> get playing => playingController.stream;

  @override
  Stream<bool> get buffering => bufferingController.stream;

  @override
  Stream<bool> get completed => completedController.stream;

  @override
  Stream<String> get error => errorController.stream;

  @override
  Stream<double> get volume => volumeController.stream;

  @override
  Stream<double> get rate => rateController.stream;

  @override
  Stream<VideoParams> get videoParams => videoParamsController.stream;

  @override
  Stream<PlayerLog> get log => logController.stream;

  @override
  Stream<double> get pitch => pitchController.stream;

  void dispose() {
    positionController.close();
    durationController.close();
    bufferController.close();
    playingController.close();
    bufferingController.close();
    completedController.close();
    errorController.close();
    volumeController.close();
    rateController.close();
    videoParamsController.close();
    logController.close();
    pitchController.close();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.isGetter) {
      return const Stream<dynamic>.empty();
    }
    return null;
  }
}
