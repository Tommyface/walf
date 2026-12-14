import 'package:weft/data/player/mpv_weft_player.dart';
import 'dart:convert';

import 'package:weft/ui/components/app_bottom_navigation.dart';
import 'package:weft/ui/theme/app_theme.dart';
import 'package:weft/ui/screens/home_screen.dart';
import 'package:weft/data/local/local_store.dart';
import 'package:weft/repository/app_repository.dart';
import 'package:weft/state/app_providers.dart';
import 'package:weft/main.dart';
import 'package:weft/ui/screens/player_screen.dart';
import 'package:weft/ui/screens/settings_screen.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fixtures.dart';
import 'player_fixtures.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('悬浮胶囊：亮/暗主题的导航栏槽位背景均透明（不再铺 surface 色块）', () {
    for (final theme in [AppTheme.light, AppTheme.dark]) {
      expect(
        theme.bottomNavigationBarTheme?.backgroundColor,
        Colors.transparent,
        reason: 'Scaffold 默认给 bottomNavigationBar 铺不透明 surface，'
            '会让胶囊周围出现横贯全宽的背景色块、悬浮感全失',
      );
      expect(theme.bottomNavigationBarTheme?.elevation, 0);
    }
  });

  Future<LocalStore> localStore() async {
    SharedPreferences.setMockInitialValues({});
    return LocalStore(await SharedPreferences.getInstance());
  }

  void phone(WidgetTester tester, [double width = 390]) {
    tester.view.physicalSize = Size(width, 844);
    tester.view.devicePixelRatio = 1;
    tester.view.padding = const FakeViewPadding(top: 24, bottom: 24);
    addTearDown(tester.view.reset);
  }

  /// DuanjuApp 自身不含 ProviderScope（生产由 main() 外层提供）。
  Future<void> pumpApp(
    WidgetTester tester,
    Widget app, {
    required AppRepository repository,
  }) async {
    final container = ProviderContainer(
      overrides: [repositoryProvider.overrideWithValue(repository)],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: app),
    );
  }

  test(
    'theme survives restart and backup, with compatible old backups',
    () async {
      final store = await localStore();
      expect(store.themeMode, 'light');
      await store.setThemeMode('light');
      final restored = LocalStore(store.preferences);
      expect(restored.themeMode, 'light');
      final backup = await store.exportBackup();
      await store.setThemeMode('system');
      await store.importBackup(backup);
      expect(store.themeMode, 'light');
      final old = jsonDecode(backup) as Map<String, dynamic>;
      old.remove('themeMode');
      await store.setThemeMode('system');
      await store.importBackup(jsonEncode(old));
      expect(store.themeMode, 'system');
      old['themeMode'] = 'invalid';
      await expectLater(
        store.importBackup(jsonEncode(old)),
        throwsFormatException,
      );
      expect(store.themeMode, 'system');
      store.dispose();
      restored.dispose();
    },
  );

  testWidgets(
    'default theme is light; system mode still follows brightness',
    (tester) async {
      phone(tester);
      addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
      final repository = FixtureRepository();
      tester.platformDispatcher.platformBrightnessTestValue = Brightness.light;
      await pumpApp(tester, DuanjuApp(repository: repository), repository: repository);
      await tester.pump();
      // 默认浅色（白色）主题。
      expect(
        tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
        ThemeMode.light,
      );
      final store = await localStore();
      await pumpApp(
        tester,
        DuanjuApp(repository: repository, store: store),
        repository: repository,
      );
      await tester.pumpAndSettle();
      expect(
        Theme.of(tester.element(find.byType(HomeScreen))).brightness,
        Brightness.light,
      );
      // 用户主动切回「跟随系统」后，仍按系统亮度跟随。
      await store.setThemeMode('system');
      await tester.pumpAndSettle();
      for (final brightness in [Brightness.dark, Brightness.light]) {
        tester.platformDispatcher.platformBrightnessTestValue = brightness;
        await tester.pumpAndSettle();
        expect(
          Theme.of(tester.element(find.byType(HomeScreen))).brightness,
          brightness,
        );
      }
      await store.setThemeMode('dark');
      await tester.pumpAndSettle();
      expect(
        Theme.of(tester.element(find.byType(HomeScreen))).brightness,
        Brightness.dark,
      );
      expect(LocalStore(store.preferences).themeMode, 'dark');
      await tester.pumpWidget(const SizedBox.shrink());
      store.dispose();
    },
  );

  testWidgets('settings changes open routes without losing the active tab', (
    tester,
  ) async {
    phone(tester);
    final store = await localStore();
    final repository = FixtureRepository();
    await pumpApp(
      tester,
      DuanjuApp(repository: repository, store: store),
      repository: repository,
    );
    await tester.pumpAndSettle();
    // 默认主题已是 light；先切到 dark，确保后面「点浅色」是真切换，
    // 否则 RadioGroup 选中当前值不触发 onChanged、弹窗不关闭。
    await store.setThemeMode('dark');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('bottom-nav-1')));
    await tester.pumpAndSettle();
    expect(find.textContaining('我的追剧'), findsWidgets);
    await tester.tap(find.byTooltip('更多'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('设置与备份'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('theme-setting')));
    await tester.pumpAndSettle();
    // 限定在 SimpleDialog 内点击浅色选项：此时 store 是 dark，副标题显示
    // 「深色」，全局「浅色」只在弹窗里出现一次；限定范围更稳。
    final lightOption = find.descendant(
      of: find.byType(SimpleDialog),
      matching: find.text('浅色'),
    );
    expect(lightOption, findsOneWidget);
    await tester.tap(lightOption);
    await tester.pumpAndSettle();
    expect(store.themeMode, 'light');
    expect(
      Theme.of(tester.element(find.byType(SettingsScreen))).brightness,
      Brightness.light,
    );
    expect(
      SystemChrome.latestStyle?.systemNavigationBarIconBrightness,
      Brightness.dark,
    );
    expect(
      SystemChrome.latestStyle?.systemNavigationBarContrastEnforced,
      isFalse,
    );
    await tester.tap(find.byType(BackButton).last);
    await tester.pumpAndSettle();
    expect(find.textContaining('我的追剧'), findsWidgets);
    expect(
      tester
          .widget<AppBottomNavigation>(find.byType(AppBottomNavigation))
          .selectedIndex,
      1,
    );
    final requests = repository.requests.length;
    await store.setThemeMode('system');
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    await tester.pumpAndSettle();
    expect(
      Theme.of(tester.element(find.byType(HomeScreen))).brightness,
      Brightness.dark,
    );
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.light;
    await tester.pumpAndSettle();
    expect(
      Theme.of(tester.element(find.byType(HomeScreen))).brightness,
      Brightness.light,
    );
    expect(repository.requests.length, requests);
    expect(find.textContaining('我的追剧'), findsWidgets);
    tester.platformDispatcher.clearPlatformBrightnessTestValue();
    await tester.pumpWidget(const SizedBox.shrink());
    store.dispose();
  });

  for (final count in [3, 4]) {
    testWidgets(
      '$count navigation destinations support large text and keyboard input',
      (tester) async {
        phone(tester, 320);
        final semantics = tester.ensureSemantics();
        var selected = 0;
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: StatefulBuilder(
              builder: (context, setState) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: TextScaler.linear(2)),
                child: Scaffold(
                  bottomNavigationBar: AppBottomNavigation(
                    selectedIndex: selected,
                    onDestinationSelected: (value) =>
                        setState(() => selected = value),
                    destinations: [
                      const NavigationDestination(
                        icon: Icon(Icons.explore_outlined),
                        label: '发现',
                      ),
                      const NavigationDestination(
                        icon: Icon(Icons.bookmark_border),
                        label: '追剧',
                      ),
                      const NavigationDestination(
                        icon: Icon(Icons.leaderboard_outlined),
                        label: '榜单',
                      ),
                      if (count == 4)
                        const NavigationDestination(
                          icon: Icon(Icons.settings_outlined),
                          label: '设置',
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        for (var i = 0; i < count; i++) {
          final size = tester.getSize(find.byKey(ValueKey('bottom-nav-$i')));
          expect(size.width, greaterThanOrEqualTo(48));
          expect(size.height, greaterThanOrEqualTo(48));
        }
        await tester.tap(find.byKey(const ValueKey('bottom-nav-1')));
        await tester.pumpAndSettle();
        expect(selected, 1);
        for (var i = 0; i < count; i++) {
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await tester.sendKeyEvent(LogicalKeyboardKey.enter);
          await tester.pumpAndSettle();
          expect(selected, i);
        }
        // 新胶囊导航：仅选中项显示文字标签，键盘循环结束停在最后一项。
        expect(find.text(count == 4 ? '设置' : '榜单'), findsOneWidget);
        semantics.dispose();
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'player shell follows light theme while video controls stay dark',
    (tester) async {
      phone(tester);
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final store = await localStore();
      await store.setThemeMode('light');
      final repository = RouteRepository();
      final platform = ScriptedPlayer();
      final detail = await repository.detail(FixtureRepository.free);
      final container = ProviderContainer(
        overrides: [repositoryProvider.overrideWithValue(repository)],
      );
      addTearDown(container.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: AppTheme.light,
            home: PlayerScreen(
              detail: detail,
              initialIndex: 0,
              repository: repository,
              store: store,
              playerFactory: () =>
                  MpvWeftPlayer(Player(platformPlayer: platform)),
              videoBuilder: (controls) => SizedBox(
                key: const ValueKey('video-theme'),
                child: controls,
              ),
            ),
          ),
        ),
      );
      for (var i = 0; i < 15; i++) {
        await tester.pump(const Duration(milliseconds: 40));
      }
      expect(
        Theme.of(
          tester.element(find.byKey(const ValueKey('video-theme'))),
        ).brightness,
        Brightness.dark,
      );
      expect(
        Theme.of(tester.element(find.byType(PlayerScreen))).brightness,
        Brightness.light,
      );
      // 播放器是深色壳：导航栏背景深 → 图标用浅色（light）。
      expect(
        SystemChrome.latestStyle?.systemNavigationBarIconBrightness,
        Brightness.light,
      );
      expect(
        SystemChrome.latestStyle?.systemNavigationBarContrastEnforced,
        isFalse,
      );
      expect(find.text('选集'), findsOneWidget);
      expect(find.byKey(const ValueKey('play-episode-1')), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 10));
      }
      debugDefaultTargetPlatformOverride = null;
      expect(platform.disposed, isTrue);
      expect(tester.takeException(), isNull);
      store.dispose();
    },
  );
}
