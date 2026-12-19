import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:weft/domain/models.dart';
import 'package:weft/ui/components/discover_stage.dart';
import 'package:weft/ui/theme/app_theme.dart';

import 'fixtures.dart';

/// 1) 「值得一看」五张卡（强调卡 + 4 条信息行）统一高度，不再被长简介撑高；
/// 2) 简介按行数上限截断（强调卡 2 行 / 信息行 3 行），填满但不溢出。
///
/// 轮播卡（DiscoverBillboard）在测试环境里渲染不了：material_ui 1.14.0 的
/// InkWell 里再嵌 FilledButton 会触发主题查找递归（StackOverflowError），
/// 真机不受影响。轮播卡的简介由真机截图复验。
const longIntro = '这是一段很长的剧集简介，用来验证卡片限行不溢出、五张卡同高。';

List<Drama> items() => [
  for (var index = 0; index < 5; index++)
    Drama(
      id: 'hongguo:$index',
      source: 'hongguo',
      title: '测试剧 $index',
      description: '${longIntro * 8}$index',
      episodes: 10,
      category: '合成数据',
    ),
];

Widget wrap(Widget child) => Directionality(
  textDirection: TextDirection.ltr,
  child: MediaQuery(
    data: const MediaQueryData(size: Size(390, 844)),
    child: Localizations(
      locale: const Locale('en'),
      delegates: const [
        DefaultMaterialLocalizations.delegate,
        DefaultWidgetsLocalizations.delegate,
      ],
      child: Theme(
        data: AppTheme.dark,
        child: Material(child: child),
      ),
    ),
  ),
);

void main() {
  testWidgets('值得一看 五张卡同高 + 简介限行截断', (tester) async {
    final list = items();
    await tester.pumpWidget(
      wrap(
        SingleChildScrollView(
          child: DiscoverFeatured(
            items: list,
            repository: FixtureRepository(),
            onOpen: (_) {},
          ),
        ),
      ),
    );
    await tester.pump();

    // 五张卡总高一致：144 内容 + 12×2 内边距 = 168。
    final leadHeight = tester
        .getSize(find.byKey(const ValueKey('featured-lead-hongguo:0')))
        .height;
    expect(leadHeight, 168);
    for (var index = 1; index < 5; index++) {
      final rowHeight = tester
          .getSize(find.byKey(ValueKey('featured-row-hongguo:$index')))
          .height;
      expect(rowHeight, leadHeight, reason: '信息行 $index 与强调卡同高');
    }

    // 简介限行 + 省略号
    final leadText = tester.widget<Text>(find.text(list[0].description));
    expect(leadText.maxLines, 2);
    expect(leadText.overflow, TextOverflow.ellipsis);
    for (var index = 1; index < 5; index++) {
      final rowText = tester.widget<Text>(find.text(list[index].description));
      expect(rowText.maxLines, 3);
      expect(rowText.overflow, TextOverflow.ellipsis);
    }
  });
}
