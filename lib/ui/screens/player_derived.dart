part of 'player_screen.dart';

/// 播放页的派生只读状态。
///
/// 全部是从 `playerSessionProvider` 读出的纯 getter，无副作用、无生命周期
/// 钩子，因此可以放进 extension；这样 `_PlayerScreenState` 只留字段与
/// 生命周期方法，单文件长度可控。
extension _PlayerDerived on _PlayerScreenState {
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
}
