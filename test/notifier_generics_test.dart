import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:weft/state/list_notifier.dart';
import 'package:weft/state/paged_feed_notifier.dart';

final _listProvider =
    NotifierProvider<ListNotifier<String>, List<String>>(
      () => ListNotifier<String>(const ['a']),
    );

final _pagedProvider = NotifierProvider.autoDispose
    .family<PagedFeedNotifier<String>, PagedFeedState<String>, String>(
      (key) => PagedFeedNotifier<String>(),
    );

void main() {
  test('泛型 ListNotifier 通过 NotifierProvider 正常工作', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    expect(container.read(_listProvider), ['a']);
    final notifier = container.read(_listProvider.notifier);
    notifier.addAll(['b', 'c']);
    notifier.removeWhere((item) => item == 'b');
    notifier.sortBy((a, b) => b.compareTo(a));
    expect(container.read(_listProvider), ['c', 'a']);
  });

  test('泛型 PagedFeedNotifier 的 alive 在 dispose 后返回 false', () {
    final container = ProviderContainer();
    container.listen(_pagedProvider('feed'), (previous, next) {});
    final notifier = container.read(_pagedProvider('feed').notifier);
    final generation = notifier.begin();
    expect(notifier.alive(generation), isTrue);
    notifier.replace(['x'], hasMore: false);
    expect(container.read(_pagedProvider('feed')).items, ['x']);

    container.dispose();
    expect(notifier.alive(generation), isFalse);
  });
}
