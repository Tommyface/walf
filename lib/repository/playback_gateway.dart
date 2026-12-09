import '../data/danmaku_models.dart';
import '../domain/models.dart';

/// 播放链路：预载、握手、解析、降级、本地播放、弹幕、会话释放。
abstract interface class PlaybackGateway {
  Future<PlaybackPlan?> preload(
    Drama drama,
    Episode episode, {
    int quality = 0,
    bool online = false,
  });

  Future<PlaybackPlan?> prepareHandoff(
    Drama drama,
    Episode episode, {
    int quality = 0,
  });

  Future<void> cancelPreload();

  Future<void> cancelHandoff();

  Future<PlaybackPlan> resolve(Drama drama, Episode episode, {int quality = 0});

  Future<PlaybackPlan> resolveOnline(
    Drama drama,
    Episode episode, {
    int quality = 0,
  });

  Future<PlaybackPlan> fallback(PlaybackPlan current);

  Future<PlaybackPlan?> localPlayback(Drama drama, Episode episode);

  Future<void> cancelPlayback();

  Future<void> release(String session);

  Future<DanmakuPage> danmaku(
    PlaybackPlan plan, {
    required int startMs,
    required int durationMs,
  });

  Future<void> cancelDanmaku();
}
