part of 'lan_controller.dart';

extension LanctlSettings on LanController {
  void _notify() {
    if (!_disposed) notifyListeners();
  }

  void _checkUser(int epoch) {
    if (_disposed || store.locked || store.profileEpoch != epoch) {
      throw StateError('当前用户已变更，请重新操作');
    }
  }

  Future<Map<String, dynamic>> _native(
    String command, [
    Map<String, dynamic> data = const {},
  ]) => repository.lan(command, {'generation': _generation, ...data});

  Map<String, dynamic> _config() => {
    'name': deviceName,
    'kind': kind,
    'account': store.lanDocument.replica,
    'user': store.profile.name,
    'sources': store.sources.map((source) => source.id).toList(),
    'autoSync': autoSync,
  };

  Map<String, dynamic> _peerConfig() => {
    ..._config(),
    'sources': store.sources
        .map((source) => source.id)
        .where(lanLegacySources.contains)
        .toList(),
    'sourceOptions': store.sources.map((source) => source.id).toList(),
  };

  Future<void> setEnabled(bool value) async {
    final values = _checkedSettings;
    await store.saveLanSettings({...values, 'enabled': value});
    await _lifecycle;
  }

  Future<void> setAutoSync(bool value) async {
    final epoch = store.profileEpoch;
    await cancelSync();
    _checkUser(epoch);
    await store.saveLanSettings({..._checkedSettings, 'autoSync': value});
    _checkUser(epoch);
    if (receiving) await _native('configure', {'config': _config()});
    _notify();
    if (value) flush();
  }

  Future<void> rename(String name) async {
    name = name.trim();
    if (name.isEmpty || name.length > 60) throw StateError('设备名称需为 1–60 个字');
    await store.saveLanSettings({..._checkedSettings, 'name': name});
    await _lifecycle;
  }

  Future<void> ensureEnabled() async {
    final epoch = store.profileEpoch;
    _checkUser(epoch);
    if (!enabled) await setEnabled(true);
    await _lifecycle;
    _checkUser(epoch);
    if (!receiving) {
      await _reconcile();
    }
    if (!receiving) throw StateError(error ?? '请保持应用在前台后重试');
  }
}
