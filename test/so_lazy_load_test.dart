import 'package:flutter_test/flutter_test.dart';
import 'package:weft/data/bridge_channel.dart';

void main() {
  group('F4 SO 路径选择（惰性加载的纯函数部分）', () {
    test('Android 用固定 SO 名', () {
      expect(
        nativeLibraryPath(isAndroid: true, isWindows: false),
        'libduanju_core.so',
      );
    });

    test('Windows 用可执行文件同目录的 dll', () {
      // 在 POSIX 测试机上用 POSIX 路径验证 dirname 行为；真实 Windows
      // 上 path 包会自动用 Windows 语义，这里只锁"取可执行文件同目录"逻辑。
      final p = nativeLibraryPath(
        isAndroid: false,
        isWindows: true,
        executable: '/opt/weft/weft.exe',
      );
      expect(p, '/opt/weft/duanju_core.dll');
    });

    test('不支持的平台抛 UnsupportedError', () {
      expect(
        () => nativeLibraryPath(isAndroid: false, isWindows: false),
        throwsA(isA<UnsupportedError>()),
      );
    });
  });

  group('F4 nativeRequest 注入链', () {
    tearDown(() => nativeRequestOverride = null);

    test('未注入时走真实 nativeRequest（不加载 SO 仅验证入口存在）', () {
      expect(nativeRequestOverride, isNull);
      expect(nativeRequestWithOverride, isA<Function>());
    });

    test('注入假实现后 nativeRequestWithOverride 走假实现', () {
      nativeRequestOverride = (body) => '{"echo":$body}';
      expect(nativeRequestWithOverride('x'), '{"echo":x}');
    });
  });
}
