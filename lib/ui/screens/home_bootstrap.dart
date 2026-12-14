part of 'home_screen.dart';

/// 冷启动与视图模式切换。
///
/// 两个方法都不带 @override、也不是生命周期方法，可安全搬进 extension。
extension _HomeBootstrap on _HomeScreenState {
  /// 冷启动同步远端快照，再读缓存首帧。
  /// 同步失败不阻塞首屏：本地 catalogs.json 仍可作为兜底。
  Future<void> _seedSnapshotThenLoad() async {
    try {
      await widget.repository.syncCatalogSnapshot(
        widget.store.sources.map((site) => site.id).toList(),
      );
    } catch (error, stackTrace) {
      // 快照同步失败不影响后续本地缓存读取与现场抓取。
      // 但「为什么没数据」是排障高频问题，详情必须留痕。
      DiaryService.add('[Home] 冷启动快照同步失败: $error\n$stackTrace');
    }
    if (!mounted) return;
    _load(useCache: true);
  }

  void _setAggregateFirst(bool value) {
    _feed.patch(aggregateFirst: value);
    // 视图模式是用户偏好：立即落盘，冷启动由 provider 工厂读回。
    unawaited(
      saveUserChange(context, () => widget.store.setAggregateFirst(value)),
    );
    // 切回普通浏览：列表此前由聚合 body 占位，普通链路自勾选站源后已不再
    // 顺带加载（见 _onAggregateChanged），这里主动按当前站源取一次。
    if (!value && mounted) _load(useCache: true);
  }
}
