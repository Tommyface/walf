part of 'video_enhancement.dart';

extension VenhApply on VideoEnhancementController {
  void _schedule({bool immediate = false}) {
    if (_closed || !supported || _circuitOpen) return;
    final revision = ++_revision;
    _debounce?.cancel();
    if (immediate) {
      unawaited(_enqueue(() => _apply(revision)));
    } else {
      _debounce = Timer(const Duration(milliseconds: 220), () {
        unawaited(_enqueue(() => _apply(revision)));
      });
    }
  }

  Future<void> _enqueue(Future<void> Function() work) {
    final next = _tail.then((_) async {
      if (_closed) return;
      try {
        await work();
      } catch (error) {
        if (!_closed) _failBackend(error);
      }
    });
    _tail = next.catchError((Object _) {});
    return _tail;
  }

  Future<void> _apply(int revision) async {
    await _initialization;
    if (_closed || !_initialized || revision != _revision) return;
    _readCapabilities();
    final decision = chooseVideoEnhancement(
      preferences: _preferences,
      parameters: player.state.videoParams,
      viewport: _viewport,
      ready: _ready && _foreground,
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
    final selected = _comparing && canCompare
        ? VideoEnhancementDecision(
            VideoEnhancementBackend.original,
            decision.output,
            '原画对比中',
          )
        : decision;
    if (selected == _applied) {
      _publishStatus();
      return;
    }
    _applyingBackend = selected.backend;
    try {
      final shader = switch (selected.backend) {
        VideoEnhancementBackend.ravu =>
          _luma
              ? VideoEnhancementAssets.ravuLuma
              : VideoEnhancementAssets.ravuRgb,
        VideoEnhancementBackend.fsrcnnx => VideoEnhancementAssets.fsrcnnx,
        VideoEnhancementBackend.anime => VideoEnhancementAssets.anime,
        _ => null,
      };
      final shaderPath = shader == null
          ? null
          : await VideoEnhancementAssets.prepare(shader);
      if (_closed || revision != _revision) return;
      _applied = null;
      _clearEffects();
      await _output!.setTarget(selected.output);
      if (_closed || revision != _revision) return;
      if (selected.backend != VideoEnhancementBackend.original) {
        _setOption('scale', 'spline36');
        _setOption('dscale', 'mitchell');
        _setOption('cscale', 'bilinear');
        _setOption('correct-downscaling', 'yes');
        if (shaderPath != null) {
          _setOption('fbo-format', 'rgba16f');
          final current = _shaderList();
          _ownedShaders.add(shaderPath);
          _mpv!.setStrings('glsl-shaders', [...current, shaderPath]);
        } else if (selected.backend == VideoEnhancementBackend.hardware) {
          final parameters = player.state.videoParams;
          final factor = math
              .min(
                selected.output!.width / parameters.w!,
                selected.output!.height / parameters.h!,
              )
              .clamp(1.0, 2.0);
          _mpv!.command([
            'vf',
            'add',
            '@$_filterLabel:d3d11vpp=scale=${factor.toStringAsFixed(6)}:scaling-mode=$_vendor:format=nv12:deint=no',
          ]);
        }
      }
      _applied = selected;
      _confirmationMisses = 0;
      _confirmed = selected.backend == VideoEnhancementBackend.original;
      ignorePerformance();
      _publishStatus();
      if (!_closed) notifyListeners();
    } catch (error) {
      _failBackend(error, backend: selected.backend);
    } finally {
      _applyingBackend = null;
    }
  }

  String _optionValue(Object? value) => switch (value) {
    bool flag => flag ? 'yes' : 'no',
    null => '',
    _ => value.toString(),
  };

  void _setOption(String key, String value) {
    final original = _mpv!.read(key);
    if (original == null) throw VideoEnhancementFailure(key);
    _originalOptions.putIfAbsent(key, () => _optionValue(original));
    _mpv!.set(key, value);
    _appliedOptions[key] = value;
  }

  List<String> _shaderList() {
    final value = _mpv!.read('glsl-shaders');
    if (value is! List) throw const VideoEnhancementFailure('shader-list');
    return value.whereType<String>().toList();
  }

  void _clearEffects() {
    if (_mpv == null || !_initialized) return;
    Object? failure;
    try {
      if (_ownedShaders.isNotEmpty) {
        final current = _shaderList();
        final remaining = current
            .where((item) => !_ownedShaders.contains(item))
            .toList();
        if (current.length != remaining.length)
          _mpv!.setStrings('glsl-shaders', remaining);
      }
    } catch (error) {
      failure = error;
    }
    try {
      final filters = _mpv!.read('vf');
      if (filters is List &&
          filters.any((item) => item is Map && item['label'] == _filterLabel)) {
        _mpv!.command(['vf', 'remove', '@$_filterLabel']);
      }
    } catch (error) {
      failure ??= error;
    }
    for (final entry in _appliedOptions.entries.toList().reversed) {
      try {
        if (_optionValue(_mpv!.read(entry.key)) == entry.value) {
          _mpv!.set(entry.key, _originalOptions[entry.key]!);
        }
        _appliedOptions.remove(entry.key);
      } catch (error) {
        failure ??= error;
      }
    }
    if (failure != null) throw failure;
  }

  void _setStatus(String value) {
    if (_closed || value == _status) return;
    _status = value;
    notifyListeners();
  }
}
