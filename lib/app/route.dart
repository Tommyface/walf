/// 澜影的十个页面与返回栈规则。
///
/// `depth` 决定转场方向与胶囊显隐：`depth == 0` 是 Tab 页，胶囊常驻；
/// 其余是二级页，胶囊隐藏。`parent` 决定返回去哪——`player` 的 parent 是
/// `detail` 而不是 `home`，从播放页返回永远回详情。
enum WeftRoute {
  home(0, null),
  follow(0, null),
  local(0, null),
  me(0, null),
  search(1, home),
  detail(1, home),
  player(2, detail),
  plugins(1, me),
  history(1, me),
  settings(1, me);

  const WeftRoute(this.depth, this.parent);

  final int depth;
  final WeftRoute? parent;

  bool get isTab => depth == 0;

  bool get isMedia => this == detail || this == player;

  /// 底部胶囊是否显示。与原型 `tabbar.classList.toggle('hide', DEP[cur]!==0 || media)` 等价。
  bool get showsCapsule => depth == 0 && !isMedia;

  /// 返回上一页。`parent == null` 时返回 null，交给系统返回键处理。
  WeftRoute? back() => parent;
}

/// 转场方向。用于选推入 / 弹出 / Tab 切换三组关键帧。
enum TransDir { push, pop, tab }

TransDir directionOf(WeftRoute from, WeftRoute to) {
  if (to == from.parent) return TransDir.pop;
  if (to.parent == from) return TransDir.push;
  if (to.depth == 0 && from.depth == 0) return TransDir.tab;
  return to.depth > from.depth ? TransDir.push : TransDir.pop;
}
