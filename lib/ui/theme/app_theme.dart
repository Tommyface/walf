import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../../ui/theme/design_tokens.dart';
import './weft_tokens.dart';

abstract final class AppTheme {
  static final light = _theme(Brightness.light);
  static final dark = _theme(Brightness.dark);

  static ThemeMode mode(String preference) => switch (preference) {
    'light' => ThemeMode.light,
    'dark' => ThemeMode.dark,
    _ => ThemeMode.system,
  };

  static String label(String preference) => switch (preference) {
    'light' => '浅色',
    'dark' => '深色',
    _ => '跟随系统',
  };

  static SystemUiOverlayStyle systemBars(Brightness brightness) {
    final icons = brightness == Brightness.dark
        ? Brightness.light
        : Brightness.dark;
    return SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: icons,
      statusBarBrightness: brightness,
      systemStatusBarContrastEnforced: false,
      systemNavigationBarColor: Colors.transparent,
      systemNavigationBarDividerColor: Colors.transparent,
      systemNavigationBarIconBrightness: icons,
      systemNavigationBarContrastEnforced: false,
    );
  }

  static ThemeData _theme(Brightness brightness) {
    final dark = brightness == Brightness.dark;
    final background = dark ? WeftTokens.bg : WeftTokensLight.bg;
    // 品牌青绿只用于「当前状态」，警告橙只用于「下一步动作」。
    // 显式传 primary / surface / background 三色：fromSeed 会把青绿算偏成灰绿。
    final scheme = ColorScheme.fromSeed(
      seedColor: WeftTokens.accent,
      brightness: brightness,
      primary: dark ? WeftTokens.accent : WeftTokensLight.accent,
      onPrimary: dark ? WeftTokens.onFill : Colors.white,
      primaryContainer: dark
          ? const Color(0xFF0B3B2C)
          : const Color(0xFFD6F5E7),
      onPrimaryContainer: dark
          ? const Color(0xFFA8F0D2)
          : const Color(0xFF05271C),
      // 橙只给 CTA，不给选中态。
      tertiary: dark ? WeftTokens.warn : WeftTokensLight.warn,
      surface: dark ? WeftTokens.card : WeftTokensLight.card,
      onSurface: dark ? DramaX.t1 : DramaXLight.t1,
      onSurfaceVariant: dark ? DramaX.t2 : DramaXLight.t2,
      outline: dark ? const Color(0xFF4A4A52) : const Color(0xFFB0B0BA),
      outlineVariant: dark ? DramaX.line : DramaXLight.line,
      surfaceContainerLowest: dark ? DramaX.bg0 : DramaXLight.bg1,
      surfaceContainerLow: dark ? DramaX.bg1 : const Color(0xFFF7F7F9),
      surfaceContainer: dark ? DramaX.card : DramaXLight.bg2,
      surfaceContainerHigh: dark
          ? DramaX.bg3
          : DramaXLight.bg3,
      surfaceContainerHighest: dark
          ? const Color(0xFF232327)
          : const Color(0xFFE0E0E6),
      surfaceTint: Colors.transparent,
    );

    // 以 Material 3 默认主题为底，仅覆盖标题层级的字号 / 字重 / 行高。
    // 字体沿用系统无衬线（设计稿语言），正文与标题一致，不引入衬线族。
    final base = ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: scheme,
    );
    TextStyle display(
      TextStyle? src, {
      required double size,
      required FontWeight weight,
      double height = 1.12,
      double spacing = -0.4,
    }) =>
        (src ?? const TextStyle()).copyWith(
          fontSize: size,
          fontWeight: weight,
          height: height,
          letterSpacing: spacing,
        );

    final t = base.textTheme;
    final textTheme = t.copyWith(
      displayLarge: display(t.displayLarge, size: 57, weight: FontWeight.w700),
      displayMedium: display(t.displayMedium, size: 45, weight: FontWeight.w700),
      displaySmall: display(t.displaySmall, size: 36, weight: FontWeight.w600),
      headlineLarge: display(t.headlineLarge, size: 32, weight: FontWeight.w700),
      headlineMedium: display(t.headlineMedium, size: 28, weight: FontWeight.w700),
      headlineSmall: display(t.headlineSmall, size: 24, weight: FontWeight.w600),
      titleLarge: display(
        t.titleLarge,
        size: 22,
        weight: FontWeight.w700,
        spacing: 0,
      ),
    );

    return base.copyWith(
      scaffoldBackgroundColor: background,
      textTheme: textTheme,
      appBarTheme: AppBarTheme(
        backgroundColor: dark ? DramaX.bg1 : background,
        foregroundColor: scheme.onSurface,
        titleTextStyle: textTheme.titleLarge?.copyWith(
          color: scheme.onSurface,
          letterSpacing: -.3,
        ),
        scrolledUnderElevation: 0,
        elevation: 0,
        centerTitle: false,
        // 设计稿不用描边分栏，靠背景明度差分层。
        systemOverlayStyle: systemBars(brightness),
      ),
      dividerTheme: DividerThemeData(color: scheme.outlineVariant),
      // 悬浮胶囊：Scaffold 默认会给 bottomNavigationBar 槽位铺一层不透明
      // surface 背景，导致胶囊周围出现横贯全宽的色块、悬浮感全失。
      // 置透明后，槽位只剩自定义 AppBottomNavigation 的淡磨砂胶囊，
      // 页面内容一直延伸到屏幕底边，胶囊真正浮在内容之上。
      bottomNavigationBarTheme: const BottomNavigationBarThemeData(
        backgroundColor: Colors.transparent,
        elevation: 0,
      ),
      navigationRailTheme: NavigationRailThemeData(
        backgroundColor: background,
        useIndicator: false,
        selectedIconTheme: IconThemeData(color: scheme.tertiary),
        unselectedIconTheme: IconThemeData(color: scheme.onSurfaceVariant),
        selectedLabelTextStyle: TextStyle(
          color: scheme.tertiary,
          fontWeight: FontWeight.w700,
        ),
        unselectedLabelTextStyle: TextStyle(color: scheme.onSurfaceVariant),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: scheme.surfaceContainer,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide.none,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: DramaX.brand, width: 1.5),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: ButtonStyle(
          backgroundColor: WidgetStateProperty.resolveWith((states) =>
              states.contains(WidgetState.disabled)
                  ? scheme.surfaceContainerHighest
                  : scheme.primary),
          foregroundColor: WidgetStateProperty.all(scheme.onPrimary),
          padding: WidgetStateProperty.all(
            const EdgeInsets.symmetric(horizontal: 22, vertical: 14),
          ),
          shape: WidgetStateProperty.all(
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          ),
          textStyle: WidgetStateProperty.all(
            const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
          ),
          elevation: WidgetStateProperty.all(0),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: ButtonStyle(
          foregroundColor: WidgetStateProperty.all(scheme.onSurface),
          side: WidgetStateProperty.all(
            BorderSide(color: scheme.outlineVariant),
          ),
          padding: WidgetStateProperty.all(
            const EdgeInsets.symmetric(horizontal: 20, vertical: 13),
          ),
          shape: WidgetStateProperty.all(
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          ),
          textStyle: WidgetStateProperty.all(
            const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
          ),
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: ButtonStyle(
          foregroundColor: WidgetStateProperty.all(scheme.onSurfaceVariant),
        ),
      ),
    );
  }
}
