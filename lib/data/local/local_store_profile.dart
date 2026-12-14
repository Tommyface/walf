part of 'local_store.dart';

extension LocalStoreProfile on LocalStore {

  String? get configurationError => _configurationError;

  List<LocalProfile> get profiles => List.unmodifiable(_profiles);
  LocalProfile get profile =>
      _profiles.firstWhere((profile) => profile.id == _current);
  bool get locked => _locked || _configurationError != null;

  int get profileEpoch => _epoch;

  bool get forceLogin {

    if (_configurationError != null) return true;
    final admin = _profiles.firstWhere((profile) => profile.admin);
    return _bool('forceLogin') ?? admin.protected;
  }


  bool get canDownload => !locked && (profile.admin || profile.download);

  bool allowsSource(String source) =>
      !locked &&
      SourceSite.isAvailable(source) &&
      profile.allows(source) &&
      (_gateOff || _sourcesUnlocked || SourceSite.isPrimary(source));

  List<SourceSite> get sources => SourceSite.visibleValues(
    enabled: enabledModules,
    unlocked: _gateOff || _sourcesUnlocked,
  ).where((site) => allowsSource(site.id)).toList();

  bool get sourcesUnlocked => _gateOff || _sourcesUnlocked;

  bool get sourceGateEnabled => _gateEnabled;

  bool get sourceGateConfigured => _gateSalt.isNotEmpty && _gateHash.isNotEmpty;

  bool get sourceGateOff => _gateOff;

  void _loadSourceGate() {
    final enabled = _bool('sourceGateEnabled') ?? false;
    final off = _bool('sourceGateOff') ?? false;
    final salt = _string('sourceGateSalt') ?? '';
    final hash = _string('sourceGateHash') ?? '';
    final valid =
        enabled &&
        RegExp(r'^[a-f0-9]{32}$').hasMatch(salt) &&
        RegExp(r'^[a-f0-9]{64}$').hasMatch(hash);
    _gateEnabled = valid;
    // 构建时默认展示全部站源：未启用用户密码锁时强制进入 gateOff 状态。
    // 若用户显式配置了密码锁（valid == true），仍以用户配置为准。
    _gateOff = kShowAllSourcesByDefault ? !valid : (!valid && off);
    _gateSalt = valid ? salt : '';
    _gateHash = valid ? hash : '';
    _sourcesUnlocked = false;
  }

  Future<void> _checkSourcePin(String pin) async {
    if (DateTime.now().isBefore(_retryAfter)) {
      throw StateError('密码输入过于频繁，请稍后再试');
    }
    final actual = await _pinHasher(pin, _gateSalt);
    var difference = actual.length ^ _gateHash.length;
    for (var i = 0; i < actual.length && i < _gateHash.length; i++) {
      difference |= actual.codeUnitAt(i) ^ _gateHash.codeUnitAt(i);
    }
    if (difference != 0) {
      _failures++;
      if (_failures >= 3) {
        _retryAfter = DateTime.now().add(
          Duration(seconds: (_failures * 2).clamp(0, 30)),
        );
      }
      throw StateError('密码不正确');
    }
    _failures = 0;
  }

  Future<void> unlockSources(String pin) => _queue(() async {
    if (_configurationError != null) throw StateError('本地用户配置损坏，请先恢复');
    if (!_gateEnabled) throw StateError('尚未启用站源密码锁');
    await _checkSourcePin(pin);
    if (!_sourcesUnlocked) {
      _sourcesUnlocked = true;
      _notify();
    }
  });

  void lockSources() {
    if (!_gateEnabled || !_sourcesUnlocked) return;
    _sourcesUnlocked = false;
    _notify();
  }

  Future<void> enableSourceGate(String pin) => _queue(() async {
    _requireAdmin();
    final value = pin.trim();
    if (!RegExp(r'^\d{3,12}$').hasMatch(value)) {
      throw StateError('密码需要 3 至 12 位数字');
    }
    final salt = randomProfileToken();
    final hash = await _pinHasher(value, salt);
    await _commit({
      'sourceGateEnabled': true,
      'sourceGateOff': false,
      'sourceGateSalt': salt,
      'sourceGateHash': hash,
    });
    _gateEnabled = true;
    _gateOff = false;
    _gateSalt = salt;
    _gateHash = hash;
    _sourcesUnlocked = true;
    _notify();
  });

  Future<void> disableSourceGate() => _queue(() async {
    _requireAdmin();
    await _commit({
      'sourceGateEnabled': false,
      'sourceGateOff': true,
      'sourceGateSalt': '',
      'sourceGateHash': '',
    });
    _gateEnabled = false;
    _gateOff = true;
    _gateSalt = '';
    _gateHash = '';
    _sourcesUnlocked = false;
    _notify();
  });

  void _requireAdmin() {
    if (locked || !profile.admin) throw StateError('仅管理员可以修改此设置');
  }

  Future<void> _checkPin(LocalProfile target, String pin) async {
    if (DateTime.now().isBefore(_retryAfter)) {
      throw StateError('密码输入过于频繁，请稍后再试');
    }
    if (!await checkProfilePin(target, pin)) {
      _failures++;
      if (_failures >= 3) {
        _retryAfter = DateTime.now().add(
          Duration(seconds: (_failures * 2).clamp(0, 30)),
        );
      }
      throw StateError('密码不正确');
    }
    _failures = 0;
  }

  Future<void> switchProfile(String id, {String pin = ''}) => _queue(() async {
    if (_configurationError != null) throw StateError('本地用户配置损坏，请先恢复');
    final target = _profiles.firstWhere((profile) => profile.id == id);
    await _checkPin(target, pin);
    await _commit({'activeProfile': id});
    _current = id;
    _locked = false;
    _loadLibrary();
    _epoch++;
    _notify();
  });

  void lock() {
    if (!profile.protected) return;
    _locked = true;
    _epoch++;
    _notify();
  }

  Future<void> saveProfile({
    String? id,
    required String name,
    required List<String> sources,
    required bool download,
    String? pin,
  }) => _queue(() async {
    _requireAdmin();
    final old = _profiles.where((profile) => profile.id == id).firstOrNull;
    final targetId = old?.id ?? randomProfileToken();
    final cleanName = name.trim();
    if (cleanName.isEmpty || cleanName.length > 40) {
      throw StateError('用户名需要 1 至 40 个字符');
    }
    if (sources.any((source) => !SourceSite.isKnown(source))) {
      throw StateError('站源无效');
    }
    if (targetId != 'default' &&
        !_profiles.firstWhere((profile) => profile.admin).protected) {
      throw StateError('请先为管理员设置密码，再创建或修改其他用户');
    }
    if (old == null && _profiles.length >= 20) {
      throw StateError('最多支持 20 个本地用户');
    }
    var salt = old?.salt ?? '', hash = old?.pinHash ?? '';
    if (pin != null) {
      if (pin.isEmpty) {
        if (targetId == 'default' && _profiles.length > 1) {
          throw StateError('存在其他用户时不能取消管理员密码');
        }
        salt = '';
        hash = '';
      } else {
        if (pin.length < 6 || pin.length > 128) {
          throw StateError('密码需要 6 至 128 个字符');
        }
        salt = randomProfileToken();
        hash = await _pinHasher(pin, salt);
      }
    }
    _requireAdmin();
    final updated = LocalProfile(
      id: targetId,
      name: cleanName,
      admin: targetId == 'default',
      sources: sources.toSet().toList(),
      download: download,
      salt: salt,
      pinHash: hash,
    );
    final profiles =
        [
          for (final profile in _profiles)
            if (profile.id != targetId) profile,
          updated,
        ]..sort(
          (a, b) => a.admin
              ? -1
              : b.admin
              ? 1
              : a.name.compareTo(b.name),
        );
    await _commit({
      'profiles': jsonEncode(
        profiles.map((profile) => profile.toJson()).toList(),
      ),
    });
    _profiles = profiles;
    _notify();
  });

  Future<void> deleteProfile(String id) => _queue(() async {
    _requireAdmin();
    if (id == 'default') throw StateError('不能删除管理员');
    final profiles = _profiles.where((profile) => profile.id != id).toList();
    await _commit({
      'profiles': jsonEncode(
        profiles.map((profile) => profile.toJson()).toList(),
      ),
    }, remove: LocalSnapshot.libraryKeys.map((key) => _key(key, id)));
    _profiles = profiles;
    _notify();
  });

  Future<void> reload() => _queue(() async {
    final previousProfiles = _configurationError == null
        ? _string('profiles')
        : null;
    final previousId = _current;
    final previousLocked = locked;
    await preferences.reload();
    _initialize();
    if (_configurationError == null &&
        previousProfiles == _string('profiles') &&
        previousId == _current) {
      _locked = previousLocked;
    } else {
      _epoch++;
    }
    _notify();
  });
}
