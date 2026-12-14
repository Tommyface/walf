/// 一条模块云更新候选：check 阶段返回，apply 阶段原样回传校验。
class ModuleUpdate {
  const ModuleUpdate({
    required this.id,
    required this.name,
    required this.version,
    required this.installed,
    this.mainSha256 = '',
    this.signature = '',
    this.registryUrl = '',
  });

  factory ModuleUpdate.fromJson(Map<String, dynamic> json) => ModuleUpdate(
    id: json['id'] as String? ?? '',
    name: json['name'] as String? ?? '',
    version: json['version'] as String? ?? '',
    installed: json['installed'] as String? ?? '',
    mainSha256: json['mainSha256'] as String? ?? '',
    signature: json['signature'] as String? ?? '',
    registryUrl: json['registryUrl'] as String? ?? '',
  );

  final String id;
  final String name;
  final String version;
  final String installed;
  final String mainSha256;
  final String signature;
  final String registryUrl;

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'version': version,
    'installed': installed,
    'mainSha256': mainSha256,
    'signature': signature,
    'registryUrl': registryUrl,
  };
}

/// 云更新检查结果。
class ModuleUpdateCheck {
  const ModuleUpdateCheck({
    required this.enabled,
    required this.items,
  });

  factory ModuleUpdateCheck.fromJson(Map<String, dynamic> json) =>
      ModuleUpdateCheck(
        enabled: json['enabled'] == true,
        items: (json['items'] as List? ?? const [])
            .whereType<Map>()
            .map((e) => ModuleUpdate.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
      );

  final bool enabled;
  final List<ModuleUpdate> items;
}
