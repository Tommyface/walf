import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

export '../../domain/app_build.dart';

/// 应用版本号的唯一来源。
///
/// 与 pubspec.yaml 的 `version: 1.7.14+93` 保持一致；CI 出包可用
/// `--dart-define=WEFT_VERSION=x.y.z+build` 覆盖，避免 UI 与发布 tag 漂移。
/// 不要在此写死第二个版本号（历史上这里曾是 1.0.3，与 pubspec 差 7 个版本）。
const appVersion = String.fromEnvironment(
  'WEFT_VERSION',
  defaultValue: '1.7.14+93',
);

/// 是否编译电视模式。
///
/// 默认 **false**：本工程只做安卓手机版。所有 `television` 判定恒为 false，
/// 手机分支永久生效，电视分支成为不可达代码 —— Dart AOT 编译会把这些
/// 类与分支 tree-shake 掉，产物里不留痕迹。
///
/// 为什么用编译期开关而不是直接删文件：`remote_1.dart` 里的 RemoteButton /
/// RemoteTarget / RemoteGrid / RemoteEpisodeButton 手机端也在用
/// （detail_screen 的选集网格、episode_browser 的紧凑分支、catalog_filters
/// 的分类条）。整文件删会连带手机端编译失败。开关能一次性关掉全部电视分支，
/// 且可逆。
///
/// 要恢复电视端：`flutter build apk --dart-define=WEFT_TV=true`。
const bool kTelevisionSupported = bool.fromEnvironment(
  'WEFT_TV',
  defaultValue: false,
);

ThemeData televisionTheme(ThemeData theme) {
  final colors = theme.colorScheme;
  final focusSide = WidgetStateProperty.resolveWith<BorderSide?>(
    (states) => states.contains(WidgetState.focused)
        ? BorderSide(color: colors.primary, width: 3)
        : null,
  );
  final focusBackground = WidgetStateProperty.resolveWith<Color?>(
    (states) =>
        states.contains(WidgetState.focused) ? colors.primaryContainer : null,
  );
  final button = ButtonStyle(
    side: focusSide,
    minimumSize: const WidgetStatePropertyAll(Size(52, 48)),
    textStyle: const WidgetStatePropertyAll(TextStyle(fontSize: 17)),
  );
  return theme.copyWith(
    focusColor: colors.primaryContainer,
    iconButtonTheme: IconButtonThemeData(
      style: button.copyWith(backgroundColor: focusBackground),
    ),
    filledButtonTheme: FilledButtonThemeData(style: button),
    outlinedButtonTheme: OutlinedButtonThemeData(style: button),
    textButtonTheme: TextButtonThemeData(
      style: button.copyWith(backgroundColor: focusBackground),
    ),
    inputDecorationTheme: theme.inputDecorationTheme.copyWith(
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide(color: colors.primary, width: 3),
      ),
    ),
  );
}

class AppDevice {
  const AppDevice({this.television = false, this.version = appVersion});
  final bool television;
  final String version;
  static const channel = MethodChannel('duanju/device');

  static Future<AppDevice> detect({
    AppDevice fallback = const AppDevice(),
  }) async {
    if (defaultTargetPlatform != TargetPlatform.android) {
      return const AppDevice();
    }
    try {
      final data = await channel
          .invokeMapMethod<String, dynamic>('deviceInfo')
          .timeout(const Duration(seconds: 2));
      final television = data?['television'];
      if (television is! bool) return fallback;
      final version = data?['version'];
      return AppDevice(
        television: television,
        version: version is String && version.isNotEmpty
            ? version
            : fallback.version,
      );
    } on PlatformException {
      return fallback;
    } on MissingPluginException {
      return fallback;
    } on TimeoutException {
      return fallback;
    }
  }

  static Future<double> getBrightness() async {
    if (defaultTargetPlatform != TargetPlatform.android) return 0.5;
    try {
      final value = await channel.invokeMethod<double>('getBrightness');
      return (value ?? 0.5).clamp(0.0, 1.0);
    } catch (_) {
      return 0.5;
    }
  }

  static Future<void> setBrightness(double brightness) async {
    if (defaultTargetPlatform != TargetPlatform.android) return;
    try {
      await channel.invokeMethod('setBrightness', {'brightness': brightness.clamp(0.01, 1.0)});
    } catch (_) {}
  }

  static Future<void> resetBrightness() async {
    if (defaultTargetPlatform != TargetPlatform.android) return;
    try {
      await channel.invokeMethod('resetBrightness');
    } catch (_) {}
  }
}

class AppLayout extends InheritedWidget {
  const AppLayout({
    super.key,
    required this.television,
    this.version = appVersion,
    required super.child,
  });
  final bool television;
  final String version;

  static bool isTelevision(BuildContext context) {
    if (!kTelevisionSupported) return false;
    return context.dependOnInheritedWidgetOfExactType<AppLayout>()?.television ??
        false;
  }
  static String versionOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AppLayout>()?.version ??
      appVersion;

  @override
  bool updateShouldNotify(AppLayout oldWidget) =>
      television != oldWidget.television || version != oldWidget.version;
}
