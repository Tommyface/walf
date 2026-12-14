import 'dart:convert';

import 'package:weft/data/core_bridge.dart';
import 'package:weft/data/local_profiles.dart';
import 'package:weft/data/local/local_store.dart';
import 'package:weft/main.dart';
import 'package:weft/domain/models.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'test_sources.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fixtures.dart';

void main() {
  registerTestSources();
  TestWidgetsFlutterBinding.ensureInitialized();
  const drama = Drama(id: 'hongguo:1', source: 'hongguo', title: '合成短剧');
  const denied = Drama(id: 'huangdou:2', source: 'huangdou', title: '受限合成短剧');

  test(
    'profiles require an admin password, isolate records and lock on restart',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final store = LocalStore(prefs);
      await store.toggleFavorite(drama);
      await expectLater(
        store.saveProfile(name: '访客', sources: ['hongguo'], download: false),
        throwsStateError,
      );
      await store.saveProfile(
        id: 'default',
        name: '管理员',
        sources: [],
        download: true,
        pin: 'abcdef12',
      );
      await store.saveProfile(
        name: '访客',
        sources: ['hongguo'],
        download: false,
      );
      final visitor = store.profiles.firstWhere((p) => !p.admin);
      await store.switchProfile(visitor.id);
      expect(store.favorites, isEmpty);
      expect(store.sources.map((s) => s.id), ['hongguo']);
      expect(store.canDownload, isFalse);
      await store.toggleFavorite(denied);
      expect(store.favorites, isEmpty);
      await store.toggleFavorite(drama);
      await store.clearHistory();
      await expectLater(
        store.switchProfile('default', pin: 'wrong'),
        throwsStateError,
      );
      expect(store.profile.id, visitor.id);
      await store.switchProfile('default', pin: 'abcdef12');
      expect(store.favorites.single.id, drama.id);
      expect(prefs.getString('profiles'), isNot(contains('abcdef12')));
      expect(store.forceLogin, isTrue);
      final restarted = LocalStore(prefs);
      expect(restarted.forceLogin, isTrue);
      expect(restarted.locked, isTrue);
      expect(restarted.sources, isEmpty);
      await restarted.switchProfile('default', pin: 'abcdef12');
      expect(restarted.canDownload, isTrue);
      await restarted.setForceLogin(false);
      expect(restarted.forceLogin, isFalse);
      final unlocked = LocalStore(prefs);
      expect(unlocked.forceLogin, isFalse);
      expect(unlocked.locked, isFalse);
      expect(unlocked.canDownload, isTrue);
      unlocked.lock();
      expect(unlocked.locked, isTrue);
      await unlocked.switchProfile('default', pin: 'abcdef12');
      expect(unlocked.locked, isFalse);
      store.dispose();
      restarted.dispose();
      unlocked.dispose();
    },
  );

  test('backup roundtrip validates before replacing account data', () async {
    SharedPreferences.setMockInitialValues({
      'plugin_secret': 'must-stay-local',
    });
    final store = LocalStore(await SharedPreferences.getInstance());
    await store.toggleFavorite(drama);
    await store.saveWatch(
      WatchEntry(
        drama: drama,
        episode: 2,
        position: 11,
        duration: 60,
        updatedAt: DateTime.now(),
      ),
    );
    final backup = await store.exportBackup();
    expect(backup, isNot(contains('must-stay-local')));
    await store.toggleFavorite(drama);
    await store.importBackup(backup);
    expect(store.favorites.single.id, drama.id);
    expect(store.watched(drama.id)?.position, 11);
    final invalid = jsonDecode(backup) as Map<String, dynamic>;
    (invalid['profiles'] as List).add({
      'id': '../escape',
      'name': 'bad',
      'sources': [],
    });
    await expectLater(
      store.importBackup(jsonEncode(invalid)),
      throwsA(anything),
    );
    expect(store.favorites.single.id, drama.id);
    expect(store.preferences.getString('plugin_secret'), 'must-stay-local');
    store.dispose();
  });

  test(
    'native entry points reject denied sources and downloads before native I/O',
    () async {
      SharedPreferences.setMockInitialValues({
        'profiles': jsonEncode([
          const LocalProfile(
            id: 'default',
            name: '管理员',
            admin: true,
            salt: '11111111111111111111111111111111',
            pinHash:
                'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
          ).toJson(),
          const LocalProfile(
            id: 'viewer',
            name: '只看红果',
            sources: ['hongguo'],
            download: false,
          ).toJson(),
        ]),
        'activeProfile': 'viewer',
      });
      final store = LocalStore(await SharedPreferences.getInstance());
      final repository = NativeRepository()..access = store;
      expect(repository.supportsDownloads, isFalse);
      for (final request in [
        () => repository.catalog('huangdou'),
        () => repository.cached('huangdou'),
        () => repository.detail(denied),
        () => repository.cover(denied),
        () => repository.resolve(denied, Episode({'id': '1'}, 1)),
        () => repository.enqueueDownloads(DramaDetail(drama, []), [
          Episode({'id': '1'}, 1),
        ]),
        () => repository.localPlayback(drama, Episode({'id': '1'}, 1)),
      ]) {
        await expectLater(
          request(),
          throwsA(
            isA<AppFailure>().having(
              (e) => e.message,
              'message',
              anyOf(contains('权限'), contains('版本不包含')),
            ),
          ),
        );
      }
      store.dispose();
    },
  );

  testWidgets('online-only home hides download navigation and denied sources', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      'profiles': jsonEncode([
        const LocalProfile(
          id: 'default',
          name: '管理员',
          admin: true,
          salt: '11111111111111111111111111111111',
          pinHash:
              'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
        ).toJson(),
        const LocalProfile(
          id: 'viewer',
          name: '只看红果',
          sources: ['hongguo'],
          download: false,
        ).toJson(),
      ]),
      'activeProfile': 'viewer',
    });
    final store = LocalStore(await SharedPreferences.getInstance());
    final repository = FixtureRepository();
    await tester.pumpWidget(
      scopedWidget(
        DuanjuApp(repository: repository, store: store),
        pumpedContainer(repository),
      ),
    );
    await tester.pumpAndSettle();
    // viewer 无下载权限：首页不渲染下载入口。
    expect(find.text('下载'), findsNothing);
    // v3 聚合首页不再显示旧的中文站源别名（黄豆/黄果 AI/红果）；
    // 站源以模块 id 呈现且不单独占文本位，改为验证首页正常渲染出内容。
    expect(find.text('黄豆'), findsNothing);
    expect(find.text('黄果 AI'), findsNothing);
    expect(find.text('测试短剧'), findsWidgets);
    await tester.pumpWidget(const SizedBox.shrink());
    store.dispose();
  });
}
