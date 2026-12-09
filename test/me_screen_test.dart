import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:weft/data/local/local_store.dart';
import 'package:weft/data/local_profiles.dart';
import 'package:weft/domain/repository_factory.dart';
import 'package:weft/ui/screens/me_screen.dart';

/// 只验证「我的」页的入口接线，不渲染真实 store。
void main() {
  testWidgets('四个入口都能点，回调各触发一次', (tester) async {
    var settings = 0, history = 0, plugins = 0;
    final store = _FakeStore();
    await tester.pumpWidget(
      MaterialApp(
        home: MeScreen(
          repository: _FakeRepository(),
          store: store,
          onOpenSettings: () => settings++,
          onOpenHistory: () => history++,
          onOpenPlugins: () => plugins++,
        ),
      ),
    );

    expect(find.text('我的'), findsOneWidget);
    expect(find.text('观看历史'), findsOneWidget);
    expect(find.text('播放源插件'), findsOneWidget);
    expect(find.text('全部设置'), findsOneWidget);

    await tester.tap(find.text('观看历史'));
    await tester.tap(find.text('播放源插件'));
    await tester.tap(find.text('全部设置'));
    await tester.pump();

    expect(history, 1);
    expect(plugins, 1);
    expect(settings, 1);
  });

  testWidgets('历史条数取自 library.history', (tester) async {
    final store = _FakeStore(historyCount: 7);
    await tester.pumpWidget(
      MaterialApp(
        home: MeScreen(
          repository: _FakeRepository(),
          store: store,
          onOpenSettings: () {},
          onOpenHistory: () {},
          onOpenPlugins: () {},
        ),
      ),
    );
    expect(find.text('7 部'), findsOneWidget);
  });
}

class _FakeStore implements LocalStore {
  _FakeStore({int historyCount = 0})
    : library = _FakeLibrary(historyCount: historyCount);

  @override
  final LibraryStore? library;

  @override
  LocalProfile get profile => const LocalProfile(id: 'default', name: '本机用户');

  @override
  bool get forceLogin => false;

  @override
  Set<String> get enabledModules => const {'hongguo'};

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeLibrary implements LibraryStore {
  _FakeLibrary({int historyCount = 0})
    : history = List.generate(
        historyCount,
        (i) => WatchEntry(
          drama: Drama(id: 'd$i', source: 'hongguo', title: '剧$i'),
          episode: 1,
          position: 0,
          duration: 100,
          updatedAt: DateTime(2026, 12, 9),
        ),
      );

  @override
  final List<WatchEntry> history;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeRepository implements AppRepository {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
