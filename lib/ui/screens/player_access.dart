part of 'player_screen.dart';

/// 用户/权限变更时的收尾：停预加载、挂起增强、断开弹幕。
///
/// 不带 @override，也不是生命周期方法，可安全搬进 extension。
extension _PlayerAccess on _PlayerScreenState {
  void _accessChanged() {
    if (!_closed &&
        (widget.store.profileEpoch != _profileEpoch || widget.store.locked)) {
      _preloader.clear();
      _enhancement.suspend();
      _handoffOwned = false;
      _playIntent = false;
      widget.handoff?.fail('接收端用户已变更');
      unawaited(_player.pause());
    }
    if (!_closed &&
        (widget.store.profileEpoch != _profileEpoch ||
            widget.store.locked ||
            !widget.store.allowsSource('hongguo'))) {
      _danmaku.setPlan(null);
    }
  }
}
