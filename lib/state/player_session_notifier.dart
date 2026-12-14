import 'package:flutter_riverpod/flutter_riverpod.dart';

/// 播放器的呈现状态。
///
/// 只装「界面要渲染的」字段；引擎句柄（`WeftPlayer` / `VideoController` /
/// 各子控制器 / 定时器 / 流订阅）留在 `_PlayerScreenState`——
/// 那些是生命周期资源，不是状态，放进来只会让 Notifier 变成第二个 State。
///
/// 从 `_PlayerScreenState` 搬出 14 个字段：`_loading` / `_error` /
/// `_loadingMessage` / `_localFailure` / `_fullscreen` / `_panelOpen` /
/// `_mobileTab` / `_speed` / `_requestedQuality` / `_autoAdvance` /
/// `_danmakuEnabled` / `_preloadEnabled` / `_firstFrameMs` / `_saveWarning`。
class PlayerSessionState {
  const PlayerSessionState({
    this.loading = true,
    this.error,
    this.loadingMessage = '正在准备播放',
    this.localFailure = false,
    this.fullscreen = false,
    this.panelOpen = false,
    this.mobileTab = 0,
    this.speed = 1,
    this.requestedQuality = 0,
    this.autoAdvance = true,
    this.danmakuEnabled = true,
    this.preloadEnabled = true,
    this.firstFrameMs,
    this.saveWarning,
    this.aspectRatio = 9 / 16,
  });

  final bool loading;
  final String? error;
  final String loadingMessage;
  final bool localFailure;
  final bool fullscreen;
  final bool panelOpen;
  final int mobileTab;
  final double speed;
  final int requestedQuality;
  final bool autoAdvance;
  final bool danmakuEnabled;
  final bool preloadEnabled;
  final int? firstFrameMs;
  final String? saveWarning;
  final double aspectRatio;

  PlayerSessionState copyWith({
    bool? loading,
    String? error,
    bool clearError = false,
    String? loadingMessage,
    bool? localFailure,
    bool? fullscreen,
    bool? panelOpen,
    int? mobileTab,
    double? speed,
    int? requestedQuality,
    bool? autoAdvance,
    bool? danmakuEnabled,
    bool? preloadEnabled,
    int? firstFrameMs,
    String? saveWarning,
    bool clearSaveWarning = false,
    double? aspectRatio,
  }) => PlayerSessionState(
    loading: loading ?? this.loading,
    error: clearError ? null : (error ?? this.error),
    loadingMessage: loadingMessage ?? this.loadingMessage,
    localFailure: localFailure ?? this.localFailure,
    fullscreen: fullscreen ?? this.fullscreen,
    panelOpen: panelOpen ?? this.panelOpen,
    mobileTab: mobileTab ?? this.mobileTab,
    speed: speed ?? this.speed,
    requestedQuality: requestedQuality ?? this.requestedQuality,
    autoAdvance: autoAdvance ?? this.autoAdvance,
    danmakuEnabled: danmakuEnabled ?? this.danmakuEnabled,
    preloadEnabled: preloadEnabled ?? this.preloadEnabled,
    firstFrameMs: firstFrameMs ?? this.firstFrameMs,
    saveWarning: clearSaveWarning ? null : (saveWarning ?? this.saveWarning),
    aspectRatio: aspectRatio ?? this.aspectRatio,
  );
}

class PlayerSessionNotifier extends StateNotifier<PlayerSessionState> {
  PlayerSessionNotifier() : super(const PlayerSessionState());

  /// 一次写多条，避免连续 setter 触发多次重建。
  void patch({
    bool? loading,
    String? error,
    bool clearError = false,
    String? loadingMessage,
    bool? localFailure,
    bool? fullscreen,
    bool? panelOpen,
    int? mobileTab,
    double? speed,
    int? requestedQuality,
    bool? autoAdvance,
    bool? danmakuEnabled,
    bool? preloadEnabled,
    int? firstFrameMs,
    String? saveWarning,
    bool clearSaveWarning = false,
    double? aspectRatio,
  }) => state = state.copyWith(
    loading: loading,
    error: error,
    clearError: clearError,
    loadingMessage: loadingMessage,
    localFailure: localFailure,
    fullscreen: fullscreen,
    panelOpen: panelOpen,
    mobileTab: mobileTab,
    speed: speed,
    requestedQuality: requestedQuality,
    autoAdvance: autoAdvance,
    danmakuEnabled: danmakuEnabled,
    preloadEnabled: preloadEnabled,
    firstFrameMs: firstFrameMs,
    saveWarning: saveWarning,
    clearSaveWarning: clearSaveWarning,
    aspectRatio: aspectRatio,
  );

  /// 开始打开一集：清错、置忙、写提示语。
  void beginOpen(String message) => state = state.copyWith(
    loading: true,
    clearError: true,
    localFailure: false,
    loadingMessage: message,
  );

  /// 首帧到达：结束加载并记录耗时。
  void firstFrame(int milliseconds) =>
      state = state.copyWith(loading: false, firstFrameMs: milliseconds);

  /// 外部签名变了但播放状态没变（追剧状态、下载权限）。
  void touch() => state = state.copyWith();

  /// 打开失败。
  void fail({required String message, required bool localFailure}) =>
      state = state.copyWith(
        loading: false,
        error: message,
        localFailure: localFailure,
      );
}

final playerSessionProvider =
    StateNotifierProvider.autoDispose<PlayerSessionNotifier, PlayerSessionState>(
      (ref) => PlayerSessionNotifier(),
    );
