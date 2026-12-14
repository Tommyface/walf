// F3 开发期规则服务：本地 HTTP 服务，供站源规则热调试。
//   - PUT   /rules/<name>          保存一份 rules.json（body 为 JSON 文本）
//   - GET   /preview?name=<n>&html=<urlencoded>  用当前规则解析 html
//   - GET   /snapshots             列出已保存的快照名
//
// 只在 kDebugMode 下由 startDevRuleServer() 启动；release 构建里 kDebugMode
// 是编译期常量 false，调用点被 Dart 树摇掉，不进入发布产物。
// preview 逻辑通过回调注入，测试可用假实现，无需加载 native SO。

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

/// 预览回调：给定 HTML 与规则 JSON，返回 native select 的 envelope。
typedef RulePreview = Future<Map<String, dynamic>> Function(
  String html,
  String rulesJson,
);

class DevRuleServer {
  DevRuleServer({RulePreview? preview, HttpServer? server})
      : _preview = preview ?? _defaultPreview,
        _serverOverride = server;

  final RulePreview _preview;
  final HttpServer? _serverOverride;
  HttpServer? _server;
  final Map<String, String> _rules = <String, String>{};
  final List<Map<String, dynamic>> _snapshots = <Map<String, dynamic>>[];

  /// 已保存的规则名（供测试断言）。
  List<String> get ruleNames => List.unmodifiable(_rules.keys);

  /// 已记录的快照（供测试断言）。
  List<Map<String, dynamic>> get snapshots => List.unmodifiable(_snapshots);

  Future<void> start({String host = '127.0.0.1', int port = 0}) async {
    _server = _serverOverride ?? await HttpServer.bind(host, port);
    _server!.listen(_handle);
  }

  int? get boundPort => _server?.port;

  Future<void> close() async {
    await _server?.close();
    _server = null;
  }

  Future<void> _handle(HttpRequest request) async {
    final response = responseOf(request);
    try {
      final uri = request.uri;
      if (request.method == 'PUT' && uri.path.startsWith('/rules/')) {
        final name = uri.path.substring('/rules/'.length);
        final body = await utf8.decoder.bind(request).join();
        _validateRulesJson(body);
        _rules[name] = body;
        _writeJson(response, {'ok': true, 'name': name});
        return;
      }
      if (request.method == 'GET' && uri.path == '/preview') {
        final name = uri.queryParameters['name'] ?? '';
        final html = uri.queryParameters['html'] ?? '';
        final rules = _rules[name];
        if (rules == null) {
          response.statusCode = HttpStatus.notFound;
          _writeJson(response, {'ok': false, 'error': '规则不存在: $name'});
          return;
        }
        final result = await _preview(html, rules);
        // 记录一份快照：规则调试时可回放"这次改规则前后差了什么"。
        _snapshots.add({'name': name, 'result': result});
        _writeJson(response, result);
        return;
      }
      if (request.method == 'GET' && uri.path == '/snapshots') {
        _writeJson(response, {'ok': true, 'items': _snapshots});
        return;
      }
      response.statusCode = HttpStatus.notFound;
      _writeJson(response, {'ok': false, 'error': '未知路由'});
    } catch (error) {
      response.statusCode = HttpStatus.badRequest;
      _writeJson(response, {'ok': false, 'error': error.toString()});
    }
  }

  void _validateRulesJson(String body) {
    final decoded = jsonDecode(body);
    if (decoded is! Map) throw ArgumentError('rules 必须是 JSON 对象');
    if (decoded['version'] is! int || decoded['version'] < 1) {
      throw ArgumentError('rules.version 必须 >= 1');
    }
    final rules = decoded['rules'];
    if (rules is! Map || rules.isEmpty) {
      throw ArgumentError('rules.rules 不能为空');
    }
  }

  static HttpResponse responseOf(HttpRequest request) => request.response
    ..headers.contentType = ContentType.json;

  static void _writeJson(HttpResponse response, Object value) {
    response.write(jsonEncode(value));
    // 必须 close：否则客户端 connect 会一直等待响应结束，测试里表现为超时。
    response.close();
  }

  /// 默认预览：直接走 bridge_channel 的 ffi（真实 native select）。
  static Future<Map<String, dynamic>> _defaultPreview(
    String html,
    String rulesJson,
  ) async {
    final rulesPath = await _writeTempRules(rulesJson);
    final payload = <String, dynamic>{
      'action': 'select',
      'select': <String, dynamic>{
        'html': html,
        'rulesPath': rulesPath,
        'ruleName': _firstRuleName(rulesJson),
      },
    };
    // 延迟导入避免开发工具依赖主库时产生循环。
    final raw = _nativeRequest(jsonEncode(payload));
    final decoded = jsonDecode(raw);
    return decoded as Map<String, dynamic>;
  }

  static String _firstRuleName(String rulesJson) {
    final decoded = jsonDecode(rulesJson) as Map;
    final rules = decoded['rules'] as Map;
    return rules.keys.first.toString();
  }

  static Future<String> _writeTempRules(String rulesJson) async {
    final dir = await Directory.systemTemp.createTemp('weft-rules-');
    final file = File('${dir.path}${Platform.pathSeparator}rules.json');
    await file.writeAsString(rulesJson);
    return file.path;
  }
}

/// 由 bridge_channel.dart 顶层函数注入，便于测试替换。
typedef NativeRequestFn = String Function(String body);
NativeRequestFn _nativeRequest = (body) => throw StateError(
      'native bridge 未注入：调用 bindNativeRequest() 或在测试中提供 preview 回调',
    );

void bindNativeRequest(NativeRequestFn fn) => _nativeRequest = fn;

/// kDebugMode 守卫的启动入口。release 下什么都不做，不产生服务。
Future<DevRuleServer?> startDevRuleServer() async {
  if (!kDebugMode) return null;
  final server = DevRuleServer();
  await server.start();
  return server;
}
