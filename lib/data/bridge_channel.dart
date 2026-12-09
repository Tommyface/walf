import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:ffi/ffi.dart';
import 'package:path/path.dart' as path;

typedef _NativeRequest = Pointer<Utf8> Function(Pointer<Utf8>);
typedef _DartRequest = Pointer<Utf8> Function(Pointer<Utf8>);
typedef _NativeFree = Void Function(Pointer<Utf8>);
typedef _DartFree = void Function(Pointer<Utf8>);

String nativeRequest(String body) {
  final DynamicLibrary library;
  if (Platform.isAndroid) {
    library = DynamicLibrary.open('libduanju_core.so');
  } else if (Platform.isWindows) {
    library = DynamicLibrary.open(
      path.join(path.dirname(Platform.resolvedExecutable), 'duanju_core.dll'),
    );
  } else if (Platform.isIOS) {
    library = DynamicLibrary.process();
  } else {
    throw UnsupportedError('当前首版支持 Android 手机和 Windows 电脑');
  }
  final request = library.lookupFunction<_NativeRequest, _DartRequest>(
    'DuanjuRequest',
  );
  final free = library.lookupFunction<_NativeFree, _DartFree>('DuanjuFree');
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

class _Worker {
  const _Worker(this.isolate, this.port);
  final Isolate isolate;
  final SendPort port;
}

abstract final class NativeWorkers {
  static const int _maxIdle = 8;
  static final List<_Worker> _idle = <_Worker>[];
  static final List<_Worker> _adminIdle = <_Worker>[];

  static Future<String> request(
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
          as ({String? value, Object? error, StackTrace? stack});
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
        reply.send((
          value: nativeRequest(body),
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
