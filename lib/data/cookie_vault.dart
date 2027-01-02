/// 登录态存放方式：一张「域名 → 该域名下的 cookie」表，域名下的多条用换行分隔。
///
/// 同一个账号在 `m.weibo.cn` 和 `weibo.com` 上各有一份 cookie，网页端还会持续用
/// `Set-Cookie` 往回调，所以不能只存一个 `Cookie` 头字符串。
library;

import 'dart:io';

import 'package:flutter/services.dart';

import '../platform_support.dart';

const weiboCnDomain = '.weibo.cn';
const weiboComDomain = '.weibo.com';
const passportCnDomain = 'passport.weibo.cn';

String _stripLeadingDots(String domain) {
  var start = 0;
  while (start < domain.length && domain.codeUnitAt(start) == 0x2E) {
    start++;
  }
  return start == 0 ? domain : domain.substring(start);
}

abstract final class CookieVault {
  static const MethodChannel _channel = MethodChannel('hobo/cookies');

  static bool isWeibo(String host) {
    final lower = _stripLeadingDots(host.trim().toLowerCase());
    if (lower.isEmpty) return false;
    return lower == 'weibo.cn' ||
        lower.endsWith('.weibo.cn') ||
        lower == 'weibo.com' ||
        lower.endsWith('.weibo.com') ||
        lower == 'sina.cn' ||
        lower.endsWith('.sina.cn') ||
        lower == 'sina.com.cn' ||
        lower.endsWith('.sina.com.cn');
  }

  /// 把 `Cookie` 头拆成「一行一条」。
  static List<String> parseHeader(String header) => header
      .split(';')
      .map((line) => line.replaceAll('\r', '').replaceAll('\n', '').trim())
      .where((line) => line.contains('='))
      .toList();

  static String joinHeader(Iterable<String> lines) => lines.join('; ');

  /// 只有一个域名的表：网页登录刚拿到的那一串先挂在 `.weibo.cn` 上。
  static Map<String, String> seed(
    String header, [
    String domain = weiboCnDomain,
  ]) {
    final lines = parseHeader(header);
    if (lines.isEmpty) return const {};
    return {domain.toLowerCase(): lines.join('\n')};
  }

  static bool _isExpiredAttr(String attr) {
    final lower = attr.toLowerCase();
    if (lower.startsWith('max-age=')) {
      final seconds = int.tryParse(attr.substring('max-age='.length).trim());
      return (seconds ?? 1) <= 0;
    }
    if (lower.startsWith('expires=')) {
      final dateStr = attr.substring('expires='.length).trim();
      if (dateStr.contains('1970')) return true;
      try {
        final parsed = HttpDate.parse(dateStr);
        return !parsed.isAfter(DateTime.now().toUtc());
      } on Object {
        return false;
      }
    }
    return false;
  }

  /// 把一次响应里的 `Set-Cookie` 合进表：同名覆盖，空值或 `Max-Age<=0`/已过期 `Expires` 视为删除。
  static Map<String, String> absorb(
    Map<String, String> cookies,
    Uri? url,
    List<String> setCookies,
  ) {
    if (setCookies.isEmpty) return cookies;
    final out = Map<String, String>.from(cookies);
    final requestHost = url?.host.trim().toLowerCase() ?? '';
    for (final raw in setCookies) {
      final parts = raw.split(';');
      final pair = parts.first.trim();
      final index = pair.indexOf('=');
      if (index <= 0) continue;
      final name = pair
          .substring(0, index)
          .replaceAll('\r', '')
          .replaceAll('\n', '')
          .trim();
      final value = pair
          .substring(index + 1)
          .replaceAll('\r', '')
          .replaceAll('\n', '')
          .trim();
      if (name.isEmpty) continue;
      String? domain;
      for (final part in parts.skip(1)) {
        final attr = part.trim();
        if (attr.toLowerCase().startsWith('domain=')) {
          final rawDomain = attr.substring('domain='.length).trim().toLowerCase();
          final bare = _stripLeadingDots(rawDomain);
          domain = bare.isEmpty ? null : '.$bare';
          break;
        }
      }
      // 若指定了 Domain 且请求 host 已知，仅允许同域或微博家族内（weibo.cn/weibo.com/sina）互通，阻止第三方跨站注入。
      if (domain != null &&
          requestHost.isNotEmpty &&
          !matches(domain, requestHost) &&
          !(isWeibo(requestHost) && isWeibo(domain))) {
        continue;
      }
      domain ??= requestHost.isNotEmpty ? '.$requestHost' : null;
      if (domain == null) continue;
      final expired =
          value.isEmpty ||
          parts.skip(1).any((part) => _isExpiredAttr(part.trim()));
      final lines = (out[domain] ?? '')
          .split('\n')
          .where((line) => line.trim().isNotEmpty)
          .toList();
      final lowerName = name.toLowerCase();
      lines.removeWhere(
        (line) => line.split('=').first.trim().toLowerCase() == lowerName,
      );
      if (!expired) lines.add('$name=$value');
      if (lines.isEmpty) {
        out.remove(domain);
      } else {
        out[domain] = lines.join('\n');
      }
    }
    return out;
  }

  /// 把 WebView 新读出的多域 Cookie 安全并入现有表：同名键覆盖为最新值，
  /// 但绝不删除 [base] 中原有域或 [incoming] 未返回的长期凭证（如 `ALC`）。
  static Map<String, String> merge(
    Map<String, String> base,
    Map<String, String> incoming,
  ) {
    if (incoming.isEmpty) return Map<String, String>.from(base);
    final out = Map<String, String>.from(base);
    for (final entry in incoming.entries) {
      final domain = entry.key.trim();
      if (domain.isEmpty) continue;
      final incomingLines = entry.value
          .split('\n')
          .map((line) => line.trim())
          .where((line) => line.contains('='))
          .toList();
      if (incomingLines.isEmpty) continue;
      final lines = (out[domain] ?? '')
          .split('\n')
          .map((line) => line.trim())
          .where((line) => line.contains('='))
          .toList();
      for (final pair in incomingLines) {
        final index = pair.indexOf('=');
        if (index <= 0) continue;
        final name = pair.substring(0, index).trim();
        final value = pair.substring(index + 1).trim();
        if (name.isEmpty || value.isEmpty) continue;
        lines.removeWhere(
          (line) =>
              line.split('=').first.trim().toLowerCase() == name.toLowerCase(),
        );
        lines.add('$name=$value');
      }
      if (lines.isNotEmpty) {
        out[domain] = lines.join('\n');
      }
    }
    return out;
  }

  /// 拼请求头：域名按「越具体越靠后」排，后出现的同名项覆盖前面的。
  static String header(Map<String, String> cookies, String host) {
    if (cookies.isEmpty) return '';
    final matched = cookies.keys.where((d) => matches(d, host)).toList()
      ..sort((a, b) => a.length.compareTo(b.length));
    final merged = <String, String>{};
    for (final domain in matched) {
      for (final line in (cookies[domain] ?? '').split('\n')) {
        final index = line.indexOf('=');
        if (index <= 0) continue;
        merged[line.substring(0, index).trim()] = line
            .substring(index + 1)
            .trim();
      }
    }
    return joinHeader(merged.entries.map((e) => '${e.key}=${e.value}'));
  }

  static String _authHeaderWithFallback(
    Map<String, String> cookies,
    String host,
    Set<String> fallbackKeys,
  ) {
    if (cookies.isEmpty) return '';
    final merged = <String, String>{};
    void absorbDomain(String domain, [Set<String>? onlyIfMissing]) {
      for (final line in (cookies[domain] ?? '').split('\n')) {
        final index = line.indexOf('=');
        if (index <= 0) continue;
        final key = line.substring(0, index).trim();
        final value = line.substring(index + 1).trim();
        if (onlyIfMissing != null &&
            (!onlyIfMissing.contains(key) || (merged[key] ?? '').isNotEmpty)) {
          continue;
        }
        merged[key] = value;
      }
    }

    final matched = cookies.keys.where((d) => matches(d, host)).toList()
      ..sort((a, b) => a.length.compareTo(b.length));
    for (final domain in matched) {
      absorbDomain(domain);
    }
    final needsFallback = fallbackKeys.any((k) => (merged[k] ?? '').isEmpty);
    if (needsFallback) {
      final others =
          cookies.keys.where((d) => isWeibo(d) && !matches(d, host)).toList()
            ..sort((a, b) => b.length.compareTo(a.length));
      for (final domain in others) {
        absorbDomain(domain, fallbackKeys);
      }
    }
    return joinHeader(merged.entries.map((e) => '${e.key}=${e.value}'));
  }

  /// 认证用请求头：按 host 拼，缺 `SUB` / `SUBP` 时仅补这两项，不覆写目标域其它 cookie。
  static String authHeader(Map<String, String> cookies, String host) =>
      _authHeaderWithFallback(cookies, host, const {'SUB', 'SUBP'});

  /// 桌面端请求头：保留目标域自身的 cookie，仅在缺 `SUB` / `SUBP` / `ALF` 时补。
  static String desktopAuthHeader(Map<String, String> cookies, String host) =>
      _authHeaderWithFallback(cookies, host, const {'SUB', 'SUBP', 'ALF'});

  /// 读取指定 host 下某个 cookie 的当前值。
  static String? cookieValue(
    Map<String, String> cookies,
    String host,
    String name,
  ) {
    if (cookies.isEmpty) return null;
    String? found;
    final lowerName = name.toLowerCase();
    final matched = cookies.keys.where((d) => matches(d, host)).toList()
      ..sort((a, b) => a.length.compareTo(b.length));
    for (final domain in matched) {
      for (final line in (cookies[domain] ?? '').split('\n')) {
        final index = line.indexOf('=');
        if (index <= 0) continue;
        if (line.substring(0, index).trim().toLowerCase() == lowerName) {
          final value = line.substring(index + 1).trim();
          found = value.isEmpty ? null : value;
        }
      }
    }
    return found;
  }

  /// RFC 6265 域名匹配：精确匹配或带点边界子域匹配，拒绝空域与后缀伪造（如 `evilweibo.cn`）。
  static bool matches(String domain, String host) {
    final bare = _stripLeadingDots(domain.trim().toLowerCase());
    final h = host.trim().toLowerCase();
    if (bare.isEmpty || h.isEmpty) return false;
    return h == bare || h.endsWith('.$bare');
  }

  /// 整表灌进 WebView：先清空再逐条设置（切号 / 登录 / 恢复账号态用）。
  static Future<void> inject(Map<String, String> cookies) async {
    if (!hoboHasMobileNativeChannels) return;
    try {
      await _channel.invokeMethod<void>('inject', {'cookies': cookies});
    } on PlatformException {
      // 没有原生实现（桌面调试 / 非移动端）时静默跳过。
    }
  }

  /// 不动现有 cookie，只把表里的补进去：打开普通站内网页时用，避免抹掉网页自身的 SSO 态。
  static Future<void> plant(Map<String, String> cookies) async {
    if (!hoboHasMobileNativeChannels || cookies.isEmpty) return;
    try {
      await _channel.invokeMethod<void>('plant', {'cookies': cookies});
    } on PlatformException {
      // 没有原生实现（桌面调试）时静默跳过。
    }
  }

  /// 按域名把 WebView 现有 cookie 读成表。网页登录完成时落一次。
  static Future<Map<String, String>> readDomains() async {
    if (!hoboHasMobileNativeChannels) return const {};
    try {
      final result = await _channel.invokeMapMethod<String, String>('read');
      if (result == null) return const {};
      return {
        for (final entry in result.entries)
          if (entry.value.isNotEmpty) entry.key: entry.value,
      };
    } on PlatformException {
      return const {};
    }
  }

  static Future<void> clearWebViewCookies() async {
    if (!hoboHasMobileNativeChannels) return;
    try {
      await _channel.invokeMethod<void>('clear');
    } on PlatformException {
      // 同上。
    }
  }
}
