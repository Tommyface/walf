import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:nsd/nsd.dart' as nsd;

import './core_bridge.dart';
import './lan_models.dart';
import './lan_sync_models.dart';
import './local/local_store.dart';
import '../domain/models.dart';
import '../repository/app_repository.dart';
import './lanmodel_1.dart';

export './lan_models.dart';
export './lan_sync_models.dart';

part 'lan_playback.dart';
part 'lan_sync.dart';
part 'lansync_commit.dart';
part 'lansync_plan.dart';
part 'lansync_receive.dart';
part './lan_sync.dart';
part './lan_playback.dart';


part 'lanctl_connect.dart';
part 'lanctl_events.dart';
part 'lanctl_lifecycle.dart';
part 'lanctl_scan.dart';
part 'lanctl_settings.dart';

class LanController extends ChangeNotifier with WidgetsBindingObserver {
  LanController(this.repository, this.store, {required this.kind}) {
    store.addListener(_storeChanged);
    WidgetsBinding.instance.addObserver(this);
    _timer = Timer.periodic(const Duration(seconds: 5), (_) => _tick());
    _storeChanged();
  }

  static const serviceType = '_zgj-link._tcp';
  final AppRepository repository;
  final LocalStore store;
  final String kind;
  bool _disposed = false;
  bool _foreground = true;
  int _run = 0;
  String _configuration = '';
  String _generation = '';
  String _selected = '';
  int _revision = -1;
  int _urgentRevision = -1;
  int _sessionEpoch = -1;
  int _syncTicket = 0;
  int _pushSequence = 0;
  bool _connecting = false;
  Object? _pairing;
  bool _pinging = false;
  bool _manual = false;
  bool _syncing = false;
  bool _pushing = false;
  DateTime _scanStarted = DateTime.now();
  DateTime _retryAt = DateTime(2000);
  DateTime _lastAutomatic = DateTime(2000);
  Future<void> _lifecycle = Future.value();
  Future<void>? _syncWork;
  Future<void> _inboundWrites = Future.value();
  Timer? _timer;
  Timer? _gather;
  Timer? _urgent;
  nsd.Discovery? _discovery;
  nsd.Registration? _registration;
  final Map<String, LanPeer> _manualPeers = {};
  List<LanPeer> _peers = [];
  final Set<String> _syncRequests = {};
  final Set<String> _playRequests = {};
  _LanIncomingSync? _incomingSync;
  _LanPreparedPlayback? _preparedPlayback;
  final Map<String, Map<String, dynamic>> _playReceipts = {};
  LanPeer? local;
  LanConnection? connection;
  LanPlaybackHost? playbackHost;
  Future<void> Function(LanIncomingPlayback)? openPlayback;
  String? error;
  String discoveryMessage = '';
  String syncMessage = '尚未同步';
  String pushMessage = '';
  DateTime? lastSync;
  LanChangeCount? lastLocalCount;
  LanChangeCount? lastRemoteCount;
  int skipped = 0;

  Map<String, dynamic> get _checkedSettings {
    final value = store.lanSettings;
    for (final key in ['enabled', 'autoSync']) {
      if (value.containsKey(key) && value[key] is! bool)
        throw const FormatException('设备互联开关无效');
    }
    if (value.containsKey('name')) lanText(value['name'], 60);
    final pins = lanMap(value['pins'] ?? {});
    if (pins.length > 64 ||
        pins.entries.any(
          (entry) =>
              !RegExp(r'^[a-f0-9]{32}$').hasMatch(entry.key) ||
              entry.value is! String ||
              !RegExp(r'^[a-f0-9]{64}$').hasMatch(entry.value as String),
        )) {
      throw const FormatException('已配对设备记录无效');
    }
    if (value['preferred'] != null) {
      final peer = LanPeer.fromJson(lanMap(value['preferred']));
      if (pins[peer.id] != peer.pin ||
          value['remoteAccount'] is! String ||
          !RegExp(
            r'^[a-f0-9]{32}$',
          ).hasMatch(value['remoteAccount'] as String)) {
        throw const FormatException('上次连接的设备记录无效');
      }
    }
    return value;
  }

  Map<String, dynamic> get settings {
    try {
      return _checkedSettings;
    } catch (_) {
      error = '设备互联设置损坏，已停止互联；请从原备份恢复配置';
      return {};
    }
  }

  bool get enabled => !store.locked && settings['enabled'] == true;
  bool get autoSync => !store.locked && settings['autoSync'] != false;
  bool get receiving =>
      _generation.isNotEmpty &&
      _foreground &&
      !store.locked &&
      store.profileEpoch == _sessionEpoch;
  bool get connecting => _connecting;
  bool get syncing => _syncing || _incomingSync != null;
  bool get pushing => _pushing;
  bool get manual => _manual;
  String get deviceName {
    final name = settings['name'];
    if (name is String && name.trim().isNotEmpty) return name;
    return switch (kind) {
      'tv' => '电视',
      'computer' => '电脑',
      _ => Platform.isIOS ? 'iPhone' : 'Android 手机',
    };
  }

  int get conflictCount => store.locked
      ? 0
      : store.lanDocument.records.values
            .where((record) => store.allowsSource(record.drama.source))
            .fold(0, (count, record) => count + record.conflicts);
  List<LanPeer> get peers => List.unmodifiable(_peers);
  String get connectionLabel => connection != null
      ? '已连接 · ' + connection!.peer.name
      : _connecting
      ? '正在连接'
      : receiving
      ? _peers.length > 1
            ? '请选择设备'
            : '正在发现设备'
      : enabled
      ? '回到前台后自动连接'
      : '设备互联已关闭';

  LanPeer? get remembered {
    final value = settings['preferred'];
    if (value == null) return null;
    return LanPeer.fromJson(lanMap(value));
  }


  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final foreground = state == AppLifecycleState.resumed;
    if (foreground == _foreground) return;
    _foreground = foreground;
    _storeChanged();
  }

  @override
  void dispose() {
    _disposed = true;
    _run++;
    _syncTicket++;
    store.removeListener(_storeChanged);
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    _gather?.cancel();
    _urgent?.cancel();
    unawaited(
      _lifecycle
          .catchError((Object _) {})
          .then((_) => _stop())
          .catchError((Object _) {}),
    );
    super.dispose();
  }
}
