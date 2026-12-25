import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hobo/data/api.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('genVisitor 用表单编码请求访客接口，并解析 JSONP 里的 SUB/SUBP', () async {
    // flutter_test 默认把 HttpClient 换成一律 400 的 mock；这里要连本机假服务器。
    final previous = HttpOverrides.current;
    HttpOverrides.global = null;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() async {
      await server.close(force: true);
      HttpOverrides.global = previous;
    });

    String? mime;
    String? body;
    final handled = Completer<void>();
    server.listen((request) async {
      mime = request.headers.contentType?.mimeType;
      body = await utf8.decoder.bind(request).join();
      request.response.headers.contentType = ContentType(
        'text',
        'javascript',
        charset: 'utf-8',
      );
      request.response.write(
        'window.visitor_gray_callback && visitor_gray_callback('
        '{"retcode":20000000,"msg":"succ","data":'
        '{"sub":"abc123","subp":"def456","tid":"tid1"}});',
      );
      await request.response.close();
      if (!handled.isCompleted) handled.complete();
    });

    final cookie = await Api.genVisitor(
      endpoint: 'http://${server.address.address}:${server.port}/genvisitor2',
    );
    await handled.future;

    expect(mime, 'application/x-www-form-urlencoded');
    expect(body, contains('cb=visitor_gray_callback'));
    expect(body, contains('from=weibo'));
    expect(cookie, 'SUB=abc123; SUBP=def456');
  });

  test('genVisitor 拿不到 sub 时抛出明确的领取失败提示', () async {
    final previous = HttpOverrides.current;
    HttpOverrides.global = null;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() async {
      await server.close(force: true);
      HttpOverrides.global = previous;
    });
    server.listen((request) async {
      await request.drain<void>();
      request.response.write('visitor_gray_callback({"retcode":0,"data":{}});');
      await request.response.close();
    });

    await expectLater(
      Api.genVisitor(
        endpoint: 'http://${server.address.address}:${server.port}/genvisitor2',
      ),
      throwsA(predicate((e) => e.toString().contains('领取访客身份失败'))),
    );
  });
}
