import 'player/weft_player.dart';
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import './video_enhancement_assets.dart';
import './video_enhancement_mpv.dart';
import './video_enhancement_policy.dart';
import './video_enhancement_preferences.dart';
import './video_output_size.dart';


part 'venh_apply.dart';
part 'venh_capability.dart';
part 'venh_log.dart';
part 'venh_monitor.dart';

class VideoEnhancementController extends ChangeNotifier {
  VideoEnhancementController({
    required this.player,
    required VideoController? video,
    required VideoEnhancementPreferences preferences,
    required String category,
    required List<String> tags,
  }) : _preferences = preferences,
       _animationHint = videoHasAnimationTags(category, tags) {
    final native = player.platform;
    supported = video != null && native is NativePlayer && Platform.isWindows;
    if (!supported) {
      _status = '当前平台暂不支持画质增强';
      return;
    }
    _mpv = VideoEnhancementMpv(native as NativePlayer);
    _output = VideoOutputSizeAdapter(video!, onFailure: _outputFailed);
    _subscriptions.add(player.stream.log.listen(_onLog));
    _subscriptions.add(player.stream.videoParams.listen((_) => _schedule()));
    _subscriptions.add(
      player.stream.rate.listen((_) {
        _ignorePerformanceUntil = DateTime.now().add(
          const Duration(seconds: 5),
        );
        _schedule();
      }),
    );
    _subscriptions.add(
      player.stream.buffering.listen((buffering) {
        if (buffering) ignorePerformance();
      }),
    );
    _initialization = _initialize();
    _timer = Timer.periodic(const Duration(seconds: 2), (_) => _startMonitor());
  }

  static const _device = MethodChannel('duanju/device');
  static const _filterLabel = 'duanju_vsr';
  final WeftPlayer player;
  late final bool supported;
  final bool _animationHint;
  VideoEnhancementPreferences _preferences;
  VideoEnhancementMpv? _mpv;
  VideoOutputSizeAdapter? _output;
  Future<void>? _initialization;
  Future<void>? _monitoring;
  Future<void>? _closing;
  Future<void> _tail = Future<void>.value();
  final _subscriptions = <StreamSubscription<dynamic>>[];
  final _ownedShaders = <String>{};
  final _originalOptions = <String, String>{};
  final _appliedOptions = <String, String>{};
  final _rejected = <VideoEnhancementBackend>{};
  final _renderSamples = <double>[];
  final _recentEnhancementErrors = <String>{};
  Timer? _timer;
  Timer? _debounce;
  int _revision = 0;
  int _costLimit = 4;
  int _confirmationMisses = 0;
  int _failureCount = 0;
  int? _previousDrops;
  DateTime? _previousSample;
  DateTime? _overloadedSince;
  DateTime _ignorePerformanceUntil = DateTime.fromMillisecondsSinceEpoch(0);
  VideoEnhancementPower _power = const VideoEnhancementPower();
  VideoEnhancementDecision? _applied;
  VideoEnhancementBackend? _applyingBackend;
  bool _ready = false;
  bool _initialized = false;
  bool _foreground = true;
  bool _television = false;
  bool _closed = false;
  bool _comparing = false;
  bool _confirmed = false;
  bool _gpu = false;
  bool _luma = false;
  bool _opaque8Bit = false;
  bool _hardware = false;
  bool _softwareRenderer = false;
  bool _circuitOpen = false;
  String _renderer = '';
  String _vendor = '';
  String _status = '画质增强已关闭';
  String _downgradeReason = '';
  String _lastFailure = '';
  Size _viewport = Size.zero;

  VideoEnhancementPreferences get preferences => _preferences;
  bool get comparing => _comparing;
  bool get canCompare =>
      supported &&
      _ready &&
      _foreground &&
      !_circuitOpen &&
      _preferences.mode != VideoEnhancementMode.off &&
      (_comparing || (_applied?.backend.cost ?? 0) > 0);
  bool get animation => switch (_preferences.content) {
    VideoEnhancementContent.automatic => _animationHint,
    VideoEnhancementContent.animation => true,
    VideoEnhancementContent.general => false,
  };
  String get status => _status;
  String get contentLabel => animation ? '当前按动漫增强' : '当前按通用画面增强';
  String get detail {
    final source = videoDisplaySize(player.state.videoParams);
    final output = _applied?.output;
    final dimensions = source != null && output != null
        ? '${source.width.round()}×${source.height.round()} → ${output.width.round()}×${output.height.round()}'
        : '';
    return [
      dimensions,
      if (_downgradeReason.isNotEmpty) _downgradeReason,
    ].where((item) => item.isNotEmpty).join(' · ');
  }


  void setPreferences(VideoEnhancementPreferences value) {
    if (_closed || value == _preferences) return;
    _preferences = value;
    _comparing = false;
    _costLimit = 4;
    _rejected.clear();
    _downgradeReason = '';
    _lastFailure = '';
    _failureCount = 0;
    _circuitOpen = false;
    _schedule(immediate: true);
    notifyListeners();
  }

  Future<void> beforeMedia() async {
    if (_closed || !supported) return;
    _ready = false;
    _comparing = false;
    _revision++;
    _debounce?.cancel();
    _costLimit = 4;
    _downgradeReason = '';
    _lastFailure = '';
    _previousDrops = null;
    _previousSample = null;
    _renderSamples.clear();
    _recentEnhancementErrors.clear();
    _failureCount = 0;
    _circuitOpen = false;
    ignorePerformance();
    await _enqueue(() async {
      await _initialization;
      if (_closed || !_initialized) return;
      _clearEffects();
      await _output!.setTarget(null);
      _applied = null;
      _confirmed = false;
    });
  }

  void mediaReady() {
    if (_closed) return;
    _ready = true;
    ignorePerformance();
    _schedule();
  }

  void ignorePerformance() {
    _ignorePerformanceUntil = DateTime.now().add(const Duration(seconds: 6));
    _overloadedSince = null;
    _renderSamples.clear();
    _previousDrops = null;
    _previousSample = null;
  }

  Future<void> toggleCompare() async {
    if (!canCompare || _closed) return;
    _comparing = !_comparing;
    ignorePerformance();
    _schedule(immediate: true);
    notifyListeners();
    await _tail;
  }

  Future<void> close() => _closing ??= _close();

  Future<void> _close() async {
    if (_closed) return;
    _closed = true;
    _revision++;
    _timer?.cancel();
    _debounce?.cancel();
    for (final subscription in _subscriptions) {
      await subscription.cancel();
    }
    await _initialization;
    await _tail;
    await _monitoring;
    await _output?.close();
    if (_mpv != null) _mpv!.closed = true;
    super.dispose();
  }
}
