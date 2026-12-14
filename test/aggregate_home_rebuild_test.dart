import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// 回归：首页浏览态必须 watch 聚合 provider，否则 notifier 把 state 从
/// loading 更新成 N 条 items 后，界面不会重建，永远停在"一直加载/0 部"。
///
/// 现象：日志显示 `[聚合首页] 返回 items=24 succeeded=1/1`，但界面仍转圈。
/// 根因：所有渲染 getter(_loading/_items/_error/_warning) 走 ref.read，
///       唯一 ref.watch 藏在 _state getter 里，而 _state 只在搜索态被读取，
///       浏览态 build 从不触达它 → 没有订阅 → 不重建。
void main() {
  const path = 'lib/ui/screens/aggregated_home_screen.dart';

  String buildBody(String source) {
    const marker = 'Widget build(BuildContext context) {';
    final start = source.indexOf(marker);
    expect(start, greaterThanOrEqualTo(0), reason: '应能定位到 build 方法');
    // 取 build 方法体，直到方法结束的大括号（以 _body(theme) 调用为界足够）。
    final from = source.substring(start);
    final bodyEnd = from.indexOf('\n  }');
    expect(bodyEnd, greaterThan(0), reason: '应能定位到 build 方法结尾');
    return from.substring(0, bodyEnd);
  }

  test('浏览态 build 在渲染 _body 前建立对聚合 provider 的 watch 订阅', () {
    final source = File(path).readAsStringSync();
    final body = buildBody(source);

    // _state getter 内部是 ref.watch(aggregateFeedProvider(...))。
    // build 必须在 _body(theme) 之前读取 _state 来建立订阅。
    final bodyIndex = body.indexOf('_body(theme)');
    expect(bodyIndex, greaterThan(0), reason: 'build 应调用 _body 渲染列表');

    final beforeBody = body.substring(0, bodyIndex);
    expect(
      beforeBody.contains('_state'),
      isTrue,
      reason: 'build 必须在渲染前读取 _state（唯一含 ref.watch 的 getter），'
          '否则浏览态不订阅 provider，聚合返回数据后界面不会重建（首页一直加载/0 部）',
    );
  });
}
