import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import '../../data/image_disk_cache.dart';
import '../../data/media_saver.dart';
import '../../data/models.dart';
import '../../data/system_share.dart';
import '../routes.dart';
import '../theme.dart' show formatCount;
import '../widgets/capsule.dart';
import '../widgets/common.dart';
import '../widgets/glyphs.dart';
import '../widgets/qr_code_view.dart';
import '../widgets/remote_image.dart';
import '../widgets/weibo_text.dart';

enum _PosterTheme {
  paper('纸白'),
  theme('跟随'),
  dark('深色');

  const _PosterTheme(this.label);

  final String label;
}

enum _PosterMediaLayout {
  stacked('竖排大图'),
  grid('九宫格');

  const _PosterMediaLayout(this.label);

  final String label;
}

/// 微博「生成长图」海报预览与保存页（对齐官方微博长图分享样式）：
/// 头像昵称头部 + 完整展开正文（含内联表情与高亮链接）+ 原比例竖排大图 / 九宫格 +
/// 转发原博卡片 + 底部互动统计 + 原微博矢量二维码，支持纸白 / 跟随 / 深色三种样式并一键保存高清 PNG。
class LongImagePage extends StatefulWidget {
  const LongImagePage({super.key, required this.status});

  final Status status;

  /// 计算安全导出倍率：目标宽度约 1080px，同时限制总像素高不超过 12000px，避免超长图触发显存 OOM。
  static double safePixelRatioFor(Size logicalSize) {
    if (logicalSize.isEmpty) return 2.5;
    final byWidth = 1080.0 / logicalSize.width;
    final byHeight = 12000.0 / logicalSize.height;
    return math.min(3.0, math.min(byWidth, byHeight)).clamp(0.4, 3.0);
  }

  @override
  State<LongImagePage> createState() => _LongImagePageState();
}

class _LongImagePageState extends State<LongImagePage> {
  final GlobalKey _captureKey = GlobalKey();
  _PosterTheme _theme = _PosterTheme.paper;
  _PosterMediaLayout _mediaLayout = _PosterMediaLayout.stacked;
  bool _showQr = true;
  bool _showStats = true;
  bool _saving = false;
  bool _sharing = false;

  Future<void> _precachePosterImages() async {
    final urls = <String>{
      if (widget.status.user?.avatar.isNotEmpty == true)
        widget.status.user!.avatar,
      for (final pic in widget.status.pics)
        pic.large.isNotEmpty ? pic.large : pic.thumb,
      for (final video in widget.status.videos)
        if (video.cover.isNotEmpty) video.cover,
      if (widget.status.retweeted != null) ...[
        for (final pic in widget.status.retweeted!.pics)
          pic.large.isNotEmpty ? pic.large : pic.thumb,
        for (final video in widget.status.retweeted!.videos)
          if (video.cover.isNotEmpty) video.cover,
      ],
    };
    await Future.wait([
      for (final url in urls)
        precacheImage(HoboNetworkImage(url), context).catchError((_) {}),
    ]);
  }

  Future<Uint8List> _renderPosterBytes() async {
    await _precachePosterImages();
    await WidgetsBinding.instance.endOfFrame;
    final boundary =
        _captureKey.currentContext?.findRenderObject() as RenderRepaintBoundary?;
    if (boundary == null) {
      throw Exception('长图渲染节点未就绪，请稍后再试');
    }
    final ratio = LongImagePage.safePixelRatioFor(boundary.size);
    final image = await boundary.toImage(pixelRatio: ratio);
    try {
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      if (data == null) throw Exception('编码 PNG 失败');
      return data.buffer.asUint8List();
    } finally {
      image.dispose();
    }
  }

  Future<void> _save() async {
    if (_saving || _sharing) return;
    setState(() => _saving = true);
    try {
      final bytes = await _renderPosterBytes();
      await MediaSaver.saveImageBytes(
        bytes,
        namePrefix: 'hobo_weibo_${widget.status.id}',
        ext: 'png',
      );
      if (!mounted) return;
      showHoboToast(context, '长图已保存到相册');
    } on Object catch (e) {
      if (!mounted) return;
      showHoboToast(context, '生成长图失败：$e', level: BannerLevel.error);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _share() async {
    if (_saving || _sharing) return;
    setState(() => _sharing = true);
    try {
      final bytes = await _renderPosterBytes();
      final statusUrl = widget.status.id.isNotEmpty
          ? 'https://m.weibo.cn/detail/${widget.status.id}'
          : '';
      final ok = await SystemShare.shareBytes(
        bytes,
        filename: 'hobo_weibo_${widget.status.id}.png',
        mime: 'image/png',
        text: statusUrl.isNotEmpty ? statusUrl : null,
      );
      if (!mounted) return;
      if (!ok) {
        showHoboToast(context, '当前环境无法调起系统分享', level: BannerLevel.warning);
      }
    } on Object catch (e) {
      if (!mounted) return;
      showHoboToast(context, '分享长图失败：$e', level: BannerLevel.error);
    } finally {
      if (mounted) setState(() => _sharing = false);
    }
  }

  ({
    Color bg,
    Color card,
    Color text,
    Color muted,
    Color accent,
    Color divider,
    Color qrFg,
    Color qrBg,
  })
  _palette(BuildContext context) {
    final scheme = context.colorScheme;
    return switch (_theme) {
      _PosterTheme.paper => (
        bg: const Color(0xFFFFFFFF),
        card: const Color(0xFFF5F6F8),
        text: const Color(0xFF1A1C1E),
        muted: const Color(0xFF6B7280),
        accent: const Color(0xFF0A84FF),
        divider: const Color(0xFFE5E7EB),
        qrFg: const Color(0xFF111111),
        qrBg: const Color(0xFFFFFFFF),
      ),
      _PosterTheme.dark => (
        bg: const Color(0xFF121417),
        card: const Color(0xFF1D2025),
        text: const Color(0xFFF2F4F7),
        muted: const Color(0xFF9CA3AF),
        accent: scheme.primary,
        divider: const Color(0xFF2B3038),
        qrFg: const Color(0xFF111111),
        qrBg: const Color(0xFFFFFFFF),
      ),
      _PosterTheme.theme => (
        bg: SurfaceLevel.page.colorOf(scheme),
        card: SurfaceLevel.card.colorOf(scheme),
        text: scheme.onSurface,
        muted: scheme.onSurfaceVariant,
        accent: scheme.primary,
        divider: scheme.outlineVariant.withValues(alpha: 0.45),
        qrFg: const Color(0xFF111111),
        qrBg: const Color(0xFFFFFFFF),
      ),
    };
  }

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final palette = _palette(context);
    final bottomPad = MediaQuery.paddingOf(context).bottom;
    final statusUrl = widget.status.id.isNotEmpty
        ? 'https://m.weibo.cn/detail/${widget.status.id}'
        : '';

    return HoboPage(
      title: '生成长图',
      leading: const HoboBackButton(),
      actions: [
        if (statusUrl.isNotEmpty)
          IconButton(
            tooltip: '复制链接',
            onPressed: () => copyText(context, statusUrl),
            icon: const GlyphIcon(HoboGlyphs.link, size: 19),
          ),
        IconButton(
          tooltip: '分享长图',
          onPressed: (_saving || _sharing) ? null : () => unawaited(_share()),
          icon: _sharing
              ? const ActivityIndicator(size: 16)
              : const GlyphIcon(HoboGlyphs.share, size: 19),
        ),
        HoboBarAction(
          label: _saving ? '生成中…' : '保存',
          onPressed: (_saving || _sharing) ? null : () => unawaited(_save()),
        ),
      ],
      body: Column(
        children: [
          Expanded(
            child: SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(
                16,
                pageTopInset(context),
                16,
                18,
              ),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 420),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(14),
                      boxShadow: const [
                        BoxShadow(
                          color: Color(0x22000000),
                          blurRadius: 18,
                          offset: Offset(0, 6),
                        ),
                      ],
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(14),
                      child: RepaintBoundary(
                        key: _captureKey,
                        child: _PosterCanvas(
                          status: widget.status,
                          url: statusUrl,
                          mediaLayout: _mediaLayout,
                          showQr: _showQr,
                          showStats: _showStats,
                          bg: palette.bg,
                          card: palette.card,
                          text: palette.text,
                          muted: palette.muted,
                          accent: palette.accent,
                          divider: palette.divider,
                          qrFg: palette.qrFg,
                          qrBg: palette.qrBg,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          // 底部定制条：位于截图边界之外，不会画进保存的长图里。
          Container(
            color: SurfaceLevel.card.colorOf(scheme),
            padding: EdgeInsets.fromLTRB(16, 10, 16, bottomPad + 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: HoboCapsule<_PosterTheme>(
                        value: _theme,
                        onChanged: (v) => setState(() => _theme = v),
                        segments: [
                          for (final t in _PosterTheme.values) (t, t.label),
                        ],
                      ),
                    ),
                    const SizedBox(width: 10),
                    SizedBox(
                      width: 136,
                      child: HoboCapsule<_PosterMediaLayout>(
                        value: _mediaLayout,
                        onChanged: (v) => setState(() => _mediaLayout = v),
                        segments: [
                          for (final m in _PosterMediaLayout.values)
                            (m, m.label),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    _OptionChip(
                      label: '二维码',
                      selected: _showQr,
                      onTap: () => setState(() => _showQr = !_showQr),
                    ),
                    const SizedBox(width: 8),
                    _OptionChip(
                      label: '互动数据',
                      selected: _showStats,
                      onTap: () => setState(() => _showStats = !_showStats),
                    ),
                    const Spacer(),
                    PressSurface(
                      fill: scheme.primary,
                      shape: AppShape.full,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 18,
                        vertical: 9,
                      ),
                      onPressed: _saving ? null : () => unawaited(_save()),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (_saving) ...[
                            ActivityIndicator(
                              size: 14,
                              color: scheme.onPrimary,
                            ),
                            const SizedBox(width: 6),
                          ] else ...[
                            GlyphIcon(
                              HoboGlyphs.download,
                              size: 15,
                              color: scheme.onPrimary,
                            ),
                            const SizedBox(width: 6),
                          ],
                          Text(
                            _saving ? '正在保存…' : '保存长图',
                            style: AppTextStyle.footnote
                                .of(context, emphasized: true)
                                .copyWith(color: scheme.onPrimary),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _PosterCanvas extends StatelessWidget {
  const _PosterCanvas({
    required this.status,
    required this.url,
    required this.mediaLayout,
    required this.showQr,
    required this.showStats,
    required this.bg,
    required this.card,
    required this.text,
    required this.muted,
    required this.accent,
    required this.divider,
    required this.qrFg,
    required this.qrBg,
  });

  final Status status;
  final String url;
  final _PosterMediaLayout mediaLayout;
  final bool showQr;
  final bool showStats;
  final Color bg;
  final Color card;
  final Color text;
  final Color muted;
  final Color accent;
  final Color divider;
  final Color qrFg;
  final Color qrBg;

  @override
  Widget build(BuildContext context) {
    final user = status.user;
    final meta = [
      if (status.createdAt.isNotEmpty) formatWeiboTime(status.createdAt),
      if (status.source.isNotEmpty) '来自 ${status.source}',
      if (status.region.isNotEmpty) status.region,
    ].join(' · ');

    return ColoredBox(
      color: bg,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 22, 20, 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            // 作者头部：头像 + 昵称 + 认证/会员 + 时间来源。
            Row(
              children: [
                if (user?.avatar.isNotEmpty == true)
                  ClipOval(
                    child: Image(
                      image: HoboNetworkImage(user!.avatar),
                      width: 44,
                      height: 44,
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) => Container(
                        width: 44,
                        height: 44,
                        color: card,
                      ),
                    ),
                  )
                else
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: card,
                      shape: BoxShape.circle,
                    ),
                  ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              user?.name.isNotEmpty == true ? user!.name : '微博',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                                color: text,
                              ),
                            ),
                          ),
                          if (user?.verified == true) ...[
                            const SizedBox(width: 4),
                            const VerifiedBadge(size: 14),
                          ],
                          if (user != null &&
                              user.membership != Membership.none) ...[
                            const SizedBox(width: 4),
                            MemberBadge(svip: user.membership == Membership.svip),
                          ],
                        ],
                      ),
                      if (meta.isNotEmpty) ...[
                        const SizedBox(height: 3),
                        Text(
                          meta,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 12, color: muted),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            // 完整正文（不截断行数）。
            WeiboText(
              html: status.textHtml,
              maxLines: 1000,
              linkColor: accent,
              style: TextStyle(
                fontSize: 15.5,
                height: 1.58,
                color: text,
              ),
            ),
            // 主微博图片 / 视频封面。
            if (status.pics.isNotEmpty || status.videos.isNotEmpty) ...[
              const SizedBox(height: 14),
              _PosterMedia(
                pics: status.pics,
                videos: status.videos,
                layout: mediaLayout,
                placeholder: card,
                muted: muted,
              ),
            ],
            // 转发原博块。
            if (status.retweeted != null) ...[
              const SizedBox(height: 14),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: card,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    WeiboText(
                      html:
                          '<a href="/u/${status.retweeted!.user?.id ?? ''}">'
                          '@${status.retweeted!.user?.name ?? '原博主'}</a>：'
                          '${status.retweeted!.textHtml}',
                      maxLines: 1000,
                      linkColor: accent,
                      style: TextStyle(
                        fontSize: 14,
                        height: 1.5,
                        color: text.withValues(alpha: 0.9),
                      ),
                    ),
                    if (status.retweeted!.pics.isNotEmpty ||
                        status.retweeted!.videos.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      _PosterMedia(
                        pics: status.retweeted!.pics,
                        videos: status.retweeted!.videos,
                        layout: mediaLayout,
                        placeholder: bg,
                        muted: muted,
                      ),
                    ],
                  ],
                ),
              ),
            ],
            // 分割线 + 互动数据 + 二维码页脚。
            const SizedBox(height: 18),
            Container(height: 0.8, color: divider),
            const SizedBox(height: 14),
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (showStats) ...[
                        Text(
                          '转发 ${formatCount(status.reposts)} · '
                          '评论 ${formatCount(status.comments)} · '
                          '赞 ${formatCount(status.attitudes)}',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w500,
                            color: text.withValues(alpha: 0.82),
                          ),
                        ),
                        const SizedBox(height: 6),
                      ],
                      Text(
                        showQr && url.isNotEmpty
                            ? '扫描右侧二维码查看原微博'
                            : '由 Hobo 生成分享长图',
                        style: TextStyle(fontSize: 11.5, color: muted),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Hobo · 清爽微博客户端',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: accent.withValues(alpha: 0.9),
                        ),
                      ),
                    ],
                  ),
                ),
                if (showQr && url.isNotEmpty) ...[
                  const SizedBox(width: 12),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: QrCodeView(
                      data: url,
                      size: 68,
                      foreground: qrFg,
                      background: qrBg,
                    ),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _PosterMedia extends StatelessWidget {
  const _PosterMedia({
    required this.pics,
    required this.videos,
    required this.layout,
    required this.placeholder,
    required this.muted,
  });

  final List<Pic> pics;
  final List<VideoInfo> videos;
  final _PosterMediaLayout layout;
  final Color placeholder;
  final Color muted;

  @override
  Widget build(BuildContext context) {
    final picUrls = [
      for (final p in pics) p.large.isNotEmpty ? p.large : p.thumb,
    ].where((u) => u.isNotEmpty).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (picUrls.isNotEmpty)
          if (layout == _PosterMediaLayout.stacked || picUrls.length == 1)
            for (var i = 0; i < picUrls.length; i++) ...[
              if (i > 0) const SizedBox(height: 8),
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Image(
                  image: HoboNetworkImage(picUrls[i]),
                  fit: BoxFit.fitWidth,
                  width: double.infinity,
                  errorBuilder: (_, _, _) => Container(
                    height: 120,
                    color: placeholder,
                    alignment: Alignment.center,
                    child: Text(
                      '图片加载失败',
                      style: TextStyle(fontSize: 12, color: muted),
                    ),
                  ),
                ),
              ),
            ]
          else
            GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: picUrls.length == 4 ? 2 : 3,
                crossAxisSpacing: 4,
                mainAxisSpacing: 4,
              ),
              itemCount: picUrls.length,
              itemBuilder: (_, i) => ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: Image(
                  image: HoboNetworkImage(picUrls[i]),
                  fit: BoxFit.cover,
                  errorBuilder: (_, _, _) => ColoredBox(color: placeholder),
                ),
              ),
            ),
        for (var i = 0; i < videos.length; i++) ...[
          if (i > 0 || picUrls.isNotEmpty) const SizedBox(height: 8),
          _PosterVideoCover(
            video: videos[i],
            placeholder: placeholder,
          ),
        ],
      ],
    );
  }
}

class _PosterVideoCover extends StatelessWidget {
  const _PosterVideoCover({required this.video, required this.placeholder});

  final VideoInfo video;
  final Color placeholder;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: AspectRatio(
        aspectRatio: 16 / 9,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (video.cover.isNotEmpty)
              Image(
                image: HoboNetworkImage(video.cover),
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => ColoredBox(color: placeholder),
              )
            else
              ColoredBox(color: placeholder),
            const ColoredBox(color: Color(0x33000000)),
            Center(
              child: Container(
                width: 48,
                height: 48,
                decoration: const BoxDecoration(
                  color: Color(0x99000000),
                  shape: BoxShape.circle,
                ),
                alignment: Alignment.center,
                child: const GlyphIcon(
                  HoboGlyphs.play,
                  size: 24,
                  color: Color(0xFFFFFFFF),
                ),
              ),
            ),
            if (video.durationLabel.isNotEmpty)
              Positioned(
                right: 8,
                bottom: 8,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0x9E000000),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    video.durationLabel,
                    style: const TextStyle(
                      fontSize: 11,
                      color: Color(0xFFFFFFFF),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _OptionChip extends StatelessWidget {
  const _OptionChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: ShapeDecoration(
          color: selected
              ? scheme.primary.withValues(alpha: 0.14)
              : scheme.surfaceContainerHighest.withValues(alpha: 0.55),
          shape: AppShape.full,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (selected) ...[
              GlyphIcon(HoboGlyphs.check, size: 12, color: scheme.primary),
              const SizedBox(width: 3),
            ],
            Text(
              label,
              style: AppTextStyle.caption1.of(context).copyWith(
                fontSize: 12,
                color: selected ? scheme.primary : scheme.onSurfaceVariant,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
