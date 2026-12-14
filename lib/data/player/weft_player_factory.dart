import 'dart:io';

import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../../data/luna_exo_player.dart';

import 'exo_weft_player.dart';
import 'mpv_weft_player.dart';
import 'weft_player.dart';
import '../luna_2.dart';

/// 平台判断只在这里出现一次。
///
/// 原先 `player_screen.dart` 里那句
/// `Platform.isAndroid ? LunaExoPlayer() : Player(bufferSize: 32MB, logLevel: error)`
/// 连同 `VideoController(...)` 的构造条件一起搬到这里。
/// `videoBuilder` 返回 null 表示「不建真实 VideoController」——测试环境注入
/// 自定义 videoBuilder 自己接管渲染，没有 libmpv / 原生视图可用，此时必须跳过
/// VideoController 构造，否则它会在无显示的测试进程里加载 libmpv 而崩溃。
WeftPlayerBundle createWeftPlayer({
  WeftPlayer Function()? factory,
  VideoController? Function(Player player)? videoBuilder,
}) {
  if (factory != null) {
    final player = factory();
    final mpv = player is MpvWeftPlayer ? player.inner : null;
    final video = mpv != null && !Platform.isAndroid
        ? videoBuilder != null
            ? videoBuilder(mpv)
            : VideoController(
                mpv,
                configuration: VideoControllerConfiguration(
                  enableHardwareAcceleration: !Platform.isIOS,
                ),
              )
        : null;
    return WeftPlayerBundle(player: player, videoController: video);
  }

  if (Platform.isAndroid) {
    return WeftPlayerBundle(player: ExoWeftPlayer(LunaExoPlayer()));
  }

  final player = Player(
    configuration: const PlayerConfiguration(
      bufferSize: 32 * 1024 * 1024,
      logLevel: MPVLogLevel.error,
    ),
  );
  final video = videoBuilder?.call(player) ??
      VideoController(
        player,
        configuration: VideoControllerConfiguration(
          enableHardwareAcceleration: !Platform.isIOS,
        ),
      );
  return WeftPlayerBundle(
    player: MpvWeftPlayer(player),
    videoController: video,
  );
}
