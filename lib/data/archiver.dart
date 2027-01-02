/// 微博内容离线归档导出器（Markdown / 单文件自包含 HTML）。
///
/// 支持单条微博（可选含转发原博与热门评论）导出，以及批量收藏/主页归档（含断点记录与索引页）。
library;

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'models.dart';

enum ArchiveFormat {
  markdown('Markdown', 'md'),
  html('离线 HTML', 'html');

  const ArchiveFormat(this.label, this.ext);

  final String label;
  final String ext;
}

/// 将单条微博（及可选评论列表）渲染为 Markdown 文档。
String renderStatusMarkdown(
  Status status, {
  List<Comment> comments = const [],
  bool includeRetweet = true,
}) {
  final buf = StringBuffer();
  final author = status.user?.name.isNotEmpty == true ? status.user!.name : '微博用户';
  final timeText = _formatArchiveTime(status.createdAt);
  buf.writeln('# @$author 的微博');
  buf.writeln();
  final meta = <String>[
    if (timeText.isNotEmpty) timeText,
    if (status.source.isNotEmpty) status.source,
    if (status.region.isNotEmpty) status.region,
    if (status.poiName.isNotEmpty) status.poiName,
    '[原微博链接](https://m.weibo.cn/detail/${status.id})',
  ];
  buf.writeln('> ${meta.join(' · ')}');
  buf.writeln();
  buf.writeln(status.plainText.trim());
  buf.writeln();
  if (status.pics.isNotEmpty) {
    for (var i = 0; i < status.pics.length; i++) {
      final url = status.pics[i].large.isNotEmpty
          ? status.pics[i].large
          : status.pics[i].thumb;
      buf.writeln('![配图 ${i + 1}]($url)');
    }
    buf.writeln();
  }
  if (includeRetweet && status.retweeted != null) {
    final rt = status.retweeted!;
    final rtAuthor = rt.user?.name ?? '原博主';
    buf.writeln('---');
    buf.writeln('**转发原博 · @$rtAuthor**');
    buf.writeln();
    buf.writeln('> ${rt.plainText.trim().replaceAll('\n', '\n> ')}');
    if (rt.pics.isNotEmpty) {
      buf.writeln();
      for (var i = 0; i < rt.pics.length; i++) {
        final url = rt.pics[i].large.isNotEmpty
            ? rt.pics[i].large
            : rt.pics[i].thumb;
        buf.writeln('> ![原博配图 ${i + 1}]($url)');
      }
    }
    buf.writeln();
  }
  buf.writeln(
    '*转发 ${status.reposts} · 评论 ${status.comments} · 赞 ${status.attitudes}*',
  );
  if (comments.isNotEmpty) {
    buf.writeln();
    buf.writeln('## 精选评论（${comments.length} 条）');
    buf.writeln();
    for (var i = 0; i < comments.length; i++) {
      final c = comments[i];
      final name = c.user?.name ?? '用户';
      final tags = [
        if (c.isTop) '置顶',
        if (c.isLikedByAuthor) '博主赞过',
      ].join(' / ');
      final tagSuffix = tags.isEmpty ? '' : ' `[$tags]`';
      buf.writeln('- **@$name**$tagSuffix（赞 ${c.likes}）：${c.plainText.trim()}');
      for (final r in c.replies.take(5)) {
        buf.writeln(
          '  - **@${r.user?.name ?? '用户'}**：${r.plainText.trim()}',
        );
      }
    }
  }
  return buf.toString();
}

/// 将单条或多条微博渲染为自包含的离线 HTML 文档（支持深浅色自适应）。
String renderArchiveHtml(
  String title,
  List<Status> statuses, {
  Map<String, List<Comment>> commentsByStatusId = const {},
}) {
  final esc = const HtmlEscape();
  final buf = StringBuffer();
  buf.writeln('<!DOCTYPE html><html lang="zh-CN"><head>');
  buf.writeln('<meta charset="utf-8" />');
  buf.writeln(
    '<meta name="viewport" content="width=device-width,initial-scale=1" />',
  );
  buf.writeln('<title>${esc.convert(title)}</title>');
  buf.writeln('<style>');
  buf.writeln('''
:root{color-scheme:light dark;font-family:-apple-system,BlinkMacSystemFont,"Segoe UI",Roboto,sans-serif}
body{max-width:760px;margin:0 auto;padding:20px;line-height:1.6;background:#f7f7f9;color:#18181b}
@media(prefers-color-scheme:dark){body{background:#0f0f12;color:#f4f4f5}.card{background:#18181c;border-color:#2a2a30}.rt{background:#222228}.meta{color:#a1a1aa}}
h1{font-size:20px;margin:0 0 16px}
.card{background:#fff;border:1px solid #e4e4e7;border-radius:14px;padding:16px;margin-bottom:14px}
.head{font-weight:700;font-size:15px}
.meta{font-size:12px;color:#71717a;margin:2px 0 10px}
.body{white-space:pre-wrap;word-break:break-word}
.rt{background:#f4f4f5;border-radius:10px;padding:10px 12px;margin-top:10px;font-size:14px}
.pics{display:grid;grid-template-columns:repeat(auto-fill,minmax(140px,1fr));gap:6px;margin-top:10px}
.pics img{width:100%;border-radius:8px;object-fit:cover;max-height:240px}
.stats{font-size:12px;color:#71717a;margin-top:10px}
.cmts{margin-top:12px;padding-top:10px;border-top:1px solid #e4e4e722;font-size:13.5px}
.cmt{margin-bottom:8px}
.badge{font-size:11px;padding:1px 6px;border-radius:99px;background:#3b82f622;color:#2563eb;margin-left:4px}
a{color:#2563eb;text-decoration:none}
''');
  buf.writeln('</style></head><body>');
  buf.writeln('<h1>${esc.convert(title)}</h1>');
  for (final s in statuses) {
    final author = esc.convert(s.user?.name ?? '微博用户');
    final meta = [
      _formatArchiveTime(s.createdAt),
      if (s.source.isNotEmpty) s.source,
      if (s.region.isNotEmpty) s.region,
    ].where((e) => e.isNotEmpty).map(esc.convert).join(' · ');
    buf.writeln('<article class="card">');
    buf.writeln('<div class="head">@$author</div>');
    buf.writeln(
      '<div class="meta">$meta · <a href="https://m.weibo.cn/detail/${esc.convert(s.id)}">查看原微博</a></div>',
    );
    buf.writeln('<div class="body">${esc.convert(s.plainText.trim())}</div>');
    if (s.pics.isNotEmpty) {
      buf.writeln('<div class="pics">');
      for (final pic in s.pics) {
        final u = pic.large.isNotEmpty ? pic.large : pic.thumb;
        buf.writeln('<img src="${esc.convert(u)}" loading="lazy" />');
      }
      buf.writeln('</div>');
    }
    final rt = s.retweeted;
    if (rt != null) {
      buf.writeln('<div class="rt">');
      buf.writeln(
        '<strong>@${esc.convert(rt.user?.name ?? '原博主')}：</strong>${esc.convert(rt.plainText.trim())}',
      );
      if (rt.pics.isNotEmpty) {
        buf.writeln('<div class="pics">');
        for (final pic in rt.pics) {
          final u = pic.large.isNotEmpty ? pic.large : pic.thumb;
          buf.writeln('<img src="${esc.convert(u)}" loading="lazy" />');
        }
        buf.writeln('</div>');
      }
      buf.writeln('</div>');
    }
    buf.writeln(
      '<div class="stats">转发 ${s.reposts} · 评论 ${s.comments} · 赞 ${s.attitudes}</div>',
    );
    final comments = commentsByStatusId[s.id] ?? const [];
    if (comments.isNotEmpty) {
      buf.writeln('<div class="cmts">');
      for (final c in comments) {
        buf.writeln('<div class="cmt">');
        buf.write('<strong>@${esc.convert(c.user?.name ?? '用户')}</strong>');
        if (c.isTop) buf.write('<span class="badge">置顶</span>');
        if (c.isLikedByAuthor) buf.write('<span class="badge">博主赞过</span>');
        buf.writeln(
          '：${esc.convert(c.plainText.trim())} <span class="meta">赞 ${c.likes}</span>',
        );
        buf.writeln('</div>');
      }
      buf.writeln('</div>');
    }
    buf.writeln('</article>');
  }
  buf.writeln('</body></html>');
  return buf.toString();
}

String _formatArchiveTime(String raw) {
  final ms = int.tryParse(raw);
  if (ms == null || ms <= 0) return raw;
  final d = DateTime.fromMillisecondsSinceEpoch(ms);
  return '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')} '
      '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
}

/// 批量归档任务写入本地归档目录并返回输出路径。
Future<File> writeArchiveFile({
  required String fileName,
  required String content,
}) async {
  final base = await getApplicationDocumentsDirectory();
  final dir = Directory(p.join(base.path, 'archives'));
  await dir.create(recursive: true);
  final baseName = p.basename(fileName.trim()).replaceAll(
    RegExp(r'[\\/:*?"<>|]'),
    '_',
  );
  final safeName =
      (baseName.isEmpty || baseName == '.' || baseName == '..')
      ? 'archive_${DateTime.now().millisecondsSinceEpoch}.txt'
      : baseName;
  final file = File(p.join(dir.path, safeName));
  await file.writeAsString(content, flush: true);
  return file;
}

/// 批量归档断点记录（JSON）。
class ArchiveCheckpoint {
  const ArchiveCheckpoint({
    required this.key,
    required this.page,
    required this.exportedIds,
  });

  final String key;
  final int page;
  final Set<String> exportedIds;

  Map<String, dynamic> toJson() => {
    'key': key,
    'page': page,
    'exported_ids': exportedIds.toList(),
  };

  static ArchiveCheckpoint? fromJson(Map<String, dynamic>? o) {
    if (o == null) return null;
    final key = o['key']?.toString() ?? '';
    if (key.isEmpty) return null;
    final rawIds = o['exported_ids'];
    return ArchiveCheckpoint(
      key: key,
      page: (o['page'] as num?)?.toInt() ?? 1,
      exportedIds: rawIds is List
          ? {for (final e in rawIds) e.toString()}
          : <String>{},
    );
  }
}
