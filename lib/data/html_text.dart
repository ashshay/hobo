/// 微博正文是 HTML：`<a href>` 是链接，`<img alt="[可爱]">` 是表情，其余标签只影响排版。
/// 这里把它拆成「文本 / 链接 / 表情」三种片段，供纯文本摘要与富文本渲染共用。
library;

import 'dart:collection';

import 'links.dart';
import 'super_topic_id.dart';

sealed class WeiboSegment {
  const WeiboSegment();
}

class WeiboTextSegment extends WeiboSegment {
  const WeiboTextSegment(this.text);

  final String text;
}

class WeiboLinkSegment extends WeiboSegment {
  const WeiboLinkSegment({
    required this.text,
    required this.url,
    this.isSuperTopic = false,
    this.superTopicContainerId,
  });

  final String text;
  final String url;

  /// 是否指向超话容器（`100808` + 32 位十六进制）。
  final bool isSuperTopic;

  /// 已解析好的规范超话容器 ID（非超话时为 null），避免重复拆解 URL。
  final String? superTopicContainerId;
}

class WeiboEmojiSegment extends WeiboSegment {
  const WeiboEmojiSegment({required this.alt, required this.url});

  final String alt;
  final String url;
}

final _token = RegExp(
  r'''<a\b((?:[^>"']|"[^"]*"|'[^']*')*)>([\s\S]*?)</a>|<img\b((?:[^>"']|"[^"]*"|'[^']*')*)>|</?([a-zA-Z][\w-]*)\b(?:[^>"']|"[^"]*"|'[^']*')*>''',
  caseSensitive: false,
);
final _tag = RegExp(r'<[^>]*>');
// 微博真实接口里的 `<a href='/n/昵称'>`、`<img src='...'>` 大量使用单引号，
// 必须同时兼容双引号、单引号与无引号属性，否则转发链里的 @ 全部变成死文本。
final _attr = RegExp(
  r'''([\w-]+)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'=<>`]+))''',
);
final _anyEntity = RegExp(r'&(?:#(\d+)|#[xX]([0-9a-fA-F]+)|([a-zA-Z]+));');
final _doubleEncodedNumeric = RegExp(r'&amp;#(\d+);');
final _trailingLineSpaces = RegExp(r'[ \t]+\n');
final _excessNewlines = RegExp(r'\n{3,}');
final _hashEdge = RegExp(r'^#+|#+$');
final _invisibleChars = RegExp('[\uFFFC\u200B\uFEFF]');

const _parseCacheCapacity = 512;
final LinkedHashMap<String, List<WeiboSegment>> _parseCache =
    LinkedHashMap<String, List<WeiboSegment>>();
final LinkedHashMap<
  String,
  ({
    List<WeiboSegment> segments,
    List<({String containerId, String title, String url})> superTopics,
  })
>
_edgeCache = LinkedHashMap();
final LinkedHashMap<String, String> _stripCache =
    LinkedHashMap<String, String>();

const _namedEntities = <String, String>{
  'amp': '&',
  'lt': '<',
  'gt': '>',
  'quot': '"',
  'apos': "'",
  'nbsp': '\u00A0',
  'hellip': '…',
  'mdash': '—',
  'ndash': '–',
  'ldquo': '“',
  'rdquo': '”',
  'lsquo': '‘',
  'rsquo': '’',
  'middot': '·',
};

/// 微博偶尔把数字实体重复转义（`&amp;#10;`），先一层层剥掉，换行和文字才不会被当成字面量。
String normalizeWeiboHtml(String html) {
  if (!html.contains('&amp;#')) return html;
  var normalized = html;
  for (var i = 0; i < 4; i++) {
    final next = normalized.replaceAllMapped(
      _doubleEncodedNumeric,
      (m) => '&#${m[1]};',
    );
    if (next == normalized) break;
    normalized = next;
  }
  return normalized;
}

/// 单趟 HTML 实体解码：不会二次解开 `&#38;lt;` 之类的嵌套实体，且过滤非法 UTF-16 代理项。
String decodeHtmlEntities(String input) {
  if (!input.contains('&')) return input;
  return input.replaceAllMapped(_anyEntity, (m) {
    final dec = m[1];
    if (dec != null) {
      final code = int.tryParse(dec);
      if (code == null ||
          code <= 0 ||
          code > 0x10FFFF ||
          (code >= 0xD800 && code <= 0xDFFF)) {
        return m[0]!;
      }
      return String.fromCharCode(code);
    }
    final hex = m[2];
    if (hex != null) {
      final code = int.tryParse(hex, radix: 16);
      if (code == null ||
          code <= 0 ||
          code > 0x10FFFF ||
          (code >= 0xD800 && code <= 0xDFFF)) {
        return m[0]!;
      }
      return String.fromCharCode(code);
    }
    final named = m[3]!;
    return _namedEntities[named.toLowerCase()] ?? m[0]!;
  });
}

String _cleanText(String text) {
  var out = decodeHtmlEntities(text);
  if (out.contains('\uFFFC') ||
      out.contains('\u200B') ||
      out.contains('\uFEFF')) {
    out = out.replaceAll(_invisibleChars, '');
  }
  if (out.contains('\u00A0')) {
    out = out.replaceAll('\u00A0', ' ');
  }
  return out;
}

Map<String, String> _attributesOf(String source) {
  final out = <String, String>{};
  for (final match in _attr.allMatches(source)) {
    out[match[1]!.toLowerCase()] = match[2] ?? match[3] ?? match[4] ?? '';
  }
  return out;
}

String _absoluteImageUrl(String url) {
  final trimmed = decodeHtmlEntities(url).trim();
  if (trimmed.isEmpty) return '';
  if (trimmed.startsWith('//')) return 'https:$trimmed';
  final lower = trimmed.toLowerCase();
  if (lower.startsWith('http://') || lower.startsWith('https://')) {
    return trimmed;
  }
  return 'https://wx1.sinaimg.cn/thumb150/$trimmed';
}

final _emailLead = RegExp(r'[A-Za-z0-9._%+-]$');
final _bareWeiboUrl = RegExp(
  r'''https?://(?:(?:www|m|d|s|video|h5\.video|share\.api)\.)?(?:weibo\.(?:com|cn)|t\.cn)/[^\s<>"'，。！？；：）】》]+''',
  caseSensitive: false,
);

bool _isUrlAtSign(String text, int atIndex) {
  if (atIndex <= 0 || text.codeUnitAt(atIndex - 1) != 0x2F) return false;
  // 转发链 `//@昵称` 必须识别为 @ 提及；仅排除 `http(s)://.../@user`。
  if (atIndex >= 2 && text.codeUnitAt(atIndex - 2) == 0x2F) return false;
  final schemeAt = text.lastIndexOf('://', atIndex);
  if (schemeAt < 0) return false;
  for (var i = schemeAt + 3; i < atIndex; i++) {
    final c = text.codeUnitAt(i);
    if (c <= 0x20) return false;
  }
  return true;
}

/// HTML → 片段列表。链接里嵌套的标签会被压平成文字，链接本身保留可点。
List<WeiboSegment> parseWeiboHtml(String html) {
  if (html.isEmpty) return const [];
  final cached = _parseCache[html];
  if (cached != null) return cached;
  final source = normalizeWeiboHtml(html);
  final segments = <WeiboSegment>[];
  final buffer = StringBuffer();
  var cursor = 0;

  void appendPlainWithMentions(String text) {
    if (!text.contains('@')) {
      segments.add(WeiboTextSegment(text));
      return;
    }
    var pos = 0;
    for (final match in weiboMentionPattern.allMatches(text)) {
      if (match.start > 0 &&
          (_emailLead.hasMatch(text.substring(match.start - 1, match.start)) ||
              _isUrlAtSign(text, match.start))) {
        continue;
      }
      final name = match[1]!;
      if (match.start > pos) {
        segments.add(WeiboTextSegment(text.substring(pos, match.start)));
      }
      segments.add(WeiboLinkSegment(text: '@$name', url: '/n/$name'));
      pos = match.end;
    }
    if (pos < text.length) {
      segments.add(WeiboTextSegment(text.substring(pos)));
    }
  }

  void appendPlainText(String text) {
    if (!text.contains('http://') && !text.contains('https://')) {
      appendPlainWithMentions(text);
      return;
    }
    var pos = 0;
    for (final match in _bareWeiboUrl.allMatches(text)) {
      if (match.start > pos) {
        appendPlainWithMentions(text.substring(pos, match.start));
      }
      final url = match.group(0)!;
      final resolved = resolveWeiboLink(unwrapSinaUrl(url) ?? url) ?? url;
      segments.add(
        WeiboLinkSegment(
          text: url,
          url: url,
          isSuperTopic: superTopicId(resolved) != null,
        ),
      );
      pos = match.end;
    }
    if (pos < text.length) {
      appendPlainWithMentions(text.substring(pos));
    }
  }

  void flush() {
    if (buffer.isEmpty) return;
    final text = _cleanText(buffer.toString());
    buffer.clear();
    if (text.isEmpty) return;
    appendPlainText(text);
  }

  for (final match in _token.allMatches(source)) {
    if (match.start > cursor) {
      buffer.write(source.substring(cursor, match.start));
    }
    cursor = match.end;
    final anchorAttrs = match[1];
    final anchorBody = match[2];
    final imageAttrs = match[3];
    if (anchorAttrs != null && anchorBody != null) {
      flush();
      final url = decodeHtmlEntities(
        _attributesOf(anchorAttrs)['href'] ?? '',
      ).trim();
      final text = _cleanText(anchorBody.replaceAll(_tag, '')).trim();
      if (text.isEmpty) continue;
      if (url.isEmpty) {
        if (text.startsWith('@') && text.length > 1) {
          final mentionName = text.substring(1).trim();
          segments.add(WeiboLinkSegment(text: text, url: '/n/$mentionName'));
        } else {
          appendPlainWithMentions(text);
        }
      } else {
        final unwrapped = unwrapSinaUrl(url) ?? url;
        // intent:// 必须由 superTopicId 直接校验 #Intent;...;scheme=sinaweibo;...;end，
        // 不能先经 resolveWeiboLink 剥掉 fragment 绕过校验。
        final String? cid;
        if (unwrapped.toLowerCase().startsWith('intent://')) {
          cid = superTopicId(unwrapped);
        } else {
          final resolved = resolveWeiboLink(unwrapped) ?? unwrapped;
          cid = superTopicId(resolved);
        }
        segments.add(
          WeiboLinkSegment(
            text: text,
            url: url,
            isSuperTopic: cid != null,
            superTopicContainerId: cid,
          ),
        );
      }
      continue;
    }
    if (imageAttrs != null) {
      flush();
      final attrs = _attributesOf(imageAttrs);
      final alt = _cleanText(attrs['alt'] ?? '').trim();
      final url = _absoluteImageUrl(attrs['src'] ?? '');
      if (alt.isNotEmpty && url.isNotEmpty) {
        segments.add(WeiboEmojiSegment(alt: alt, url: url));
      } else if (alt.isNotEmpty) {
        segments.add(WeiboTextSegment(alt));
      }
      continue;
    }
    final name = (match[4] ?? '').toLowerCase();
    // 段落只在闭合处换行：`<p>` 与 `</p>` 都换会多出一行空行。
    if (name == 'br' || (name == 'p' && match[0]!.startsWith('</'))) {
      buffer.write('\n');
    }
  }
  if (cursor < source.length) {
    buffer.write(source.substring(cursor));
  }
  flush();
  final result = List<WeiboSegment>.unmodifiable(segments);
  if (_parseCache.length >= _parseCacheCapacity) {
    _parseCache.remove(_parseCache.keys.first);
  }
  _parseCache[html] = result;
  return result;
}

/// 将正文首尾连续的超话链接从片段列表中剥离出来（保留正文中间语义相关的超话提及）。
///
/// 严格依赖 [WeiboLinkSegment.isSuperTopic]（即 `100808` + 32 位十六进制容器校验），
/// 不会误伤普通 `#话题#`、`@用户` 或外链。结果带 LRU 缓存，保证相同 HTML 返回
/// 同一 `segments` 引用以便 [WeiboText] 命中 Span 缓存。
({
  List<WeiboSegment> segments,
  List<({String containerId, String title, String url})> superTopics,
})
splitEdgeSuperTopics(String html) {
  if (html.isEmpty) {
    return (
      segments: const <WeiboSegment>[],
      superTopics: const <({String containerId, String title, String url})>[],
    );
  }
  final cached = _edgeCache[html];
  if (cached != null) return cached;

  final source = parseWeiboHtml(html);
  if (source.isEmpty) {
    const empty = (
      segments: <WeiboSegment>[],
      superTopics: <({String containerId, String title, String url})>[],
    );
    return empty;
  }

  String? topicIdOf(WeiboSegment seg) {
    if (seg is! WeiboLinkSegment || !seg.isSuperTopic) return null;
    if (seg.superTopicContainerId != null) return seg.superTopicContainerId;
    final unwrapped = unwrapSinaUrl(seg.url) ?? seg.url;
    final resolved = resolveWeiboLink(unwrapped) ?? unwrapped;
    return superTopicId(resolved);
  }

  bool isBlank(WeiboSegment seg) =>
      seg is WeiboTextSegment && seg.text.trim().isEmpty;

  String cleanTopicTitle(String raw) =>
      raw.replaceAll(_hashEdge, '').replaceAll('\u00a0', ' ').trim();

  final startTopics = <({String containerId, String title, String url})>[];
  final endTopicsReversed =
      <({String containerId, String title, String url})>[];
  final seen = <String>{};

  // 剥离开头连续的超话链接（以及它们之间的纯空白）。
  var start = 0;
  var consumedStartTopic = false;
  while (start < source.length) {
    var cursor = start;
    while (cursor < source.length && isBlank(source[cursor])) {
      cursor++;
    }
    if (cursor >= source.length) break;
    final cid = topicIdOf(source[cursor]);
    if (cid == null) break;
    final seg = source[cursor] as WeiboLinkSegment;
    final title = cleanTopicTitle(seg.text);
    if (title.isEmpty) break;
    if (seen.add(cid)) {
      startTopics.add((containerId: cid, title: title, url: seg.url));
    }
    start = cursor + 1;
    consumedStartTopic = true;
  }

  // 剥离结尾连续的超话链接（先逆序扫，再翻回文档顺序）。
  var end = source.length;
  var consumedEndTopic = false;
  while (end > start) {
    var cursor = end - 1;
    while (cursor >= start && isBlank(source[cursor])) {
      cursor--;
    }
    if (cursor < start) break;
    final cid = topicIdOf(source[cursor]);
    if (cid == null) break;
    final seg = source[cursor] as WeiboLinkSegment;
    final title = cleanTopicTitle(seg.text);
    if (title.isEmpty) break;
    endTopicsReversed.add((containerId: cid, title: title, url: seg.url));
    end = cursor;
    consumedEndTopic = true;
  }

  final extracted = <({String containerId, String title, String url})>[
    ...startTopics,
  ];
  for (final item in endTopicsReversed.reversed) {
    if (seen.add(item.containerId)) extracted.add(item);
  }

  final ({
    List<WeiboSegment> segments,
    List<({String containerId, String title, String url})> superTopics,
  })
  result;
  if (extracted.isEmpty) {
    result = (
      segments: source,
      superTopics: const <({String containerId, String title, String url})>[],
    );
  } else {
    final body = source.sublist(start, end).toList();
    // 去掉因剥离首尾超话而遗留的多余前导/尾随空白或换行。
    if (consumedStartTopic) {
      while (body.isNotEmpty && isBlank(body.first)) {
        body.removeAt(0);
      }
      if (body.isNotEmpty && body.first is WeiboTextSegment) {
        final trimmed = (body.first as WeiboTextSegment).text.trimLeft();
        if (trimmed.isEmpty) {
          body.removeAt(0);
        } else {
          body[0] = WeiboTextSegment(trimmed);
        }
      }
    }
    if (consumedEndTopic) {
      while (body.isNotEmpty && isBlank(body.last)) {
        body.removeLast();
      }
      if (body.isNotEmpty && body.last is WeiboTextSegment) {
        final trimmed = (body.last as WeiboTextSegment).text.trimRight();
        if (trimmed.isEmpty) {
          body.removeLast();
        } else {
          body[body.length - 1] = WeiboTextSegment(trimmed);
        }
      }
    }
    result = (
      segments: List<WeiboSegment>.unmodifiable(body),
      superTopics:
          List<({String containerId, String title, String url})>.unmodifiable(
            extracted,
          ),
    );
  }

  if (_edgeCache.length >= _parseCacheCapacity) {
    _edgeCache.remove(_edgeCache.keys.first);
  }
  _edgeCache[html] = result;
  return result;
}

/// 纯文本：链接只留文字，表情留 alt。结果带 LRU 缓存。
String stripHtml(String? html) {
  if (html == null || html.isEmpty) return '';
  final cached = _stripCache[html];
  if (cached != null) return cached;
  final trimmed = html.trim();
  if (trimmed.isEmpty) return '';
  final String result;
  if (!trimmed.contains('<') && !trimmed.contains('&')) {
    result = _cleanText(
      trimmed,
    ).replaceAll(_trailingLineSpaces, '\n').replaceAll(_excessNewlines, '\n\n').trim();
  } else {
    final buf = StringBuffer();
    for (final segment in parseWeiboHtml(html)) {
      switch (segment) {
        case WeiboTextSegment(:final text):
          buf.write(text);
        case WeiboLinkSegment(:final text):
          buf.write(text);
        case WeiboEmojiSegment(:final alt):
          buf.write(alt);
      }
    }
    result = buf
        .toString()
        .replaceAll(_trailingLineSpaces, '\n')
        .replaceAll(_excessNewlines, '\n\n')
        .trim();
  }
  if (_stripCache.length >= _parseCacheCapacity) {
    _stripCache.remove(_stripCache.keys.first);
  }
  _stripCache[html] = result;
  return result;
}

/// 私信正文里的 emoji 是 `<img alt="[可爱]">`，纯文本要换成 alt 文本而不是占位符。
String chatPlainText(String? html) => stripHtml(html);

/// 正文里 `#话题#` 与 `@昵称` 的提取，用于发布前的联想与高亮。
final weiboTopicPattern = RegExp(r'#([^#\s]{1,40})#');
final weiboMentionPattern = RegExp(r'@([\u4e00-\u9fa5\w\-·]{1,30})');
