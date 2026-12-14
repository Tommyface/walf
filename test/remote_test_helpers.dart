import 'package:weft/ui/components/app_layout.dart';
import 'package:weft/data/core_bridge.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures.dart';

void focusRemote(WidgetTester tester, Finder finder) {
  final detector = find
      .descendant(of: finder, matching: find.byType(FocusableActionDetector))
      .first;
  final container = find
      .descendant(of: detector, matching: find.byType(AnimatedContainer))
      .first;
  Focus.of(tester.element(container)).requestFocus();
}

/// 电视测试宿主：PlayerScreen / 电视页含 ConsumerWidget，必须自带 ProviderScope。
/// [repository] 传入用例自己的仓库（含脚本化行为）；不传则用基础夹具。
Widget televisionHost({
  required Widget child,
  AppRepository? repository,
}) {
  final container = pumpedContainer(repository ?? FixtureRepository());
  return UncontrolledProviderScope(
    container: container,
    child: MaterialApp(
      theme: televisionTheme(ThemeData.dark()),
      builder: (_, child) => AppLayout(
        television: true,
        child: Shortcuts(
          shortcuts: const {
            SingleActivator(LogicalKeyboardKey.select): ActivateIntent(),
            SingleActivator(LogicalKeyboardKey.goBack): DismissIntent(),
          },
          child: FocusTraversalGroup(child: child!),
        ),
      ),
      home: child,
    ),
  );
}
