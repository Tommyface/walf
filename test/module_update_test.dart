import 'package:flutter_test/flutter_test.dart';

import 'package:weft/data/bridge_actions.dart';
import 'package:weft/data/module_update.dart';

void main() {
  group('模块云更新桥接', () {
    test('check payload 走 module 门面的 checkupdates 阶段', () {
      final payload = BridgePayload.moduleCheckUpdates();
      expect(payload['action'], BridgeAction.module);
      expect(payload['stage'], 'checkupdates');
    });

    test('apply payload 原样回传候选供 Go 侧验签', () {
      final candidate = ModuleUpdate(
        id: 'hongguo',
        name: '红果',
        version: '1.2.3',
        installed: '1.2.2',
        mainSha256: 'abc',
        signature: 'sig',
        registryUrl: 'https://up.example.com/r.json',
      );
      final payload = BridgePayload.moduleApplyUpdate(candidate.toJson());
      expect(payload['action'], BridgeAction.module);
      expect(payload['stage'], 'applyupdate');
      final inner = payload['updateCandidate'] as Map<String, dynamic>;
      expect(inner['signature'], 'sig');
      expect(inner['mainSha256'], 'abc');
    });

    test('check 结果解析 enabled 与候选列表', () {
      final check = ModuleUpdateCheck.fromJson({
        'enabled': true,
        'items': [
          {
            'id': 'hongguo',
            'name': '红果',
            'version': '1.2.3',
            'installed': '1.2.2',
          },
        ],
      });
      expect(check.enabled, isTrue);
      expect(check.items, hasLength(1));
      expect(check.items.first.id, 'hongguo');
      expect(check.items.first.version, '1.2.3');
    });

    test('未配置更新源时解析为空列表', () {
      final check = ModuleUpdateCheck.fromJson({
        'enabled': false,
        'items': <dynamic>[],
      });
      expect(check.enabled, isFalse);
      expect(check.items, isEmpty);
    });
  });
}
