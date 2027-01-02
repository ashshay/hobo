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
import '../../data/png_stream_encoder.dart';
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
  const LongImagePage({super.key, required this.status, this.comment});

  final Status status;

  /// 评论模式：生成「评论长图」。为空时是普通的微博长图。
  ///
  /// 评论模式下 [status] 始终是评论所属的原微博：二维码、复制链接与分享附带
  /// 链接都用它的地址；海报里评论在外层，原微博以引用卡片放在里层。
  final Comment? comment;

  bool get isComment => comment != null;

  /// 导出目标宽度（像素）：固定 1080，和微博官方长图一致。
  static const int exportTargetWidth = 1080;

  /// 每条导出条带的像素高度。一次只把这么高的一块海报栅格化，超长图也不会
  /// 把整张位图同时塞进显存/内存。
  static const int exportBandPixelHeight = 2048;

  /// 测试用 key：海报本体、转发块、分割线。
  static const Key posterKey = ValueKey('long_image_poster');
  static const Key retweetKey = ValueKey('long_image_retweet');
  static const Key dividerKey = ValueKey('long_image_divider');
  static const Key commentMarkerKey = ValueKey('long_image_comment_marker');
  static const Key statsChipKey = ValueKey('long_image_stats_chip');

  /// 长图指向的微博地址：二维码、复制链接和分享附带链接共用。
  ///
  /// 评论长图也指向原微博，不使用评论 id。
  static String statusUrlFor(Status status) =>
      status.id.isEmpty ? '' : 'https://m.weibo.cn/detail/${status.id}';

  /// 保存 / 分享长图的文件名前缀：评论长图按评论 id，普通长图按微博 id。
  static String fileNamePrefix(Status status, {Comment? comment}) =>
      comment != null
      ? 'hobo_comment_${comment.id}'
      : 'hobo_weibo_${status.id}';

  /// 导出倍率只按宽度定，不再因为海报很长而整体降采样。
  ///
  /// 以前用「总像素高不超过 12000」兜底，九图竖排之类的超长海报会被压到
  /// 0.4~2 倍、宽度只剩几百像素，文字和配图全糊。现在分条带流式编码，
  /// 高度不再影响清晰度：328dp 宽的手机约 3.29 倍、420dp 宽的平板约
  /// 2.57 倍，最终宽度都是 1080px。
  static double exportPixelRatioFor(Size logicalSize) {
    if (logicalSize.isEmpty) return 1.0;
    return (exportTargetWidth / logicalSize.width).clamp(1.0, 4.0);
  }

  /// 把逻辑尺寸为 [logicalSize] 的海报切成 [bandPixelHeight] 高的条带。
  ///
  /// 返回每条的逻辑坐标 `top/bottom` 和像素行数 `pixelRows`；最后一条贴到
  /// 海报底边，所有条带的 `pixelRows` 之和就是最终 PNG 的像素高度。
  static List<({double top, double bottom, int pixelRows})> exportBandsFor(
    Size logicalSize,
    double pixelRatio, {
    int bandPixelHeight = exportBandPixelHeight,
  }) {
    if (logicalSize.isEmpty ||
        pixelRatio <= 0 ||
        bandPixelHeight <= 0 ||
        !logicalSize.width.isFinite ||
        !logicalSize.height.isFinite) {
      return const [];
    }
    final totalRows = (logicalSize.height * pixelRatio).ceil();
    final bands = <({double top, double bottom, int pixelRows})>[];
    for (var top = 0; top < totalRows; top += bandPixelHeight) {
      final bottom = math.min(totalRows, top + bandPixelHeight);
      final isLast = bottom >= totalRows;
      bands.add((
        top: top / pixelRatio,
        bottom: isLast ? logicalSize.height : bottom / pixelRatio,
        pixelRows: bottom - top,
      ));
    }
    return bands;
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
  double _renderProgress = 0;

  Future<void> _precachePosterImages() async {
    final comment = widget.comment;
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
      if (comment != null) ...[
        if (comment.user?.avatar.isNotEmpty == true) comment.user!.avatar,
        for (final pic in comment.pics)
          pic.large.isNotEmpty ? pic.large : pic.thumb,
      ],
    };
    await Future.wait([
      for (final url in urls)
        precacheImage(HoboNetworkImage(url), context).catchError((_) {}),
    ]);
  }

  Future<Uint8List> _renderPosterBytes({
    void Function(double progress)? onProgress,
  }) async {
    await _precachePosterImages();
    await WidgetsBinding.instance.endOfFrame;
    final boundary =
        _captureKey.currentContext?.findRenderObject()
            as _RenderPosterCaptureBoundary?;
    if (boundary == null) {
      throw Exception('长图渲染节点未就绪，请稍后再试');
    }
    final size = boundary.size;
    final ratio = LongImagePage.exportPixelRatioFor(size);
    final widthPx = (size.width * ratio).ceil();
    final bands = LongImagePage.exportBandsFor(size, ratio);
    if (bands.isEmpty) throw Exception('海报尺寸异常，无法生成长图');
    final totalRows = bands.fold<int>(0, (sum, band) => sum + band.pixelRows);
    final encoder = PngStreamEncoder(width: widthPx, height: totalRows);
    for (var i = 0; i < bands.length; i++) {
      if (!mounted) throw StateError('页面已关闭，已取消生成长图');
      final band = bands[i];
      final image = await boundary.capture(
        Rect.fromLTRB(0, band.top, size.width, band.bottom),
        pixelRatio: ratio,
      );
      try {
        if (image.width != widthPx) {
          throw Exception('长图分块宽度异常：${image.width} ≠ $widthPx');
        }
        final data = await image.toByteData(
          format: ui.ImageByteFormat.rawStraightRgba,
        );
        if (data == null) throw Exception('读取长图像素失败');
        encoder.addRgbaRows(
          data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
          rowCount: band.pixelRows,
        );
      } finally {
        image.dispose();
      }
      onProgress?.call((i + 1) / bands.length);
      // 超长海报要连续栅格化很多条：每条之间让出事件循环，进度能刷新、
      // 返回键也能及时响应。
      await Future<void>.delayed(Duration.zero);
    }
    return encoder.finish();
  }

  Future<void> _save() async {
    if (_saving || _sharing) return;
    setState(() {
      _saving = true;
      _renderProgress = 0;
    });
    try {
      final bytes = await _renderPosterBytes(onProgress: _setRenderProgress);
      await MediaSaver.saveImageBytes(
        bytes,
        namePrefix: LongImagePage.fileNamePrefix(
          widget.status,
          comment: widget.comment,
        ),
        ext: 'png',
      );
      if (!mounted) return;
      showHoboToast(context, '长图已保存到相册');
    } on Object catch (e) {
      if (!mounted) return;
      showHoboToast(context, '生成长图失败：$e', level: BannerLevel.error);
    } finally {
      if (mounted) {
        setState(() {
          _saving = false;
          _renderProgress = 0;
        });
      }
    }
  }

  Future<void> _share() async {
    if (_saving || _sharing) return;
    setState(() {
      _sharing = true;
      _renderProgress = 0;
    });
    try {
      final bytes = await _renderPosterBytes(onProgress: _setRenderProgress);
      final statusUrl = LongImagePage.statusUrlFor(widget.status);
      final ok = await SystemShare.shareBytes(
        bytes,
        filename:
            '${LongImagePage.fileNamePrefix(widget.status, comment: widget.comment)}.png',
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
      if (mounted) {
        setState(() {
          _sharing = false;
          _renderProgress = 0;
        });
      }
    }
  }

  void _setRenderProgress(double value) {
    if (!mounted) return;
    final next = value.clamp(0.0, 1.0);
    if ((next - _renderProgress).abs() < 0.001) return;
    setState(() => _renderProgress = next);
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
    final busy = _saving || _sharing;
    final busyLabel = _renderProgress > 0
        ? '正在生成 ${(_renderProgress * 100).round()}%'
        : '正在保存…';
    // 底栏两枚胶囊并排：统一调到 13px，窄条里各分段仍能完整显示。
    final capsuleLabelStyle = AppTextStyle.subheadline
        .of(context)
        .copyWith(fontSize: 13);
    final isComment = widget.isComment;
    final statusUrl = LongImagePage.statusUrlFor(widget.status);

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
          onPressed: busy ? null : () => unawaited(_share()),
          icon: _sharing
              ? const ActivityIndicator(size: 16)
              : const GlyphIcon(HoboGlyphs.share, size: 19),
        ),
        HoboBarAction(
          label: busy ? '生成中…' : '保存',
          onPressed: busy ? null : () => unawaited(_save()),
        ),
      ],
      body: Column(
        children: [
          Expanded(
            child: SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(16, pageTopInset(context), 16, 18),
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
                      child: _PosterCaptureBoundary(
                        key: _captureKey,
                        child: _PosterCanvas(
                          key: LongImagePage.posterKey,
                          status: widget.status,
                          comment: widget.comment,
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
                      flex: 10,
                      child: HoboCapsule<_PosterTheme>(
                        value: _theme,
                        onChanged: (v) => setState(() => _theme = v),
                        segments: [
                          for (final t in _PosterTheme.values) (t, t.label),
                        ],
                        labelStyle: capsuleLabelStyle,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      flex: 11,
                      child: HoboCapsule<_PosterMediaLayout>(
                        value: _mediaLayout,
                        onChanged: (v) => setState(() => _mediaLayout = v),
                        segments: [
                          for (final m in _PosterMediaLayout.values)
                            (m, m.label),
                        ],
                        labelStyle: capsuleLabelStyle,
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
                      key: LongImagePage.statsChipKey,
                      label: '互动数据',
                      selected: isComment ? false : _showStats,
                      // 评论长图不展示互动数据，胶囊置灰且不可点。
                      enabled: !isComment,
                      onTap: isComment
                          ? null
                          : () => setState(() => _showStats = !_showStats),
                    ),
                    const Spacer(),
                    PressSurface(
                      fill: scheme.primary,
                      shape: AppShape.full,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 18,
                        vertical: 9,
                      ),
                      onPressed: busy ? null : () => unawaited(_save()),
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
                            busy ? busyLabel : '保存长图',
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
    super.key,
    required this.status,
    required this.comment,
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
  final Comment? comment;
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
    final comment = this.comment;
    if (comment != null) return _buildCommentPoster(comment);
    return _buildStatusPoster();
  }

  /// 普通微博长图：作者头部 + 正文 + 配图 + 转发原博引用卡。
  Widget _buildStatusPoster() {
    final user = status.user;
    // 长图里统一用准确时间，不出现「刚刚 / N分钟前」这类相对表述。
    final timeText = formatWeiboTimeFull(status.createdAt);
    final meta = [
      if (timeText.isNotEmpty) timeText,
      if (status.source.isNotEmpty) '来自 ${status.source}',
      if (status.region.isNotEmpty) '发布于 ${status.region}',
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
            _PosterUserHeader(
              user: user,
              meta: meta,
              card: card,
              text: text,
              muted: muted,
            ),
            const SizedBox(height: 16),
            // 完整正文（不截断行数）。
            SizedBox(
              width: double.infinity,
              child: WeiboText(
                html: status.textHtml,
                maxLines: 1000,
                linkColor: accent,
                textAlign: TextAlign.justify,
                style: TextStyle(fontSize: 15.5, height: 1.58, color: text),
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
              _QuotedPosterCard(
                key: LongImagePage.retweetKey,
                status: status.retweeted!,
                mediaLayout: mediaLayout,
                card: card,
                bg: bg,
                muted: muted,
                accent: accent,
                text: text,
              ),
            ],
            // 分割线 + 互动数据 + 二维码页脚。
            _PosterFooter(
              showStats: showStats,
              showQr: showQr,
              url: url,
              reposts: status.reposts,
              comments: status.comments,
              attitudes: status.attitudes,
              text: text,
              muted: muted,
              accent: accent,
              divider: divider,
              qrFg: qrFg,
              qrBg: qrBg,
            ),
          ],
        ),
      ),
    );
  }

  /// 评论长图：评论者头部 +「发表评论」+ 评论正文/配图 + 原微博引用卡片。
  ///
  /// 二维码与文案都指向 [LongImagePage.statusUrlFor] 生成的原微博地址；评论
  /// 没有可展示的互动统计，页脚固定不显示互动数据行。
  Widget _buildCommentPoster(Comment comment) {
    final user = comment.user;
    final timeText = formatWeiboTimeFull(comment.createdAt);
    final meta = [
      if (timeText.isNotEmpty) timeText,
      if (comment.source.isNotEmpty) comment.source,
      if (comment.region.isNotEmpty) '来自 ${comment.region}',
    ].join(' · ');

    return ColoredBox(
      color: bg,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 22, 20, 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            // 最外层：评论者头像、昵称（认证/会员标识）与发表信息。
            _PosterUserHeader(
              user: user,
              meta: meta,
              card: card,
              text: text,
              muted: muted,
            ),
            const SizedBox(height: 16),
            Text(
              '发表评论',
              key: LongImagePage.commentMarkerKey,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: muted,
                letterSpacing: 0.3,
              ),
            ),
            const SizedBox(height: 6),
            // 评论正文：@ 链接与表情由 WeiboText 原样解析，不截断行数。
            WeiboText(
              html: comment.textHtml,
              maxLines: 1000,
              linkColor: accent,
              style: TextStyle(fontSize: 15.5, height: 1.58, color: text),
            ),
            if (comment.pics.isNotEmpty) ...[
              const SizedBox(height: 14),
              _PosterMedia(
                pics: comment.pics,
                videos: const [],
                layout: mediaLayout,
                placeholder: card,
                muted: muted,
              ),
            ],
            // 里层：被评论的原微博，按转发长图的引用卡片样式展示。
            const SizedBox(height: 14),
            _QuotedPosterCard(
              key: LongImagePage.retweetKey,
              status: status,
              showChain: true,
              mediaLayout: mediaLayout,
              card: card,
              bg: bg,
              muted: muted,
              accent: accent,
              text: text,
            ),
            _PosterFooter(
              showStats: false,
              showQr: showQr,
              url: url,
              reposts: status.reposts,
              comments: status.comments,
              attitudes: status.attitudes,
              text: text,
              muted: muted,
              accent: accent,
              divider: divider,
              qrFg: qrFg,
              qrBg: qrBg,
            ),
          ],
        ),
      ),
    );
  }
}

/// 海报顶部的用户信息行：头像 + 昵称（认证/会员）+ 时间/来源/属地。
class _PosterUserHeader extends StatelessWidget {
  const _PosterUserHeader({
    required this.user,
    required this.meta,
    required this.card,
    required this.text,
    required this.muted,
  });

  final User? user;
  final String meta;
  final Color card;
  final Color text;
  final Color muted;

  @override
  Widget build(BuildContext context) {
    final user = this.user;
    return Row(
      children: [
        if (user?.avatar.isNotEmpty == true)
          ClipOval(
            child: Image(
              image: HoboNetworkImage(user!.avatar),
              width: 44,
              height: 44,
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) =>
                  Container(width: 44, height: 44, color: card),
            ),
          )
        else
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(color: card, shape: BoxShape.circle),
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
                  if (user != null && user.membership != Membership.none) ...[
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
    );
  }
}

/// 引用卡片：`@原博主：正文` + 原微博配图/视频。
///
/// 普通长图用它渲染转发原博；评论长图用它渲染被评论的原微博。评论模式下
/// 原微博本身若也是转发，再把转发链文本补在正文后面。
class _QuotedPosterCard extends StatelessWidget {
  const _QuotedPosterCard({
    super.key,
    required this.status,
    required this.mediaLayout,
    required this.card,
    required this.bg,
    required this.muted,
    required this.accent,
    required this.text,
    this.showChain = false,
  });

  final Status status;
  final _PosterMediaLayout mediaLayout;
  final Color card;
  final Color bg;
  final Color muted;
  final Color accent;
  final Color text;
  final bool showChain;

  /// 转发链文本：`//@A：… //@B：…`，沿 `retweeted` 逐层向外展开。
  String get _chainHtml {
    final parts = <String>[];
    var next = status.retweeted;
    var depth = 0;
    while (next != null && depth < 6) {
      final name = next.user?.name ?? '原博主';
      final uid = next.user?.id ?? '';
      parts.add('//<a href="/u/$uid">@$name</a>：${next.textHtml}');
      next = next.retweeted;
      depth++;
    }
    return parts.join();
  }

  @override
  Widget build(BuildContext context) {
    final chain = showChain ? _chainHtml : '';
    return Container(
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
                '<a href="/u/${status.user?.id ?? ''}">'
                '@${status.user?.name ?? '原博主'}</a>：'
                '${status.textHtml}',
            maxLines: 1000,
            linkColor: accent,
            style: TextStyle(
              fontSize: 14,
              height: 1.5,
              color: text.withValues(alpha: 0.9),
            ),
          ),
          if (chain.isNotEmpty) ...[
            const SizedBox(height: 6),
            WeiboText(
              html: chain,
              maxLines: 1000,
              linkColor: accent,
              style: TextStyle(fontSize: 13, height: 1.5, color: muted),
            ),
          ],
          if (status.pics.isNotEmpty || status.videos.isNotEmpty) ...[
            const SizedBox(height: 10),
            _PosterMedia(
              pics: status.pics,
              videos: status.videos,
              layout: mediaLayout,
              placeholder: bg,
              muted: muted,
            ),
          ],
        ],
      ),
    );
  }
}

/// 海报页脚：分割线 + 可选互动数据 + 引导文案 + 二维码。
class _PosterFooter extends StatelessWidget {
  const _PosterFooter({
    required this.showStats,
    required this.showQr,
    required this.url,
    required this.reposts,
    required this.comments,
    required this.attitudes,
    required this.text,
    required this.muted,
    required this.accent,
    required this.divider,
    required this.qrFg,
    required this.qrBg,
  });

  final bool showStats;
  final bool showQr;
  final String url;
  final int reposts;
  final int comments;
  final int attitudes;
  final Color text;
  final Color muted;
  final Color accent;
  final Color divider;
  final Color qrFg;
  final Color qrBg;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        const SizedBox(height: 14),
        Container(key: LongImagePage.dividerKey, height: 0.8, color: divider),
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
                      '转发 ${formatCount(reposts)} · '
                      '评论 ${formatCount(comments)} · '
                      '赞 ${formatCount(attitudes)}',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w500,
                        color: text.withValues(alpha: 0.82),
                      ),
                    ),
                    const SizedBox(height: 6),
                  ],
                  Text(
                    showQr && url.isNotEmpty ? '扫描右侧二维码查看原微博' : '由 Hobo 生成分享长图',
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
            _buildGrid(picUrls),
        for (var i = 0; i < videos.length; i++) ...[
          if (i > 0 || picUrls.isNotEmpty) const SizedBox(height: 8),
          _PosterVideoCover(video: videos[i], placeholder: placeholder),
        ],
      ],
    );
  }

  /// 九宫格按行显式排版：Row + Expanded + AspectRatio(1)。
  ///
  /// 不用 GridView（哪怕 shrinkWrap）：滚动视口会参与海报高度测量，末行缺格
  /// 用 SizedBox.expand() 时又会在无界高度 Column 里布局失败。这里每格都是
  /// 严格正方形，末行空位用零尺寸占位保持列对齐，海报高度只由内容决定。
  Widget _buildGrid(List<String> picUrls) {
    final columns = picUrls.length == 4 ? 2 : 3;
    final rows = <Widget>[];
    for (var start = 0; start < picUrls.length; start += columns) {
      if (rows.isNotEmpty) rows.add(const SizedBox(height: 4));
      rows.add(
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (var col = 0; col < columns; col++) ...[
              if (col > 0) const SizedBox(width: 4),
              Expanded(
                child: start + col < picUrls.length
                    ? AspectRatio(
                        aspectRatio: 1,
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(6),
                          child: Image(
                            image: HoboNetworkImage(picUrls[start + col]),
                            fit: BoxFit.cover,
                            errorBuilder: (_, _, _) =>
                                ColoredBox(color: placeholder),
                          ),
                        ),
                      )
                    : const SizedBox.shrink(),
              ),
            ],
          ],
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: rows,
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
    super.key,
    required this.label,
    required this.selected,
    this.onTap,
    this.enabled = true,
  });

  final String label;
  final bool selected;
  final VoidCallback? onTap;

  /// 不可用的胶囊显示置灰态且不响应点击（评论长图的「互动数据」）。
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final active = enabled && onTap != null;
    final showSelected = active && selected;
    return GestureDetector(
      onTap: active ? onTap : null,
      behavior: HitTestBehavior.opaque,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: ShapeDecoration(
          color: !active
              ? scheme.surfaceContainerHighest.withValues(alpha: 0.28)
              : selected
              ? scheme.primary.withValues(alpha: 0.14)
              : scheme.surfaceContainerHighest.withValues(alpha: 0.55),
          shape: AppShape.full,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (showSelected) ...[
              GlyphIcon(HoboGlyphs.check, size: 12, color: scheme.primary),
              const SizedBox(width: 3),
            ],
            Text(
              label,
              style: AppTextStyle.caption1
                  .of(context)
                  .copyWith(
                    fontSize: 12,
                    color: !active
                        ? scheme.onSurfaceVariant.withValues(alpha: 0.38)
                        : selected
                        ? scheme.primary
                        : scheme.onSurfaceVariant,
                    fontWeight: showSelected
                        ? FontWeight.w600
                        : FontWeight.w400,
                  ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 海报的 RepaintBoundary，额外暴露「只栅格化其中一条」的能力。
class _PosterCaptureBoundary extends SingleChildRenderObjectWidget {
  const _PosterCaptureBoundary({super.key, super.child});

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderPosterCaptureBoundary();
}

class _RenderPosterCaptureBoundary extends RenderRepaintBoundary {
  /// 只把 [bounds]（海报本地坐标）这一块栅格化。
  ///
  /// 返回图像的像素尺寸是 `ceil(bounds.width * pixelRatio)` ×
  /// `ceil(bounds.height * pixelRatio)`；[bounds] 可以超出当前滚动视口，
  /// RepaintBoundary 自己的图层里保存着整张海报。
  Future<ui.Image> capture(Rect bounds, {required double pixelRatio}) {
    final offsetLayer = layer! as OffsetLayer;
    return offsetLayer.toImage(bounds, pixelRatio: pixelRatio);
  }
}
