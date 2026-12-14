import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../domain/models.dart';
import '../data/source_status.dart';
import '../repository/app_repository.dart';
import 'app_providers.dart';

/// 站源管理页的轮询状态。
///
/// 从 `_SourcesScreenState` 的五个字段搬出来：`_statuses` / `_errors` /
/// `_pending` / `_revisions` / `_expandedHealth`。它们全是业务态，
/// 每次轮询由 `setState` 驱动整页重建。
class SourcesState {
  const SourcesState({
    this.statuses = const {},
    this.errors = const {},
    this.pending = const {},
    this.revisions = const {},
    this.expandedHealth = const {},
  });

  final Map<String, SourceStatus> statuses;
  final Map<String, String> errors;
  final Set<String> pending;

  /// 每个源的操作代次：轮询回来的旧状态按它丢弃。
  final Map<String, int> revisions;

  final Set<String> expandedHealth;

  int get runningCount =>
      statuses.values.where((status) => status.running).length;

  int countOf(String sourceId) => statuses[sourceId]?.count ?? 0;
}

class SourcesNotifier extends Notifier<SourcesState> {
  late AppRepository _repository;
  int _polling = 0;

  @override
  SourcesState build() {
    _repository = ref.watch(repositoryProvider);
    return const SourcesState();
  }

  /// 拉一次全量状态。一次 IPC 取全部，逐源并发会把常驻 worker 池占满。
  Future<void> refresh(
    List<SourceSite> sources, {
    required int epoch,
    required int Function() currentEpoch,
  }) async {
    if (_polling > 0) return;
    _polling++;
    final revisions = {
      for (final source in sources) source.id: state.revisions[source.id] ?? 0,
    };
    try {
      final statuses = await _repository.sourceStatuses([
        for (final source in sources) source.id,
      ]);
      if (!ref.mounted || epoch != currentEpoch()) return;
      final next = <String, SourceStatus>{};
      final errors = Map<String, String>.from(state.errors);
      for (final source in sources) {
        if (revisions[source.id] != (state.revisions[source.id] ?? 0)) continue;
        final status = statuses[source.id];
        if (status != null) {
          next[source.id] = status;
          errors.remove(source.id);
        }
      }
      if (next.isEmpty) return;
      state = SourcesState(
        statuses: {...state.statuses, ...next},
        errors: errors,
        pending: state.pending,
        revisions: state.revisions,
        expandedHealth: state.expandedHealth,
      );
    } catch (error) {
      if (!ref.mounted || epoch != currentEpoch()) return;
      state = SourcesState(
        statuses: state.statuses,
        errors: {
          ...state.errors,
          for (final source in sources) source.id: error.toString(),
        },
        pending: state.pending,
        revisions: state.revisions,
        expandedHealth: state.expandedHealth,
      );
    } finally {
      _polling = 0;
    }
  }

  /// 对一个源执行操作（更新 / 检测 / 取消）。
  ///
  /// 返回 false 表示代次已过期（用户切换或锁屏），结果丢弃。
  Future<bool> run(
    SourceSite source,
    String operation, {
    Drama? drama,
    required int epoch,
    required int Function() currentEpoch,
  }) async {
    if (state.pending.contains(source.id)) return false;
    final revision = (state.revisions[source.id] ?? 0) + 1;
    final health = operation == 'check' || operation == 'checkCatalog';
    state = SourcesState(
      statuses: state.statuses,
      errors: {...state.errors}..remove(source.id),
      pending: {...state.pending, source.id},
      revisions: {...state.revisions, source.id: revision},
      expandedHealth: health
          ? {...state.expandedHealth, source.id}
          : state.expandedHealth,
    );
    try {
      final status = operation == 'cancel'
          ? await _repository.cancelSourceJob(source.id)
          : await _repository.startSourceJob(
              source.id,
              operation,
              drama: drama,
            );
      if (!ref.mounted || epoch != currentEpoch()) return false;
      state = SourcesState(
        statuses: {...state.statuses, source.id: status},
        errors: state.errors,
        pending: {...state.pending}..remove(source.id),
        revisions: state.revisions,
        expandedHealth: state.expandedHealth,
      );
      return true;
    } catch (error) {
      if (!ref.mounted || epoch != currentEpoch()) return false;
      state = SourcesState(
        statuses: state.statuses,
        errors: {...state.errors, source.id: error.toString()},
        pending: {...state.pending}..remove(source.id),
        revisions: state.revisions,
        expandedHealth: state.expandedHealth,
      );
      return false;
    }
  }

  void toggleHealth(String sourceId) {
    state = SourcesState(
      statuses: state.statuses,
      errors: state.errors,
      pending: state.pending,
      revisions: state.revisions,
      expandedHealth: state.expandedHealth.contains(sourceId)
          ? ({...state.expandedHealth}..remove(sourceId))
          : {...state.expandedHealth, sourceId},
    );
  }
}

final sourcesProvider = NotifierProvider.autoDispose
    .family<SourcesNotifier, SourcesState, String>(
      (key) => SourcesNotifier(),
    );
