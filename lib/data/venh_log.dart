part of 'video_enhancement.dart';

extension VenhLog on VideoEnhancementController {
  void _onLog(PlayerLog log) {
    if (_closed) return;
    final prefix = log.prefix.toLowerCase();
    final text = log.text.toLowerCase();
    if ((prefix.contains('vo/') || prefix.contains('libmpv')) &&
        (text.contains('gl_renderer') ||
            text.contains('gl_vendor') ||
            text.contains('gl renderer') ||
            text.contains('gl vendor'))) {
      if (text.contains('renderer')) {
        _renderer = log.text.length <= 512
            ? log.text
            : log.text.substring(0, 512);
        _vendor = text.contains('nvidia')
            ? 'nvidia'
            : text.contains('intel')
            ? 'intel'
            : '';
      }
      _softwareRenderer =
          _softwareRenderer ||
          RegExp(
            r'swiftshader|llvmpipe|softpipe|software rasterizer|microsoft basic',
          ).hasMatch(text);
      _schedule();
    }
    final active = _applyingBackend ?? _applied?.backend;
    if (active == null ||
        active == VideoEnhancementBackend.original ||
        _circuitOpen)
      return;
    final graphics =
        prefix.contains('d3d11vpp') ||
        prefix.contains(_filterLabel) ||
        prefix.contains('vo/gpu') ||
        prefix.contains('vo/libmpv');
    final failed =
        log.level == 'error' ||
        log.level == 'fatal' ||
        log.level == 'warn' &&
            RegExp(r'fail|error|unsupported|disabled').hasMatch(text);
    if (graphics && failed) {
      if (_recentEnhancementErrors.length >= 16)
        _recentEnhancementErrors.clear();
      _recentEnhancementErrors.add(log.text.trim());
      _failBackend(const VideoEnhancementFailure('render'));
    }
  }

  bool handlePlaybackError(String text) {
    if (_closed || !supported) return false;
    final value = text.trim();
    final active = (_applyingBackend ?? _applied?.backend)?.cost ?? 0;
    final owned =
        _recentEnhancementErrors.contains(value) ||
        active > 0 &&
            RegExp(
              r'd3d11vpp|duanju_vsr|glsl.shaders|shader.*compil|compil.*shader',
              caseSensitive: false,
            ).hasMatch(value);
    if (!owned) return false;
    _failBackend(const VideoEnhancementFailure('render'));
    return true;
  }

  void _outputFailed() {
    if (_closed || _costLimit == 0) return;
    _costLimit = 0;
    _failBackend(const VideoEnhancementFailure('output-size'));
  }

  void _failBackend(Object error, {VideoEnhancementBackend? backend}) {
    if (_closed || _circuitOpen) return;
    final failed = backend ?? _applyingBackend ?? _applied?.backend;
    _failureCount++;
    _applyingBackend = null;
    if (failed != null) _rejected.add(failed);
    if (failed == VideoEnhancementBackend.scaling ||
        failed == VideoEnhancementBackend.original ||
        error is VideoEnhancementFailure && error.stage == 'output-size') {
      _costLimit = 0;
    }
    _lastFailure = error is VideoEnhancementFailure ? error.stage : 'resource';
    _downgradeReason = '增强不可用，已自动回退';
    _applied = null;
    _confirmed = false;
    _setStatus('正在恢复原画播放');
    if (_failureCount >= 4 || failed == VideoEnhancementBackend.original) {
      _circuitOpen = true;
      _costLimit = 0;
      _revision++;
      _debounce?.cancel();
      unawaited(
        _enqueue(() async {
          try {
            _clearEffects();
            await _output?.setTarget(null);
            if (_closed) return;
            _applied = const VideoEnhancementDecision(
              VideoEnhancementBackend.original,
              null,
              '增强不可用，已恢复原画',
            );
            _setStatus('增强不可用，已恢复原画');
          } catch (_) {
            _setStatus('增强已停用，请重新打开本集');
          }
        }),
      );
      return;
    }
    _schedule(immediate: true);
  }
}
