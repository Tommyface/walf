import 'package:flutter_test/flutter_test.dart';
import 'package:weft/state/player_session_notifier.dart';

void main() {
  group('PlayerSessionNotifier', () {
    test('初始态：加载中、无错误、自动清晰度', () {
      final n = PlayerSessionNotifier();
      expect(n.state.loading, isTrue);
      expect(n.state.error, isNull);
      expect(n.state.loadingMessage, '正在准备播放');
      expect(n.state.requestedQuality, 0);
      expect(n.state.speed, 1);
      expect(n.state.aspectRatio, 9 / 16);
    });

    test('beginOpen 清错并写提示语', () {
      final n = PlayerSessionNotifier();
      n.fail(message: '上一集失败', localFailure: true);
      expect(n.state.error, '上一集失败');
      n.beginOpen('正在切换备用线路');
      expect(n.state.loading, isTrue);
      expect(n.state.error, isNull);
      expect(n.state.localFailure, isFalse);
      expect(n.state.loadingMessage, '正在切换备用线路');
    });

    test('firstFrame 结束加载并记耗时', () {
      final n = PlayerSessionNotifier();
      n.firstFrame(420);
      expect(n.state.loading, isFalse);
      expect(n.state.firstFrameMs, 420);
    });

    test('fail 写错误与本地失败标记', () {
      final n = PlayerSessionNotifier();
      n.fail(message: '本地文件不可用', localFailure: true);
      expect(n.state.loading, isFalse);
      expect(n.state.error, '本地文件不可用');
      expect(n.state.localFailure, isTrue);
    });

    test('patch 一次写多条只通知一次', () {
      final n = PlayerSessionNotifier();
      var notified = 0;
      n.addListener((_) => notified++);
      notified = 0; // Riverpod 2.6 addListener 立即回放一次初始态，清零后只统计动作通知
      n.patch(
        speed: 1.5,
        requestedQuality: 720,
        autoAdvance: false,
        danmakuEnabled: false,
      );
      expect(notified, 1);
      expect(n.state.speed, 1.5);
      expect(n.state.requestedQuality, 720);
      expect(n.state.autoAdvance, isFalse);
      expect(n.state.danmakuEnabled, isFalse);
    });

    test('clearError 与 clearSaveWarning 能真正清空', () {
      final n = PlayerSessionNotifier();
      n.patch(error: '炸了', saveWarning: '没保存');
      expect(n.state.error, '炸了');
      expect(n.state.saveWarning, '没保存');
      n.patch(clearError: true, clearSaveWarning: true);
      expect(n.state.error, isNull);
      expect(n.state.saveWarning, isNull);
    });

    test('touch 不改数据但触发通知', () {
      final n = PlayerSessionNotifier();
      var notified = 0;
      n.addListener((_) => notified++);
      notified = 0; // Riverpod 2.6 addListener 立即回放一次初始态，清零后只统计动作通知
      n.touch();
      expect(notified, 1);
      expect(n.state.loading, isTrue);
    });

    test('全屏与面板是独立字段', () {
      final n = PlayerSessionNotifier();
      n.patch(fullscreen: true);
      expect(n.state.fullscreen, isTrue);
      expect(n.state.panelOpen, isFalse);
      n.patch(panelOpen: true);
      expect(n.state.panelOpen, isTrue);
      expect(n.state.fullscreen, isTrue);
    });
  });
}
