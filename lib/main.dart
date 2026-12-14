import 'dart:io';
import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'app/moving_scope.dart';
import 'app/page_route.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:window_manager/window_manager.dart';

import './data/core_bridge.dart';
import './domain/custom_source.dart';
import './domain/models.dart';
import './domain/repository_factory.dart';
import './ui/components/app_layout.dart';
import './ui/components/app_orientation.dart';
import './ui/theme/app_theme.dart';
import './ui/screens/home_screen.dart';
import './data/local/local_store.dart';
import './ui/screens/profiles_screen.dart';
import './data/media_library.dart';
import './data/package_smoke.dart';
import './data/lan_controller.dart';
import './ui/screens/player_screen.dart';
import './data/video_enhancement_assets.dart';
import './data/diary_service.dart';
import './state/app_providers.dart';
import './repository/app_repository.dart';

Future<void> main(List<String> arguments) async {
  WidgetsFlutterBinding.ensureInitialized();
  // 首帧不再阻塞等待设备探测：detect 走 MethodChannel（最坏 2 秒超时），
  // 而它返回的 television/version 并非首帧必需——_initialize 里的
  // _refreshDevice 会再探一次并 setState 补齐真实值（见 _refreshDevice）。
  // 这里改为「先用默认值立即 runApp，探测在后台跑」，把首帧前的一个
  // 串行 await 从关键路径上摘掉。启动日志仍记录真实平台，版本号用默认值。
  DiaryService.add(
    '[App] 应用启动，版本: $appVersion, 平台: ${Platform.operatingSystem}',
  );
  if (Platform.isAndroid) {
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    SystemChrome.setSystemUIOverlayStyle(AppTheme.systemBars(Brightness.dark));
  }
  if (Platform.isWindows) {
    await windowManager.ensureInitialized();
  }
  MediaKit.ensureInitialized();
  VideoEnhancementAssets.registerLicenses();
  if (Platform.isWindows && arguments.firstOrNull == '--package-smoke') {
    await runPackageSmoke(arguments);
    return;
  }
  runApp(
    MovingScope(
      child: UncontrolledProviderScope(
        container: appContainer,
        // 传默认设备立即渲染；真实设备信息由 _refreshDevice 异步补齐。
        child: const AppBootstrap(),
      ),
    ),
  );
}

class AppBootstrap extends StatefulWidget {
  const AppBootstrap({super.key, this.device = const AppDevice()});
  final AppDevice device;
  @override
  State<AppBootstrap> createState() => _AppBootstrapState();
}

class _AppBootstrapState extends State<AppBootstrap>
    with WidgetsBindingObserver {
  final repository = createRepository();
  final navigator = GlobalKey<NavigatorState>();
  LocalStore? store;
  Object? error;
  late AppDevice device = widget.device;

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    appContainer.read(lanProvider.notifier).state?.dispose();
    appContainer.read(lanProvider.notifier).state = null;
    appContainer.read(libraryProvider.notifier).state?.dispose();
    appContainer.read(libraryProvider.notifier).state = null;
    store?.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _initialize();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && Platform.isAndroid) {
      unawaited(_refreshDevice());
    }
    // 剧库写盘做了防抖（Go 侧 1.2s 窗口），切后台/退出前必须落地，
    // 否则最后一批抓到的剧集会停在定时器里丢掉。
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached ||
        state == AppLifecycleState.hidden) {
      unawaited(
        NativeRepository().flushCatalog().catchError((Object _) {}),
      );
    }
    if (!Platform.isIOS) return;
    final library = appContainer.read(libraryProvider);
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      if (library != null) {
        library.suspended = true;
        unawaited(library.cancel());
      }
      unawaited(
        NativeRepository(
          background: true,
        ).controlDownloads('pauseAll').catchError((Object _) {}),
      );
    } else if (state == AppLifecycleState.resumed) {
      if (library != null) library.suspended = false;
    }
  }

  Future<void> _refreshDevice() async {
    final detected = await AppDevice.detect(fallback: device);
    if (!mounted ||
        (device.television == detected.television &&
            device.version == detected.version)) {
      return;
    }
    setState(() => device = detected);
  }

  Future<void> _initialize() async {
    setState(() {
      error = null;
    });
    try {
      // SharedPreferences 读取与设备探测互不依赖（探测只走 MethodChannel、
      // initialize 只用目录路径），串行会白等一轮。改为并行，省掉一段首帧前等待。
      final results = await Future.wait<Object?>([
        SharedPreferences.getInstance(),
        _refreshDevice(),
      ]);
      final preferences = results.first! as SharedPreferences;
      await repository.initialize();
      if (mounted) {
        setState(() {
          store = LocalStore(preferences);
          appContainer.read(storeProvider.notifier).state = store;
          appContainer.read(deviceProvider.notifier).state = device;
          repository.access = store;
          appContainer.read(libraryProvider.notifier).state?.dispose();
          appContainer.read(libraryProvider.notifier).state = null;
          final link = LanController(
            repository,
            store!,
            kind: device.television
                ? 'tv'
                : Platform.isWindows
                ? 'computer'
                : 'phone',
          );
          appContainer.read(lanProvider.notifier).state = link;
          link.openPlayback = (request) async {
            final epoch = request.profileEpoch;
            if (request.cancelled ||
                !mounted ||
                store!.locked ||
                !link.receiving ||
                store!.profileEpoch != epoch ||
                !store!.allowsSource(request.detail.drama.source)) {
              throw StateError('当前用户不能接收播放');
            }
            await link.playbackHost?.stop();
            if (request.cancelled ||
                !mounted ||
                store!.locked ||
                store!.profileEpoch != epoch ||
                !link.receiving) {
              throw StateError('播放接收已取消');
            }
            final navigation = navigator.currentState;
            if (navigation == null) throw StateError('接收设备界面尚未就绪');
            unawaited(
              navigation.pushAndRemoveUntil<void>(
                WeftPageRoute<void>(
                  builder: (_) => PlayerScreen(
                    detail: request.detail,
                    initialIndex: request.index,
                    initialPosition: request.position,
                    repository: repository,
                    store: store!,
                    handoff: request,
                  ),
                ),
                (route) => route.isFirst,
              ),
            );
          };
        });
      }
      // 模块与自定义站源必须在首帧渲染前注册完：首页只在 store.sources
      // 非空时才去拉剧库，注册晚一步就会看到「暂无可用站源」。
      await _restoreCustomSources();
      await _restoreModules();
    } catch (failure) {
      if (mounted) {
        setState(() {
          error = failure;
        });
      }
    }
  }

  /// 冷启动时把已安装的站源模块注册到 Dart 可见列表。
  ///
  /// 冷启动会同时发起快照同步与剧库读取，慢源能把 isolate 池占满，
  /// modules 请求排在后面会撞上 70 秒超时——注册一旦失败，整个会话都
  /// 看不到站源。所以这里按退避重试，直到拿到模块清单为止。
  Future<void> _restoreModules() async {
    for (var attempt = 1; attempt <= 4; attempt++) {
      try {
        final modules = await repository.modules();
        SourceSite.registerModules(
          modules
              .where((module) => module.installed)
              .map(
                (module) => SourceSite(
                  module.id,
                  module.name,
                  module.description.isEmpty ? '站源模块' : module.description,
                  capabilities: module.capabilities,
                ),
              ),
        );
        return;
      } catch (error) {
        DiaryService.add('[站源模块] 注册失败(第 $attempt 次): $error');
        if (attempt == 4) return;
        await Future<void>.delayed(Duration(seconds: attempt * 2));
      }
    }
  }

  /// 冷启动时把持久化的自定义站源注入原生核心，并注册到 Dart 可见列表。
  Future<void> _restoreCustomSources() async {
    final currentStore = store;
    if (currentStore == null) return;
    final sources = currentStore.customSources;
    // 旧版本遗留的非苹果CMS 配置（如 type=aes）不再注入：原生侧会拒绝，
    // 注册进可见列表只会让用户看到一个点进去什么都没有的空壳源。
    final usable = sources.where((s) => !s.isLegacyUnsupported).toList();
    for (final dropped in sources.where((s) => s.isLegacyUnsupported)) {
      DiaryService.add('[自定义源] 已跳过不再支持的配置：${dropped.name}');
    }
    // 先注册到可见列表（即使 native 注入失败也能在管理页看到、重试）。
    SourceSite.registerCustom(usable.map((s) => s.toSourceSite()));
    if (usable.isEmpty) return;
    try {
      await repository.registerCustomSources(
        usable.map((s) => s.toJson()).toList(),
      );
    } catch (error) {
      DiaryService.add('[自定义源] 注入失败: $error');
    }
  }

  @override
  Widget build(BuildContext context) => DuanjuApp(
    repository: repository,
    store: store,
    bootstrapError: error?.toString(),
    onRetry: _initialize,
    television: device.television,
    version: device.version,
    navigatorKey: navigator,
  );
}

class DuanjuApp extends StatelessWidget {
  const DuanjuApp({
    super.key,
    required this.repository,
    this.store,
    this.bootstrapError,
    this.onRetry,
    this.television = false,
    this.version = appVersion,
    this.navigatorKey,
  });
  final AppRepository repository;
  final LocalStore? store;
  final String? bootstrapError;
  final VoidCallback? onRetry;
  final bool television;
  final String version;
  final GlobalKey<NavigatorState>? navigatorKey;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: Listenable.merge([store]),
    builder: (_, _) => _application(),
  );

  Widget _application() => MaterialApp(
    navigatorKey: navigatorKey,
    title: appName,
    debugShowCheckedModeBanner: false,
    locale: const Locale('zh', 'CN'),
    supportedLocales: const [Locale('zh', 'CN')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    theme: AppTheme.light,
    darkTheme: AppTheme.dark,
    themeMode: AppTheme.mode(store?.themeMode ?? 'light'),
    builder: (context, child) {
      // media_kit_video / video_player / file_picker 仍编译在
      // package:flutter/material.dart 上。它们内部的 Theme / Localizations
      // 查找走旧继承链，在 material_ui 的树里会拿不到值（MaterialLocalizations
      // 缺失会直接抛错）。桥一次把两套 ThemeData 与 delegate 对齐。
      //
      // 这是官方标注为「临时迁移工具」的类，等上述包迁到 material_ui 后应删除。
      // ignore: deprecated_member_use
      child = MaterialUiCompatibilityBridge(child: child!);
      final mode = store?.displayMode ?? 'auto';
      final tv = mode == 'television' || mode == 'auto' && television;
      final theme = Theme.of(context);
      return AnnotatedRegion<SystemUiOverlayStyle>(
        value: AppTheme.systemBars(theme.brightness),
        child: ColoredBox(
          color: theme.scaffoldBackgroundColor,
          child: AppOrientationScope(
            television: tv,
            child: AppLayout(
              television: tv,
              version: version,
              child: Theme(
                data: tv ? televisionTheme(theme) : theme,
                child: Shortcuts(
                  shortcuts: const {
                    SingleActivator(
                      LogicalKeyboardKey.select,
                      includeRepeats: false,
                    ): ActivateIntent(),
                    SingleActivator(
                      LogicalKeyboardKey.gameButtonA,
                      includeRepeats: false,
                    ): ActivateIntent(),
                    SingleActivator(LogicalKeyboardKey.goBack): DismissIntent(),
                  },
                  child: FocusTraversalGroup(child: child),
                ),
              ),
            ),
          ),
        ),
      );
    },
    home: store != null
        ? store!.locked
              ? ProfilesScreen(store: store!, locked: true)
              : HomeScreen(
                  key: ValueKey(
                    'profile-${store!.profile.id}-${store!.profileEpoch}',
                  ),
                  repository: repository,
                  store: store!,
                )
        : Scaffold(
            body: Center(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.play_circle_fill_rounded,
                      color: Color(0xFFFF765F),
                      size: 72,
                    ),
                    const SizedBox(height: 24),
                    Text(
                      bootstrapError ?? '正在打开$appName',
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontSize: 18),
                    ),
                    const SizedBox(height: 24),
                    if (bootstrapError == null)
                      const CircularProgressIndicator()
                    else
                      FilledButton(
                        onPressed: onRetry,
                        child: const Text('重新打开'),
                      ),
                  ],
                ),
              ),
            ),
          ),
  );
}
