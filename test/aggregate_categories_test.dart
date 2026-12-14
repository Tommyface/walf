import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:weft/state/aggregate_categories.dart';
import 'package:weft/data/bridge_actions.dart';

void main() {
  group('normalizeCategoryLabel — 站源分类名归一化', () {
    test('红果真实分类归一化', () {
      expect(normalizeCategoryLabel('真人剧'), '真人剧');
      expect(normalizeCategoryLabel('动漫剧'), '动漫漫剧');
      expect(normalizeCategoryLabel('漫画'), '动漫漫剧');
      expect(normalizeCategoryLabel('AI 短剧'), 'AI 短剧');
      expect(normalizeCategoryLabel('ai-drama'), 'AI 短剧');
    });

    test('全角空格与同义词折叠', () {
      expect(normalizeCategoryLabel('AI短剧'), normalizeCategoryLabel('AI 短剧'));
      expect(normalizeCategoryLabel('  AI 短剧  '), 'AI 短剧');
      expect(normalizeCategoryLabel('动态漫'), '动漫漫剧');
    });

    test('全部/空不生成筛选项', () {
      expect(normalizeCategoryLabel('全部'), '');
      expect(normalizeCategoryLabel('  '), '');
    });

    test('未知分类原样保留，尊重站源自定义类型', () {
      expect(normalizeCategoryLabel('悬疑剧场'), '悬疑剧场');
    });
  });

  group('AggregateCategoryOption', () {
    test('热播榜是空映射', () {
      expect(AggregateCategoryOption.hot.isHot, isTrue);
      expect(AggregateCategoryOption.hot.label, '热播榜');
    });

    test('相等按 label 判定，便于校正选中项', () {
      const a = AggregateCategoryOption('真人剧', {'hongguo': 'real-drama'});
      const b = AggregateCategoryOption('真人剧', {'other': 'realsex'});
      expect(a, b);
      expect(a.hashCode, b.hashCode);
    });
  });

  group('BridgePayload.aggregate — category 透传', () {
    test('传 category 时出现在 payload', () {
      final payload = BridgePayload.aggregate(
        sources: const ['hongguo'],
        contentKind: '',
        category: 'ai-drama',
        adultView: false,
      );
      expect(payload['category'], 'ai-drama');
    });

    test('不传 category 时不污染 payload（热播榜）', () {
      final payload = BridgePayload.aggregate(
        sources: const ['hongguo'],
        contentKind: '',
        adultView: false,
      );
      expect(payload.containsKey('category'), isFalse);
    });
  });

  test('首页网格手机端为 3 列', () {
    final source = File('lib/ui/components/dramax_card.dart').readAsStringSync();
    expect(
      source.contains('width < 600 ? 3'),
      isTrue,
      reason: '手机端(宽<600)聚合卡片应为 3 列',
    );
  });
}
