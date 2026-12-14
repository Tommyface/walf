import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';

import '../../data/core_bridge.dart';
import '../../data/diary_service.dart';
import '../../data/local/local_store.dart';
import '../../domain/models.dart';
import '../../data/source_module.dart';
import '../../ui/components/module_stats.dart';
import '../../ui/components/widgets.dart';
import '../../data/bridge_errors.dart';
import '../../state/async_action.dart';
import '../../state/list_notifier.dart';
import '../../repository/app_repository.dart';


part 'modules_1.dart';
part 'modules_2.dart';

/// 站源模块管理：运行时加载的 JS 站源，安装 / 卸载后无需重装应用。
class ModulesScreen extends ConsumerStatefulWidget {
  const ModulesScreen({
    super.key,
    required this.repository,
    required this.store,
  });
  final AppRepository repository;
  final LocalStore store;

  @override
  ConsumerState<ModulesScreen> createState() => _ModulesScreenState();
}

/// 一次导入的体检结果。
///
/// 站点总数 / 可用 / 跳过，加一行原因说明。设计稿要求把「14 个跳过」的原因
/// 也写出来（「跳过项均为脚本型插件」），否则用户会以为是自己包的问题。
class _ImportHealth {
  const _ImportHealth({
    required this.sites,
    required this.usable,
    required this.skipped,
    required this.detail,
  });

  final int sites;
  final int usable;
  final int skipped;
  final String detail;
}

class _ModulesScreenState extends ConsumerState<ModulesScreen> {
  Future<List<SourceModule>?>? _pending;

  /// 最近一次导入的体检结果。为空时插件中心不显示体检卡片——
  /// 没导入过就没有可报的，凭空显示「0 站点」反而让人困惑。
  _ImportHealth? _lastHealth;

  static const _action = 'modules';

  AsyncActionController get _ops =>
      ref.read(asyncActionProvider(_action).notifier);
  AsyncActionStatus get _status => ref.watch(asyncActionProvider(_action));
  String? get _error => _status.error;
  bool get _loading => _status.busy;

  @override
  void initState() {
    super.initState();
    // 从文件选择器回来时页面可能是新建的：等上一次安装结束再刷新，
    // 否则会读到安装前的旧列表。
    final installing = _installTask;
    if (installing != null) {
      installing.whenComplete(() {
        if (mounted) _load(force: true);
      });
    }
    _load();
  }

  static final _listProvider =
      StateNotifierProvider.autoDispose<ListNotifier<SourceModule>, List<SourceModule>>(
        (ref) => ListNotifier<SourceModule>(),
      );

  ListNotifier<SourceModule> get _list => ref.read(_listProvider.notifier);
  List<SourceModule> get _modules => ref.read(_listProvider);




  /// 导入要先弹系统文件选择器，App 会被切到后台，回来时 Activity 可能
  /// 已被系统回收、State 重建。安装任务挂在静态字段上，新的 State 也能
  /// 等到它结束再刷新列表——否则装完了列表还是旧的，用户以为没生效。
  static Future<void>? _installTask;
  int _timeouts = 0;

  Future<void> _install() async {
    final picked = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: const ['zip'],
    );
    if (picked == null) return;
    final task = () async {
      // 始终把内容重写一份到应用私有目录再交给核心。
      // 文件选择器给的多是 /storage/emulated/0 下的路径，核心进程未必有
      // 权限读；模块包只有几 KB，复制一次的代价远小于装不进去。
      String path;
      try {
        final temp = File(
          '${Directory.systemTemp.path}/module-${DateTime.now().microsecondsSinceEpoch}.zip',
        );
        final bytes = await picked.readAsBytes();
        DiaryService.add(
          '[站源模块] 导入：来源=${picked.path ?? '(无路径)'} 字节=${bytes.length}',
        );
        await temp.writeAsBytes(bytes, flush: true);
        path = temp.path;
      } catch (error) {
        DiaryService.add('[站源模块] 读取压缩包失败: $error');
        if (mounted) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text('读取压缩包失败：$error')));
        }
        return;
      }
      try {
        final module = await widget.repository.installModule(path);
        DiaryService.add('[站源模块] 安装成功: ${module.id} ${module.name}');
        if (mounted) {
          setState(() {
            // 单包导入的体检只有一行：1 个站点、装上了、没跳过。
            // 设计稿的「42 站点 / 28 可用 / 14 跳过」是**清单批量导入**的形态，
            // 单包没有这个量级，硬凑数字反而误导。
            _lastHealth = _ImportHealth(
              sites: 1,
              usable: 1,
              skipped: 0,
              detail: '${module.name} 安装成功 · 版本 ${module.version}',
            );
          });
        }
        await _adoptInstalled(module);
      } catch (error) {
        DiaryService.add('[站源模块] 安装失败: $error');
        if (mounted) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text('安装失败：$error')));
        }
      }
    }();
    _installTask = task;
    try {
      await task;
    } finally {
      if (identical(_installTask, task)) _installTask = null;
    }
  }

  /// 安装成功后直接用返回的清单补进列表。
  /// 不再回读核心：安装这一步做完后，核心在真机上会长时间不再应答，
  /// 回读必然超时并把整页拖成转圈。模块已经落盘，重启即生效。

  /// 安装或卸载后同步到 Dart 侧可见站源列表。

  /// 启用/停用某个站源；停用后它不出现在站源列表、搜索与换源里。

  /// 首次操作时把所有已安装模块视为启用。


  /// 重读模块列表并把结果同步到 Dart 侧可见站源。
  ///
  /// 列表只读一次：以前安装后先 sync 再 load，各读一遍 modules，
  /// 慢的时候用户要等两个超时。现在先取列表，再把同一份结果用于同步。

  @override
  Widget build(BuildContext context) {
    ref.watch(_listProvider);
    ref.watch(asyncActionProvider(_action));
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('站源模块'),
        actions: [
          IconButton(
            tooltip: '从清单地址安装',
            onPressed: _installFromUrl,
            icon: const Icon(Icons.link),
          ),
          IconButton(
            tooltip: '安装模块',
            onPressed: _install,
            icon: const Icon(Icons.add),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _load,
        child: _body(theme),
      ),
    );
  }

}

class _RegistryInput {
  const _RegistryInput(this.url, this.includeAdult);
  final String url;
  final bool includeAdult;
}
