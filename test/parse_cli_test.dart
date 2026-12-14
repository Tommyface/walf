import 'package:flutter_test/flutter_test.dart';
import '../tool/parse_cli.dart' as cli;

void main() {
  group('F3 parse_cli selectPayload', () {
    test('直接选择器模式带上四字段', () {
      final payload = cli.DuanjuFfi.selectPayload(
        html: '<h1>A</h1>',
        selector: 'h1',
        primitive: 'text',
      );
      expect(payload['action'], 'select');
      final select = payload['select'] as Map<String, dynamic>;
      expect(select['html'], '<h1>A</h1>');
      expect(select['selector'], 'h1');
      expect(select['primitive'], 'text');
      expect(select.containsKey('rulesPath'), isFalse);
    });

    test('rules 模式带上路径与规则名', () {
      final payload = cli.DuanjuFfi.selectPayload(
        html: '<h1>A</h1>',
        rulesPath: '/tmp/rules.json',
        ruleName: 'titles',
      );
      final select = payload['select'] as Map<String, dynamic>;
      expect(select['rulesPath'], '/tmp/rules.json');
      expect(select['ruleName'], 'titles');
    });
  });

  group('F3 parse_cli formatResult', () {
    test('成功 envelope 输出 value 标量', () {
      expect(
        cli.formatResult({'ok': true, 'data': {'value': '标题'}}),
        '标题',
      );
    });

    test('成功 envelope 输出 value 数组为 JSON', () {
      expect(
        cli.formatResult({'ok': true, 'data': {'value': ['A', 'B']}}),
        '["A","B"]',
      );
    });

    test('失败 envelope 输出错误文本', () {
      expect(
        cli.formatResult({'ok': false, 'error': '选择器为空'}),
        contains('选择器为空'),
      );
    });
  });

  group('F3 resolveLibrary', () {
    test('显式路径不存在时抛错', () {
      expect(
        () => cli.resolveLibrary('/no/such/lib.so'),
        throwsA(isA<ArgumentError>()),
      );
    });
  });
}
