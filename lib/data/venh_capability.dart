part of 'video_enhancement.dart';

extension VenhCapability on VideoEnhancementController {
  Future<void> _initialize() async {
    try {
      await _mpv!.initialize();
      if (_closed) return;
      await _output!.initialize();
      if (_closed) return;
      _initialized = true;
      await _readPower();
      _readCapabilities();
      _schedule();
    } catch (_) {
      if (!_closed) _setStatus('增强初始化失败，继续原画播放');
    }
  }

  void setViewport(Size pixels, {required bool television}) {
    if (_closed || !supported) return;
    if (_viewport == pixels && _television == television) return;
    _viewport = pixels;
    _television = television;
    ignorePerformance();
    _schedule();
  }

  void setForeground(bool value) {
    if (_closed || _foreground == value) return;
    _foreground = value;
    ignorePerformance();
    _schedule(immediate: true);
  }

  void suspend() {
    if (_closed) return;
    _ready = false;
    _comparing = false;
    _revision++;
    _schedule(immediate: true);
  }

  void _readCapabilities() {
    if (_closed || !_initialized) return;
    final native = _mpv!;
    final vo = native.read('current-vo')?.toString() ?? '';
    final hwdec = native.read('hwdec-current')?.toString() ?? '';
    final version = native.read('mpv-version')?.toString() ?? '';
    final versionNumber = RegExp(r'\bv?0\.(\d+)\.').firstMatch(version);
    final recentMpv =
        versionNumber != null && (int.tryParse(versionNumber[1]!) ?? 0) >= 39;
    final passes = native.read('vo-passes');
    _gpu =
        !_softwareRenderer &&
        (vo == 'gpu' ||
            vo == 'libmpv' && (_renderer.isNotEmpty || passes is Map));
    final parameters = player.state.videoParams;
    final format = videoEnhancementPixelFormat(parameters);
    _luma =
        !(Platform.isAndroid && hwdec == 'mediacodec') &&
        (format.startsWith('yuv') || format == 'nv12' || format == 'nv21');
    _opaque8Bit = false;
    if (Platform.isAndroid && hwdec == 'mediacodec' && format == 'mediacodec') {
      final tracks = native.read('track-list');
      if (tracks is List) {
        for (final track in tracks.whereType<Map>()) {
          if (track['type'] != 'video' || track['selected'] != true) continue;
          final codec = track['codec']?.toString().toLowerCase() ?? '';
          final profile =
              track['codec-profile']?.toString().toLowerCase() ?? '';
          _opaque8Bit =
              codec == 'h264' &&
                  {
                    'baseline',
                    'constrained baseline',
                    'main',
                    'extended',
                    'high',
                    'constrained high',
                  }.contains(profile) ||
              codec == 'hevc' &&
                  {'main', 'main still picture'}.contains(profile);
          break;
        }
      }
    }
    _hardware =
        Platform.isWindows &&
        _gpu &&
        recentMpv &&
        (_vendor == 'nvidia' || _vendor == 'intel') &&
        hwdec == 'd3d11va' &&
        (format == 'nv12' || format == 'yuv420p');
  }
}
