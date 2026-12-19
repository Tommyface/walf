import '../domain/models.dart';
import '../data/resource_settings.dart';
import '../data/source_module.dart';
import '../data/module_update.dart';
import '../data/source_status.dart';

/// 站源模块生命周期、自定义源注入、站源状态、资源设置、设备互联、初始化。
abstract interface class ModulesGateway {
  bool get supportsSourceManagement;

  Future<List<SourceModule>> modules();

  /// 诊断用：模块清单原始 JSON 摘要。
  Future<String> rawModuleList();

  Future<SourceModule> installModule(String path);

  Future<SourceModule> installFromRegistry(
    String url,
    String moduleId, {
    bool includeAdult = false,
  });

  Future<RegistryFetch> fetchRegistry(String url);

  Future<void> removeModule(String id);

  /// 云更新：检查已安装模块的可用更新（未配置更新源时返回空）。
  Future<ModuleUpdateCheck> checkModuleUpdates();

  /// 云更新：验签并覆盖安装一个候选版本。
  Future<SourceModule> applyModuleUpdate(ModuleUpdate update);

  Future<int> registerCustomSources(List<Map<String, dynamic>> sources);

  Future<List<Map<String, dynamic>>> listCustomSources();

  Future<SourceStatus> sourceStatus(String source);

  Future<Map<String, SourceStatus>> sourceStatuses(List<String> sources);

  Future<SourceStatus> startSourceJob(
    String source,
    String operation, {
    Drama? drama,
  });

  Future<SourceStatus> cancelSourceJob(String source);

  Future<ResourceSettings> resourceSettings();

  Future<ResourceSettings> saveResourceSettings(
    ResourceSettings settings,
  );

  Future<Map<String, dynamic>> lan(
    String command,
    Map<String, dynamic> payload,
  );

  Future<void> initialize();
}
