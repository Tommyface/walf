part of 'video_enhancement.dart';

extension VenhMonitor on VideoEnhancementController {
  void _startMonitor() {
    if (_closed ||
        !_initialized ||
        _monitoring != null ||
        _circuitOpen ||
        !_foreground ||
        !_ready ||
        _preferences.mode == VideoEnhancementMode.off)
      return;
    final future = _monitor();
    _monitoring = future;
    unawaited(
      future.whenComplete(() {
        if (identical(_monitoring, future)) _monitoring = null;
      }),
    );
  }

  Future<void> _readPower() async {
    try {
      final value = await _device
          .invokeMapMethod<String, dynamic>('playbackPower')
          .timeout(const Duration(seconds: 2));
      if (!_closed && value != null)
        _power = VideoEnhancementPower.fromMap(value);
    } catch (_) {}
  }

  Future<void> _monitor() async {
    try {
      await _readPower();
      if (_closed || !_initialized || _circuitOpen || _applyingBackend != null)
        return;
      final oldCapabilities = (_gpu, _luma, _hardware, _opaque8Bit);
      _readCapabilities();
      if (oldCapabilities != (_gpu, _luma, _hardware, _opaque8Bit)) _schedule();
      if (!_ready || !_foreground) return;
      final selected = _applied;
      if (selected == null) {
        _schedule();
        return;
      }
      final reassessed = chooseVideoEnhancement(
        preferences: _preferences,
        parameters: player.state.videoParams,
        viewport: _viewport,
        ready: true,
        android: Platform.isAndroid,
        television: _television,
        gpu: _gpu,
        luma: _luma,
        hardware: _hardware,
        animation: animation,
        power: _power,
        rate: player.state.rate,
        costLimit: _costLimit,
        rejected: _rejected,
        opaque8Bit: _opaque8Bit,
      );
      if (!_comparing && reassessed != selected) {
        if (reassessed.backend.cost < selected.backend.cost &&
            (_power.thermalStatus >= 2 || (_power.headroom ?? 0) >= .85)) {
          _costLimit = math.min(_costLimit, reassessed.backend.cost);
          _downgradeReason = '本集已因温控降低增强';
        }
        _schedule();
        return;
      }
      if (selected.backend == VideoEnhancementBackend.original) return;
      final passes = _mpv!.read('vo-passes');
      final fresh = passes is Map && passes['fresh'] is List
          ? passes['fresh'] as List
          : const [];
      final descriptions = fresh
          .whereType<Map>()
          .map((item) => item['desc']?.toString() ?? '')
          .join('\n');
      final actual = _output!.actualSize;
      final surface = _mpv!.read('osd-dimensions');
      final surfaceWidth = surface is Map ? surface['w'] : null;
      final surfaceHeight = surface is Map ? surface['h'] : null;
      final sizeMatches =
          actual != null &&
          selected.output != null &&
          (actual.width - selected.output!.width).abs() <= 2 &&
          (actual.height - selected.output!.height).abs() <= 2 &&
          surfaceWidth is num &&
          surfaceHeight is num &&
          (surfaceWidth - selected.output!.width).abs() <= 2 &&
          (surfaceHeight - selected.output!.height).abs() <= 2;
      final effectFound = switch (selected.backend) {
        VideoEnhancementBackend.ravu => descriptions.contains(
          _luma ? 'RAVU-Lite-AR (step2' : 'RAVU (step4',
        ),
        VideoEnhancementBackend.anime =>
          descriptions.contains('Anime4K') &&
              descriptions.contains('Depth-to-Space'),
        VideoEnhancementBackend.fsrcnnx =>
          descriptions.contains('feature map') &&
              descriptions.contains('aggregation'),
        VideoEnhancementBackend.hardware => _hardwareFramesChanged(selected),
        _ => _gpu,
      };
      final wasConfirmed = _confirmed;
      if (sizeMatches && effectFound) {
        _confirmed = true;
        _confirmationMisses = 0;
      } else if (player.state.playing && !player.state.buffering) {
        _confirmed = false;
        _confirmationMisses++;
        if (_confirmationMisses >= 5) {
          _failBackend(
            VideoEnhancementFailure(
              sizeMatches ? 'render-pass' : 'output-size',
            ),
          );
          return;
        }
      }
      _publishStatus();
      if (wasConfirmed != _confirmed && !_closed) notifyListeners();
      _watchPerformance(selected, fresh);
    } catch (_) {
      if (!_closed) {
        _previousDrops = null;
        _previousSample = null;
      }
    }
  }

  bool _hardwareFramesChanged(VideoEnhancementDecision selected) {
    final output = _mpv!.read('video-out-params');
    final filters = _mpv!.read('vf');
    if (output is! Map || filters is! List || selected.output == null)
      return false;
    final width = (output['w'] as num?)?.toDouble() ?? 0;
    final height = (output['h'] as num?)?.toDouble() ?? 0;
    return filters.any(
          (item) =>
              item is Map &&
              item['label'] == _filterLabel &&
              item['enabled'] != false,
        ) &&
        (width - selected.output!.width).abs() <= 4 &&
        (height - selected.output!.height).abs() <= 4;
  }

  bool _isOwnPass(
    String description,
    VideoEnhancementBackend backend,
  ) => switch (backend) {
    VideoEnhancementBackend.ravu => description.contains('RAVU'),
    VideoEnhancementBackend.anime => description.contains('Anime4K'),
    VideoEnhancementBackend.fsrcnnx => RegExp(
      r'feature map [12]|mapping [1-4]_[12]|sub-band residuals [12]|sub-pixel convolution 1|aggregation',
    ).hasMatch(description),
    _ => false,
  };

  void _watchPerformance(VideoEnhancementDecision selected, List fresh) {
    final now = DateTime.now();
    final state = player.state;
    if (!_confirmed ||
        !state.playing ||
        state.buffering ||
        _comparing ||
        state.rate > 1.01 ||
        now.isBefore(_ignorePerformanceUntil)) {
      _previousSample = null;
      _previousDrops = null;
      _overloadedSince = null;
      return;
    }
    var fpsValue = _mpv!.read('container-fps');
    if (fpsValue is! num || fpsValue <= 0) {
      fpsValue = _mpv!.read('estimated-vf-fps');
    }
    final fps = fpsValue is num ? fpsValue.toDouble() : 0.0;
    if (!fps.isFinite || fps <= 0 || fps > 240) return;
    var ownMs = 0.0;
    var timed = false;
    for (final pass in fresh.whereType<Map>()) {
      if (!_isOwnPass(pass['desc']?.toString() ?? '', selected.backend))
        continue;
      final last = pass['last'];
      if (last is num && last >= 0) {
        ownMs += last / 1000000;
        timed = true;
      }
    }
    if (timed && ownMs.isFinite) {
      _renderSamples.add(ownMs);
      if (_renderSamples.length > 20) _renderSamples.removeAt(0);
    }
    final samples = [..._renderSamples]..sort();
    final p95 = samples.isEmpty
        ? 0.0
        : samples[((samples.length - 1) * .95).ceil()];
    var overloaded = samples.length >= 5 && p95 > 1000 / fps / state.rate * .25;
    final rawDrops = _mpv!.read('frame-drop-count');
    if (rawDrops is num) {
      final drops = rawDrops.toInt();
      final previous = _previousDrops;
      final previousTime = _previousSample;
      if (previous != null && previousTime != null && drops >= previous) {
        final seconds = now.difference(previousTime).inMilliseconds / 1000;
        if (seconds >= 1 && seconds <= 5) {
          overloaded = overloaded || (drops - previous) / (fps * seconds) > .01;
        }
      }
      _previousDrops = drops;
      _previousSample = now;
    }
    if (!overloaded) {
      _overloadedSince = null;
      return;
    }
    _overloadedSince ??= now;
    if (now.difference(_overloadedSince!) < const Duration(seconds: 10)) return;
    _costLimit = math.min(
      _costLimit,
      selected.backend == VideoEnhancementBackend.hardware
          ? 2
          : selected.backend.cost - 1,
    );
    _downgradeReason = '本集已为保持流畅降低增强';
    ignorePerformance();
    _schedule(immediate: true);
  }

  void _publishStatus() {
    final selected = _applied;
    if (selected == null) return;
    if (_comparing) {
      _setStatus('原画对比中');
    } else if (selected.backend == VideoEnhancementBackend.original) {
      _setStatus(
        _lastFailure.isNotEmpty && _preferences.mode != VideoEnhancementMode.off
            ? '增强不可用，已恢复原画'
            : selected.reason,
      );
    } else if (!_confirmed) {
      _setStatus('正在确认${selected.backend.label}');
    } else if (selected.backend == VideoEnhancementBackend.hardware) {
      _setStatus('硬件增强已接入，驱动效果以对比为准');
    } else {
      _setStatus(
        [
          selected.backend.label,
          selected.reason,
        ].where((item) => item.isNotEmpty).join(' · '),
      );
    }
  }
}
