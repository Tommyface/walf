import 'package:flutter_test/flutter_test.dart';
import 'package:weft/domain/tvbox_config.dart';

void main() {
  group('G3 TVBox 导入三档分流', () {
    test('type=0 零转换', () {
      const raw = '{"urls":["http://a"]}';
      final r = convertTvBoxConfig(raw, 0);
      expect(r.action, TvBoxImportAction.passthrough);
      expect(r.content, raw); // 一个字节都不改
      expect(r.ok, isTrue);
    });

    test('type=1 零转换', () {
      const raw = '#EXTM3U\n#EXTINF:-1,A\nhttp://a';
      final r = convertTvBoxConfig(raw, 1);
      expect(r.action, TvBoxImportAction.passthrough);
      expect(r.content, raw);
    });

    test('type=3 出骨架 + IMPORT_TODO', () {
      final r = convertTvBoxConfig('{"whatever":1}', 3);
      expect(r.action, TvBoxImportAction.skeleton);
      expect(r.content, contains('"sources":[]'));
      expect(r.content, contains('"type":3'));
      expect(r.todo, contains('IMPORT_TODO.md'));
      expect(r.todo, contains('main.js/manifest.json'));
      expect(r.ok, isTrue);
    });

    test('type=4 拒绝并给原因', () {
      final r = convertTvBoxConfig('anything', 4);
      expect(r.action, TvBoxImportAction.reject);
      expect(r.ok, isFalse);
      expect(r.content, '');
      expect(r.reason, contains('不支持'));
      expect(r.reason, contains('type=4'));
    });

    test('未知 type 同样拒绝（不静默直通）', () {
      for (final t in [2, 5, -1, 99]) {
        final r = convertTvBoxConfig('x', t);
        expect(r.action, TvBoxImportAction.reject, reason: 'type=$t');
        expect(r.reason, contains('$t'));
      }
    });

    test('actionForType 档位映射完整', () {
      expect(actionForType(0), TvBoxImportAction.passthrough);
      expect(actionForType(1), TvBoxImportAction.passthrough);
      expect(actionForType(3), TvBoxImportAction.skeleton);
      expect(actionForType(4), TvBoxImportAction.reject);
    });
  });
}
