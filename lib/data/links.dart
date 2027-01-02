/// 微博的各种链接：站内相对路径、`sinaweibo://` 私有 scheme、`sinaurl` 包装、
/// 短链、图片直链、视频页、超话页。点正文里的链接时统一在这里判断该进哪个页面。
library;

import 'super_topic_id.dart';

const _weiboMobile = 'https://m.weibo.cn';

final _digitsOnly = RegExp(r'^\d+$');
final _edgeSlashes = RegExp(r'^/+|/+$');
final _rawSchemePrefix = RegExp(r'^([a-zA-Z][a-zA-Z0-9+.\-]*):');

String? _queryOf(String link) {
  final q = link.indexOf('?');
  if (q < 0) return '';
  final rest = link.substring(q + 1);
  final hash = rest.indexOf('#');
  return hash < 0 ? rest : rest.substring(0, hash);
}

String? _param(String query, String name) {
  final lowerName = name.toLowerCase();
  for (final part in query.split('&')) {
    final index = part.indexOf('=');
    final key = index < 0 ? part : part.substring(0, index);
    if (key.toLowerCase() == lowerName) {
      final value = index < 0 ? '' : part.substring(index + 1);
      if (value.isNotEmpty) return value;
    }
  }
  return null;
}

String _decode(String value) {
  try {
    return Uri.decodeComponent(value);
  } on Object {
    return value;
  }
}

/// `sinaweibo://` / `intent://` 是微博的私有 scheme：超话、视频、单条微博都靠它。
/// 这里翻成网页地址，认不出来返回 null。
String? _weiboPrivateLink(String raw) {
  final lower = raw.toLowerCase();
  if (lower.startsWith('intent://')) {
    var body = raw.substring('intent://'.length);
    final intentAt = body.indexOf('#Intent');
    if (intentAt >= 0) body = body.substring(0, intentAt);
    final path = body.split('?').first.toLowerCase();
    final query = _queryOf(body) ?? '';
    if (path.contains('video') || query.toLowerCase().contains('fid=')) {
      final fid = _param(query, 'fid');
      if (fid != null) return 'https://video.weibo.com/show?fid=$fid';
      return query.isEmpty ? null : '$_weiboMobile/s/video/index?$query';
    }
    if (path.contains('pageinfo')) {
      return query.isEmpty ? null : '$_weiboMobile/p/index?$query';
    }
    return null;
  }
  if (!lower.startsWith('sinaweibo://')) return null;
  final body = raw.substring('sinaweibo://'.length);
  final path = body.split('?').first.toLowerCase();
  final query = _queryOf(body) ?? '';
  if (path.startsWith('pageinfo') ||
      query.toLowerCase().contains('containerid=100808')) {
    return query.isEmpty ? null : '$_weiboMobile/p/index?$query';
  }
  if (path.startsWith('video')) {
    final fid = _param(query, 'fid');
    if (fid != null) return 'https://video.weibo.com/show?fid=$fid';
    return query.isEmpty ? null : '$_weiboMobile/s/video/index?$query';
  }
  if (path.startsWith('detail') || path.startsWith('status')) {
    final id = _param(query, 'mblogid') ?? _param(query, 'id');
    final mid = normalizeWeiboStatusId(id);
    if (mid != null) {
      return '$_weiboMobile/detail/$mid';
    }
    return null;
  }
  if (path.startsWith('userinfo')) {
    final uid = _param(query, 'uid');
    if (uid != null && _digitsOnly.hasMatch(uid)) {
      return '$_weiboMobile/u/$uid';
    }
    final nick = _param(query, 'nick');
    if (nick != null && nick.isNotEmpty) {
      return '$_weiboMobile/n/$nick';
    }
    return null;
  }
  return null;
}

/// 正文里的链接先翻成绝对地址：站内相对路径交给 WebView 会解析到 `file:///` 而失败。
String? resolveWeiboLink(String raw) {
  final url = raw.trim();
  if (url.isEmpty) return null;
  final private = _weiboPrivateLink(url);
  if (private != null) return private;
  final lower = url.toLowerCase();
  if (lower.startsWith('http://') || lower.startsWith('https://')) return url;
  if (url.startsWith('//')) return 'https:$url';
  if (url.startsWith('/')) return '$_weiboMobile$url';
  // 拒绝带非 http(s) scheme 的链接（如 javascript:, data:, file:, mailto:）。
  if (_rawSchemePrefix.hasMatch(url)) return null;
  return '$_weiboMobile/$url';
}

/// 微博把「评论配图」这类链接包成 `https://weibo.cn/sinaurl?u=<真实地址>`。
String? unwrapSinaUrl(String? raw) {
  if (raw == null) return null;
  var url = raw.trim();
  var changed = false;
  for (var i = 0; i < 3; i++) {
    final lower = url.toLowerCase();
    final at = lower.indexOf('/sinaurl?');
    if (at < 0 && !lower.startsWith('sinaurl?')) break;
    final queryStart = at >= 0 ? at + '/sinaurl?'.length : 'sinaurl?'.length;
    var query = url.substring(queryStart);
    final hash = query.indexOf('#');
    if (hash >= 0) query = query.substring(0, hash);
    String? target;
    for (final part in query.split('&')) {
      final index = part.indexOf('=');
      final key = (index < 0 ? part : part.substring(0, index)).toLowerCase();
      if (key == 'u' || key == 'toasturl') {
        target = index < 0 ? '' : part.substring(index + 1);
        break;
      }
    }
    if (target == null || target.isEmpty) break;
    final decoded = _decode(target).trim();
    if (decoded.isEmpty || decoded == url) break;
    url = decoded;
    changed = true;
  }
  return changed ? url : null;
}

/// `m.weibo.cn/n/<昵称>`、`/n/<昵称>` → 昵称（已解码）。
String? weiboMentionName(String raw) {
  var path = raw.trim();
  final q = path.indexOf('?');
  if (q >= 0) path = path.substring(0, q);
  final hash = path.indexOf('#');
  if (hash >= 0) path = path.substring(0, hash);
  final at = path.indexOf('/n/');
  if (at < 0) return null;
  final name = path.substring(at + 3).replaceAll(_edgeSlashes, '');
  if (name.isEmpty || name.contains('/')) return null;
  return _decode(name);
}

/// `/u/<uid>`、`/profile/<uid>`、`m.weibo.cn/u/<uid>` → uid。
String? weiboUserId(String raw) {
  final path = raw.trim().split('?').first.split('#').first;
  for (final prefix in const ['/u/', '/profile/']) {
    final at = path.indexOf(prefix);
    if (at < 0) continue;
    final rest = path.substring(at + prefix.length);
    final id = rest.split('/').first;
    if (id.isNotEmpty && _digitsOnly.hasMatch(id)) return id;
  }
  return null;
}

/// 图片直链（sinaimg 的 large/orj360/bmiddle 等），点了应该开图而不是开网页。
bool isImageLink(String raw) {
  final path = raw.trim().split('?').first.split('#').first.toLowerCase();
  if (!path.startsWith('http://') && !path.startsWith('https://')) return false;
  return const ['.jpg', '.jpeg', '.png', '.gif', '.webp'].any(path.endsWith);
}

const _externalVideoHosts = <String>[
  'iqiyi.com',
  'v.qq.com',
  'bilibili.com',
  'b23.tv',
  'youku.com',
  'mgtv.com',
  'ixigua.com',
  'miaopai.com',
  'pearvideo.com',
  'acfun.cn',
  'le.com',
  'tv.sohu.com',
];

/// 视频直链、微博视频页或主流第三方视频官链。
bool isVideoLink(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return false;
  final lower = trimmed.toLowerCase();
  if (lower.startsWith('sinaweibo://video') ||
      lower.startsWith('intent://gotovideo')) {
    return true;
  }
  final path = lower.split('?').first.split('#').first;
  if (const ['.mp4', '.m4v', '.mov', '.webm', '.m3u8'].any(path.endsWith)) {
    return true;
  }
  final uri = Uri.tryParse(trimmed);
  final host = uri?.host.toLowerCase() ?? '';
  if (host.isEmpty) return false;
  final uriPath = uri?.path.toLowerCase() ?? '';
  if (host == 'video.weibo.com' || host == 'h5.video.weibo.com') return true;
  if ((host == 'weibo.com' || host == 'www.weibo.com') &&
      uriPath.startsWith('/tv/')) {
    return true;
  }
  if (host == 'm.weibo.cn' &&
      (uriPath.startsWith('/s/video/') || uriPath.startsWith('/z/video/'))) {
    return true;
  }
  return _externalVideoHosts.any(
    (domain) => host == domain || host.endsWith('.$domain'),
  );
}

const _base62Alphabet =
    '0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ';

/// 把微博 base62 短码（如 `RyGQMfunM`）还原为 16 位数字 `mid`（如 `5382678723691714`）。
///
/// 微博按从右到左每 4 个字符一组解码为 7 位十进制数（最左一段不补前导零）；
/// 字符非法或长度不符合（非 8~10 位）时返回 null。
String? weiboBidToMid(String raw) {
  final bid = raw.trim();
  if (bid.length < 8 || bid.length > 10) return null;
  for (var i = 0; i < bid.length; i++) {
    if (!_base62Alphabet.contains(bid[i])) return null;
  }
  final chunks = <String>[];
  var end = bid.length;
  while (end > 0) {
    final start = end > 4 ? end - 4 : 0;
    final slice = bid.substring(start, end);
    var value = 0;
    for (var i = 0; i < slice.length; i++) {
      value = value * 62 + _base62Alphabet.indexOf(slice[i]);
    }
    final part = value.toString();
    chunks.add(start > 0 ? part.padLeft(7, '0') : part);
    end = start;
  }
  final mid = chunks.reversed.join();
  return mid.length >= 10 ? mid : null;
}

/// 将纯数字 id 或 base62 `mblogid` 归一化为数字微博 id；无法识别返回 null。
String? normalizeWeiboStatusId(String? raw, {bool allowShortNumeric = true}) {
  final value = (raw ?? '').trim();
  if (value.isEmpty) return null;
  if (RegExp(r'^\d+$').hasMatch(value)) {
    if (!allowShortNumeric && value.length < 10) return null;
    return value;
  }
  return weiboBidToMid(value);
}

const _weiboHosts = <String>{
  'weibo.com',
  'www.weibo.com',
  'm.weibo.cn',
  'weibo.cn',
  'd.weibo.com',
  's.weibo.com',
  'share.api.weibo.cn',
  'm.weibo.com',
  'www.weibo.cn',
};

const _nonStatusUserSubpaths = <String>{
  'profile',
  'info',
  'fans',
  'follow',
  'following',
  'followers',
  'friends',
  'favorites',
  'bookmarks',
  'super_index',
  'album',
  'albums',
  'photos',
  'video',
  'videos',
  'articles',
  'comments',
  'reposts',
  'attitudes',
  'messages',
  'settings',
  'home',
};

bool _isWeiboHost(String host) {
  final lower = host.toLowerCase();
  return _weiboHosts.contains(lower) ||
      lower.endsWith('.weibo.com') ||
      lower.endsWith('.weibo.cn');
}

/// 单条微博链接里的数字 id（自动把桌面端/移动端 base62 `mblogid` 转为数字 `mid`）：
/// 支持 `m.weibo.cn/detail|status/<id|bid>`、`weibo.com/<uid>/<bid|id>`、
/// `weibo.cn/comment/<bid|id>`、`share.api.weibo.cn/share/<uid>,<mid>.html`、
/// `statuses/show?id=<bid|id>` 及 `sinaurl` / `sinaweibo://` 包装链接。
String? weiboStatusId(String raw) {
  var input = raw.trim();
  if (input.isEmpty) return null;
  input = unwrapSinaUrl(input) ?? input;
  final private = _weiboPrivateLink(input);
  if (private != null) input = private;

  final query = _queryOf(input) ?? '';
  final uri = Uri.tryParse(input.startsWith('//') ? 'https:$input' : input);
  final host = uri?.host.toLowerCase() ?? '';
  final isRelative = !input.contains('://') && !input.startsWith('//');
  if (!isRelative && host.isNotEmpty && !_isWeiboHost(host)) {
    return null;
  }

  var path = input.split('?').first.split('#').first;
  final scheme = path.indexOf('://');
  if (scheme >= 0) path = path.substring(scheme + 3);
  if (path.startsWith('//')) path = path.substring(2);
  final segments = path.split('/').where((s) => s.isNotEmpty).toList();
  if (segments.isNotEmpty &&
      (segments.first.contains('.') || segments.first.contains(':'))) {
    segments.removeAt(0);
  }

  // 1. `/statuses/show?id=<id|bid>`、`/ajax/statuses/show?id=<id|bid>` 或 `?weibo_id=<mid>`
  if (query.isNotEmpty) {
    final lowerPath = segments.join('/').toLowerCase();
    if (lowerPath == 'statuses/show' || lowerPath == 'ajax/statuses/show') {
      final id = normalizeWeiboStatusId(_param(query, 'id'));
      if (id != null) return id;
    }
    final weiboId = normalizeWeiboStatusId(
      _param(query, 'weibo_id') ?? _param(query, 'mblogid'),
    );
    if (weiboId != null) return weiboId;
  }

  if (segments.length < 2) return null;
  final head = segments[0].toLowerCase();
  final second = segments[1];

  // 2. `/status/<id|bid>`、`/detail/<id|bid>`、`/comment/<id|bid>`
  if (head == 'status' || head == 'detail' || head == 'comment') {
    return normalizeWeiboStatusId(second);
  }

  // 3. `share.api.weibo.cn/share/<uid>,<mid>.html`
  if (head == 'share') {
    final clean = second.replaceFirst(RegExp(r'\.html?$', caseSensitive: false), '');
    final parts = clean.split(',');
    final candidate = parts.length >= 2 ? parts[1] : parts.first;
    final id = normalizeWeiboStatusId(candidate, allowShortNumeric: false);
    if (id != null) return id;
  }

  // 4. `weibo.com/<uid>/<bid|mid>`（桌面端最常见的微博直链）
  if (RegExp(r'^\d{5,}$').hasMatch(head) &&
      !_nonStatusUserSubpaths.contains(second.toLowerCase())) {
    if (RegExp(r'^\d{10,}$').hasMatch(second)) return second;
    // base62 短码至少包含一个大写字母或数字，排除普通全小写英文路径词。
    if (RegExp(r'[A-Z0-9]').hasMatch(second)) {
      return weiboBidToMid(second);
    }
  }

  return null;
}

/// 普通 `#话题#` 搜索链接 → 话题文本，超话（100808）返回 null。
String? weiboTopicQuery(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return null;
  if (superTopicId(trimmed) != null) return null;

  String? wrapHash(String value) {
    final cleaned = value.trim();
    if (cleaned.isEmpty || cleaned == '#') return null;
    if (cleaned.startsWith('#') && cleaned.endsWith('#') && cleaned.length > 2) {
      return cleaned;
    }
    return '#$cleaned#';
  }

  final withoutQuery = trimmed.split('?').first;
  final path = withoutQuery.split('#').first;
  final lowerPath = path.toLowerCase();

  final parsedUri = Uri.tryParse(trimmed);
  final parsedHost = parsedUri?.host.toLowerCase() ?? '';
  final isWeiboHost =
      parsedHost == 'weibo.cn' ||
      parsedHost.endsWith('.weibo.cn') ||
      parsedHost == 'weibo.com' ||
      parsedHost.endsWith('.weibo.com');

  final kIndex = lowerPath.indexOf('/k/');
  if (kIndex >= 0 && (lowerPath.startsWith('/k/') || isWeiboHost)) {
    final rawName = _decode(path.substring(kIndex + 3)).trim();
    if (rawName.isNotEmpty && !rawName.contains('/')) return wrapHash(rawName);
  }

  const sWeiboMarker = 's.weibo.com/weibo/';
  final sWeiboIndex = lowerPath.indexOf(sWeiboMarker);
  if (sWeiboIndex >= 0 && parsedHost == 's.weibo.com') {
    final rawSeg = _decode(
      path.substring(sWeiboIndex + sWeiboMarker.length),
    ).trim();
    if (rawSeg.isNotEmpty && !rawSeg.contains('/')) return wrapHash(rawSeg);
  }

  final questionAt = trimmed.indexOf('?');
  if (questionAt < 0) return null;
  var rawQuery = trimmed.substring(questionAt + 1);
  final hashAt = rawQuery.indexOf('#');
  if (hashAt >= 0) rawQuery = rawQuery.substring(0, hashAt);
  if (rawQuery.isEmpty) return null;

  final cid = _param(rawQuery, 'containerid');
  if (cid != null) {
    final decodedCid = _decode(cid);
    if (decodedCid.startsWith('100103') || decodedCid.startsWith('231522')) {
      final cidQuery = decodedCid.contains('?')
          ? decodedCid.substring(decodedCid.indexOf('?') + 1)
          : decodedCid;
      for (final source in [cidQuery, rawQuery]) {
        for (final name in const ['q', 'extparam']) {
          final value = _param(source, name);
          if (value != null) {
            final decoded = _decode(value).trim();
            if (decoded.isNotEmpty) return decoded;
          }
        }
      }
    }
  }

  final looksLikeSearchHost =
      lowerPath.contains('/search') ||
      lowerPath.contains('s.weibo.com/weibo') ||
      lowerPath.startsWith('sinaweibo://searchall');
  if (looksLikeSearchHost) {
    for (final name in const ['q', 'extparam']) {
      final value = _param(rawQuery, name);
      if (value != null) {
        final decoded = _decode(value).trim();
        if (decoded.isNotEmpty) return decoded;
      }
    }
  }
  return null;
}

/// `http://t.cn/xxxx` 这类短链，点击时先探测目标地址再决定进哪个页面。
bool isWeiboShortLink(String raw) {
  final trimmed = raw.trim().toLowerCase();
  if (trimmed.startsWith('http://t.cn/')) {
    return trimmed.length > 'http://t.cn/'.length;
  }
  if (trimmed.startsWith('https://t.cn/')) {
    return trimmed.length > 'https://t.cn/'.length;
  }
  return false;
}

// ── 内置浏览器的导航分流（与 TiebaFrosted 1.4.2 的「外链协议支持」同一套） ──

/// WebView 自己就能渲染的协议：网页、空白页、`data:`、`blob:` 等。
const Set<String> _webViewNativeSchemes = {
  '',
  'http',
  'https',
  'about',
  'data',
  'blob',
  'javascript',
};

/// 不让网页把用户导去读本地文件的敏感协议。
const Set<String> _blockedLocalSchemes = {'file', 'content', 'chrome'};

/// 提取 URL 的小写 scheme；即使 URL 含非法字符导致 `Uri.tryParse` 失败也做前缀回退，确保安全分流不 fail-open。
String urlSchemeOf(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return '';
  final parsed = Uri.tryParse(trimmed)?.scheme.toLowerCase();
  if (parsed != null && parsed.isNotEmpty) return parsed;
  final match = _rawSchemePrefix.firstMatch(trimmed);
  return match != null ? match[1]!.toLowerCase() : '';
}

/// 禁止交由外部应用或网页任意跳转的本地敏感协议。
bool isBlockedLocalScheme(String url) =>
    _blockedLocalSchemes.contains(urlSchemeOf(url));

/// 第三方 App 自定义协议或系统协议（`bdnetdisk://`、`intent://`、`mailto:`、`tel:` 等）。
///
/// Android WebView 渲染不了这类地址，不拦截会把整页覆盖成
/// `net::ERR_UNKNOWN_URL_SCHEME`；必须拦下来交给系统拉起对应应用。
bool isExternalAppScheme(String url) {
  final scheme = urlSchemeOf(url);
  if (scheme.isEmpty) return false;
  return !_webViewNativeSchemes.contains(scheme) &&
      !_blockedLocalSchemes.contains(scheme);
}

/// 从 `intent://…#Intent;…;S.browser_fallback_url=…;end` 里取 http(s) 回退网页。
String? extractIntentFallbackUrl(String raw) {
  final trimmed = raw.trim();
  if (urlSchemeOf(trimmed) != 'intent') return null;
  final hashIdx = trimmed.indexOf('#Intent;');
  if (hashIdx < 0) return null;
  final fragment = trimmed.substring(hashIdx + '#Intent;'.length);
  for (final part in fragment.split(';')) {
    const key = 'S.browser_fallback_url=';
    if (!part.startsWith(key)) continue;
    final encoded = part.substring(key.length);
    if (encoded.isEmpty) return null;
    try {
      final decoded = Uri.decodeComponent(encoded).trim();
      final scheme = urlSchemeOf(decoded);
      if (scheme == 'http' || scheme == 'https') return decoded;
    } on Object {
      return null;
    }
  }
  return null;
}

/// 内置浏览器收到一次导航请求时的处置（纯函数，便于单测）。
enum WebNavAction {
  /// 让 WebView 自己加载。
  allow,

  /// 本地敏感协议：拦下，不跳转。
  blockSilently,

  /// 外部 App 协议：拦下，交给系统拉起对应应用。
  openExternalScheme,
}

/// 决定一次导航请求该不该留在 WebView 里。
///
/// 主框架与 iframe 一视同仁：网盘这类页面常把唤端协议塞进隐藏 iframe，
/// 放任不管同样会把整页变成错误页。
WebNavAction decideWebNavigation(String url) {
  if (isBlockedLocalScheme(url)) return WebNavAction.blockSilently;
  if (isExternalAppScheme(url)) return WebNavAction.openExternalScheme;
  return WebNavAction.allow;
}
