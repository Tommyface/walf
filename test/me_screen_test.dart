import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:weft/data/local/local_store.dart';
import 'package:weft/ui/screens/me_screen.dart';

/// 验证精简后的「我的」页入口接线：
/// 追剧/历史/收藏三个独立入口 + 设置，未登录卡片与重复/误导入口已移除。
Widget _buildMe({
  required LocalStore store,
  required VoidCallback settings,
  required VoidCallback follow,
  required VoidCallback history,
  required VoidCallback favorites,
}) {
  return MaterialApp(
    home: MeScreen(
      store: store,
      onOpenSettings: settings,
      onOpenFollow: follow,
      onOpenHistory: history,
      onOpenFavorites: favorites,
    ),
  );
}

Future<LocalStore> _store() async {
  SharedPreferences.setMockInitialValues({});
  return LocalStore(await SharedPreferences.getInstance());
}

void main() {
  testWidgets('精简后入口：追剧/历史/收藏/设置，回调各触发一次', (tester) async {
    var settings = 0, follow = 0, history = 0, favorites = 0;
    await tester.pumpWidget(_buildMe(
      store: await _store(),
      settings: () => settings++,
      follow: () => follow++,
      history: () => history++,
      favorites: () => favorites++,
    ));

    expect(find.text('我的'), findsOneWidget);
    for (final label in ['追剧', '历史记录', '收藏', '设置']) {
      expect(find.text(label), findsOneWidget);
    }
    // 未登录卡片、设置页重复入口与误导性开源许可入口已移除。
    expect(find.text('未登录'), findsNothing);
    expect(find.text('插件中心'), findsNothing);
    expect(find.text('存储与缓存'), findsNothing);
    expect(find.text('关于与开源许可'), findsNothing);

    await tester.tap(find.text('追剧'));
    await tester.tap(find.text('历史记录'));
    await tester.tap(find.text('收藏'));
    await tester.tap(find.text('设置'));
    await tester.pump();

    expect(follow, 1);
    expect(history, 1);
    expect(favorites, 1);
    expect(settings, 1);
  });
}
