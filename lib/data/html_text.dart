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
  });

  final String text;
  final String url;

  /// 是否指向超话容器（`100808` + 32 位十六进制）。
  final bool isSuperTopic;
}

class WeiboEmojiSegment extends WeiboSegment {
  const WeiboEmojiSegment({required this.alt, required this.url});

  final String alt;
  final String url;
}

final _token = RegExp(
  r'''<a\b([^>]*)>([\s\S]*?)</a>|<img\b([^>]*)>|</?([a-zA-Z][\w-]*)\b[^>]*>''',
  caseSensitive: false,
);
final _tag = RegExp(r'<[^>]*>');
// 微博真实接口里的 `<a href='/n/昵称'>`、`<img src='...'>` 大量使用单引号，
// 必须同时兼容双引号、单引号与无引号属性，否则转发链里的 @ 全部变成死文本。
final _attr = RegExp(
  r'''([\w-]+)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'=<>`]+))''',
);
final _numericEntity = RegExp(r'&#(\d+);');
final _hexEntity = RegExp(r'&#[xX]([0-9a-fA-F]+);');
final _doubleEncodedNumeric = RegExp(r'&amp;#(\d+);');
final _namedEntity = RegExp(r'&(\w+);');
final _trailingLineSpaces = RegExp(r'[ \t]+\n');
final _excessNewlines = RegExp(r'\n{3,}');

const _parseCacheCapacity = 512;
final LinkedHashMap<String, List<WeiboSegment>> _parseCache =
    LinkedHashMap<String, List<WeiboSegment>>();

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

String decodeHtmlEntities(String input) {
  if (!input.contains('&')) return input;
  var out = input.replaceAllMapped(_numericEntity, (m) {
    final code = int.tryParse(m[1]!);
    if (code == null || code <= 0 || code > 0x10FFFF) return m[0]!;
    return String.fromCharCode(code);
  });
  out = out.replaceAllMapped(_hexEntity, (m) {
    final code = int.tryParse(m[1]!, radix: 16);
    if (code == null || code <= 0 || code > 0x10FFFF) return m[0]!;
    return String.fromCharCode(code);
  });
  return out.replaceAllMapped(
    _namedEntity,
    (m) => _namedEntities[m[1]!.toLowerCase()] ?? m[0]!,
  );
}

String _cleanText(String text) {
  return decodeHtmlEntities(text)
      .replaceAll('\uFFFC', '')
      .replaceAll('\u200B', '')
      .replaceAll('\uFEFF', '')
      .replaceAll('\u00A0', ' ');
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
  if (trimmed.startsWith('//')) return 'https:$trimmed';
  if (trimmed.startsWith('http')) return trimmed;
  if (trimmed.isEmpty) return '';
  return 'https://wx1.sinaimg.cn/thumb150/$trimmed';
}

final _emailLead = RegExp(r'[A-Za-z0-9._%+-]$');

/// HTML → 片段列表。链接里嵌套的标签会被压平成文字，链接本身保留可点。
List<WeiboSegment> parseWeiboHtml(String html) {
  if (html.isEmpty) return const [];
  final cached = _parseCache.remove(html);
  if (cached != null) {
    _parseCache[html] = cached;
    return cached;
  }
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
          _emailLead.hasMatch(text.substring(match.start - 1, match.start))) {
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

  void flush() {
    if (buffer.isEmpty) return;
    final text = _cleanText(buffer.toString());
    buffer.clear();
    if (text.isEmpty) return;
    appendPlainWithMentions(text);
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
      final url = decodeHtmlEntities(_attributesOf(anchorAttrs)['href'] ?? '').trim();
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
        final resolved = resolveWeiboLink(unwrapped) ?? unwrapped;
        final isSuper = superTopicId(resolved) != null;
        segments.add(
          WeiboLinkSegment(text: text, url: url, isSuperTopic: isSuper),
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
/// 不会误伤普通 `#话题#`、`@用户` 或外链。
({
  List<WeiboSegment> segments,
  List<({String containerId, String title, String url})> superTopics,
})
splitEdgeSuperTopics(String html) {
  final source = parseWeiboHtml(html);
  if (source.isEmpty) {
    return (
      segments: const <WeiboSegment>[],
      superTopics: const <({String containerId, String title, String url})>[],
    );
  }

  String? topicIdOf(WeiboSegment seg) {
    if (seg is! WeiboLinkSegment || !seg.isSuperTopic) return null;
    final unwrapped = unwrapSinaUrl(seg.url) ?? seg.url;
    final resolved = resolveWeiboLink(unwrapped) ?? unwrapped;
    return superTopicId(resolved);
  }

  bool isBlank(WeiboSegment seg) =>
      seg is WeiboTextSegment && seg.text.trim().isEmpty;

  String cleanTopicTitle(String raw) =>
      raw.replaceAll(RegExp(r'^#+|#+$'), '').replaceAll('\u00a0', ' ').trim();

  final extracted = <({String containerId, String title, String url})>[];
  final seen = <String>{};
  void collect(WeiboLinkSegment seg, String cid) {
    final title = cleanTopicTitle(seg.text);
    if (title.isEmpty || !seen.add(cid)) return;
    extracted.add((containerId: cid, title: title, url: seg.url));
  }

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
    collect(source[cursor] as WeiboLinkSegment, cid);
    start = cursor + 1;
    consumedStartTopic = true;
  }

  // 剥离结尾连续的超话链接（以及它们之间的纯空白）。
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
    collect(source[cursor] as WeiboLinkSegment, cid);
    end = cursor;
    consumedEndTopic = true;
  }

  if (extracted.isEmpty) {
    return (
      segments: source,
      superTopics: const <({String containerId, String title, String url})>[],
    );
  }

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

  return (
    segments: List<WeiboSegment>.unmodifiable(body),
    superTopics: List<({String containerId, String title, String url})>.unmodifiable(
      extracted,
    ),
  );
}

/// 纯文本：链接只留文字，表情留 alt。
String stripHtml(String? html) {
  if (html == null || html.trim().isEmpty) return '';
  return parseWeiboHtml(html)
      .map(
        (segment) => switch (segment) {
          WeiboTextSegment(:final text) => text,
          WeiboLinkSegment(:final text) => text,
          WeiboEmojiSegment(:final alt) => alt,
        },
      )
      .join()
      .replaceAll(_trailingLineSpaces, '\n')
      .replaceAll(_excessNewlines, '\n\n')
      .trim();
}

/// 私信正文里的 emoji 是 `<img alt="[可爱]">`，纯文本要换成 alt 文本而不是占位符。
String chatPlainText(String? html) => stripHtml(html);

/// 正文里 `#话题#` 与 `@昵称` 的提取，用于发布前的联想与高亮。
final weiboTopicPattern = RegExp(r'#([^#\s]{1,40})#');
final weiboMentionPattern = RegExp(r'@([\u4e00-\u9fa5\w\-·]{1,30})');
