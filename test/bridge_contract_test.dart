import 'package:flutter_test/flutter_test.dart';
import 'package:weft/data/bridge_actions.dart';
import 'package:weft/data/bridge_errors.dart';

void main() {
  group('NativeFailureKind 分类', () {
    test('16 个 Go 错误码落到正确分类', () {
      const expected = {
        'timeout': NativeFailureKind.timeout,
        'deadline_exceeded': NativeFailureKind.timeout,
        'network': NativeFailureKind.network,
        'connection_reset': NativeFailureKind.network,
        'dns_lookup_failed': NativeFailureKind.network,
        'http_500': NativeFailureKind.network,
        'parse_failed': NativeFailureKind.parse,
        'selector_miss': NativeFailureKind.parse,
        'regex_mismatch': NativeFailureKind.parse,
        'html_changed': NativeFailureKind.parse,
        'schema_invalid': NativeFailureKind.schema,
        'field_missing': NativeFailureKind.schema,
        'module_panic': NativeFailureKind.module,
        'capabilities_missing': NativeFailureKind.module,
        'unsupported_platform': NativeFailureKind.unsupported,
        'storage_full': NativeFailureKind.storage,
      };
      expected.forEach((code, kind) {
        expect(NativeFailureKind.fromCode(code), kind, reason: code);
      });
    });

    test('module 先于 schema：capabilities_missing 不被 schema 截走', () {
      expect(
        NativeFailureKind.fromCode('capabilities_missing'),
        NativeFailureKind.module,
      );
      expect(
        NativeFailureKind.fromCode('module_invalid_version'),
        NativeFailureKind.module,
      );
    });

    test('空码与未知码落 unknown', () {
      expect(NativeFailureKind.fromCode(null), NativeFailureKind.unknown);
      expect(NativeFailureKind.fromCode(''), NativeFailureKind.unknown);
      expect(NativeFailureKind.fromCode('whatever'), NativeFailureKind.unknown);
    });

    test('mustSurface 只覆盖 parse / schema / module', () {
      expect(NativeFailureKind.parse.mustSurface, isTrue);
      expect(NativeFailureKind.schema.mustSurface, isTrue);
      expect(NativeFailureKind.module.mustSurface, isTrue);
      expect(NativeFailureKind.timeout.mustSurface, isFalse);
      expect(NativeFailureKind.network.mustSurface, isFalse);
      expect(NativeFailureKind.unknown.mustSurface, isFalse);
    });
  });

  group('AppFailure', () {
    test('构造即带 kind', () {
      final f = AppFailure('解析失败', code: 'parse_failed', detail: '<html>');
      expect(f.kind, NativeFailureKind.parse);
      expect(f.mustSurface, isTrue);
      expect(f.detail, '<html>');
      expect(f.toString(), '解析失败');
    });

    test('无码时 kind 为 unknown', () {
      expect(AppFailure('炸了').kind, NativeFailureKind.unknown);
    });

    test('coverFailureText 四码一兜底', () {
      expect(coverFailureText('missing_cover'), '本站没有这张海报');
      expect(coverFailureText('timeout'), '海报加载超时，稍后重试');
      expect(coverFailureText('invalid_response'), '海报数据异常，稍后重试');
      expect(coverFailureText('request'), '海报请求失败，稍后重试');
      expect(coverFailureText(''), '海报暂不可用');
    });
  });

  group('超时表', () {
    test('八个特例', () {
      expect(timeoutFor(BridgeAction.moveDownloads).inSeconds, 620);
      expect(timeoutFor(BridgeAction.crossSource).inSeconds, 240);
      expect(timeoutFor(BridgeAction.aggregate).inSeconds, 240);
      expect(timeoutFor('aggregateSources').inSeconds, 240);
      expect(timeoutFor(BridgeAction.danmaku).inSeconds, 15);
      expect(timeoutFor(BridgeAction.preload).inSeconds, 20);
      expect(timeoutFor(BridgeAction.modules).inSeconds, 20);
      expect(timeoutFor(BridgeAction.installModule).inSeconds, 30);
      expect(timeoutFor(BridgeAction.removeModule).inSeconds, 30);
      expect(timeoutFor(BridgeAction.installFromRegistry).inSeconds, 180);
    });

    test('其余统一 70 秒', () {
      for (final a in ['catalog', 'detail', 'cover', 'downloads', 'initialize']) {
        expect(timeoutFor(a).inSeconds, 70, reason: a);
      }
    });
  });

  group('锁屏放行', () {
    test('九个动作始终放行', () {
      for (final a in unrestrictedActions) {
        expect(isUnrestricted(a), isTrue, reason: a);
      }
    });

    test('workLease 只有 end 放行', () {
      expect(isUnrestricted(BridgeAction.workLease, command: 'end'), isTrue);
      expect(isUnrestricted(BridgeAction.workLease, command: 'start'), isFalse);
    });

    test('lan 只放行四个收尾命令', () {
      for (final c in ['stop', 'respond', 'cancel', 'disconnect']) {
        expect(isUnrestricted(BridgeAction.lan, command: c), isTrue, reason: c);
      }
      expect(isUnrestricted(BridgeAction.lan, command: 'handoff'), isFalse);
    });

    test('业务动作锁屏时全拦', () {
      for (final a in ['catalog', 'detail', 'cover', 'downloads', 'storage']) {
        expect(isUnrestricted(a), isFalse, reason: a);
      }
    });
  });

  group('信封构造', () {
    test('session 与 sequence 只在传值时出现', () {
      expect(envelope('catalog', fields: {'source': 'a'}).containsKey('session'),
          isFalse);
      final e = envelope('catalog',
          fields: {'source': 'a'}, session: 'own:sc', sequence: 7);
      expect(e['session'], 'own:sc');
      expect(e['sequence'], 7);
      expect(e['source'], 'a');
      expect(e['action'], 'catalog');
    });

    test('aggregate 三个变体键集合符合 Go 侧', () {
      final page = BridgePayload.aggregate(
        sources: const ['a'],
        page: 2,
        contentKind: 'drama',
        query: 'q',
        adultView: false,
        groupId: 'g',
        refine: true,
        sourcesTagged: true,
      );
      expect(page.keys.toSet(), {
        'action', 'sources', 'page', 'contentKind', 'query',
        'adultView', 'groupId', 'refine', 'sourcesTagged',
      });
      final instant = BridgePayload.aggregate(
        mode: 'instant',
        sources: const ['a'],
        contentKind: '',
        adultView: false,
        sourcesTagged: false,
      );
      expect(instant.containsKey('stage'), isFalse);
      expect(instant.containsKey('page'), isFalse);
      // 动态类型筛选：category 透传给 Go → 站源 catalogPage(page, category)。
      final byCategory = BridgePayload.aggregate(
        sources: const ['hongguo'],
        contentKind: '',
        category: 'ai-drama',
        adultView: false,
      );
      expect(byCategory['category'], 'ai-drama');
      final sources = BridgePayload.aggregate(
        stage: 'sources',
        sources: const ['a'],
        query: 'q',
        aggregateKey: 'k',
        adultView: false,
      );
      expect(sources['stage'], 'sources');
      expect(sources.containsKey('contentKind'), isFalse);
      expect(sources.containsKey('sourcesTagged'), isFalse);
    });

    test('stream 两阶段', () {
      final r = BridgePayload.streamResolve(
        drama: const {'source': 'a'},
        chapter: 'raw',
        index: 3,
        quality: 2,
        sequence: 11,
      );
      expect(r['stage'], 'resolve');
      expect(r.containsKey('force'), isFalse);
      final rf = BridgePayload.streamResolve(
        drama: const {'source': 'a'},
        chapter: 'raw',
        index: 3,
        quality: 2,
        sequence: 11,
        force: true,
      );
      expect(rf['force'], isTrue);
      final fb = BridgePayload.streamFallback('sess', 12);
      expect(fb.keys.toSet(), {'action', 'stage', 'session', 'sequence'});
    });

    test('enqueueDownloads force 只在真时出现', () {
      final plain = BridgePayload.enqueueDownloads(
        drama: const {'source': 'a'},
        quality: 0,
        entries: const [
          {'chapter': 'c', 'index': 1},
        ],
      );
      expect(plain.containsKey('force'), isFalse);
      final forced = BridgePayload.enqueueDownloads(
        force: true,
        drama: const {'source': 'a'},
        quality: 0,
        entries: const [],
      );
      expect(forced['force'], isTrue);
    });

    test('cancelRead 带 session 与 sequence', () {
      final e = BridgePayload.cancelRead('own:catalog-a', 4);
      expect(e.keys.toSet(), {'action', 'session', 'sequence'});
    });

    test('controlDownloadBatch 空 expectedVersions 不出现', () {
      final a = BridgePayload.controlDownloadBatch(command: 'pause', jobIds: const ['1']);
      expect(a.containsKey('expectedVersions'), isFalse);
      final b = BridgePayload.controlDownloadBatch(
        command: 'delete',
        jobIds: const ['1'],
        expectedVersions: const {'1': 'v2'},
      );
      expect(b['expectedVersions'], {'1': 'v2'});
    });
  });

  group('动作分层', () {
    test('授权层内部两两不重叠', () {
      final auth = {
        'unrestricted': unrestrictedActions,
        'sourceScoped': sourceScopedActions,
        'dramaScoped': dramaScopedActions,
        'downloadScoped': downloadScopedActions,
        'hongguo': hongguoActions,
      };
      final seen = <String, List<String>>{};
      auth.forEach((group, set) {
        for (final action in set) {
          seen.putIfAbsent(action, () => <String>[]).add(group);
        }
      });
      final dup = {
        for (final e in seen.entries)
          if (e.value.length > 1) e.key: e.value,
      };
      expect(dup, isEmpty);
      expect(seen.length, greaterThan(25));
    });

    test('执行层内部两两不重叠', () {
      final overlap = dedicatedActions.intersection(cancellableReadActions);
      expect(overlap, isEmpty);
    });

    test('授权层与执行层可以交叉（同一动作既授权又超时取消）', () {
      expect(cancellableReadActions.contains(BridgeAction.catalog), isTrue);
      expect(sourceScopedActions.contains(BridgeAction.catalog), isTrue);
      expect(cancellableReadActions.contains(BridgeAction.danmaku), isTrue);
      expect(hongguoActions.contains(BridgeAction.danmaku), isTrue);
      expect(dedicatedActions.contains(BridgeAction.modules), isTrue);
      expect(unrestrictedActions.contains(BridgeAction.modules), isTrue);
    });

    test('dramaScoped 含下载与本地播放（要下载权限）', () {
      expect(dramaScopedActions.contains(BridgeAction.enqueueDownloads), isTrue);
      expect(dramaScopedActions.contains(BridgeAction.localPlayback), isTrue);
    });

    test('dedicated 模块动作走管理池', () {
      expect(dedicatedActions.length, 7);
      expect(dedicatedActions.contains(BridgeAction.modules), isTrue);
    });

    test('cancellableReadActions 覆盖所有 _read 作用域', () {
      expect(
        cancellableReadActions,
        containsAll(<String>[
          BridgeAction.catalog,
          BridgeAction.categories,
          BridgeAction.suggestions,
          BridgeAction.recommendations,
          BridgeAction.metadata,
          BridgeAction.danmaku,
          BridgeAction.preload,
          BridgeAction.prepareHandoff,
          BridgeAction.aggregate,
        ]),
      );
      expect(cancellableReadActions.length, 9);
    });
  });
}

