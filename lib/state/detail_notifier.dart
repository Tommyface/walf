import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/follow_state.dart';
import '../domain/models.dart';
import '../repository/app_repository.dart';
import 'app_providers.dart';
import './app_providers.dart';

/// 详情页的加载状态。
///
/// 从 `_DetailScreenState` 的四个字段搬出来：`_detail` / `_error` /
/// `_loading` / `_episodePage`。`_generation` 留在 Notifier 内部当并发闸门，
/// 不暴露给 UI。
class DetailState {
  const DetailState({
    this.detail,
    this.error,
    this.loading = true,
    this.episodePage = 0,
  });

  final DramaDetail? detail;
  final String? error;
  final bool loading;
  final int episodePage;

  List<Episode> get episodes => detail?.episodes ?? const [];

  DetailState copyWith({
    DramaDetail? detail,
    String? error,
    bool clearError = false,
    bool? loading,
    int? episodePage,
  }) => DetailState(
    detail: detail ?? this.detail,
    error: clearError ? null : (error ?? this.error),
    loading: loading ?? this.loading,
    episodePage: episodePage ?? this.episodePage,
  );
}

class DetailNotifier extends StateNotifier<DetailState> {
  DetailNotifier(this._repository) : super(const DetailState());

  final AppRepository _repository;

  int _generation = 0;

  /// 当前代次，屏幕侧在副作用前校验。
  int get generation => _generation;

  /// 拉详情。成功时回调 [onLoaded] 让屏幕执行副作用（发布、补全、落盘）。
  ///
  /// 副作用留在屏幕是因为它们要 `context` 与 `widget.store`；Notifier 只负责
  /// 「取数 + 写状态 + 代次校验」。
  Future<DramaDetail?> load(
    Drama drama, {
    required WatchEntry? watched,
    required int profileEpoch,
    required int Function() currentEpoch,
    required int pageSize,
  }) async {
    final generation = ++_generation;
    // DetailScreen 在 initState 里调用 load：同步置 loading 等于在构建期改
    // provider，Riverpod 会抛 StateNotifierListenerError。让出一个事件循环，
    // 构建结束后再写状态；generation 校验保证期间的新调用不会被旧请求覆盖。
    await Future<void>.delayed(Duration.zero);
    if (generation != _generation) return null;
    state = state.copyWith(loading: true, clearError: true);
    try {
      final detail = await _repository.detail(drama);
      if (!mounted ||
          generation != _generation ||
          profileEpoch != currentEpoch()) {
        return null;
      }
      final merged = _repository.catalogUpdates.current(drama).merge(detail.drama);
      state = DetailState(
        detail: DramaDetail(merged, detail.episodes, warning: detail.warning),
        loading: false,
        episodePage: resumeEpisodeIndex(detail.episodes, watched) ~/ pageSize,
      );
      return state.detail;
    } catch (error) {
      if (!mounted || generation != _generation) return null;
      state = state.copyWith(error: error.toString(), loading: false);
      _repository.catalogUpdates.publish(
        _repository.catalogUpdates.current(drama),
        retryCover: true,
      );
      return null;
    }
  }

  /// 当前代次是否仍然有效（屏幕侧在副作用前校验）。
  bool get alive => mounted;

  /// 追剧、评分等本地改动后覆盖详情，并把新数据广播出去。
  void replaceDrama(Drama updated) {
    final current = state.detail;
    if (current == null) return;
    state = state.copyWith(
      detail: DramaDetail(updated, current.episodes, warning: current.warning),
    );
    _repository.catalogUpdates.publish(updated);
  }

  void setEpisodePage(int page) {
    if (state.episodePage == page) return;
    state = state.copyWith(episodePage: page);
  }

  @override
  void dispose() {
    _generation++;
    super.dispose();
  }
}

/// 详情页状态：按剧 id 分家族，`autoDispose` 离开即释放。
final detailStateProvider = StateNotifierProvider.autoDispose
    .family<DetailNotifier, DetailState, String>(
      (ref, dramaId) => DetailNotifier(ref.watch(repositoryProvider)),
    );
