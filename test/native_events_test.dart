import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:weft/data/native_events.dart';
import 'package:weft/domain/models.dart';

AggregatedDrama card(
  String key, {
  String cover = '',
  int episodes = 0,
  List<AggregatedSource> sources = const [],
}) => AggregatedDrama(
  key: key,
  title: key,
  cover: cover,
  episodes: episodes,
  sourceCount: sources.length,
  sources: sources,
);

AggregatedSource src(String dramaId, String source) => AggregatedSource(
  source: source,
  dramaId: dramaId,
  title: dramaId,
);

void main() {
  tearDown(() => nativeEventDrainOverride = null);

  group('decodeNativeEvents', () {
    test('解析事件数组', () {
      final events = decodeNativeEvents(
        '[{"seq":1,"kind":"source","groupId":"g1","source":"a","ok":true,'
        '"done":1,"total":3,"items":[{"key":"k","title":"剧","sources":[]}]}]',
      );
      expect(events, hasLength(1));
      expect(events.first.kind, 'source');
      expect(events.first.groupId, 'g1');
      expect(events.first.progressLabel, '1/3');
      expect(events.first.items.single.key, 'k');
    });

    test('格式异常返回空列表，不抛异常', () {
      expect(decodeNativeEvents('not json'), isEmpty);
      expect(decodeNativeEvents('{}'), isEmpty);
    });

    test('done 事件可识别', () {
      final events = decodeNativeEvents('[{"kind":"done","groupId":"g"}]');
      expect(events.single.isDone, isTrue);
    });
  });

  group('mergeAggregated', () {
    test('同 key 合并：来源取并集、集数取最大、封面取第一个非空', () {
      final base = [
        card('a', cover: '', episodes: 10, sources: [src('a1', 's1')]),
      ];
      final incoming = [
        card('a', cover: 'http://c', episodes: 24, sources: [src('a2', 's2')]),
      ];
      final merged = mergeAggregated(base, incoming);
      expect(merged, hasLength(1));
      expect(merged.single.sources.map((item) => item.dramaId), ['a1', 'a2']);
      expect(merged.single.episodes, 24);
      expect(merged.single.cover, 'http://c');
      expect(merged.single.sourceCount, 2);
    });

    test('重复来源不重复计入', () {
      final merged = mergeAggregated(
        [card('a', sources: [src('a1', 's1')])],
        [card('a', sources: [src('a1', 's1')])],
      );
      expect(merged.single.sources, hasLength(1));
    });

    test('新 key 追加在后面，原顺序不变', () {
      final merged = mergeAggregated(
        [card('a'), card('b')],
        [card('c'), card('a')],
      );
      expect(merged.map((item) => item.key), ['a', 'b', 'c']);
    });

    test('空增量原样返回', () {
      final base = [card('a')];
      expect(mergeAggregated(base, const []), same(base));
    });
  });

  group('NativeEventPoller', () {
    test('只放行本轮 groupId 的事件', () async {
      nativeEventDrainOverride = () =>
          '[{"kind":"source","groupId":"mine","source":"a","done":1,"total":2},'
          '{"kind":"source","groupId":"other","source":"b","done":1,"total":2}]';
      final poller = NativeEventPoller(interval: const Duration(milliseconds: 5));
      final received = <NativeProgressEvent>[];
      final sub = poller.start('mine').listen(received.add);
      await Future<void>.delayed(const Duration(milliseconds: 40));
      await sub.cancel();
      poller.stop();
      expect(received, isNotEmpty);
      expect(received.every((event) => event.groupId == 'mine'), isTrue);
    });

    test('stopOnDone 收到 done 后停止轮询', () async {
      var calls = 0;
      nativeEventDrainOverride = () {
        calls++;
        return '[{"kind":"done","groupId":"g"}]';
      };
      final poller = NativeEventPoller(interval: const Duration(milliseconds: 5));
      final done = Completer<void>();
      final sub = poller.start('g', stopOnDone: true).listen((event) {
        if (event.isDone && !done.isCompleted) done.complete();
      });
      await done.future;
      await Future<void>.delayed(const Duration(milliseconds: 30));
      final settled = calls;
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(calls, settled, reason: 'done 之后不应继续轮询');
      await sub.cancel();
      poller.stop();
    });

    test('轮询内容异常时不影响后续轮询', () async {
      var round = 0;
      nativeEventDrainOverride = () {
        round++;
        return round == 1 ? 'broken' : '[{"kind":"source","groupId":"g","done":1,"total":1}]';
      };
      final poller = NativeEventPoller(interval: const Duration(milliseconds: 5));
      final received = <NativeProgressEvent>[];
      final sub = poller.start('g').listen(received.add);
      await Future<void>.delayed(const Duration(milliseconds: 40));
      await sub.cancel();
      poller.stop();
      expect(received, isNotEmpty);
    });
  });
}
