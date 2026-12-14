library;

/// TVBox 外部订阅配置导入分流（G3）。
///
/// 清单里的 `ExternalConverter` / `plugins` 屏在本仓库改编后并不存在，
/// 这里按清单的**意图**补一个纯函数分流器：把一份外部订阅配置按 `type`
/// 分成三档处理，供将来接 UI 入口直接使用。不依赖 Flutter、不写盘。
///
/// 档位（与清单一致）：
///   type = 1 / 0 → 原生可直接识别，零转换，原样返回内容
///   type = 3     → 只生成骨架配置 + 一份 IMPORT_TODO 说明，交给用户补全
///   type = 4     → 明确不支持，拒绝并给出可读原因

enum TvBoxImportAction { passthrough, skeleton, reject }

class TvBoxImportResult {
  const TvBoxImportResult({
    required this.action,
    required this.content,
    this.todo,
    this.reason,
  });

  final TvBoxImportAction action;
  final String content;
  final String? todo;
  final String? reason;

  bool get ok => action != TvBoxImportAction.reject;
}

/// 把外部订阅配置的 type 字段归一成档位。
/// 未知 type 一律拒绝（不静默当直通，避免把不支持的格式当成可用配置）。
TvBoxImportAction actionForType(int type) {
  switch (type) {
    case 0:
    case 1:
      return TvBoxImportAction.passthrough;
    case 3:
      return TvBoxImportAction.skeleton;
    default:
      return TvBoxImportAction.reject;
  }
}

/// 纯函数分流：输入原始配置文本与其 type，输出三档之一的结果。
TvBoxImportResult convertTvBoxConfig(String raw, int type) {
  final action = actionForType(type);
  switch (action) {
    case TvBoxImportAction.passthrough:
      // 原生可直接识别：不改动一个字节。
      return TvBoxImportResult(action: action, content: raw);
    case TvBoxImportAction.skeleton:
      // type=3 只出骨架，字段留空并给 TODO，明确告诉用户要补什么。
      const skeleton = '{"sources":[],"importedFrom":"tvbox","type":3}';
      const todo = 'IMPORT_TODO.md:\n'
          '- 将源站地址填入 sources 数组\n'
          '- type=3 配置不含解析规则，需按本站模块契约补 main.js/manifest.json\n'
          '- 补全后再执行导入';
      return TvBoxImportResult(action: action, content: skeleton, todo: todo);
    case TvBoxImportAction.reject:
      return TvBoxImportResult(
        action: action,
        content: '',
        reason: '不支持的 TVBox 配置类型 $type（仅接受 0/1/3）；'
            'type=4 需先转换为本站模块格式后再导入',
      );
  }
}
