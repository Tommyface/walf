import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';

import '../data/core_bridge.dart';
import '../data/lan_controller.dart';
import '../data/local/local_store.dart';
import '../data/media_library.dart';
import '../domain/app_build.dart';
import '../domain/repository_factory.dart';
import '../repository/app_repository.dart';
import '../ui/components/app_layout.dart';

/// 全局容器：由 `main()` 创建并交给 `UncontrolledProviderScope`。
///
/// 存在的理由是 18 处调用点分布在 extension on State 里，拿不到 `ref`；
/// B9 第二件逐屏改 `ConsumerStatefulWidget` 后，这层桥接会删掉。
final appContainer = ProviderContainer();

/// 仓库：全应用唯一，热重载后仍在容器里。
final repositoryProvider = Provider<AppRepository>((ref) {
  final repo = createRepository();
  return repo;
});

/// 五个窄接口各自一个 Provider：页面只 watch 自己需要的那一面。
final catalogProvider = Provider<CatalogGateway>((ref) => ref.watch(repositoryProvider));
final detailProvider = Provider<DetailGateway>((ref) => ref.watch(repositoryProvider));
final playbackProvider = Provider<PlaybackGateway>((ref) => ref.watch(repositoryProvider));
final downloadsProvider = Provider<DownloadsGateway>((ref) => ref.watch(repositoryProvider));
final modulesProvider = Provider<ModulesGateway>((ref) => ref.watch(repositoryProvider));

/// 初始化时注入的可变状态。
final storeProvider = StateProvider<LocalStore?>((ref) => null);
final deviceProvider = StateProvider<AppDevice>((ref) => const AppDevice());
final lanProvider = StateProvider<LanController?>((ref) => null);
final libraryProvider = StateProvider<MediaLibrary?>((ref) => null);
