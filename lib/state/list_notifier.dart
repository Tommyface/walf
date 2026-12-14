import 'package:flutter_riverpod/flutter_riverpod.dart';

/// 简单列表状态：只有一份数据，没有分页。
///
/// 模块列表、本地媒体、下载列表这类「一次取全、就地增删」的页面用它，
/// 不需要分页状态机，但同样要摆脱 `setState`。
class ListNotifier<T> extends Notifier<List<T>> {
  ListNotifier([List<T> initial = const []]) : _initial = initial;

  final List<T> _initial;

  @override
  List<T> build() => _initial;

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

/// 列表 provider 由各页面按元素类型自行声明（见 modules_screen / downloads_screen /
/// local_media_screen）。
///
/// 不能用 `ListNotifier<Object?>` 家族再在页面里 as 成具体类型：Dart 泛型不协变，
/// 运行时会抛 `type 'ListNotifier<Object?>' is not a subtype of ...`。Riverpod 的
/// family 只能按运行时 key 区分、无法按元素类型参数化，故改为每页一个 typed provider。
