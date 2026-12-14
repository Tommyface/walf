library;

import 'package:flutter/foundation.dart';

/// 轻量 core 日志前缀（G1）：统一 core 层的诊断输出，release 下静默。
/// 不依赖具体 UI，也不写盘——写盘语义留给上层 DiaryService。
String coreLogLine(String tag, String message) =>
    '[$tag] $message';

void coreDebug(String tag, String message) {
  if (kDebugMode) debugPrint(coreLogLine(tag, message));
}
