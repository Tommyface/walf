import 'package:flutter/material.dart';

import 'moving_scope.dart';
import 'transition.dart';

/// 澜影的页面转场。
///
/// 与 Material 默认转场的三点差别：
/// 1. **时长 340ms**（默认 300ms）——`EASE` 的尾段要时间收敛，300ms 会显得「突然停住」。
/// 2. **位移 + 淡入同时**——默认只位移，深色主题下纯位移会让新页像「贴」上来。
/// 3. **只滑入 6%**——整屏滑入在深色底上位移感过强，6% 足够表达「向前一层」。
class WeftPageRoute<T> extends PageRouteBuilder<T> {
  WeftPageRoute({
    required this.builder,
    super.settings,
    this.fullscreenDialog = false,
  }) : super(
         transitionDuration: WeftTransition.push,
         reverseTransitionDuration: WeftTransition.push,
         pageBuilder: (context, animation, secondaryAnimation) {
           // 新页一进来就标记「运动中」，380ms 后自动复位。
           WidgetsBinding.instance.addPostFrameCallback((_) {
             if (context.mounted) MovingScope.mark(context);
           });
           return builder(context);
         },
         transitionsBuilder: (context, animation, secondaryAnimation, child) {
           final curved = CurvedAnimation(
             parent: animation,
             curve: WeftTransition.ease,
             reverseCurve: WeftTransition.ease.flipped,
           );
           return SlideTransition(
             position: Tween<Offset>(
               begin: const Offset(0.06, 0),
               end: Offset.zero,
             ).animate(curved),
             child: FadeTransition(opacity: curved, child: child),
           );
         },
       );

  final WidgetBuilder builder;

  @override
  final bool fullscreenDialog;
}

/// Tab 切换的转场：横向位移 3%，入场 260ms、出场 140ms。
///
/// 出场比入场快（`tabIn × 0.54`）：Tab 之间的切换是「平移视线」，
/// 不是「进入新层级」，慢了会让连续点 Tab 时叠着动画。
class WeftTabSwitcher extends StatelessWidget {
  const WeftTabSwitcher({
    super.key,
    required this.index,
    required this.child,
  });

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
        child: SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(0.03, 0),
            end: Offset.zero,
          ).animate(animation),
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
