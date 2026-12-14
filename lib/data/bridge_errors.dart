library;

// G1：失败类型已迁入 core 层。这里转发导出，保持所有既有
// `import '.../bridge_errors.dart'` 的调用点零改动。
export '../core/failure.dart';

String coverFailureText(String failure) {
  switch (failure) {
    case 'missing_cover':
      return '本站没有这张海报';
    case 'timeout':
      return '海报加载超时，稍后重试';
    case 'invalid_response':
      return '海报数据异常，稍后重试';
    case 'request':
      return '海报请求失败，稍后重试';
  }
  return '海报暂不可用';
}
