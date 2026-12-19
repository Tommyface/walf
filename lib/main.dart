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
import './data/frame_timing_log.dart';
import './domain/custom_source.dart';
import './domain/models.dart';
import './domain/repository_factory.dart';
import './ui/components/app_layout.dart';
import './ui/components/app_orientation.dart';
import './ui/components/splash_screen.dart';
import './ui/theme/app_theme.dart';
import './ui/theme/weft_tokens.dart';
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
  // 封面缓存：默认 100MB / 1000 张。fling 新页 20 张封面、单张 ≈0.5MB，
  // 滑回去要重解码重新上传纹理（raster 80–91ms 尖刺）。放大到 384MB / 4000 张。
  PaintingBinding.instance.imageCache.maximumSizeBytes = 384 << 20;
  PaintingBinding.instance.imageCache.maximumSize = 4000;
  // release 下把慢帧（build/raster 耗时）写到 files/logs/frames.log。
  // 细粒度埋点（PerfMark）默认关闭，`files/perfdiag` 存在才打开。
  PerfMark.probe();
  FrameTimingLog.install();
  // 玻璃 A/B：`files/noblur` 存在时全局不建 BackdropFilter（验 raster 成本用）。
  GlassTuning.probe();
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
    // 启动分段计时：把 111ms 无归属帧对到初始化各阶段上。
    final bootWatch = Stopwatch()..start();
    void bootMark(String tag) {
      DiaryService.add('[启动耗时] $tag=${bootWatch.elapsedMilliseconds}ms');
    }
    try {
      // SharedPreferences 读取与设备探测互不依赖（探测只走 MethodChannel、
      // initialize 只用目录路径），串行会白等一轮。改为并行，省掉一段首帧前等待。
      final results = await Future.wait<Object?>([
        SharedPreferences.getInstance(),
        _refreshDevice(),
      ]);
      bootMark('prefs+device');
      final preferences = results.first! as SharedPreferences;
      await repository.initialize();
      bootMark('repository.initialize');
      // 站源静态表（SourceSite._modules）必须在 store 创建前填满：
      // HomeScreen 首帧用 store.sources 判空，空就闪「暂无可用站源」。
      // 放到 setState 之前，首帧 store.sources 就是非空的。
      await _restoreModules();
      bootMark('restoreModules');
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
            kind: kTelevisionSupported && device.television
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
      bootMark('storeReady');
      // 自定义站源在 store 创建后才能读（依赖 store.customSources）。
      await _restoreCustomSources();
      bootMark('done');
    } catch (failure) {
      bootMark('failed');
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
        final installed = modules.where((module) => module.installed).toList();
        SourceSite.registerModules(
          installed.map(
                (module) => SourceSite(
                  module.id,
                  module.name,
                  module.description.isEmpty ? '站源模块' : module.description,
                  capabilities: module.capabilities,
                ),
              ),
        );
        // 注册完成后必须通知一次：registerModules 只写静态表，不会触发
        // 任何重建。首帧可能在 await 期间就已渲染完（那时 _modules 还是空），
        // 不通知就永久停在「暂无可用站源」。
        final current = store;
        if (current != null) {
          current.notifySourcesChanged();
        } else if (mounted) {
          setState(() {});
        }
        DiaryService.add(
          '[站源模块] 清单=${modules.length} 已装=${installed.length} '
          '注册=${SourceSite.moduleValues.length}',
        );
        if (modules.isNotEmpty) {
          // 诊断用：不进首帧关键路径，后台跑。
          unawaited(
            repository.rawModuleList().then(
              (probe) => DiaryService.add('[站源模块] 原始=$probe'),
              onError: (Object _) {},
            ),
          );
        }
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
      // 只做手机版时 kTelevisionSupported 为 false，这里恒 false，
      // 电视主题 / 横屏锁定 / AppLayout.television 全部不生效。
      final tv =
          kTelevisionSupported &&
          (mode == 'television' || mode == 'auto' && television);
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
    home: _AppHome(
      repository: repository,
      store: store,
      bootstrapError: bootstrapError,
      onRetry: onRetry,
    ),
  );
}

/// 首次启动门闩：启动动画（方案 C「轨道横移」）播完才露出首页。
///
/// - store 未就绪时动画停在 1000ms 定帧（字标常驻），就绪后走完退场；
/// - 20 秒仍未就绪 → 超时提示 + 重试。
class _AppHome extends StatefulWidget {
  const _AppHome({
    required this.repository,
    required this.store,
    required this.bootstrapError,
    required this.onRetry,
  });

  final AppRepository repository;
  final LocalStore? store;
  final String? bootstrapError;
  final VoidCallback? onRetry;

  @override
  State<_AppHome> createState() => _AppHomeState();
}

class _AppHomeState extends State<_AppHome> {
  static const Duration _watchdogLimit = Duration(seconds: 20);

  bool _splashAlive = true;
  bool _timedOut = false;
  int _splashEpoch = 0;
  Timer? _watchdog;

  @override
  void initState() {
    super.initState();
    _watchdog = Timer(_watchdogLimit, _onWatchdog);
  }

  void _onWatchdog() {
    if (!mounted || widget.store != null) return;
    setState(() => _timedOut = true);
  }

  @override
  void didUpdateWidget(covariant _AppHome oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.store != null && _watchdog != null) {
      _watchdog!.cancel();
      _watchdog = null;
    }
    if (widget.store == null && oldWidget.store != null) {
      _watchdog?.cancel();
      _watchdog = Timer(_watchdogLimit, _onWatchdog);
      _timedOut = false;
    }
  }

  @override
  void dispose() {
    _watchdog?.cancel();
    super.dispose();
  }

  void _retry() {
    setState(() {
      _timedOut = false;
      _splashAlive = true;
      _splashEpoch++;
    });
    _watchdog?.cancel();
    _watchdog = Timer(_watchdogLimit, _onWatchdog);
    widget.onRetry?.call();
  }

  @override
  Widget build(BuildContext context) {
    final store = widget.store;
    final failed = widget.bootstrapError != null || _timedOut;

    final Widget page;
    if (store != null && !failed) {
      page = store.locked
          ? ProfilesScreen(store: store, locked: true)
          : HomeScreen(
              key: ValueKey(
                'profile-${store.profile.id}-${store.profileEpoch}',
              ),
              repository: widget.repository,
              store: store,
            );
    } else if (failed) {
      page = _bootstrapErrorPage(
        widget.bootstrapError ?? '正在打开$appName 超时',
      );
    } else {
      page = const ColoredBox(color: WeftTokens.bg);
    }

    return Stack(
      fit: StackFit.expand,
      children: [
        page,
        if (_splashAlive && !failed)
          SplashScreen(
            key: ValueKey('splash-$_splashEpoch'),
            reveal: store != null,
            onFinished: () => setState(() => _splashAlive = false),
          ),
      ],
    );
  }

  Widget _bootstrapErrorPage(String message) => Scaffold(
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
              message,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 18),
            ),
            const SizedBox(height: 24),
            FilledButton(onPressed: _retry, child: const Text('重新打开')),
          ],
        ),
      ),
    ),
  );
}
