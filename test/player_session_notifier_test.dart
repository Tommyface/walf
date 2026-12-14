import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:weft/state/player_session_notifier.dart';

void main() {
  late ProviderContainer container;

  setUp(() {
    container = ProviderContainer();
    addTearDown(container.dispose);
    container.listen(playerSessionProvider, (previous, next) {});
  });

  PlayerSessionNotifier controller() =>
      container.read(playerSessionProvider.notifier);
  PlayerSessionState state() => container.read(playerSessionProvider);

  group('PlayerSessionNotifier', () {
    test('初始态：加载中、无错误、自动清晰度', () {
      expect(state().loading, isTrue);
      expect(state().error, isNull);
      expect(state().loadingMessage, '正在准备播放');
      expect(state().requestedQuality, 0);
      expect(state().speed, 1);
      expect(state().aspectRatio, 9 / 16);
    });

    test('beginOpen 清错并写提示语', () {
      final n = controller();
      n.fail(message: '上一集失败', localFailure: true);
      expect(state().error, '上一集失败');
      n.beginOpen('正在切换备用线路');
      expect(state().loading, isTrue);
      expect(state().error, isNull);
      expect(state().localFailure, isFalse);
      expect(state().loadingMessage, '正在切换备用线路');
    });

    test('firstFrame 结束加载并记耗时', () {
      final n = controller();
      n.firstFrame(420);
      expect(state().loading, isFalse);
      expect(state().firstFrameMs, 420);
    });

    test('fail 写错误与本地失败标记', () {
      final n = controller();
      n.fail(message: '本地文件不可用', localFailure: true);
      expect(state().loading, isFalse);
      expect(state().error, '本地文件不可用');
      expect(state().localFailure, isTrue);
    });

    test('patch 一次写多条只通知一次', () {
      final n = controller();
      var notified = 0;
      final listen = container.listen(
        playerSessionProvider,
        (previous, next) => notified++,
      );
      addTearDown(listen.close);
      n.patch(
        speed: 1.5,
        requestedQuality: 720,
        autoAdvance: false,
        danmakuEnabled: false,
      );
      expect(notified, 1);
      expect(state().speed, 1.5);
      expect(state().requestedQuality, 720);
      expect(state().autoAdvance, isFalse);
      expect(state().danmakuEnabled, isFalse);
    });

    test('clearError 与 clearSaveWarning 能真正清空', () {
      final n = controller();
      n.patch(error: '炸了', saveWarning: '没保存');
      expect(state().error, '炸了');
      expect(state().saveWarning, '没保存');
      n.patch(clearError: true, clearSaveWarning: true);
      expect(state().error, isNull);
      expect(state().saveWarning, isNull);
    });

    test('touch 不改数据但触发通知', () {
      final n = controller();
      var notified = 0;
      final listen = container.listen(
        playerSessionProvider,
        (previous, next) => notified++,
      );
      addTearDown(listen.close);
      n.touch();
      expect(notified, 1);
      expect(state().loading, isTrue);
    });

    test('全屏与面板是独立字段', () {
      final n = controller();
      n.patch(fullscreen: true);
      expect(state().fullscreen, isTrue);
      expect(state().panelOpen, isFalse);
      n.patch(panelOpen: true);
      expect(state().panelOpen, isTrue);
      expect(state().fullscreen, isTrue);
    });
  });
}
