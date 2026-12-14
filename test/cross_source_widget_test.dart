import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:weft/data/local/local_store.dart';
import 'package:weft/domain/models.dart';
import 'package:weft/state/app_providers.dart';
import 'package:weft/ui/screens/detail_screen.dart';

import 'fixtures.dart';
import 'library_feature_fixtures.dart';
import 'test_sources.dart';

void main() {
  registerTestSources();

  testWidgets('详情页换源后显示跨源续播进度', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final store = LocalStore(await SharedPreferences.getInstance());
    addTearDown(store.dispose);
    final repository = LibraryFeatureRepository();
    final original = LibraryFeatureRepository.first;
    await store.saveWatch(
      WatchEntry(
        drama: original,
        episode: 1,
        position: 12,
        duration: 60,
        updatedAt: DateTime.utc(2026, 9, 21),
      ),
    );
    const switched = Drama(
      id: 'huangdou:one',
      source: 'huangdou',
      title: '合成一号',
      episodes: 2,
    );
    final container = ProviderContainer(
      overrides: [repositoryProvider.overrideWithValue(repository)],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      scopedWidget(
        MaterialApp(
          home: DetailScreen(
            drama: switched,
            repository: repository,
            store: store,
          ),
        ),
        container,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('继续播放 · 第 1 集'), findsOneWidget);
    expect(store.watchedFor(switched)!.position, 12);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
