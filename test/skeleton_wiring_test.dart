import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// 回归：首屏骨架屏接线的四条约束。
///
/// 1. 推荐页 / 聚合页首屏都不能再整屏转圈——骨架屏的意义是先把版式立起来。
/// 2. 骨架屏的左右内边距必须与同页真实网格一致，否则数据到达替换骨架
///    的那一帧列宽会横向跳。
/// 3. 聚合页的骨架外面必须套可滚动壳：骨架自己是 NeverScrollableScrollPhysics，
///    裸返回会让外层 RefreshIndicator 收不到下拉通知，加载态下无法重新拉取。
/// 4. 骨架屏的 AnimationController 必须有 dispose，否则无限动画泄漏。
void main() {
  const recPath = 'lib/ui/screens/recommendations_screen.dart';
  const aggPartPath = 'lib/ui/screens/aggview_2.dart';
  const aggMainPath = 'lib/ui/screens/aggregated_home_screen.dart';
  const skelPath = 'lib/ui/components/drama_grid_skeleton.dart';

  group('首屏加载态', () {
    test('推荐页用骨架屏替代整屏转圈', () {
      final src = File(recPath).readAsStringSync();
      expect(
        src.contains('const Center(child: CircularProgressIndicator())'),
        isFalse,
        reason: '推荐页首屏不应再是整屏转圈',
      );
      expect(src.contains('DramaGridSkeleton('), isTrue);
      expect(
        src.contains("import '../../ui/components/drama_grid_skeleton.dart';"),
        isTrue,
        reason: '缺少 import 会编译失败',
      );
    });

    test('推荐页骨架屏内边距与真实网格一致（16）', () {
      final src = File(recPath).readAsStringSync();
      // 真实网格
      expect(
        src.contains('padding: const EdgeInsets.all(16)'),
        isTrue,
        reason: '真实网格的 SliverPadding 变了，骨架屏的 padding 要跟着改',
      );
      expect(
        src.contains('DramaGridSkeleton(padding: 16.0)'),
        isTrue,
        reason: '骨架屏必须显式传 16.0，否则宽屏下走 24，替换时列宽会跳',
      );
    });

    test('聚合页骨架屏外套了可滚动壳', () {
      final part = File(aggPartPath).readAsStringSync();
      expect(
        part.contains(
          'child: RepaintBoundary(child: CircularProgressIndicator())',
        ),
        isFalse,
        reason: '聚合页首屏不应再是整屏转圈',
      );
      expect(part.contains('DramaGridSkeleton(padding: pad)'), isTrue);

      final start = part.indexOf('DramaGridSkeleton(padding: pad)');
      final scope = part.substring(start > 500 ? start - 500 : 0, start);
      expect(
        scope.contains('SingleChildScrollView'),
        isTrue,
        reason: '骨架是 NeverScrollableScrollPhysics，必须外套可滚动壳',
      );
      expect(
        scope.contains('AlwaysScrollableScrollPhysics'),
        isTrue,
        reason: '不设 AlwaysScrollable 时内容不满一屏拉不动',
      );

      // aggview_2 是 part，import 必须在主文件里
      final main = File(aggMainPath).readAsStringSync();
      expect(
        main.contains(
          "import '../../ui/components/drama_grid_skeleton.dart';",
        ),
        isTrue,
        reason: 'part 文件的 import 必须写进主文件 aggregated_home_screen.dart',
      );
    });
  });

  group('骨架屏组件本身', () {
    test('padding 参数可覆盖且有无参默认', () {
      final src = File(skelPath).readAsStringSync();
      expect(src.contains('this.padding'), isTrue);
      expect(src.contains('final double? padding;'), isTrue);
      expect(
        src.contains('widget.padding ??'),
        isTrue,
        reason: '不传时必须回落到宽度自适应（<600 → 16，>=600 → 24）',
      );
    });

    test('AnimationController 有 dispose', () {
      final src = File(skelPath).readAsStringSync();
      expect(src.contains('_controller.dispose();'), isTrue);
    });
  });
}
