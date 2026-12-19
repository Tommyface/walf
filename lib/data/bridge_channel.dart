import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:ffi/ffi.dart';
import 'package:path/path.dart' as path;

typedef _NativeRequest = Pointer<Utf8> Function(Pointer<Utf8>);
typedef _DartRequest = Pointer<Utf8> Function(Pointer<Utf8>);
typedef _NativeFree = Void Function(Pointer<Utf8>);
typedef _DartFree = void Function(Pointer<Utf8>);
typedef _NativePoll = Pointer<Utf8> Function();
typedef _DartPoll = Pointer<Utf8> Function();

/// 返回 native SO 的加载路径（iOS 走进程内符号，不调用本函数）。
/// 抽成纯函数便于测试注入 operatingSystem/executable，验证路径选择。
String nativeLibraryPath({
  bool? isAndroid,
  bool? isWindows,
  String? executable,
}) {
  final android = isAndroid ?? Platform.isAndroid;
  final windows = isWindows ?? Platform.isWindows;
  if (android) return 'libduanju_core.so';
  if (windows) {
    final exe = executable ?? Platform.resolvedExecutable;
    return path.join(path.dirname(exe), 'duanju_core.dll');
  }
  throw UnsupportedError('当前首版支持 Android 手机和 Windows 电脑');
}

/// F4 SO 惰性加载：library 与符号查找都只在首次 nativeRequest 时解析，
/// 之后复用同一组 thunk。原实现每次请求都 lookupFunction 两个符号，
/// 首屏并发读剧库时是重复的热路径开销。
class _NativeBridge {
  _NativeBridge();

  late final DynamicLibrary library = _openLibrary();
  late final _DartRequest request =
      library.lookupFunction<_NativeRequest, _DartRequest>('DuanjuRequest');
  late final _DartFree free =
      library.lookupFunction<_NativeFree, _DartFree>('DuanjuFree');
  // 进度事件轮询：Go 侧把「每路源回来了」排队，这里取走。
  // 只读一个内存队列，不阻塞，所以可以在主 isolate 直接调。
  late final _DartPoll poll =
      library.lookupFunction<_NativePoll, _DartPoll>('DuanjuPollEvents');

  DynamicLibrary _openLibrary() {
    // iOS 用进程内符号；其余平台按文件名/路径动态打开。
    if (Platform.isIOS) return DynamicLibrary.process();
    return DynamicLibrary.open(nativeLibraryPath());
  }

  String call(String body) {
    final input = body.toNativeUtf8();
    Pointer<Utf8> output = nullptr;
    try {
      output = request(input);
      if (output == nullptr) {
        throw StateError('本地核心没有返回结果');
      }
      return output.toDartString();
    } finally {
      malloc.free(input);
      if (output != nullptr) {
        free(output);
      }
    }
  }

  /// 取走自上次轮询以来新发生的进度事件（JSON 数组）。
  String drain() {
    final output = poll();
    if (output == nullptr) return '[]';
    try {
      return output.toDartString();
    } finally {
      free(output);
    }
  }
}

final _NativeBridge _nativeBridge = _NativeBridge();

String nativeRequest(String body) => _nativeBridge.call(body);

/// 取走进度事件队列（JSON 数组字符串）。
String nativePollEvents() => _nativeBridge.drain();

/// 供测试注入：把 bridge 换成假实现，便于在不加载 SO 的环境验证调用链。
NativeRequestCaller? nativeRequestOverride;

typedef NativeRequestCaller = String Function(String body);

String nativeRequestWithOverride(String body) =>
    (nativeRequestOverride ?? nativeRequest)(body);

class _Worker {
  const _Worker(this.isolate, this.port);
  final Isolate isolate;
  final SendPort port;
}

abstract final class NativeWorkers {
  static const int _maxIdle = 8;
  static final List<_Worker> _idle = <_Worker>[];
  static final List<_Worker> _adminIdle = <_Worker>[];

  static Future<Map<String, dynamic>> request(
    String body, {
    required Duration timeout,
    bool dedicated = false,
  }) async {
    final pool = dedicated ? _adminIdle : _idle;
    final worker = pool.isNotEmpty ? pool.removeLast() : await _spawn();
    final reply = ReceivePort();
    var reusable = false;
    try {
      worker.port.send((body, reply.sendPort));
      final result = await reply.first.timeout(timeout)
          as ({Map<String, dynamic>? value, Object? error, StackTrace? stack});
      reusable = true;
      if (result.error != null) {
        Error.throwWithStackTrace(result.error!, result.stack ?? StackTrace.empty);
      }
      return result.value!;
    } finally {
      reply.close();
      if (reusable) {
        if (pool.length < _maxIdle) pool.add(worker);
      } else {
        worker.isolate.kill(priority: Isolate.beforeNextEvent);
      }
    }
  }

  static Future<_Worker> _spawn() async {
    final ready = ReceivePort();
    Isolate? isolate;
    try {
      isolate = await Isolate.spawn(_serve, ready.sendPort);
      final port = await ready.first.timeout(const Duration(seconds: 10)) as SendPort;
      return _Worker(isolate, port);
    } catch (_) {
      isolate?.kill(priority: Isolate.immediate);
      rethrow;
    } finally {
      ready.close();
    }
  }

  static void _serve(SendPort ready) {
    final requests = ReceivePort();
    ready.send(requests.sendPort);
    requests.listen((message) {
      if (message == null) return requests.close();
      final (String body, SendPort reply) = message as (String, SendPort);
      try {
        // jsonDecode 在 worker isolate 里做：3MB 的 catalog 响应以前在
        // 主 isolate 解，单次 100–270ms 直接把滚动帧打掉。消息传回主
        // isolate 时只做结构拷贝（比解析快一个量级）。
        final raw = nativeRequest(body);
        final value = jsonDecode(raw) as Map<String, dynamic>;
        reply.send((
          value: value,
          error: null,
          stack: null,
        ));
      } catch (error, stack) {
        try {
          reply.send((value: null, error: error, stack: stack));
        } catch (_) {}
      }
    });
  }
}
