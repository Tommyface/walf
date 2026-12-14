import './models.dart';

/// 运行时自定义站源配置。
///
/// 字段与 native/core/custom_sources.go 的 customSourceConfig 一一对应，
/// 通过 JSON 在 Dart 与 Go 之间传递。
///
/// 只支持苹果CMS。原参数化 AES 类型已移除：它覆盖的形态太窄（仅 AES-CBC +
/// 固定签名），字段靠启发式猜测，且从未接入聚合、换源、预热与健康检测；
/// 同等能力由 JS 站源模块的 host.crypto 完全覆盖且更灵活。
class CustomSource {
  const CustomSource({
    required this.name,
    required this.baseUrl,
    this.type = maccmsType,
    this.id = '',
    this.description = '',
    this.detailPathPattern = '',
    this.playPathPattern = '',
    this.detailUrlTemplate = '',
    this.listUrlTemplate = '',
    this.searchUrlTemplate = '',
  });

  static const String maccmsType = 'maccms';

  final String id;
  final String name;
  final String description;
  final String baseUrl;

  /// 配置类型。保留字段是为了让旧版持久化的 type=aes 能被识别并给出迁移提示，
  /// 而不是被当成未知类型静默丢弃。
  final String type;

  // 苹果CMS
  final String detailPathPattern;
  final String playPathPattern;
  final String detailUrlTemplate;
  final String listUrlTemplate;
  final String searchUrlTemplate;

  String get effectiveId =>
      id.isEmpty ? 'custom_${_slug(name)}' : id;

  bool get isMaccms => type == maccmsType;

  /// 旧版本遗留的非苹果CMS 配置：Go 侧会拒绝，这里用于在 UI 上给出迁移提示。
  bool get isLegacyUnsupported => !isMaccms;

  /// 转成 SourceSite 供 UI 展示。
  SourceSite toSourceSite() => SourceSite(
    effectiveId,
    name,
    description.isEmpty ? '自定义 · 苹果CMS' : description,
  );

  Map<String, dynamic> toJson() => {
    'id': effectiveId,
    'name': name,
    'description': description,
    'baseUrl': baseUrl,
    'type': maccmsType,
    'detailPathPattern': detailPathPattern,
    'playPathPattern': playPathPattern,
    'detailUrlTemplate': detailUrlTemplate,
    'listUrlTemplate': listUrlTemplate,
    'searchUrlTemplate': searchUrlTemplate,
  };

  factory CustomSource.fromJson(Map<String, dynamic> json) => CustomSource(
    id: json['id'] as String? ?? '',
    name: json['name'] as String? ?? '',
    description: json['description'] as String? ?? '',
    baseUrl: json['baseUrl'] as String? ?? '',
    type: json['type'] as String? ?? maccmsType,
    detailPathPattern: json['detailPathPattern'] as String? ?? '',
    playPathPattern: json['playPathPattern'] as String? ?? '',
    detailUrlTemplate: json['detailUrlTemplate'] as String? ?? '',
    listUrlTemplate: json['listUrlTemplate'] as String? ?? '',
    searchUrlTemplate: json['searchUrlTemplate'] as String? ?? '',
  );

  CustomSource copyWith({String? id}) => CustomSource(
    id: id ?? this.id,
    name: name,
    description: description,
    baseUrl: baseUrl,
    type: type,
    detailPathPattern: detailPathPattern,
    playPathPattern: playPathPattern,
    detailUrlTemplate: detailUrlTemplate,
    listUrlTemplate: listUrlTemplate,
    searchUrlTemplate: searchUrlTemplate,
  );

  static String _slug(String name) {
    final buffer = StringBuffer();
    for (final rune in name.toLowerCase().runes) {
      if ((rune >= 0x61 && rune <= 0x7a) ||
          (rune >= 0x30 && rune <= 0x39)) {
        buffer.writeCharCode(rune);
      } else {
        buffer.write('_');
      }
    }
    final s = buffer.toString().replaceAll(RegExp(r'^_+|_+$'), '');
    return s.isEmpty ? 'site' : s;
  }

  /// 简单校验，返回错误信息（null 表示通过）。
  String? validate() {
    if (name.trim().isEmpty) return '名称不能为空';
    final uri = Uri.tryParse(baseUrl);
    if (uri == null ||
        !uri.hasScheme ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty) {
      return '站点地址必须是完整的 http(s) URL';
    }
    if (isLegacyUnsupported) {
      return 'AES 自定义源已移除，请改用「站源模块」安装 JS 站源';
    }
    if (detailPathPattern.trim().isEmpty) return '请填写详情路由正则';
    try {
      RegExp(detailPathPattern);
    } catch (_) {
      return '详情路由正则无效';
    }
    return null;
  }
}
