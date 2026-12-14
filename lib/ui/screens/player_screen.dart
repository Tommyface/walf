import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';

import '../../app/page_route.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:window_manager/window_manager.dart';

import '../../ui/components/app_layout.dart';
import '../../app/app_orientation.dart';
import '../../ui/theme/app_theme.dart';
import '../../data/core_bridge.dart';
import '../../ui/components/cross_source.dart';
import '../../ui/components/source_sheet.dart';
import '../../data/diary_service.dart';
import '../../data/player/weft_player.dart';
import '../../data/player/exo_weft_player.dart';
import '../../data/player/weft_player_factory.dart';
import '../../data/luna_exo_player.dart';
import '../../feature/player/domain/danmaku_controller.dart';
import '../../ui/components/danmaku_overlay.dart';
import '../../ui/components/player_hud.dart';
import '../../ui/components/download_picker.dart';
import '../../ui/screens/downloads_screen.dart';
import '../../data/follow_state.dart';
import '../../data/local/local_store.dart';
import '../../domain/models.dart';
import '../../data/playback_loader.dart';
import '../../data/playback_preloader.dart';
import '../../data/playback_recovery.dart';
import '../../data/playback_preferences.dart';
import '../../ui/components/player_controls.dart';
import '../../ui/components/up_next_panel.dart';
import '../../ui/components/player_interactions.dart';
import '../../ui/components/player_menu.dart';
import '../../ui/components/television_controls.dart';
import '../../ui/components/widgets.dart';
import '../../ui/screens/sources_screen.dart';
import '../../data/lan_controller.dart';
import '../../ui/screens/lan_screen.dart';
import '../../data/video_enhancement.dart';
import '../../data/video_output_size.dart';
import '../theme/weft_dimens.dart';
import '../../data/bridge_errors.dart';
import '../../state/app_providers.dart';
import '../../state/player_session_notifier.dart';
import '../../repository/app_repository.dart';
import '../components/app_orientation.dart';

part 'player_actions.dart';
part 'player_panel.dart';
part 'player_episodes.dart';
part 'player_lifecycle.dart';
part 'player_progress.dart';
part 'player_video.dart';

class PlayerScreen extends ConsumerStatefulWidget {
  const PlayerScreen({
    super.key,
    required this.detail,
    required this.initialIndex,
    required this.repository,
    required this.store,
    this.initialPosition = 0,
    this.localOnly = false,
    this.allowOnlineFallback = true,
    this.mediaId,
    this.playerFactory,
    this.videoBuilder,
    this.handoff,
    this.onPlaybackFailed,
    this.preloader,
  });
  final DramaDetail detail;
  final int initialIndex;
  final double initialPosition;
  final bool localOnly;
  final bool allowOnlineFallback;
  final String? mediaId;
  /// 起播失败时通知调用方（详情页据此提供「换源」出口）。
  final void Function(String message)? onPlaybackFailed;

  /// 外部传入的预加载器（详情页在用户停留时预热首集）。
  ///
  /// 非空时本页面复用它，不再自建；页面销毁时也不 dispose——归属方负责。
  /// 这样详情页预热的播放地址能被本页面的 [PlaybackPreloader.take] 直接命中，
  /// 起播少一次完整的解析往返。
  final PlaybackPreloader? preloader;
  final AppRepository repository;
  final LocalStore store;
  final LanIncomingPlayback? handoff;
  @visibleForTesting
  final WeftPlayer Function()? playerFactory;
  @visibleForTesting
  final Widget Function(Widget controls)? videoBuilder;
  @override
  ConsumerState<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends ConsumerState<PlayerScreen>
    with WidgetsBindingObserver {
  bool get _showFullscreen => _sessionState.fullscreen;

  PlayerSessionNotifier get _sessionOps =>
      ref.read(playerSessionProvider.notifier);
  PlayerSessionState get _sessionState => ref.read(playerSessionProvider);

  bool get _loading => _sessionState.loading;
  String? get _error => _sessionState.error;
  String get _loadingMessage => _sessionState.loadingMessage;
  bool get _localFailure => _sessionState.localFailure;
  bool get _fullscreen => _sessionState.fullscreen;
  bool get _panelOpen => _sessionState.panelOpen;
  int get _mobileTab => _sessionState.mobileTab;
  double get _speed => _sessionState.speed;
  int get _requestedQuality => _sessionState.requestedQuality;
  bool get _autoAdvance => _sessionState.autoAdvance;
  bool get _danmakuEnabled => _sessionState.danmakuEnabled;
  bool get _preloadEnabled => _sessionState.preloadEnabled;
  int? get _firstFrameMs => _sessionState.firstFrameMs;
  String? get _saveWarning => _sessionState.saveWarning;
  double get _aspectRatio => _sessionState.aspectRatio;

  late final WeftPlayer _player;
  late final VideoController? _video;
  late final VideoEnhancementController _enhancement;
  late final PlaybackLoader _loader;
  late final PlaybackPreloader _preloader;
  late final DanmakuController _danmaku;
  int _seekSequence = 0;
  late final PlayerInteractions _interactions;
  final _playerFocus = FocusNode(debugLabel: 'player-surface');
  final _videoPaneKey = GlobalKey();
  final _menuRevision = ValueNotifier<int>(0);
  final List<StreamSubscription<dynamic>> _subscriptions = [];
  final _recovery = PlaybackRecovery();
  Object _lanIdentity = Object();
  bool _handoffOwned = true;
  double? _lanFirstPosition;
  String? _savedProgressKey;
  final _health = PlaybackHealth();
  Timer? _saveTimer;
  Timer? _healthTimer;
  Timer? _errorTimer;
  Timer? _pictureInPictureExitTimer;
  Future<void> _operations = Future<void>.value();
  late int _index;
  late final int _profileEpoch;
  int _openedIndex = -1;
  int _generation = 0;
  bool _forceOnline = false;
  bool _automaticFullscreenSuppressed = false;
  bool? _systemFullscreen;
  Orientation? _lastOrientation;
  bool _closed = false;
  bool _acceptErrors = false;
  bool _foreground = true;
  bool _playIntent = true;
  bool _showControlsOnPlaybackReady = true;

  /// HUD 显示的当前源名称。
  String get _sourceLabel {
    final source = widget.detail.drama.source;
    if (source.isEmpty) return '当前源';
    return SourceSite.byId(source).name;
  }

  /// HUD 显示的延迟：本机解码的播放没有网络往返，用首帧耗时近似。
  int get _sourceLatency => _firstFrameMs ?? 0;

  DateTime _openStartedAt = DateTime.now();
  bool _pendingError = false;
  bool _pictureInPictureSupported = false;
  bool _pictureInPictureActive = false;
  bool _pictureInPictureRequested = false;
  bool _pictureInPictureHandlerInstalled = false;
  AppLifecycleState _lifecycleState = AppLifecycleState.resumed;
  PlaybackPlan? _plan;
  double _resumePosition = 0;
  bool _rotating = false;
  bool _television = false;
  AppOrientationController? _orientationController;
  bool get _pictureInPictureVisible =>
      _pictureInPictureActive || _pictureInPictureRequested;
  bool get _canUsePictureInPicture =>
      !_television &&
      defaultTargetPlatform == TargetPlatform.android &&
      _pictureInPictureSupported;
  bool get _mobile =>
      !_television &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);
  VideoEnhancementController? get _enhancementForUi =>
      _enhancement.supported ? _enhancement : null;
  PlaybackPreferences get _preferences => PlaybackPreferences(
    speed: _speed,
    quality: _requestedQuality,
    autoAdvance: _autoAdvance,
    danmaku: _danmakuEnabled,
    preload: _preloadEnabled,
    enhancement: _enhancement.preferences,
  );
  String get _qualityLabel => _plan?.local == true
      ? '本地原画'
      : _requestedQuality == 0
      ? '自动'
      : '${_requestedQuality}P';
  String get _session => _plan?.session ?? '';
  double get _currentPosition =>
      _openedIndex == _index && _player.state.position.inMilliseconds > 0
      ? _player.state.position.inMilliseconds / 1000
      : _resumePosition;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _index = widget.initialIndex;
    _profileEpoch = widget.handoff?.profileEpoch ?? widget.store.profileEpoch;
    final preferences = widget.store.playbackPreferences;
    // initState 里同步 patch provider 会在构建期改 state，Riverpod 抛
    // StateNotifierListenerError；延到首帧后写入，播放偏好晚一帧生效无影响。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _sessionOps.patch(
        speed: preferences.speed,
        requestedQuality: preferences.quality,
        autoAdvance: true,
        danmakuEnabled: preferences.danmaku,
        preloadEnabled: true,
      );
    });
    _loader = PlaybackLoader(widget.repository);
    _preloader = widget.preloader ?? PlaybackPreloader(widget.repository);
    _danmaku = DanmakuController(widget.repository)
      ..setEnabled(_danmakuEnabled);
    widget.store.addListener(_accessChanged);
    final bundle = createWeftPlayer(
      factory: widget.playerFactory,
      // 自定义 videoBuilder 表示调用方自行接管视频渲染（测试环境无 libmpv /
      // 原生视图）：此时返回 null 跳过真实 VideoController，避免加载 libmpv 崩溃。
      videoBuilder: widget.videoBuilder == null ? null : (_) => null,
    );
    _player = bundle.player;
    _video = widget.videoBuilder == null
        ? bundle.videoController as VideoController?
        : null;
    _enhancement = VideoEnhancementController(
      player: _player,
      video: _video,
      preferences: preferences.enhancement,
      category: widget.detail.drama.category,
      tags: widget.detail.drama.tags,
    );
    _interactions = PlayerInteractions(
      player: _player,
      available: () =>
          !_closed &&
          widget.store.profileEpoch == _profileEpoch &&
          !_loading &&
          _error == null &&
          _foreground &&
          !_panelOpen,
      baseSpeed: () => _speed,
      onTogglePlayback: _togglePlayback,
      onSeek: _seekTo,
      onFullscreen: _rotate,
      onEpisode: (direction) {
        final next = _index + direction;
        if (next < 0) return '已经是第一集';
        if (next >= widget.detail.episodes.length) return '已经是最后一集';
        unawaited(_play(next));
        return '第 ${widget.detail.episodes[next].number} 集';
      },
    );
    _playerFocus.addListener(() {
      if (!_playerFocus.hasPrimaryFocus && !_closed) _interactions.cancel();
    });
    _configurePictureInPicture();
    _subscriptions.add(
      _player.stream.error.listen((error) {
        if (_enhancement.handlePlaybackError(error)) return;
        if (!_closed && _acceptErrors && mounted && error.trim().isNotEmpty) {
          _queueRecovery();
        }
      }),
    );
    _subscriptions.add(
      _player.stream.completed.listen((completed) {
        if (completed &&
            !_loading &&
            !_closed &&
            _acceptErrors &&
            _error == null) {
          final duration = _player.state.duration;
          if (duration <= Duration.zero ||
              _player.state.position < duration - const Duration(seconds: 2)) {
            _queueRecovery();
          } else if (_autoAdvance &&
              _foreground &&
              !_panelOpen &&
              _index + 1 < widget.detail.episodes.length) {
            _play(_index + 1, showControlsOnReady: false);
          } else {
            _playIntent = false;
            _interactions.cancel();
            unawaited(_player.pause());
            unawaited(_saveProgress(flush: true));
          }
        }
      }),
    );
    _subscriptions.add(
      _player.stream.position.listen((position) {
        if (!_closed && _openedIndex == _index && position > Duration.zero) {
          _resumePosition = position.inMilliseconds / 1000;
        }
        _syncDanmaku();
        _syncPreload();
        _acknowledgeHandoff();
      }),
    );
    for (final stream in [
      _player.stream.duration,
      _player.stream.buffer,
      _player.stream.playing,
      _player.stream.buffering,
      _player.stream.rate,
      _player.stream.completed,
    ]) {
      _subscriptions.add(
        stream.listen((_) {
          _syncDanmaku();
          _syncPreload();
          _acknowledgeHandoff();
        }),
      );
    }
    _subscriptions.add(
      _player.stream.videoParams.listen((parameters) {
        final size = videoDisplaySize(parameters);
        if (size != null && mounted && !_closed) {
          _sessionOps.patch(aspectRatio: size.width / size.height);
          _scheduleSystemUi();
        }
      }),
    );
    _saveTimer = Timer.periodic(
      const Duration(seconds: 5),
      (_) => _saveProgress(),
    );
    _healthTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!_closed &&
          _acceptErrors &&
          !_loading &&
          _error == null &&
          _health.stalled(
            position: _player.state.position,
            playing: _player.state.playing && _playIntent,
            foreground: _foreground,
            now: DateTime.now(),
          )) {
        unawaited(_recover());
      }
    });
    final handoff = widget.handoff;
    if (handoff != null) {
      handoff.consumed = true;
      handoff.stop = () async {
        if (_handoffOwned && !_closed) await _stopForLan();
      };
    }
    if (_profileEpoch != widget.store.profileEpoch ||
        handoff?.cancelled == true) {
      handoff?.fail('接收用户已变更，推送已取消');
      if (handoff != null)
        unawaited(widget.repository.release(handoff.plan.session));
      _sessionOps.fail(message: '播放接收已取消', localFailure: false);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_closed) {
        // initState 里直接 _play 会在构建期改 PlayerSessionNotifier（beginOpen），
        // Riverpod 抛 StateNotifierListenerError。延到首帧后开始播放，行为不变。
        if (_profileEpoch == widget.store.profileEpoch &&
            handoff?.cancelled != true) {
          _play(
            _index,
            position: widget.initialPosition,
            handoffPlan: handoff?.plan,
          );
        }
        widget.repository.catalogUpdates.publish(
          widget.repository.catalogUpdates.current(widget.detail.drama),
          retryCover: true,
        );
      }
    });
  }

  void _accessChanged() {
    if (!_closed &&
        (widget.store.profileEpoch != _profileEpoch || widget.store.locked)) {
      _preloader.clear();
      _enhancement.suspend();
      _handoffOwned = false;
      _playIntent = false;
      widget.handoff?.fail('接收端用户已变更');
      unawaited(_player.pause());
    }
    if (!_closed &&
        (widget.store.profileEpoch != _profileEpoch ||
            widget.store.locked ||
            !widget.store.allowsSource('hongguo'))) {
      _danmaku.setPlan(null);
    }
  }

  void didChangeDependencies() {
    super.didChangeDependencies();
    final television = AppLayout.isTelevision(context);
    if (_television != television) {
      // didChangeDependencies 属构建期生命周期，同步 patch provider 会抛
      // StateNotifierListenerError（与 initState 同理）；延到首帧后写入。
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _sessionOps.patch(fullscreen: false);
      });
      _automaticFullscreenSuppressed = false;
      _interactions.cancel();
    }
    _television = television;
    _orientationController = AppOrientationScope.maybeOf(context);
    final orientation = MediaQuery.orientationOf(context);
    if (_lastOrientation != null && _lastOrientation != orientation) {
      _automaticFullscreenSuppressed = false;
      _interactions.cancel();
    }
    _lastOrientation = orientation;
    _scheduleSystemUi();
  }


  void didChangeAppLifecycleState(AppLifecycleState state) {
    _lifecycleState = state;
    _applyLifecycleVisibility();
  }


  void dispose() {
    _closed = true;
    final enhancementClosed = _enhancement.close();
    appContainer.read(lanProvider)?.detachPlayback(_lanIdentity);
    widget.handoff?.fail('接收端已退出播放');
    widget.store.removeListener(_accessChanged);
    _danmaku.dispose();
    // 外部传入的预加载器归调用方所有：这里只停掉在途预取，不 dispose，
    // 否则详情页返回后还要用它继续预热。
    if (widget.preloader != null) {
      _preloader.pause();
    } else {
      _preloader.dispose();
    }
    _generation++;
    WidgetsBinding.instance.removeObserver(this);
    _saveTimer?.cancel();
    _healthTimer?.cancel();
    _errorTimer?.cancel();
    _pictureInPictureExitTimer?.cancel();
    if (_pictureInPictureHandlerInstalled) {
      AppDevice.channel.setMethodCallHandler(null);
    }
    _interactions.dispose();
    _playerFocus.dispose();
    _menuRevision.dispose();
    unawaited(_saveProgress(flush: true));
    for (final subscription in _subscriptions) {
      subscription.cancel();
    }
    unawaited(widget.repository.release(_session));
    unawaited(_loader.close().catchError((Object _) {}));
    unawaited(
      _operations.catchError((Object _) {}).then((_) async {
        await _interactions.pendingRates.catchError((Object _) {});
        await enhancementClosed.catchError((Object _) {});
        await _player.dispose();
      }),
    );
    if (Platform.isWindows) {
      unawaited(windowManager.setFullScreen(false));
    } else if (_mobile || _television && Platform.isAndroid) {
      unawaited(
        (_orientationController?.releasePlayback(this) ??
                SystemChrome.setPreferredOrientations(
                  AppOrientationController.orientations(
                    television: _television,
                  ),
                ))
            .catchError((Object _) {}),
      );
      unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
    }
    super.dispose();
  }

  @override

  Widget build(BuildContext context) {
    ref.watch(playerSessionProvider);
    final theme = _television
        ? televisionTheme(AppTheme.dark)
        : AppTheme.dark;
    return Theme(
      data: theme,
      child: Builder(
        builder: (context) {
          final fullscreen = _showFullscreen;
          final overlayBrightness = fullscreen
              ? Brightness.dark
              : Theme.of(context).brightness;
          return AnnotatedRegion<SystemUiOverlayStyle>(
            value: AppTheme.systemBars(overlayBrightness),
            child: _buildPlayer(context),
          );
        },
      ),
    );
  }
}
