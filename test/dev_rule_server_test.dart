import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:weft/tool/dev_rule_server.dart';

void main() {
  const rules = '{"version":1,"source":"demo","rules":{"title":{"selector":"h1","primitive":"text"}}}';

  late int port;
  late DevRuleServer server;

  Future<Map<String, dynamic>> call(
    String method,
    String path, {
    String? body,
  }) async {
    final request = await HttpClient().openUrl(
      method,
      Uri.parse('http://127.0.0.1:$port$path'),
    );
    if (body != null) {
      request.headers.contentType = ContentType.json;
      request.write(body);
    }
    final response = await request.close();
    final text = await utf8.decoder.bind(response).join();
    return jsonDecode(text) as Map<String, dynamic>;
  }

  setUp(() async {
    server = DevRuleServer(
      preview: (html, rulesJson) async => {
        'ok': true,
        'data': {'value': html.toUpperCase()},
      },
    );
    await server.start();
    port = server.boundPort!;
  });

  tearDown(() async {
    await server.close();
  });

  test('PUT 保存规则，非法 JSON 被拒', () async {
    final ok = await call('PUT', '/rules/demo', body: rules);
    expect(ok['ok'], isTrue);
    expect(server.ruleNames, contains('demo'));

    final bad = await call('PUT', '/rules/bad', body: '{"version":0,"rules":{}}');
    expect(bad['ok'], isFalse);
    expect(server.ruleNames, isNot(contains('bad')));
  });

  test('GET preview 用当前规则解析并记录快照', () async {
    await call('PUT', '/rules/demo', body: rules);
    final result = await call('GET', '/preview?name=demo&html=hello');
    expect(result['ok'], isTrue);
    expect(result['data']['value'], 'HELLO');
    expect(server.snapshots.length, 1);
    expect(server.snapshots.first['name'], 'demo');
  });

  test('GET preview 规则不存在返回错误体', () async {
    final result = await call('GET', '/preview?name=missing&html=x');
    expect(result['ok'], isFalse);
    expect(result['error'], contains('missing'));
  });

  test('GET snapshots 返回已记录列表', () async {
    await call('PUT', '/rules/demo', body: rules);
    await call('GET', '/preview?name=demo&html=a');
    await call('GET', '/preview?name=demo&html=b');
    final result = await call('GET', '/snapshots');
    expect(result['ok'], isTrue);
    expect((result['items'] as List).length, 2);
  });
}
