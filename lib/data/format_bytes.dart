/// 把字节数格式化成人类可读的单位。
///
/// 用 1000 进制而不是 1024：`storage` 上报的是十进制字节，
/// 显示 KB/MB/GB 与系统存储设置保持一致。
String storageSize(int bytes) {
  if (bytes < 1000) return '$bytes B';
  const units = ['KB', 'MB', 'GB', 'TB'];
  var value = bytes / 1000;
  var index = 0;
  while (value >= 1000 && index < units.length - 1) {
    value /= 1000;
    index++;
  }
  final text = value >= 100 ? value.toStringAsFixed(0) : value.toStringAsFixed(1);
  return '$text ${units[index]}';
}
