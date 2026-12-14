import 'package:material_ui/material_ui.dart';

import 'moving_scope.dart';
import 'route.dart';
import 'transition.dart';

/// 澜影的页面转场。
///
/// 与设计稿 `prototype-v3.html` line 1336–1345 逐值对应（批次 D3）。四段关键帧：
/// - push 新屏：`+34%/.35 → 0/1`（[WeftTransition.pushEnterOffset]）
/// - push 旧屏：`0/1 → -28%/.5`（[WeftTransition.pushExitOffset]）
/// - pop 新屏：`-28%/.5 → 0/1`（复用 pushExit，反向）
/// - pop 旧屏：`0/1 → +100%/1`（[WeftTransition.popExitOffset]）
///
/// Flutter 侧用两个 animation 实现：
/// - `animation` 正向=本页 push 进入，反向=本页 pop 退出；
/// - `secondaryAnimation` 正向=本页被新页覆盖（旧屏退），反向=覆盖者离开本页露出（新屏进）。
class WeftPageRoute<T> extends PageRouteBuilder<T> {
  WeftPageRoute({
    required this.builder,
    RouteSettings? settings,
    this.route,
    this.fullscreenDialog = false,
    this.enableEdgeSwipe = true,
  }) : super(
         // D4：传入 WeftRoute 时用它作路由名，让「播放页返回落详情」等规则
         // 在生产导航栈里可观测（settings.name），不再只活在测试里。
         settings:
             settings ??
             (route == null ? null : RouteSettings(name: route.name)),
         transitionDuration: WeftTransition.push,
         reverseTransitionDuration: WeftTransition.push,
         pageBuilder: (context, animation, secondaryAnimation) {
           // 新页一进来就标记「运动中」，380ms 后自动复位。
           WidgetsBinding.instance.addPostFrameCallback((_) {
             if (context.mounted) MovingScope.mark(context);
           });
           return builder(context);
         },
         transitionsBuilder: (context, animation, secondaryAnimation, child) =>
             _transitions(
               context,
               animation,
               secondaryAnimation,
               child,
               enableEdgeSwipe: enableEdgeSwipe,
             ),
       );

  final WidgetBuilder builder;

  /// D4：本路由对应的语义页面。仅用于派生 RouteSettings.name，不改变导航行为。
  final WeftRoute? route;

  /// E3：是否启用左缘右拖返回。默认开；根页/fullscreen 可关。
  final bool enableEdgeSwipe;

  @override
  final bool fullscreenDialog;

  static Widget _transitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child, {
    bool enableEdgeSwipe = true,
  }) {
    // 本页主动画：正向（push 进入）从 +34%/.35 到 0/1；
    // 反向（pop 退出）从 0/1 到 +100%/1。
    final pushing = animation.status != AnimationStatus.reverse;
    final enterCurve = CurvedAnimation(
      parent: animation,
      curve: WeftTransition.ease,
      reverseCurve: WeftTransition.ease.flipped,
    );
    final primaryOffset = pushing
        ? Tween<Offset>(
            begin: const Offset(WeftTransition.pushEnterOffset, 0),
            end: Offset.zero,
          ).animate(enterCurve)
        : Tween<Offset>(
            begin: const Offset(WeftTransition.popExitOffset, 0),
            end: Offset.zero,
          ).animate(enterCurve);
    final primaryFade = pushing
        ? Tween<double>(
            begin: WeftTransition.pushEnterOpacity,
            end: 1,
          ).animate(enterCurve)
        : enterCurve; // pop 退出保持不透明

    // 旧屏：本页被覆盖时从 0/1 退到 -28%/.5；覆盖者离开时反向露出。
    final secondaryCurve = CurvedAnimation(
      parent: secondaryAnimation,
      curve: WeftTransition.ease,
      reverseCurve: WeftTransition.ease.flipped,
    );
    final secondaryOffset = Tween<Offset>(
      begin: Offset.zero,
      end: const Offset(WeftTransition.pushExitOffset, 0),
    ).animate(secondaryCurve);
    final secondaryFade = Tween<double>(
      begin: 1,
      end: WeftTransition.pushExitOpacity,
    ).animate(secondaryCurve);

    final transition = SlideTransition(
      position: secondaryOffset,
      child: FadeTransition(
        opacity: secondaryFade,
        child: SlideTransition(
          position: primaryOffset,
          child: FadeTransition(opacity: primaryFade, child: child),
        ),
      ),
    );
    if (!enableEdgeSwipe) return transition;
    // E3：左缘右拖返回。只在静止态响应；拖动进度覆盖本页水平位移，
    // 父屏露出（-28%→0）由 secondaryOffset 在 pop 阶段按 D3 关键帧完成。
    return EdgeSwipeBack(
      enabled: animation.isCompleted,
      onCommitted: () => Navigator.of(context).maybePop(),
      commitOffset: WeftTransition.popExitOffset,
      child: transition,
    );
  }
}

/// E3 左缘侧滑返回手势层。
///
/// - 起手点必须在屏幕左缘 [WeftTransition.edgeSwipeWidth] 内；
/// - 拖动时把本页按 `dx/屏宽` 右移（最多 +100%，与 pop 关键帧同向）；
/// - 松手时 [shouldCommitEdgeSwipe] 判定提交（pop）或回弹（回 0）。
///
/// 用 [ValueNotifier] 存进度而非 setState，避免重建子树的转场动画状态。
class EdgeSwipeBack extends StatefulWidget {
  const EdgeSwipeBack({
    super.key,
    required this.child,
    required this.onCommitted,
    this.enabled = true,
    this.commitOffset = WeftTransition.popExitOffset,
  });

  final Widget child;
  final VoidCallback onCommitted;
  final bool enabled;
  final double commitOffset;

  @override
  State<EdgeSwipeBack> createState() => _EdgeSwipeBackState();
}

class _EdgeSwipeBackState extends State<EdgeSwipeBack> {
  final _progress = ValueNotifier<double>(0);
  bool _dragging = false;
  double _startDx = 0;

  @override
  void dispose() {
    _progress.dispose();
    super.dispose();
  }

  void _onStart(DragStartDetails details) {
    if (!widget.enabled) return;
    // 只认左缘起手：起手点必须在屏幕左缘 edgeSwipeWidth 内。
    _startDx = details.globalPosition.dx;
    _dragging = _startDx <= WeftTransition.edgeSwipeWidth;
    if (_dragging) _progress.value = 0;
  }

  void _onUpdate(DragUpdateDetails details) {
    if (!_dragging) return;
    final width = MediaQuery.sizeOf(context).width;
    // 位移取「当前位置 - 起手位置」，只算右拖（左拖不产生返回位移）。
    final dx = details.globalPosition.dx - _startDx;
    _progress.value = edgeSwipeProgress(dx < 0 ? 0 : dx, width);
  }

  void _onEnd(DragEndDetails details) {
    if (!_dragging) return;
    _dragging = false;
    if (shouldCommitEdgeSwipe(_progress.value)) {
      widget.onCommitted();
    } else {
      _progress.value = 0; // 回弹
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) return widget.child;
    // 手势层放最外层：拖动时 Transform 只移动内层，不破坏命中测试。
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onHorizontalDragStart: _onStart,
      onHorizontalDragUpdate: _onUpdate,
      onHorizontalDragEnd: _onEnd,
      child: ValueListenableBuilder<double>(
        valueListenable: _progress,
        builder: (context, progress, child) => Transform.translate(
          offset: Offset(
            progress * MediaQuery.sizeOf(context).width * widget.commitOffset,
            0,
          ),
          child: child,
        ),
        child: widget.child,
      ),
    );
  }
}

/// Tab 切换的转场：纵向 +14px 淡入 260ms、纯淡出 140ms。
///
/// 与 design-ref line 1344 一致：`run(next,[{opacity:0,transform:translate3d(0,14px,0)},
/// {opacity:1,transform:translate3d(0,0,0)}],260)`。此前是横向 3%，与设计稿不符。
class WeftTabSwitcher extends StatelessWidget {
  const WeftTabSwitcher({super.key, required this.index, required this.child});

  final int index;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return AnimatedSwitcher(
      duration: WeftTransition.tabIn,
      reverseDuration: WeftTransition.tabOut,
      switchInCurve: WeftTransition.ease,
      switchOutCurve: WeftTransition.ease.flipped,
      transitionBuilder: (child, animation) => FadeTransition(
        opacity: animation,
        child: Transform.translate(
          offset: Offset(
            0,
            WeftTransition.tabEnterOffsetY * (1 - animation.value),
          ),
          child: child,
        ),
      ),
      layoutBuilder: (current, previous) => Stack(
        alignment: Alignment.topLeft,
        children: [...previous, if (current != null) current],
      ),
      child: KeyedSubtree(key: ValueKey(index), child: child),
    );
  }
}
