/// 微博接口层：dio + 统一请求头 + `Set-Cookie` 回收 + GET 磁盘缓存。
///
/// 对应 Kotlin 版 `data/Api.kt`（OkHttp）。签名、UA、Referer、XSRF 令牌的用法逐项照抄，
/// 这些是微博接口最容易「莫名其妙 403」的地方。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:dio/dio.dart';
import 'package:dio/io.dart';

import 'cache_store.dart';
import 'cookie_vault.dart';
import 'links.dart';
import 'native_http.dart';
import '../platform_support.dart';

/// 超过 32 KB 的 JSON 交给后台 Isolate 解析，避免滚动翻页时掉帧。
const _isolateDecodeThreshold = 32 * 1024;

Map<String, dynamic>? _decodeJsonObject(String text) {
  final decoded = jsonDecode(text);
  if (decoded is Map<String, dynamic>) return decoded;
  if (decoded is Map) {
    return {for (final e in decoded.entries) e.key.toString(): e.value};
  }
  return null;
}

class ApiException implements Exception {
  ApiException(this.message, [this.errno]);

  final String message;
  final String? errno;

  @override
  String toString() => message;
}

/// 非 2xx 响应。微博的 CSRF 校验失败就是 `HTTP 403` + `errno:100006 请求非法`，
/// 调用方要据此判断是否该刷新 st 重试。
class ApiHttpException implements Exception {
  ApiHttpException(this.code, this.body);

  final int code;
  final String body;

  @override
  String toString() => 'HTTP $code';
}

/// 会话续期用的原始响应：保留重定向前的状态码与逐跳 `Set-Cookie`。
class ApiRawResponse {
  ApiRawResponse({
    required this.statusCode,
    required this.body,
    required this.headers,
  });

  final int statusCode;
  final String body;
  final Map<String, List<String>> headers;

  List<String> get setCookies => headers['set-cookie'] ?? const [];

  String? header(String name) {
    final values = headers[name.toLowerCase()];
    return (values == null || values.isEmpty) ? null : values.first;
  }
}

/// 视频直链预检结果：通过极轻量的 `Range: bytes=0-1` 探测提前识别已过期 / 403 / 404
/// 或错误页，并把跳转中的微博/新浪系 `http://` 升级为 `https://`，避免 ExoPlayer
/// 对每个失效地址卡住数秒重试。
class VideoProbeResult {
  const VideoProbeResult({
    required this.ok,
    required this.finalUrl,
    this.statusCode = 0,
    this.shouldSkip = false,
  });

  final bool ok;
  final String finalUrl;
  final int statusCode;
  final bool shouldSkip;
}

class Api {
  Api._();

  static const webUa =
      'Mozilla/5.0 (Linux; Android 13; MI 9) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/120.0 Mobile Safari/537.36';

  static const desktopUa =
      'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36';

  /// 每收到一次微博响应，就把里面的 `Set-Cookie` 交出去，由 [Repo] 收进 cookie 表。
  static void Function(Uri url, List<String> setCookies)? cookieSink;

  static CacheStore? cache;

  static final Dio _dio = _build(followRedirects: true);
  static final Dio _noRedirect = _build(followRedirects: false);
  static final Dio _probeDio = _build(
    followRedirects: false,
    connectTimeout: const Duration(seconds: 4),
    receiveTimeout: const Duration(seconds: 4),
  );

  /// 会话续期专用：不挂 `Set-Cookie` 回收拦截器，避免半途失败污染当前会话。
  static final Dio _rawDio = _build(
    followRedirects: false,
    collectCookies: false,
  );

  static Dio _build({
    required bool followRedirects,
    bool collectCookies = true,
    Duration connectTimeout = const Duration(seconds: 15),
    Duration receiveTimeout = const Duration(seconds: 25),
  }) {
    final dio = Dio(
      BaseOptions(
        connectTimeout: connectTimeout,
        receiveTimeout: receiveTimeout,
        sendTimeout: const Duration(seconds: 60),
        followRedirects: followRedirects,
        validateStatus: (_) => true,
        responseType: ResponseType.plain,
        headers: const {'Accept-Encoding': 'gzip'},
      ),
    );
    if (hoboIsIOS) {
      // iOS 的 Dio 请求统一走系统 URLSession（hobo/http），与 WKWebView 共用
      // 系统网络栈：代理、无线数据授权、IPv6/NAT64 与系统证书库才会正常生效。
      dio.httpClientAdapter = createHoboHttpAdapter(useIosNative: true);
    } else {
      dio.httpClientAdapter = IOHttpClientAdapter(
        createHttpClient: () {
          final client = HttpClient()
            ..idleTimeout = const Duration(seconds: 30);
          return client;
        },
      );
    }
    if (collectCookies) {
      dio.interceptors.add(
        InterceptorsWrapper(
          onResponse: (response, handler) {
            final request = response.requestOptions;
            final setCookies =
                response.headers['set-cookie'] ?? const <String>[];
            final host = Uri.tryParse(request.uri.toString())?.host ?? '';
            final sink = cookieSink;
            if (setCookies.isNotEmpty &&
                sink != null &&
                CookieVault.isWeibo(host)) {
              final uri = Uri.tryParse(request.uri.toString());
              if (uri != null) {
                try {
                  sink(uri, setCookies);
                } on Object {
                  // 回收失败不影响这次请求。
                }
              }
            }
            handler.next(response);
          },
        ),
      );
    }
    return dio;
  }

  /// 原样返回一次请求的响应（含重定向与 `Set-Cookie`），供会话续期逐步处理。
  static Future<ApiRawResponse> rawRequest(
    String target, {
    String method = 'GET',
    String? cookie,
    Map<String, String>? form,
    String? referer,
    String? accept,
    String? origin,
    bool ajax = false,
  }) async {
    final response = await _rawDio.request<dynamic>(
      target,
      data: form,
      options: Options(
        method: method,
        followRedirects: false,
        responseType: ResponseType.plain,
        validateStatus: (_) => true,
        headers: {
          'User-Agent': desktopUa,
          'Accept': accept ?? '*/*',
          if (ajax) 'X-Requested-With': 'XMLHttpRequest',
          if (ajax) 'MWeibo-Pwa': '1',
          if (referer != null && referer.isNotEmpty) 'Referer': referer,
          if (origin != null && origin.isNotEmpty) 'Origin': origin,
          if (cookie != null && cookie.isNotEmpty) 'Cookie': cookie,
          if (form != null)
            'Content-Type': 'application/x-www-form-urlencoded; charset=UTF-8',
        },
      ),
    );
    return ApiRawResponse(
      statusCode: response.statusCode ?? 0,
      body: response.data?.toString() ?? '',
      headers: response.headers.map,
    );
  }

  static String url(String base, [Map<String, String?> params = const {}]) {
    final uri = Uri.parse(base);
    // 保留 base 里原本带的查询参数（例如 trendtop?containerid=102803_2222），
    // 再用 params 覆盖或追加，避免把原有参数静默清空。
    final merged = Map<String, String>.from(uri.queryParameters);
    for (final entry in params.entries) {
      final value = entry.value;
      if (value != null) merged[entry.key] = value;
    }
    return uri
        .replace(queryParameters: merged.isEmpty ? null : merged)
        .toString();
  }

  static Future<Map<String, dynamic>> get(
    String target,
    String? cookie, {
    bool force = false,
  }) async {
    final store = cache;
    if (!force && store != null) {
      final cached = await store.readAsync(target, cookie);
      if (cached != null) return cached;
    }
    final (:raw, :json) = await _requestRaw(
      target,
      cookie: cookie,
      headers: _weiboHeaders(cookie),
    );
    store?.writeRaw(target, cookie, raw);
    return json;
  }

  /// 带 XSRF 令牌的读请求，且不进缓存（搜索联想这类结果随输入变化）。
  static Future<Map<String, dynamic>> getWithSt(
    String target,
    String? cookie,
    String? st,
  ) {
    return _request(target, cookie: cookie, headers: _weiboHeaders(cookie, st));
  }

  /// 部分 weibo.com 的 ajax 接口拒绝移动端 Referer，这里按桌面浏览器的方式签名。
  static Future<Map<String, dynamic>> getDesktop(
    String target,
    String? cookie, {
    String referer = 'https://weibo.com/',
    String? xsrfToken,
    String? origin,
  }) {
    return _request(
      target,
      cookie: cookie,
      headers: {
        'User-Agent': desktopUa,
        'Accept': 'application/json, text/plain, */*',
        'Referer': referer,
        if (origin != null && origin.isNotEmpty) 'Origin': origin,
        'X-Requested-With': 'XMLHttpRequest',
        if (cookie != null && cookie.isNotEmpty) 'Cookie': cookie,
        if (xsrfToken != null && xsrfToken.isNotEmpty)
          'X-XSRF-TOKEN': xsrfToken,
      },
    );
  }

  static Future<Map<String, dynamic>> postDesktopJson(
    String target,
    String body, {
    String? cookie,
    String? xsrfToken,

    /// 收藏这类接口按来源页校验，`weibo.com/` 不够，得是 `weibo.com/fav`。
    String referer = 'https://weibo.com/',
  }) {
    return _request(
      target,
      method: 'POST',
      cookie: cookie,
      body: body,
      headers: {
        'User-Agent': desktopUa,
        'Accept': 'application/json, text/plain, */*',
        'Referer': referer,
        'Origin': 'https://weibo.com',
        'X-Requested-With': 'XMLHttpRequest',
        'Content-Type': 'application/json; charset=utf-8',
        if (cookie != null && cookie.isNotEmpty) 'Cookie': cookie,
        if (xsrfToken != null && xsrfToken.isNotEmpty)
          'X-XSRF-TOKEN': xsrfToken,
      },
    );
  }

  /// 桌面端表单 POST（`application/x-www-form-urlencoded`）。
  ///
  /// 超话关注 / 取关这类 `/ajax_proxy/chaohua/page/*` 接口只认表单字段，
  /// 发 JSON 会回「参数错误」。
  static Future<Map<String, dynamic>> postDesktopForm(
    String target,
    Map<String, String> form, {
    String? cookie,
    String? xsrfToken,
    String referer = 'https://weibo.com/',
  }) {
    return _request(
      target,
      method: 'POST',
      cookie: cookie,
      form: form,
      headers: {
        'User-Agent': desktopUa,
        'Accept': 'application/json, text/plain, */*',
        'Referer': referer,
        'Origin': 'https://weibo.com',
        'X-Requested-With': 'XMLHttpRequest',
        'Content-Type': 'application/x-www-form-urlencoded; charset=UTF-8',
        if (cookie != null && cookie.isNotEmpty) 'Cookie': cookie,
        if (xsrfToken != null && xsrfToken.isNotEmpty)
          'X-XSRF-TOKEN': xsrfToken,
      },
    );
  }

  static Future<Map<String, dynamic>> post(
    String target,
    Map<String, String> form, {
    String? cookie,
    String? st,
    String? referer,
    String origin = 'https://m.weibo.cn',
  }) {
    return _request(
      target,
      method: 'POST',
      cookie: cookie,
      form: form,
      // Dio 对 Map 会做 urlEncode，但不会自动补 Content-Type；不写这一行时
      // `comment/like` 这类接口会直接回 `{"ok":0}`（正文当成空表单）。
      // 同时补齐 Origin / Referer，与真实浏览器在 m.weibo.cn 上发出的 POST 一致。
      headers: {
        ..._weiboHeaders(cookie, st, referer),
        if (origin.isNotEmpty) 'Origin': origin,
        'Content-Type': 'application/x-www-form-urlencoded; charset=UTF-8',
      },
    );
  }

  static Future<Map<String, dynamic>> postVote(
    String target,
    Map<String, String> form, {
    String? cookie,
    required String referer,
  }) {
    return _request(
      target,
      method: 'POST',
      cookie: cookie,
      form: form,
      headers: {
        'User-Agent': webUa,
        'Referer': referer,
        'X-Requested-With': 'XMLHttpRequest',
        'Content-Type': 'application/x-www-form-urlencoded; charset=UTF-8',
        if (cookie != null && cookie.isNotEmpty) 'Cookie': cookie,
      },
    );
  }

  static Future<String> getHtml(String target, String? cookie) async {
    final response = await _send(
      target,
      headers: {
        'User-Agent': webUa,
        'Referer': 'https://m.weibo.cn/',
        if (cookie != null && cookie.isNotEmpty) 'Cookie': cookie,
      },
    );
    final body = response.data?.toString() ?? '';
    if (response.statusCode == null ||
        response.statusCode! < 200 ||
        response.statusCode! >= 300) {
      throw ApiHttpException(response.statusCode ?? 0, body);
    }
    return body;
  }

  /// 桌面端 HTML GET：使用桌面 UA 与 `https://weibo.com/` Referer。
  ///
  /// 用移动端 UA 访问 `https://weibo.com/` 会被服务端直接 302 弹回 `m.weibo.cn`，
  /// 拿不到桌面端 `XSRF-TOKEN` 与 `WBPSESS`；预热桌面端会话必须走这里。
  static Future<String> getDesktopHtml(
    String target,
    String? cookie, {
    String referer = 'https://weibo.com/',
  }) async {
    final response = await _send(
      target,
      headers: {
        'User-Agent': desktopUa,
        'Accept':
            'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
        'Referer': referer,
        if (cookie != null && cookie.isNotEmpty) 'Cookie': cookie,
      },
    );
    final body = response.data?.toString() ?? '';
    if (response.statusCode == null ||
        response.statusCode! < 200 ||
        response.statusCode! >= 300) {
      throw ApiHttpException(response.statusCode ?? 0, body);
    }
    return body;
  }

  /// 下载图片这类小文件：微博 CDN 只认带 Referer 的请求，不带就是 403。
  static Future<List<int>> downloadBytes(
    String target, {
    String? cookie,
    String referer = 'https://m.weibo.cn/',
  }) async {
    final response = await _send(
      target,
      headers: _mediaHeaders(cookie, referer),
      responseType: ResponseType.bytes,
    );
    final status = response.statusCode ?? 0;
    if (status < 200 || status >= 300) {
      throw ApiHttpException(status, '');
    }
    final data = response.data;
    if (data is List<int>) return data;
    if (data is List) return data.cast<int>();
    throw ApiException('下载失败');
  }

  /// 微博的图片验证码（`error_type:captcha` 且没有走易盾弹层时用）。
  /// 必须和触发风控的那次请求共用同一份登录 Cookie，服务端按会话认这张图；
  /// 输入结果后作为 `_code` 随原请求一起重发。
  static Future<List<int>> captchaImage(String? cookie) async {
    final target =
        'https://m.weibo.cn/api/captcha/show?t=${DateTime.now().millisecondsSinceEpoch}';
    final response = await _send(
      target,
      headers: {
        ..._weiboHeaders(cookie),
        'Accept': 'image/avif,image/webp,image/apng,image/*,*/*;q=0.8',
      },
      responseType: ResponseType.bytes,
    );
    final status = response.statusCode ?? 0;
    final contentType = response.headers.value('content-type') ?? '';
    final data = response.data;
    final bytes = data is List<int>
        ? data
        : (data is List ? data.cast<int>() : const <int>[]);
    if (status < 200 || status >= 300) {
      throw ApiHttpException(status, '');
    }
    // 会话里没有待验证的请求时接口回的是 JSON（ok:0），别把报错当图片画。
    var first = 0;
    while (first < bytes.length &&
        (bytes[first] == 0x20 ||
            bytes[first] == 0x0A ||
            bytes[first] == 0x0D)) {
      first++;
    }
    final jsonBody =
        first + 1 < bytes.length &&
        bytes[first] == 0x7B &&
        bytes[first + 1] == 0x22;
    if (bytes.isEmpty ||
        contentType.toLowerCase().contains('json') ||
        jsonBody) {
      throw ApiException('验证码加载失败，请稍后再试');
    }
    return bytes;
  }

  /// 下载视频到本地临时文件：大文件走流式写盘，不整段进内存。
  static Future<int> downloadToFile(
    String target,
    File file, {
    String? cookie,
    String referer = 'https://m.weibo.cn/',
    String userAgent = webUa,
    void Function(int received, int total)? onProgress,
  }) async {
    final response = await _dio.download(
      target,
      file.path,
      options: Options(headers: _mediaHeaders(cookie, referer, userAgent)),
      onReceiveProgress: onProgress,
    );
    final status = response.statusCode ?? 0;
    if (status < 200 || status >= 300) {
      if (file.existsSync()) file.deleteSync();
      throw ApiHttpException(status, '');
    }
    return file.existsSync() ? file.lengthSync() : 0;
  }

  static const _httpsMediaHosts = <String>[
    'weibocdn.com',
    'sinaimg.cn',
    'weibo.com',
    'weibo.cn',
    'miaopai.com',
  ];

  static String _upgradeMediaHttps(String raw) {
    final trimmed = raw.trim();
    if (trimmed.startsWith('//')) return 'https:$trimmed';
    if (!trimmed.toLowerCase().startsWith('http://')) return trimmed;
    final host = Uri.tryParse(trimmed)?.host.toLowerCase() ?? '';
    if (_httpsMediaHosts.any((h) => host == h || host.endsWith('.$h'))) {
      return 'https://${trimmed.substring(7)}';
    }
    return trimmed;
  }

  /// 轻量预检视频直链：发 2 字节 Range 请求，最多跟 4 跳重定向并把微博/新浪系明文
  /// 跳转升为 HTTPS，用于提前筛掉已过期 / 403 / 404 的失效链接。
  static Future<VideoProbeResult> probeVideoUrl(
    String target, {
    String? cookie,
    String referer = 'https://m.weibo.cn/',
    String userAgent = webUa,
  }) async {
    var current = _upgradeMediaHttps(target);
    for (var hop = 0; hop < 4; hop++) {
      try {
        final response = await _probeDio.request<List<int>>(
          current,
          options: Options(
            method: 'GET',
            headers: {
              ..._mediaHeaders(cookie, referer, userAgent),
              'Range': 'bytes=0-1',
            },
            responseType: ResponseType.bytes,
          ),
        );
        final status = response.statusCode ?? 0;
        if (status == 301 ||
            status == 302 ||
            status == 303 ||
            status == 307 ||
            status == 308) {
          final location = response.headers.value('location')?.trim() ?? '';
          if (location.isEmpty) {
            return VideoProbeResult(
              ok: false,
              finalUrl: current,
              statusCode: status,
              shouldSkip: false,
            );
          }
          final baseUri = Uri.tryParse(current);
          final resolved =
              location.toLowerCase().startsWith('http://') ||
                  location.toLowerCase().startsWith('https://') ||
                  location.startsWith('//')
              ? location
              : (baseUri?.resolve(location).toString() ?? location);
          final next = _upgradeMediaHttps(resolved);
          if (next == current) {
            return VideoProbeResult(
              ok: false,
              finalUrl: current,
              statusCode: status,
              shouldSkip: false,
            );
          }
          current = next;
          continue;
        }
        if (status == 200 || status == 206) {
          final contentType = (response.headers.value('content-type') ?? '')
              .toLowerCase();
          if (contentType.contains('text/html') ||
              contentType.contains('application/json')) {
            return VideoProbeResult(
              ok: false,
              finalUrl: current,
              statusCode: status,
              shouldSkip: true,
            );
          }
          return VideoProbeResult(
            ok: true,
            finalUrl: current,
            statusCode: status,
            shouldSkip: false,
          );
        }
        if (status == 400 ||
            status == 401 ||
            status == 403 ||
            status == 404 ||
            status == 410) {
          return VideoProbeResult(
            ok: false,
            finalUrl: current,
            statusCode: status,
            shouldSkip: true,
          );
        }
        return VideoProbeResult(
          ok: false,
          finalUrl: current,
          statusCode: status,
          shouldSkip: false,
        );
      } on Object {
        return VideoProbeResult(
          ok: false,
          finalUrl: current,
          statusCode: 0,
          shouldSkip: false,
        );
      }
    }
    return VideoProbeResult(
      ok: false,
      finalUrl: current,
      statusCode: 0,
      shouldSkip: false,
    );
  }

  static Map<String, String> _mediaHeaders(
    String? cookie,
    String referer, [
    String userAgent = webUa,
  ]) => {
    'User-Agent': userAgent,
    'Referer': referer,
    if (cookie != null && cookie.isNotEmpty) 'Cookie': cookie,
  };

  static Future<String> resolveRedirect(String target, String? cookie) async {
    var current = unwrapSinaUrl(target) ?? target;
    for (var hop = 0; hop < 6; hop++) {
      if (!current.toLowerCase().startsWith('http://') &&
          !current.toLowerCase().startsWith('https://')) {
        return current;
      }
      try {
        final uri = Uri.parse(current);
        final response = await _send(
          current,
          headers: {
            'User-Agent': webUa,
            if (cookie != null &&
                cookie.isNotEmpty &&
                CookieVault.isWeibo(uri.host))
              'Cookie': cookie,
          },
          noRedirect: true,
        );
        var location = response.headers.value('location')?.trim() ?? '';
        if (location.isEmpty) {
          final status = response.statusCode ?? 0;
          if (status >= 200 && status < 300) {
            final html = response.data?.toString() ?? '';
            location = _extractHtmlRedirect(html) ?? '';
          }
        }
        if (location.isEmpty) return current;
        final resolved =
            location.toLowerCase().startsWith('http://') ||
                location.toLowerCase().startsWith('https://') ||
                location.contains('://')
            ? location
            : uri.resolve(location).toString();
        final next = unwrapSinaUrl(resolved) ?? resolved;
        if (next == current) return current;
        current = next;
      } on Object {
        return current;
      }
    }
    return current;
  }

  static String? _extractHtmlRedirect(String body) {
    if (body.isEmpty || body.length > 128 * 1024) return null;
    final meta = RegExp(
      r'''http-equiv=["']?refresh["']?[^>]*content=["'][^"']*url=([^"'>\s]+)''',
      caseSensitive: false,
    ).firstMatch(body);
    if (meta != null) return meta.group(1)?.trim();
    final js = RegExp(
      r'''(?:window\.)?location(?:\.href)?\s*=\s*["'](https?://[^"']+)["']|(?:window\.)?location\.(?:replace|assign)\(\s*["'](https?://[^"']+)["']\s*\)''',
      caseSensitive: false,
    ).firstMatch(body);
    if (js != null) return (js.group(1) ?? js.group(2))?.trim();
    return null;
  }

  /// 上传图片。发微博图字段是 `pic`，私信图是 `file`。
  static Future<Map<String, dynamic>> upload(
    String target, {
    required List<int> bytes,
    required String fileName,
    required String mime,
    String? cookie,
    String? st,
    String field = 'pic',
    Map<String, String> extra = const {},
  }) async {
    final form = FormData();
    form.fields.add(MapEntry('st', st ?? ''));
    for (final entry in extra.entries) {
      form.fields.add(MapEntry(entry.key, entry.value));
    }
    DioMediaType? contentType;
    try {
      if (mime.contains('/')) contentType = DioMediaType.parse(mime);
    } on Object {
      contentType = null;
    }
    form.files.add(
      MapEntry(
        field,
        MultipartFile.fromBytes(
          bytes,
          filename: fileName,
          contentType: contentType,
        ),
      ),
    );
    return _request(
      target,
      method: 'POST',
      cookie: cookie,
      formData: form,
      headers: _weiboHeaders(cookie, st),
    );
  }

  /// 向微博领一个访客身份，返回可直接塞进 `Cookie` 头的 `SUB=…; SUBP=…`。
  /// m.weibo.cn 的只读接口不带 cookie 一律 HTTP 432，带上它就能像未登录网页版一样读。
  ///
  /// [endpoint] 只给测试换成本地假服务器用，正常调用不传。
  static Future<String> genVisitor({
    String endpoint = 'https://visitor.passport.weibo.cn/visitor/genvisitor2',
  }) async {
    final response = await _send(
      endpoint,
      method: 'POST',
      form: {'cb': 'visitor_gray_callback', 'tid': '', 'from': 'weibo'},
      headers: {
        'User-Agent': webUa,
        'Referer': 'https://m.weibo.cn/',
        // Dio 对 Map 请求体默认按 JSON 发送；访客接口只认
        // application/x-www-form-urlencoded，缺这一行时接口回 200 空响应，
        // 解析不到 sub 就提示「领取访客身份失败」。
        'Content-Type': 'application/x-www-form-urlencoded; charset=UTF-8',
      },
    );
    final text = response.data?.toString() ?? '';
    if (response.statusCode == null ||
        response.statusCode! < 200 ||
        response.statusCode! >= 300) {
      throw ApiHttpException(response.statusCode ?? 0, text);
    }
    final open = text.indexOf('(');
    final close = text.lastIndexOf(')');
    final jsonText = open >= 0 && close > open
        ? text.substring(open + 1, close)
        : text;
    Map<String, dynamic>? data;
    try {
      final decoded = jsonDecode(jsonText);
      if (decoded is Map) {
        final raw = decoded['data'];
        if (raw is Map) {
          data = {for (final e in raw.entries) e.key.toString(): e.value};
        }
      }
    } on Object {
      data = null;
    }
    final sub = data?['sub']?.toString() ?? '';
    final subp = data?['subp']?.toString() ?? '';
    if (sub.isEmpty) throw ApiException('领取访客身份失败');
    return subp.isEmpty ? 'SUB=$sub' : 'SUB=$sub; SUBP=$subp';
  }

  static Map<String, String> _weiboHeaders(
    String? cookie, [
    String? st,
    String? referer,
  ]) {
    return {
      'User-Agent': webUa,
      'Accept': 'application/json, text/plain, */*',
      'Referer': (referer != null && referer.isNotEmpty)
          ? referer
          : 'https://m.weibo.cn/',
      'X-Requested-With': 'XMLHttpRequest',
      'MWeibo-Pwa': '1',
      if (cookie != null && cookie.isNotEmpty) 'Cookie': cookie,
      if (st != null && st.isNotEmpty) 'X-XSRF-TOKEN': st,
    };
  }

  static Future<Map<String, dynamic>> _request(
    String target, {
    String method = 'GET',
    String? cookie,
    Map<String, String> headers = const {},
    Map<String, String>? form,
    FormData? formData,
    String? body,
  }) async {
    final result = await _requestRaw(
      target,
      method: method,
      cookie: cookie,
      headers: headers,
      form: form,
      formData: formData,
      body: body,
    );
    return result.json;
  }

  static Future<({String raw, Map<String, dynamic> json})> _requestRaw(
    String target, {
    String method = 'GET',
    String? cookie,
    Map<String, String> headers = const {},
    Map<String, String>? form,
    FormData? formData,
    String? body,
  }) async {
    final response = await _send(
      target,
      method: method,
      headers: headers,
      form: form,
      formData: formData,
      body: body,
    );
    final text = response.data?.toString() ?? '';
    final status = response.statusCode ?? 0;
    if (status < 200 || status >= 300) {
      throw ApiHttpException(status, text);
    }
    if (text.trim().isEmpty) throw ApiException('空响应');
    try {
      final decoded = text.length > _isolateDecodeThreshold
          ? await Isolate.run(() => _decodeJsonObject(text))
          : _decodeJsonObject(text);
      if (decoded != null) return (raw: text, json: decoded);
      throw ApiException('响应不是 JSON');
    } on FormatException {
      throw ApiException('响应不是 JSON');
    }
  }

  static Future<Response<dynamic>> _send(
    String target, {
    String method = 'GET',
    Map<String, String> headers = const {},
    Map<String, String>? form,
    FormData? formData,
    String? body,
    bool noRedirect = false,
    ResponseType? responseType,
  }) {
    final client = noRedirect ? _noRedirect : _dio;
    return client.request<dynamic>(
      target,
      data: formData ?? body ?? form,
      options: Options(
        method: method,
        headers: headers,
        responseType: responseType,
      ),
    );
  }
}
