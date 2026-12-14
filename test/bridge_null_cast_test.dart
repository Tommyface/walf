import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:weft/data/bridge_actions.dart';

/// 回归防护：授权层不得对可能为 null 的字段做 `as String` 强转。
///
/// 历史 bug（真机报 `type 'Null' is not a subtype of type 'String' in type cast`）：
///  - sourceStatuses 批量读状态用门面 action `sourceJob`（只有 sources，无单源
///    source），落在 sourceScopedActions 里被 `input['source'] as String` 强转崩溃。
///    表现：首页一直加载 + 站源管理点「更新」报错。
///  - detail/metadata 等 dramaScopedActions 对 `(drama as Map)['source'] as String`
///    强转；模块返回的 drama（如红果）没有 source 字段时同样崩溃。
///
/// 授权逻辑本身走 isolate 内的 FFI，单元测试无法 mock 到那一层，因此这里锁定
/// 两个纯逻辑修复点：payload 用独立 action + 安全推断 drama source。
void main() {
  group('sourceStatuses payload', () {
    test('用独立 sourceStatuses action，不带单源 source，携带 sources', () {
      final payload = BridgePayload.sourceStatuses(const ['hongguo', 'faguo']);

      expect(payload['action'], BridgeAction.sourceStatuses);
      expect(payload['action'], isNot(BridgeAction.sourceJob),
          reason: '用 sourceJob 会因缺单源 source 在授权层 as String 崩溃');
      expect(payload.containsKey('source'), isFalse);
      expect(payload['sources'], ['hongguo', 'faguo']);
      // 确认可被 Go 侧信封解码（字段名与 native/bridge 解析一致）。
      expect(jsonDecode(jsonEncode(payload))['action'], 'sourceStatuses');
    });
  });

  group('sourceOfDrama 安全推断', () {
    test('有 source 字段时原样返回', () {
      expect(sourceOfDrama({'id': 'x:1', 'source': 'faguo'}), 'faguo');
    });

    test('缺 source 时从 id 前缀推断（红果模块 drama）', () {
      expect(
        sourceOfDrama({'id': 'hongguo:7712756416481610777', 'title': '再婚关系'}),
        'hongguo',
      );
    });

    test('source 为 null、id 缺失时返回 null 而非抛 Null cast', () {
      expect(sourceOfDrama({'source': null, 'title': 'x'}), isNull);
      expect(sourceOfDrama({'id': 123}), isNull);
      expect(sourceOfDrama(null), isNull);
      expect(sourceOfDrama('not a map'), isNull);
    });

    test('空 source 字符串也回退到 id 推断', () {
      expect(sourceOfDrama({'id': 'dsd:42', 'source': ''}), 'dsd');
    });
  });
}
