import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hobo/data/native_http.dart';

class _FallbackRecorderAdapter implements HttpClientAdapter {
  RequestOptions? lastOptions;
  Uint8List? lastBody;
  bool closed = false;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    lastOptions = options;
    if (requestStream != null) {
      final builder = BytesBuilder(copy: false);
      await for (final chunk in requestStream) {
        builder.add(chunk);
      }
      lastBody = builder.takeBytes();
    }
    return ResponseBody.fromString(
      '{"ok":true}',
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {
    closed = true;
  }
}

Dio _dioWithNativeAdapter({HttpClientAdapter? fallback}) {
  return Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 15),
      receiveTimeout: const Duration(seconds: 25),
      sendTimeout: const Duration(seconds: 60),
      validateStatus: (_) => true,
      responseType: ResponseType.plain,
    ),
  )..httpClientAdapter = HoboNativeHttpAdapter(fallback: fallback);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = HoboNativeHttpAdapter.defaultChannel;
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
    debugDefaultTargetPlatformOverride = null;
  });

  group('createHoboHttpAdapter', () {
    test('按开关选择 iOS 原生适配器或默认适配器', () {
      final iosAdapter = createHoboHttpAdapter(useIosNative: true);
      final otherAdapter = createHoboHttpAdapter(useIosNative: false);
      expect(iosAdapter, isA<HoboNativeHttpAdapter>());
      expect(otherAdapter, isNot(isA<HoboNativeHttpAdapter>()));
      iosAdapter.close(force: true);
      otherAdapter.close(force: true);
    });
  });

  group('HoboNativeHttpAdapter', () {
    test('经原生通道发送请求、透传签名 Cookie 并保留 Set-Cookie 属性', () async {
      final captured = <Map<String, dynamic>>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'request') {
          final args = Map<String, dynamic>.from(call.arguments as Map);
          captured.add(args);
          return <String, dynamic>{
            'statusCode': 200,
            'reasonPhrase': 'OK',
            'isRedirect': false,
            'redirects': <Map<String, dynamic>>[],
            'headers': <String, List<String>>{
              'content-type': ['application/json; charset=utf-8'],
              'set-cookie': [
                'SUB=new; Domain=.weibo.cn; Path=/; Secure; HttpOnly',
                'SUBP=newp; Domain=.weibo.cn; Path=/',
              ],
            },
            'body': Uint8List.fromList(utf8.encode('{"ok":1}')),
          };
        }
        return null;
      });

      final dio = _dioWithNativeAdapter();
      final response = await dio.post<String>(
        'https://m.weibo.cn/api/test',
        data: 'foo=bar',
        options: Options(
          headers: {
            'Cookie': 'SUB=old; SUBP=oldp',
            'Content-Type': 'application/x-www-form-urlencoded',
          },
        ),
      );

      expect(response.statusCode, 200);
      expect(response.data, '{"ok":1}');
      expect(response.headers['set-cookie'], hasLength(2));
      expect(
        response.headers['set-cookie']!.first,
        contains('Domain=.weibo.cn'),
      );

      final request = captured.single;
      expect(request['method'], 'POST');
      expect(request['url'], 'https://m.weibo.cn/api/test');
      expect(request['timeoutMs'], 60000);
      expect(request['followRedirects'], isTrue);
      expect(request['maxRedirects'], 5);
      final headers = Map<String, dynamic>.from(request['headers'] as Map);
      expect(headers['Cookie'], 'SUB=old; SUBP=oldp');
      expect(headers['Content-Type'], 'application/x-www-form-urlencoded');
      expect(utf8.decode(request['body'] as Uint8List), 'foo=bar');
      dio.close(force: true);
    });

    test('multipart 请求体被完整收集并带上 boundary Content-Type', () async {
      final captured = <Map<String, dynamic>>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        final args = Map<String, dynamic>.from(call.arguments as Map);
        captured.add(args);
        return <String, dynamic>{
          'statusCode': 200,
          'reasonPhrase': 'OK',
          'isRedirect': false,
          'redirects': <Map<String, dynamic>>[],
          'headers': <String, List<String>>{},
          'body': Uint8List.fromList(utf8.encode('{"ok":1}')),
        };
      });

      final form = FormData();
      form.fields.add(const MapEntry('st', 'token'));
      form.files.add(
        MapEntry(
          'pic',
          MultipartFile.fromBytes(
            [1, 2, 3],
            filename: 'a.jpg',
            contentType: DioMediaType('image', 'jpeg'),
          ),
        ),
      );
      final dio = _dioWithNativeAdapter();
      final response = await dio.post<String>(
        'https://m.weibo.cn/api/upload',
        data: form,
        options: Options(headers: {'Cookie': 'SUB=ck'}),
      );
      expect(response.statusCode, 200);

      final request = captured.single;
      final headers = Map<String, dynamic>.from(request['headers'] as Map);
      expect(
        (headers['content-type'] as String).toLowerCase(),
        contains('multipart/form-data'),
      );
      expect(headers['Cookie'], 'SUB=ck');
      final body = request['body'] as Uint8List;
      final text = latin1.decode(body);
      expect(text, contains('name="st"'));
      expect(text, contains('token'));
      expect(text, contains('filename="a.jpg"'));
      expect(text.toLowerCase(), contains('content-type: image/jpeg'));
      dio.close(force: true);
    });

    test('保留二进制响应体与重定向轨迹', () async {
      final pngBytes = Uint8List.fromList([0x89, 0x50, 0x4E, 0x47]);
      messenger.setMockMethodCallHandler(channel, (call) async {
        return <String, dynamic>{
          'statusCode': 200,
          'reasonPhrase': 'OK',
          'isRedirect': true,
          'redirects': [
            {
              'statusCode': 302,
              'method': 'GET',
              'location': 'https://wx1.sinaimg.cn/final.png',
            },
          ],
          'headers': <String, List<String>>{
            'content-type': ['image/png'],
            'content-length': ['4'],
          },
          'body': pngBytes,
        };
      });

      final dio = _dioWithNativeAdapter();
      final response = await dio.get<List<int>>(
        'https://wx1.sinaimg.cn/origin.png',
        options: Options(responseType: ResponseType.bytes),
      );

      expect(response.statusCode, 200);
      expect(response.isRedirect, isTrue);
      expect(response.redirects, hasLength(1));
      expect(
        response.redirects.first.location.toString(),
        'https://wx1.sinaimg.cn/final.png',
      );
      expect(response.data, pngBytes);
      dio.close(force: true);
    });

    test('结构化 PlatformException 映射到对应的 DioExceptionType', () async {
      Future<DioException> runWithNativeError(String code, String msg) async {
        messenger.setMockMethodCallHandler(channel, (call) async {
          throw PlatformException(
            code: code,
            message: msg,
            details: {'domain': 'NSURLErrorDomain', 'code': -1001},
          );
        });
        final dio = _dioWithNativeAdapter();
        try {
          await dio.get<String>('https://m.weibo.cn/api/test');
          fail('expected DioException for $code');
        } on DioException catch (e) {
          return e;
        }
      }

      final timeout = await runWithNativeError(
        'timeout',
        'The request timed out.',
      );
      expect(timeout.type, DioExceptionType.connectionTimeout);
      expect(timeout.error, isA<HoboNativeHttpException>());
      expect((timeout.error! as HoboNativeHttpException).code, 'timeout');

      final dataBlocked = await runWithNativeError(
        'data_not_allowed',
        'Cellular data is turned off.',
      );
      expect(dataBlocked.type, DioExceptionType.connectionError);

      final offline = await runWithNativeError(
        'not_connected',
        'The Internet connection appears to be offline.',
      );
      expect(offline.type, DioExceptionType.connectionError);

      final dns = await runWithNativeError('dns_error', 'Cannot find host.');
      expect(dns.type, DioExceptionType.connectionError);

      final cert = await runWithNativeError(
        'bad_certificate',
        'Untrusted certificate',
      );
      expect(cert.type, DioExceptionType.badCertificate);

      final cancelled = await runWithNativeError('cancelled', 'cancelled');
      expect(cancelled.type, DioExceptionType.cancel);
    });

    test('CancelToken 取消时向原生通道发送同编号 cancel', () async {
      final requestStarted = Completer<int>();
      final cancelledIds = <int>[];
      final nativeCompleter = Completer<Map<String, dynamic>>();

      messenger.setMockMethodCallHandler(channel, (call) async {
        final args = Map<String, dynamic>.from(call.arguments as Map);
        if (call.method == 'request') {
          final id = args['id'] as int;
          requestStarted.complete(id);
          return nativeCompleter.future;
        }
        if (call.method == 'cancel') {
          final id = args['id'] as int;
          cancelledIds.add(id);
          if (!nativeCompleter.isCompleted) {
            nativeCompleter.completeError(
              PlatformException(code: 'cancelled', message: 'cancelled'),
            );
          }
          return null;
        }
        return null;
      });

      final dio = _dioWithNativeAdapter();
      final token = CancelToken();
      final future = dio.get<String>(
        'https://m.weibo.cn/api/test',
        cancelToken: token,
      );

      final requestId = await requestStarted.future;
      token.cancel('user aborted');

      await expectLater(
        future,
        throwsA(
          isA<DioException>().having(
            (e) => e.type,
            'type',
            DioExceptionType.cancel,
          ),
        ),
      );
      expect(cancelledIds, [requestId]);
      dio.close(force: true);
    });

    test('通道缺失（MissingPluginException）时回退默认适配器并重放请求体', () async {
      final fallback = _FallbackRecorderAdapter();
      final dio = _dioWithNativeAdapter(fallback: fallback);

      final response = await dio.post<String>(
        'https://m.weibo.cn/api/test',
        data: 'hello=world',
        options: Options(
          headers: {'Content-Type': 'application/x-www-form-urlencoded'},
        ),
      );

      expect(response.data, '{"ok":true}');
      expect(
        fallback.lastOptions?.uri.toString(),
        'https://m.weibo.cn/api/test',
      );
      expect(utf8.decode(fallback.lastBody ?? const []), 'hello=world');
      dio.close(force: true);
    });

    test('适配器关闭后再发请求抛出 StateError', () async {
      final fallback = _FallbackRecorderAdapter();
      final adapter = HoboNativeHttpAdapter(fallback: fallback);
      adapter.close(force: true);

      expect(fallback.closed, isTrue);
      await expectLater(
        adapter.fetch(
          RequestOptions(path: 'https://m.weibo.cn/api/test'),
          null,
          null,
        ),
        throwsStateError,
      );
    });
  });
}
