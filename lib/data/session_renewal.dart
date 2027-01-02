/// 网页登录态的无感续期。
///
/// 微博网页登录有两层凭证：短期 `SUB`（m.weibo.cn 每个请求认它）和长期 `ALC`
/// （配合 `ALF`，记录会话的硬过期时间）。访问首页不会延长它们；到期前必须用
/// `ALC` 走一次访客恢复流程（visitor → genvisitor2 → sso/v2/login?source=visitor_restore）
/// 换发新的多域 Cookie。`ALC` 单次有效，成功后必须整体落盘。
///
/// 流程与 weibo-exp 的 `RenewSession` 同源（Go 实现，2026-11 起在真实账号上验证）。
library;

import 'dart:convert';

import 'api.dart';
import 'cookie_vault.dart';

typedef RenewalRequest = Future<ApiRawResponse> Function(
  String method,
  String url, {
  Map<String, String>? form,
  String? cookie,
  String? referer,
  String? origin,
  bool ajax,
});

abstract final class SessionRenewal {
  static const passportBase = 'https://passport.weibo.com';
  static const returnUrl = 'https://m.weibo.cn/';
  static const _visitorReturnUrl = 'https://weibo.com/';

  /// 多域 Cookie 表里是否还有长期凭证 `ALC`。
  static bool hasAlc(Map<String, String> cookies) {
    for (final host in const [
      'passport.weibo.com',
      'login.sina.com.cn',
      'weibo.com',
    ]) {
      final value = CookieVault.cookieValue(cookies, host, 'ALC');
      if (value != null && value.isNotEmpty) return true;
    }
    return false;
  }

  /// 成功返回换发后的完整 Cookie 表；失败返回 null（调用方不得据此登出）。
  static Future<Map<String, String>?> renew({
    required Map<String, String> cookies,
    required String expectedUid,
    required RenewalRequest request,
    String passport = passportBase,
    String returnTo = returnUrl,
  }) async {
    if (!hasAlc(cookies)) return null;
    // 访客页要求浏览器处于未登录状态：先去掉 weibo.com / weibo.cn 的 SUB/SUBP，
    // 但保留 ALC（以及 sina.com.cn 上的 SUB/SUBP）。
    var jar = _withoutLoginCookies(cookies);
    String cookieFor(String url) =>
        CookieVault.header(jar, Uri.parse(url).host);

    // 1. 访客页：拿到 request_id / ver。
    final visitorUrl = Uri.parse('$passport/visitor/visitor')
        .replace(
          queryParameters: {
            'entry': 'miniblog',
            'a': 'enter',
            'url': _visitorReturnUrl,
            'domain': 'weibo.com',
            'ua': Api.desktopUa,
            '_rand': (DateTime.now().millisecondsSinceEpoch / 1000)
                .toStringAsFixed(3),
            'sudaref': '',
          },
        )
        .toString();
    final page = await request(
      'GET',
      visitorUrl,
      cookie: cookieFor(visitorUrl),
      referer: 'https://weibo.com/',
    );
    jar = CookieVault.absorb(jar, Uri.parse(visitorUrl), page.setCookies);
    if (page.statusCode < 200 || page.statusCode >= 300) return null;
    final requestId =
        RegExp(r'request_id\s*=\s*"([0-9A-Za-z]+)"')
            .firstMatch(page.body)
            ?.group(1) ??
        '';
    final ver =
        RegExp(r'cb=visitor_gray_callback&ver=(\d+)')
            .firstMatch(page.body)
            ?.group(1) ??
        '20250916';
    if (requestId.isEmpty) return null;

    // 2. genvisitor2 → alt（恢复票据）。这一步会消费 ALC。
    final genUrl = '$passport/visitor/genvisitor2';
    final gen = await request(
      'POST',
      genUrl,
      cookie: cookieFor(genUrl),
      referer: visitorUrl,
      origin: passport,
      form: {
        'cb': 'visitor_gray_callback',
        'ver': ver,
        'request_id': requestId,
        'tid': '',
        'from': 'weibo',
        'webdriver': 'false',
        'rid': DateTime.now().millisecondsSinceEpoch.toString(),
        'return_url': _visitorReturnUrl,
      },
    );
    jar = CookieVault.absorb(jar, Uri.parse(genUrl), gen.setCookies);
    final alt = _parseAlt(gen.body);
    if (alt == null) return null;

    // 3. sso/v2/login：手动跟随跨域跳转，逐跳收集新 Cookie。
    var url = Uri.parse('$passport/sso/v2/login')
        .replace(
          queryParameters: {
            'entry': 'sso',
            'source': 'visitor_restore',
            'type': '3',
            'alt': alt,
            'url': returnTo,
          },
        )
        .toString();
    var referer = visitorUrl;
    var landed = false;
    for (var hop = 0; hop < 12; hop++) {
      final response = await request(
        'GET',
        url,
        cookie: cookieFor(url),
        referer: referer,
      );
      jar = CookieVault.absorb(jar, Uri.parse(url), response.setCookies);
      if (response.statusCode >= 300 && response.statusCode < 400) {
        final location = response.header('location');
        if (location == null || location.isEmpty) return null;
        final Uri next;
        try {
          next = Uri.parse(url).resolve(location);
        } on Object {
          return null;
        }
        if (!_allowed(next)) return null;
        referer = url;
        url = next.toString();
        continue;
      }
      if (response.statusCode >= 200 && response.statusCode < 300) {
        final scriptNext = _scriptRedirect(response.body);
        if (scriptNext != null && scriptNext.isNotEmpty) {
          final Uri next;
          try {
            next = Uri.parse(url).resolve(scriptNext);
          } on Object {
            return null;
          }
          if (!_allowed(next)) return null;
          referer = url;
          url = next.toString();
          continue;
        }
        landed = true;
        break;
      }
      return null;
    }
    if (!landed) return null;

    // 4. 校验：必须还是同一个账号。
    const configUrl = 'https://m.weibo.cn/api/config';
    final config = await request(
      'GET',
      configUrl,
      cookie: cookieFor(configUrl),
      referer: 'https://m.weibo.cn/',
      ajax: true,
    );
    jar = CookieVault.absorb(jar, Uri.parse(configUrl), config.setCookies);
    if (config.statusCode < 200 || config.statusCode >= 300) return null;
    try {
      final decoded = jsonDecode(config.body);
      if (decoded is! Map) return null;
      final data = decoded['data'];
      if (data is! Map) return null;
      final loggedIn = data['login'] == true || data['login'] == 1;
      final uid = data['uid']?.toString() ?? '';
      if (!loggedIn || uid != expectedUid) return null;
    } on Object {
      return null;
    }
    if ((CookieVault.cookieValue(jar, 'm.weibo.cn', 'SUB') ?? '').isEmpty) {
      return null;
    }
    return jar;
  }

  static Map<String, String> _withoutLoginCookies(Map<String, String> cookies) {
    final out = <String, String>{};
    for (final entry in cookies.entries) {
      final domain = entry.key.toLowerCase();
      final drop =
          _domainWithin(domain, 'weibo.com') ||
          _domainWithin(domain, 'weibo.cn');
      final kept = <String>[];
      for (final line in entry.value.split('\n')) {
        final trimmed = line.trim();
        if (trimmed.isEmpty) continue;
        final name = trimmed.split('=').first.trim();
        if (drop && (name == 'SUB' || name == 'SUBP')) continue;
        kept.add(trimmed);
      }
      if (kept.isNotEmpty) out[entry.key] = kept.join('\n');
    }
    return out;
  }

  static final _leadingDots = RegExp(r'^\.+');
  static final _jsRedirectPattern = RegExp(
    r'''(?:location\.(?:replace|assign)\(|location\.href\s*=\s*)["']([^"']+)["']''',
  );
  static final _metaRedirectPattern = RegExp(
    r'''http-equiv=["']?refresh["']?[^>]*content=["'][^"']*url=([^"'>]+)''',
    caseSensitive: false,
  );

  static bool _domainWithin(String domain, String parent) {
    final bare = domain.replaceFirst(_leadingDots, '');
    return bare == parent || bare.endsWith('.$parent');
  }

  static bool _allowed(Uri uri) {
    if (uri.scheme != 'https') return false;
    final host = uri.host.toLowerCase();
    return _domainWithin(host, 'weibo.com') ||
        _domainWithin(host, 'weibo.cn') ||
        _domainWithin(host, 'sina.com.cn');
  }

  /// 有些跳转页返回 200 + JS / meta refresh，而不是 3xx。
  static String? _scriptRedirect(String body) {
    final js = _jsRedirectPattern.firstMatch(body);
    if (js != null) return js.group(1);
    final meta = _metaRedirectPattern.firstMatch(body);
    return meta?.group(1)?.trim();
  }

  static String? _parseAlt(String raw) {
    var text = raw.trim();
    final start = text.indexOf('(');
    final end = text.lastIndexOf(')');
    if (start >= 0 && end > start) {
      text = text.substring(start + 1, end);
    }
    try {
      final decoded = jsonDecode(text);
      if (decoded is! Map) return null;
      final code = decoded['retcode'];
      final codeValue = code is num ? code.toInt() : int.tryParse('$code');
      if (codeValue != 20000000) return null;
      final data = decoded['data'];
      if (data is! Map) return null;
      final alt = data['alt']?.toString() ?? '';
      return alt.isEmpty ? null : alt;
    } on Object {
      return null;
    }
  }
}
