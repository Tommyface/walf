import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// 回归：聚合模式（默认视图）下，首页右上角的站源入口必须驱动
/// AggregateController.selectedSources，而不是普通浏览的 _pickGroup。
///
/// 现象：选了某个站源后，列表仍显示全部站源内容。
/// 根因：手机/桌面端首页没有 AppBar，右上角只有 header Row 的「切换站源」，
///       它改的是 _source/_group → homeFeedProvider；而 body 是
///       AggregatedHomeView，只读 AggregateController.selectedSources →
///       aggregateFeedProvider。两套状态脱节，筛选自然不生效。
void main() {
  const sectionsPath = 'lib/ui/screens/home_sections.dart';
  const navPath = 'lib/ui/screens/home_nav.dart';

  test('聚合模式的 header 站源入口走 _pickAggregateSources，普通模式才 _pickGroup', () {
    final source = File(sectionsPath).readAsStringSync();

    // 找到聚合分支与紧接着的普通分支。
    final aggregateIf = source.indexOf('if (_feedState.aggregateFirst)');
    expect(aggregateIf, greaterThanOrEqualTo(0), reason: 'header 应有聚合模式分支');
    final elseIf = source.indexOf('else if (_sourceGroups.length > 1)', aggregateIf);
    expect(elseIf, greaterThan(aggregateIf), reason: '聚合分支后应接普通浏览分支');

    final aggregateBranch = source.substring(aggregateIf, elseIf);
    expect(
      aggregateBranch.contains('onTap: _pickAggregateSources'),
      isTrue,
      reason: '聚合模式的站源图标必须调 _pickAggregateSources（写聚合控制器），'
          '否则选源后聚合列表不变',
    );
    expect(
      aggregateBranch.contains('Icons.filter_alt_rounded'),
      isTrue,
      reason: '聚合模式入口应显示为筛选图标',
    );

    final normalBranch = source.substring(elseIf, elseIf + 400);
    expect(
      normalBranch.contains('onTap: _pickGroup'),
      isTrue,
      reason: '普通浏览模式仍用单组切换，不要破坏原行为',
    );
  });

  test('_pickAggregateSources 把面板结果写进 selectedSources', () {
    final source = File(navPath).readAsStringSync();
    final methodStart = source.indexOf('Future<void> _pickAggregateSources()');
    expect(methodStart, greaterThanOrEqualTo(0), reason: '应存在 _pickAggregateSources');
    final method = source.substring(methodStart, methodStart + 700);

    expect(
      method.contains('AggregateSourcePickerButton.pick'),
      isTrue,
      reason: '必须复用多选站源面板，而不是单组切换',
    );
    expect(
      method.contains('initial: _aggregate.selectedSources'),
      isTrue,
      reason: '面板应回显当前聚合筛选',
    );
    expect(
      method.contains('_aggregate.setSelectedSources(picked)'),
      isTrue,
      reason: '勾选结果必须写回聚合控制器，才能驱动聚合 body 换数据',
    );
  });
}
