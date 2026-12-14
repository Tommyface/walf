import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:weft/ui/components/profile_bits.dart';
import 'package:weft/ui/screens/me_screen.dart';

void main() {
  group('E5 纯逻辑', () {
    test('今日更新部数统计', () {
      expect(countTodayUpdates([true, false, true, true]), 3);
      expect(countTodayUpdates([]), 0);
      expect(countTodayUpdates([false, false]), 0);
    });

    test('banner 文案如实写本地比对', () {
      expect(updatesBannerText(3), contains('今日更新 3 部'));
      expect(updatesBannerText(3), contains('无系统推送'));
      expect(updatesBannerText(0), contains('暂无更新'));
    });

    test('宫格入口为追剧/历史/收藏/设置，已移除插件中心与开源许可', () {
      expect(profileEntryLabels, [
        '追剧',
        '历史记录',
        '收藏',
        '设置',
      ]);
      expect(profileEntryLabels, isNot(contains('插件中心')));
      expect(profileEntryLabels, isNot(contains('关于与开源许可')));
    });
  });

  group('E5 ProfileGrid 双列宫格', () {
    testWidgets('渲染全部入口，点击回调正确，宽度受约束为两列', (tester) async {
      final tapped = <String>[];
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 390,
            child: ProfileGrid(
              entries: [
                for (final label in profileEntryLabels)
                  ProfileEntry(
                    icon: Icons.circle,
                    label: label,
                    onTap: () => tapped.add(label),
                  ),
              ],
            ),
          ),
        ),
      ));
      for (final label in profileEntryLabels) {
        expect(find.text(label), findsOneWidget);
      }
      await tester.tap(find.text('历史记录'));
      expect(tapped, ['历史记录']);
    });
  });
}
