import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// 回归：已清理的死代码不能回来。
///
/// `HomeHighlights`（三榜 + 继续观看 + 最近更新）在 v5 改版后已从首页移除：
/// 三榜是无数据的 UI 空壳，最近更新计数写死 0。组件本体留在仓库里、
/// home_screen.dart 还挂着一行 import，属于纯死代码（195 行 + 83 行测试）。
///
/// `playback_buffer.dart` 连 import 都没有，是 lib/ 与 test/ 双向零引用。
void main() {
  const homeScreen = 'lib/ui/screens/home_screen.dart';

  group('home_highlights 已清除', () {
    test('组件文件不存在', () {
      expect(File('lib/ui/components/home_highlights.dart').existsSync(), isFalse);
    });

    test('组件测试文件不存在', () {
      expect(File('test/home_highlights_test.dart').existsSync(), isFalse);
    });

    test('home_screen.dart 不再 import 它', () {
      final src = File(homeScreen).readAsStringSync();
      expect(src.contains('home_highlights'), isFalse);
    });

    test('lib/ 里没有任何 HomeHighlights 引用', () {
      final hits = <String>[];
      for (final f in Directory('lib').listSync(recursive: true)) {
        if (f is! File || !f.path.endsWith('.dart')) continue;
        if (f.readAsStringSync().contains('HomeHighlights')) hits.add(f.path);
      }
      expect(hits, isEmpty, reason: '死组件不该被重新引入：$hits');
    });
  });

  group('playback_buffer 已清除', () {
    test('文件不存在', () {
      expect(File('lib/data/playback_buffer.dart').existsSync(), isFalse);
    });

    test('全库无引用', () {
      final hits = <String>[];
      for (final root in ['lib', 'test']) {
        final dir = Directory(root);
        if (!dir.existsSync()) continue;
        for (final f in dir.listSync(recursive: true)) {
          if (f is! File || !f.path.endsWith('.dart')) continue;
          final s = f.readAsStringSync();
          if (s.contains('PlaybackBuffer') || s.contains('playback_buffer')) {
            hits.add(f.path);
          }
        }
      }
      expect(hits, isEmpty, reason: '零引用文件不该被重新引入：$hits');
    });
  });

  group('没有误伤共享 token', () {
    test('WeftDimens 的 rankBar 系列仍被 rank_bar / local_tabs 使用', () {
      // home_highlights 曾用过这几个 token，但它不是唯一使用者。
      // 若哪天有人把 rank_bar.dart 也删了，这几个 token 才会变孤儿。
      for (final path in [
        'lib/ui/components/rank_bar.dart',
        'lib/ui/components/local_tabs.dart',
      ]) {
        final src = File(path).readAsStringSync();
        expect(
          src.contains('WeftDimens.rankBar'),
          isTrue,
          reason: '$path 应仍在使用 rankBar 系列 token',
        );
      }
    });
  });
}
