import 'package:flutter_riverpod/flutter_riverpod.dart';

/// 简单列表状态：只有一份数据，没有分页。
///
/// 模块列表、本地媒体、下载列表这类「一次取全、就地增删」的页面用它，
/// 不需要分页状态机，但同样要摆脱 `setState`。
class ListNotifier<T> extends StateNotifier<List<T>> {
  ListNotifier([List<T> initial = const []]) : super(initial);

  void replace(List<T> items) => state = items;

  void add(T item) => state = [...state, item];

  void addAll(Iterable<T> items) => state = [...state, ...items];

  void removeWhere(bool Function(T item) test) =>
      state = state.where((item) => !test(item)).toList();

  void upsert(T item, String Function(T item) idOf, T Function(T old) replace) {
    state = [
      for (final existing in state)
        idOf(existing) == idOf(item) ? replace(existing) : existing,
    ];
  }

  void sortBy(int Function(T a, T b) compare) =>
      state = [...state]..sort(compare);

  void touch() => state = [...state];
}

/// 按 key 分家族；`autoDispose` 离开页面即释放。
final listProvider = StateNotifierProvider.autoDispose
    .family<ListNotifier<Object?>, List<Object?>, String>(
      (ref, key) => ListNotifier<Object?>(),
    );
