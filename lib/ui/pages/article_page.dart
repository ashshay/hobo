import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../data/font_scale.dart';
import '../../data/html_text.dart';
import '../../data/models.dart';
import '../../data/repo.dart';
import '../font_tuning.dart';
import '../routes.dart';
import '../theme.dart' show joinMeta;
import '../widgets/common.dart';
import '../widgets/glyphs.dart';
import '../widgets/remote_image.dart';

/// 头条文章原生无广告阅读页：自动跟随深色 / AMOLED 纯黑与分类字号字重。
class ArticlePage extends StatefulWidget {
  const ArticlePage({super.key, required this.card});

  final ArticleCardInfo card;

  @override
  State<ArticlePage> createState() => _ArticlePageState();
}

sealed class _ArticleBlock {
  const _ArticleBlock();
}

class _ParagraphBlock extends _ArticleBlock {
  const _ParagraphBlock(this.text);

  final String text;
}

class _ImageBlock extends _ArticleBlock {
  const _ImageBlock(this.url);

  final String url;
}

/// 把文章 HTML 拆成可排版的段落与插图序列（供阅读页与单测共用）。
List<_ArticleBlock> _parseArticleBlocks(String html) {
  if (html.trim().isEmpty) return const [];
  final normalized = normalizeWeiboHtml(html)
      .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n')
      .replaceAll(RegExp(r'</(p|div|h[1-6]|li|blockquote)>', caseSensitive: false), '\n\n');
  final imgPattern = RegExp(
    r'''<img\b[^>]*\bsrc\s*=\s*(?:"([^"]+)"|'([^']+)'|([^\s"'>]+))[^>]*>''',
    caseSensitive: false,
  );
  final out = <_ArticleBlock>[];
  var cursor = 0;

  void addText(String chunk) {
    final stripped = decodeHtmlEntities(
      chunk.replaceAll(RegExp(r'<[^>]*>'), ''),
    ).replaceAll('\u00A0', ' ');
    for (final part in stripped.split(RegExp(r'\n{2,}'))) {
      final line = part.trim();
      if (line.isNotEmpty) out.add(_ParagraphBlock(line));
    }
  }

  for (final match in imgPattern.allMatches(normalized)) {
    if (match.start > cursor) {
      addText(normalized.substring(cursor, match.start));
    }
    var src = (match.group(1) ?? match.group(2) ?? match.group(3) ?? '').trim();
    src = decodeHtmlEntities(src);
    if (src.startsWith('//')) src = 'https:$src';
    if (src.startsWith('http://') || src.startsWith('https://')) {
      out.add(_ImageBlock(src));
    }
    cursor = match.end;
  }
  if (cursor < normalized.length) {
    addText(normalized.substring(cursor));
  }
  return out;
}

class _ArticlePageState extends State<ArticlePage> {
  ArticleDetail? _detail;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_load()));
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final detail = await context.read<Repo>().fetchArticle(widget.card);
      if (!mounted) return;
      if (detail == null || detail.bodyHtml.trim().isEmpty) {
        setState(() {
          _detail = detail;
          _error = '未能解析文章正文，可用内置网页查看';
          _loading = false;
        });
        return;
      }
      setState(() {
        _detail = detail;
        _loading = false;
      });
    } on Object catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final detail = _detail;
    final url = detail?.sourceUrl.isNotEmpty == true
        ? detail!.sourceUrl
        : widget.card.url;
    return HoboPage(
      title: '头条文章',
      leading: const HoboBackButton(),
      actions: [
        if (url.isNotEmpty) ...[
          IconButton(
            tooltip: '复制链接',
            onPressed: () => copyText(context, url),
            icon: const GlyphIcon(HoboGlyphs.link, size: 20),
          ),
          IconButton(
            tooltip: '用网页打开',
            onPressed: () => openWeb(context, url, title: widget.card.title),
            icon: const GlyphIcon(HoboGlyphs.openExternal, size: 20),
          ),
        ],
      ],
      body: _buildBody(context, detail, url),
    );
  }

  Widget _buildBody(BuildContext context, ArticleDetail? detail, String url) {
    final scheme = context.colorScheme;
    if (_loading) return const HoboLoading(label: '正在加载文章…');
    if (_error != null || detail == null) {
      return HoboEmpty(
        title: widget.card.title,
        message: _error ?? '暂无正文',
        action: Wrap(
          spacing: 10,
          children: [
            TextButton(onPressed: _load, child: const Text('重试')),
            if (url.isNotEmpty)
              FilledButton(
                onPressed: () =>
                    openWeb(context, url, title: widget.card.title),
                child: const Text('网页打开'),
              ),
          ],
        ),
      );
    }
    final blocks = _parseArticleBlocks(detail.bodyHtml);
    final meta = joinMeta([
      if (detail.createdAt.isNotEmpty) formatWeiboTime(detail.createdAt),
      if (detail.readCount.isNotEmpty) '阅读 ${detail.readCount}',
    ]);
    final bodyStyle = context.tuneText(
      AppTextStyle.body,
      FontCategory.body,
      fontSize: 16.5,
      height: 1.72,
      color: scheme.onSurface,
    );
    final pics = [
      for (final b in blocks)
        if (b is _ImageBlock) Pic(thumb: b.url, large: b.url),
    ];
    var picCursor = 0;

    return ListView(
      padding: EdgeInsets.fromLTRB(
        18,
        pageTopInset(context) + 6,
        18,
        pageBottomInset(context) + 20,
      ),
      children: [
        if (detail.cover.isNotEmpty) ...[
          ClipRRect(
            borderRadius: BorderRadius.circular(context.corner(AppCorner.md)),
            child: AspectRatio(
              aspectRatio: 16 / 9,
              child: GestureDetector(
                onTap: () => openImages(
                  context,
                  pics: [Pic(thumb: detail.cover, large: detail.cover)],
                ),
                child: RemoteImage(url: detail.cover, fit: BoxFit.cover),
              ),
            ),
          ),
          const SizedBox(height: 16),
        ],
        Text(
          detail.title,
          style: AppTextStyle.title2.of(context, emphasized: true).copyWith(
            color: scheme.onSurface,
            height: 1.32,
          ),
        ),
        const SizedBox(height: 12),
        if (detail.author != null || meta.isNotEmpty)
          Row(
            children: [
              if (detail.author != null) ...[
                Avatar(
                  url: detail.author!.avatar,
                  size: 32,
                  onTap: () => openUser(context, detail.author!),
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    detail.author!.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyle.subheadline
                        .of(context, emphasized: true)
                        .copyWith(color: scheme.onSurface),
                  ),
                ),
                const SizedBox(width: 8),
              ],
              if (meta.isNotEmpty)
                Flexible(
                  child: Text(
                    meta,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyle.caption1
                        .of(context)
                        .copyWith(color: scheme.onSurfaceVariant),
                  ),
                ),
            ],
          ),
        const SizedBox(height: 18),
        for (final block in blocks)
          switch (block) {
            _ParagraphBlock(:final text) => Padding(
              padding: const EdgeInsets.only(bottom: 14),
              child: SelectableText(text, style: bodyStyle),
            ),
            _ImageBlock(:final url) => Builder(
              builder: (_) {
                final idx = picCursor++;
                return Padding(
                  padding: const EdgeInsets.only(bottom: 14),
                  child: GestureDetector(
                    onTap: () => openImages(context, pics: pics, index: idx),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(
                        context.corner(AppCorner.sm),
                      ),
                      child: RemoteImage(url: url, fit: BoxFit.fitWidth),
                    ),
                  ),
                );
              },
            ),
          },
      ],
    );
  }
}
