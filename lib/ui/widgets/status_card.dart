import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import '../../data/font_scale.dart';
import '../../data/html_text.dart';
import '../../data/links.dart';
import '../../data/models.dart';
import '../font_tuning.dart';
import '../theme.dart';
import 'author_remark.dart';
import 'common.dart';
import 'glyphs.dart';
import 'press_scale.dart';
import 'remote_image.dart';
import 'sex_badge.dart';
import 'weibo_text.dart';

/// 缩略图与看图页共用的 Hero tag：点开缩略图时做放大动画。
String hoboPicHeroTag(String url) => 'hobo-pic:$url';

/// 一张图在卡片与看图页里用同一个 tag（优先使用带作用域的唯一 tag，防止同屏重图冲突）。
String picHeroTag(Pic pic) => pic.heroTag.isNotEmpty
    ? pic.heroTag
    : hoboPicHeroTag(pic.thumb.isNotEmpty ? pic.thumb : pic.large);

RectTween _linearPicRectTween(Rect? begin, Rect? end) =>
    RectTween(begin: begin, end: end);

/// 卡片缩略图 Hero 的穿梭层：默认的穿梭层只画 `Hero.child`（RemoteImage），
/// 圆角在外层 ClipRRect 上；从信息流点进正文时两处同名 Hero 会配对，
/// 飞行中的图没有圆角，落地又突然变圆，看着像闪了一下方角。
/// 这里让穿梭层和两端缩略图用同一档圆角，整个展开/收起过程都是圆的。
Widget _picFlightShuttle(
  BuildContext flightContext,
  Animation<double> animation,
  HeroFlightDirection flightDirection,
  BuildContext fromHeroContext,
  BuildContext toHeroContext,
) {
  final hero =
      (flightDirection == HeroFlightDirection.push
              ? toHeroContext.widget
              : fromHeroContext.widget)
          as Hero;
  return ClipRRect(
    borderRadius: BorderRadius.circular(flightContext.corner(AppCorner.md)),
    child: hero.child,
  );
}

/// 正文里「查看图片」这类链接：点了直接进看图页，而不是跳网页或原微博。
const _viewImageLabels = {'查看图片', '查看大图', '查看原图'};

bool _isViewImageLink(String text) => _viewImageLabels.contains(text.trim());

/// 「查看图片」链接指向的那张图。微博把它包在 `sinaurl?u=` 里，解开后是
/// `sinaimg.cn/large/xxx.jpg` 这样的直链；解不出图片地址就返回 null。
Pic? _linkedPic(String url) {
  final resolved = unwrapSinaUrl(url) ?? url;
  if (!isImageLink(resolved)) return null;
  return Pic(thumb: resolved, large: resolved);
}

/// 点「查看图片」时该看哪几张：链接自己指向的那张优先，其次本条配图，
/// 最后退回转发原博的配图。
List<Pic> _viewImageTargets(Status status, String url) {
  final linked = _linkedPic(url);
  if (linked != null) return [linked];
  if (status.pics.isNotEmpty) return status.pics;
  return status.retweeted?.pics ?? const [];
}

/// prism 版微博卡片：头部（头像 / 昵称 / 时间来源）+ 正文 + 九宫格 + 视频 + 转发块 + 操作栏。
class StatusCard extends StatelessWidget {
  const StatusCard({
    super.key,
    required this.status,
    this.onOpen,
    this.onUser,
    this.onImage,
    this.onLongPressImage,
    this.onVideo,
    this.onLongPress,
    this.onLink,
    this.onLike,
    this.onComment,
    this.onRepost,
    this.onFavorite,
    this.onMore,
    this.onOpenQuoted,
    this.onOpenArticle,
    this.onEditHistory,
    this.onQuotedEditHistory,
    this.showActions = true,
    this.showTopBadge = false,
    this.detail = false,
    this.selected = false,
    this.quotedBlocked = false,
  });

  final Status status;
  final VoidCallback? onOpen;
  final ValueChanged<User>? onUser;
  final void Function(List<Pic> pics, int index)? onImage;

  /// 长按缩略图：看原图 / 存到相册 / 复制链接。
  final void Function(List<Pic> pics, int index)? onLongPressImage;
  /// 点缩略图打开播放器：第一个参数是这条微博的全部视频，第二个是当前序号。
  final void Function(List<VideoInfo> videos, int index)? onVideo;
  final VoidCallback? onLongPress;
  final ValueChanged<String>? onLink;
  final VoidCallback? onLike;
  final VoidCallback? onComment;
  final VoidCallback? onRepost;
  final VoidCallback? onFavorite;
  final VoidCallback? onMore;

  /// 点转发块时打开被引用的原微博。
  final ValueChanged<Status>? onOpenQuoted;

  /// 点头条文章卡片时打开原生阅读页。
  final ValueChanged<ArticleCardInfo>? onOpenArticle;

  /// 点击卡片右上角「已编辑」标签查看编辑历史。
  final VoidCallback? onEditHistory;

  /// 点击转发块里的「已编辑」标签查看原博编辑历史。
  final ValueChanged<Status>? onQuotedEditHistory;
  final bool showActions;
  final bool showTopBadge;
  final bool detail;

  /// 平板双栏里右栏正在显示这一条时描一圈主色边，列表和详情对得上。
  final bool selected;

  /// 被转发的原微博是否命中屏蔽规则（为真时折叠原博内容为低调占位）。
  final bool quotedBlocked;

  @override
  Widget build(BuildContext context) {
    final user = status.user;
    return HoboCard(
      onPressed: onOpen,
      onLongPress: onLongPress,
      padding: const EdgeInsets.all(16),
      selected: selected,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _Header(
            status: status,
            onUser: onUser,
            onEditHistory: onEditHistory,
            showTopBadge: showTopBadge,
          ),
          const SizedBox(height: 8),
          _CollapsibleWeiboText(
            html: status.textHtml,
            plainText: status.plainText,
            style: context.tuneText(
              AppTextStyle.body,
              FontCategory.body,
              fontSize: 16,
              height: 1.42,
              color: context.colorScheme.onSurface,
            ),
            collapsedMaxLines: detail ? 400 : 10,
            collapsible: !detail,
            onLink: onLink,
            onLinkSegment: onLink == null
                ? null
                : (url, text) {
                    if (_isViewImageLink(text)) {
                      final pics = _viewImageTargets(status, url);
                      if (pics.isNotEmpty) {
                        onImage?.call(pics, 0);
                        return;
                      }
                    }
                    onLink?.call(url);
                  },
          ),
          if (status.visibility != null && !status.visibility!.isPublic) ...[
            const SizedBox(height: 8),
            _VisibilityTag(label: status.visibility!.label),
          ],
          if (status.media.isNotEmpty) ...[
            const SizedBox(height: 10),
            StatusMediaView(
              media: status.media,
              heroScope: status.id.isNotEmpty ? 's:${status.id}' : null,
              onImage: onImage,
              onLongPressImage: onLongPressImage,
              onVideo: onVideo,
            ),
          ],
          if (status.bigPic != null) ...[
            const SizedBox(height: 10),
            _BigPicBlock(
              bigPic: status.bigPic!,
              onTap: () => onImage?.call(
                [Pic(thumb: status.bigPic!.url, large: status.bigPic!.url)],
                0,
              ),
            ),
          ],
          if (status.article != null) ...[
            const SizedBox(height: 10),
            _ArticleCardBlock(
              article: status.article!,
              onTap: () {
                if (onOpenArticle != null) {
                  onOpenArticle!(status.article!);
                } else if (status.article!.url.isNotEmpty) {
                  onLink?.call(status.article!.url);
                }
              },
            ),
          ] else if (status.webCard != null) ...[
            const SizedBox(height: 10),
            _WebCardBlock(
              card: status.webCard!,
              onTap: () {
                if (status.webCard!.url.isNotEmpty) {
                  onLink?.call(status.webCard!.url);
                }
              },
            ),
          ],
          if (status.poiName.isNotEmpty) ...[
            const SizedBox(height: 8),
            _PoiTag(
              name: status.poiName,
              onTap: status.poiUrl.isEmpty
                  ? null
                  : () => onLink?.call(status.poiUrl),
            ),
          ],
          if (status.isVote && !detail) ...[
            const SizedBox(height: 10),
            _VoteTag(voteId: status.voteId),
          ],
          if (status.retweeted != null) ...[
            const SizedBox(height: 10),
            if (quotedBlocked)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                decoration: ShapeDecoration(
                  color: context.colorScheme.surfaceContainerHigh.withValues(
                    alpha: 0.45,
                  ),
                  shape: AppShape.all(context.corner(AppCorner.md)),
                ),
                child: Text(
                  '原微博已被屏蔽规则隐藏',
                  style: AppTextStyle.caption1.of(context).copyWith(
                    color: context.colorScheme.onSurfaceVariant,
                  ),
                ),
              )
            else
              RetweetBlock(
                status: status.retweeted!,
                heroScope: 'rt:${status.id}:${status.retweeted!.id}',
                collapsible: !detail,
                onOpen: onOpenQuoted == null
                    ? null
                    : () => onOpenQuoted!(status.retweeted!),
                onUser: onUser,
                onImage: onImage,
                onLongPressImage: onLongPressImage,
                onVideo: onVideo,
                onLink: onLink,
                onEditHistory: onQuotedEditHistory == null
                    ? null
                    : () => onQuotedEditHistory!(status.retweeted!),
              ),
          ],
          if (showActions) ...[
            const SizedBox(height: 12),
            ActionRow(
              status: status,
              onLike: onLike,
              onComment: onComment,
              onRepost: onRepost,
              onFavorite: onFavorite,
              onMore: onMore,
              compact: !detail,
            ),
          ],
          if (user == null) const SizedBox.shrink(),
        ],
      ),
    );
  }
}

/// 超长正文折叠 / 展开容器：只在列表态启用，真实测量文字是否超过 [collapsedMaxLines]。
class _CollapsibleWeiboText extends StatefulWidget {
  const _CollapsibleWeiboText({
    required this.html,
    required this.plainText,
    required this.style,
    required this.collapsedMaxLines,
    required this.collapsible,
    this.onLink,
    this.onLinkSegment,
  });

  final String html;
  final String plainText;
  final TextStyle style;
  final int collapsedMaxLines;
  final bool collapsible;
  final ValueChanged<String>? onLink;
  final void Function(String url, String text)? onLinkSegment;

  @override
  State<_CollapsibleWeiboText> createState() => _CollapsibleWeiboTextState();
}

class _CollapsibleWeiboTextState extends State<_CollapsibleWeiboText> {
  bool _expanded = false;

  String _measureText() {
    if (widget.plainText.isNotEmpty) return widget.plainText;
    final segments = parseWeiboHtml(widget.html);
    final buffer = StringBuffer();
    for (final seg in segments) {
      switch (seg) {
        case WeiboTextSegment(:final text):
          buffer.write(text);
        case WeiboLinkSegment(:final text):
          buffer.write(text);
        case WeiboEmojiSegment(:final alt):
          buffer.write(alt.isEmpty ? '图' : alt);
      }
    }
    return buffer.toString();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.collapsible) {
      return WeiboText(
        html: widget.html,
        style: widget.style,
        maxLines: widget.collapsedMaxLines,
        onLink: widget.onLink,
        onLinkSegment: widget.onLinkSegment,
      );
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final maxWidth = constraints.maxWidth;
        var overflows = false;
        if (maxWidth.isFinite && maxWidth > 0) {
          final text = _measureText();
          if (text.length > 60) {
            final painter = TextPainter(
              text: TextSpan(text: text, style: widget.style),
              textDirection: Directionality.of(context),
              textScaler: MediaQuery.textScalerOf(context),
              maxLines: widget.collapsedMaxLines,
            )..layout(maxWidth: maxWidth);
            overflows = painter.didExceedMaxLines;
            painter.dispose();
          }
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            WeiboText(
              html: widget.html,
              style: widget.style,
              maxLines: _expanded ? 400 : widget.collapsedMaxLines,
              onLink: widget.onLink,
              onLinkSegment: widget.onLinkSegment,
            ),
            if (overflows || _expanded)
              GestureDetector(
                onTap: () => setState(() => _expanded = !_expanded),
                behavior: HitTestBehavior.opaque,
                child: Padding(
                  padding: const EdgeInsets.only(top: 5, bottom: 2, right: 12),
                  child: Text(
                    _expanded ? '收起' : '展开全文',
                    style: AppTextStyle.footnote
                        .of(context, emphasized: true)
                        .copyWith(color: context.colorScheme.primary),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({
    required this.status,
    this.onUser,
    this.onEditHistory,
    this.showTopBadge = false,
  });

  final Status status;
  final ValueChanged<User>? onUser;
  final VoidCallback? onEditHistory;
  final bool showTopBadge;

  @override
  Widget build(BuildContext context) {
    final user = status.user;
    final uid = user?.id ?? '';
    final authorName = remarkNameOf(context, uid, user?.name ?? '微博');
    final hasRemark = hasRemarkOf(context, uid);
    final meta = joinMeta([
      formatWeiboTime(status.createdAt),
      // 「1小时前」这类相对时间再补一条准确发布时间。
      if (isRelativeWeiboTime(status.createdAt))
        formatWeiboTimeExact(status.createdAt),
      status.source,
      if (status.region.isNotEmpty) status.region,
    ]);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Avatar(
          url: user?.avatar ?? '',
          size: 40,
          onTap: user == null ? null : () => onUser?.call(user),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: user == null ? null : () => onUser?.call(user),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        authorName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: context.tuneText(
                          AppTextStyle.subheadline,
                          FontCategory.author,
                          emphasized: true,
                          fontSize: 15,
                          color: context.colorScheme.onSurface,
                        ),
                      ),
                    ),
                    if (hasRemark)
                      AuthorRemarkMark(
                        color: context.colorScheme.onSurfaceVariant,
                      ),
                    if (user != null && SexBadge.supports(user.sex)) ...[
                      const SizedBox(width: 4),
                      SexBadge(sex: user.sex),
                    ],
                    if (user?.verified == true) ...[
                      const SizedBox(width: 4),
                      const VerifiedBadge(),
                    ],
                    if (user != null && user.membership != Membership.none) ...[
                      const SizedBox(width: 4),
                      MemberBadge(svip: user.membership == Membership.svip),
                    ],
                    if (user?.fanBadge case final fanBadge?) ...[
                      const SizedBox(width: 4),
                      FanBadgeChip(badge: fanBadge),
                    ],
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  meta,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyle.caption1.of(context).copyWith(
                    fontSize: 12,
                    color: context.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ),
        if (showTopBadge && status.isTop)
          const Padding(
            padding: EdgeInsets.only(left: 6),
            child: _TopBadge(),
          ),
        if (status.isEdited)
          Padding(
            padding: const EdgeInsets.only(left: 6),
            child: _EditedTag(onTap: onEditHistory),
          ),
      ],
    );
  }
}

/// 卡片右上角与转发块里的「已编辑」标签：支持直接点击查看编辑历史。
class _EditedTag extends StatelessWidget {
  const _EditedTag({this.onTap, this.compact = false});

  final VoidCallback? onTap;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final clickable = onTap != null;
    final fg = clickable ? scheme.primary : scheme.onSurfaceVariant;
    final bg = clickable
        ? scheme.primaryContainer.withValues(alpha: 0.55)
        : scheme.surfaceContainerHighest.withValues(alpha: 0.7);
    final pill = Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 6 : 7,
        vertical: compact ? 2 : 3,
      ),
      decoration: ShapeDecoration(color: bg, shape: AppShape.full),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          GlyphIcon(HoboGlyphs.edit, size: compact ? 10 : 11, color: fg),
          const SizedBox(width: 3),
          Text(
            '已编辑',
            style: AppTextStyle.caption2.of(context).copyWith(
              fontSize: compact ? 10 : 11,
              fontWeight: clickable ? FontWeight.w500 : FontWeight.w400,
              color: fg,
            ),
          ),
        ],
      ),
    );
    if (!clickable) return pill;
    return Semantics(
      button: true,
      label: '查看编辑历史',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: pill,
        ),
      ),
    );
  }
}

class _VisibilityTag extends StatelessWidget {
  const _VisibilityTag({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: ShapeDecoration(
        color: context.colorScheme.primaryContainer.withValues(alpha: 0.6),
        shape: AppShape.full,
      ),
      child: Text(
        label,
        style: AppTextStyle.caption2.of(context).copyWith(
          fontSize: 11,
          color: context.colorScheme.onPrimaryContainer,
        ),
      ),
    );
  }
}

/// 九宫格。单图按原图比例完整显示（竖图不裁切），两张/四张走两列，其余三列。
class PicGrid extends StatelessWidget {
  const PicGrid({
    super.key,
    required this.pics,
    this.onOpen,
    this.onLongPress,
    this.hero = true,
    this.heroScope,
    this.maxWidthFactor = 1,
  });

  final List<Pic> pics;
  final void Function(List<Pic> pics, int index)? onOpen;

  /// 长按缩略图（看原图 / 存到相册）。
  final void Function(List<Pic> pics, int index)? onLongPress;

  /// 是否启用 Hero 展开动画。配合 [heroScope] 为每处上下文生成唯一 tag，
  /// 转发块与评论区也能安全参与无缝展开动画。
  final bool hero;

  /// Hero 作用域前缀（如微博 id、转发块 id、评论 id），避免同屏重图冲突。
  final String? heroScope;

  /// 整格最宽占可用宽度的比例：评论区的图比正文小一号。
  final double maxWidthFactor;

  List<Pic> get _taggedPics {
    if (!hero) return pics;
    final scope = heroScope;
    if (scope == null || scope.isEmpty) return pics;
    return [
      for (var i = 0; i < pics.length; i++)
        pics[i].heroTag.isNotEmpty
            ? pics[i]
            : pics[i].withHeroTag('$scope#$i:${picHeroTag(pics[i])}'),
    ];
  }

  int get _columns => pics.length == 1
      ? 1
      : (pics.length == 2 || pics.length == 4)
      ? 2
      : 3;

  @override
  Widget build(BuildContext context) {
    if (pics.isEmpty) return const SizedBox.shrink();
    final items = _taggedPics;
    final columns = _columns;
    return LayoutBuilder(
      builder: (context, constraints) {
        final full = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : 320.0;
        // 宽栏（平板单栏 / 双栏右半边）里单图不跟着一路放大：上限走
        // [mediaMaxWidthFor]，手机上的可用宽度远小于它，尺寸逐像素不变。
        final available = mediaMaxWidthFor(full) * maxWidthFactor;
        if (items.length == 1) {
          final pic = items.first;
          final ratio = pic.width > 0 && pic.height > 0
              ? pic.width / pic.height
              : 3 / 4;
          // 竖图不放大、不裁切：按原比例缩到卡片左侧，和参考图的单图观感一致。
          final portrait = ratio < 1;
          return Align(
            alignment: AlignmentDirectional.centerStart,
            child: SizedBox(
              width: available,
              child: Row(
                children: [
                  Flexible(
                    child: FractionallySizedBox(
                      widthFactor: portrait ? 0.52 : 1.0,
                      alignment: AlignmentDirectional.centerStart,
                      child: _SinglePic(
                        pic: pic,
                        hero: hero,
                        aspectRatio: ratio.clamp(0.55, 2.2),
                        width: available * (portrait ? 0.52 : 1.0),
                        onTap: onOpen == null ? null : () => onOpen!(items, 0),
                        onLongPress: onLongPress == null
                            ? null
                            : () => onLongPress!(items, 0),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        }
        // 卡片宽是确定的，按格宽下采样解码，九宫格不再整张原图进显存。
        final cellWidth = (available - 4.0 * (columns - 1)) / columns;
        final rows = <Widget>[];
        for (var row = 0; row * columns < items.length; row++) {
          final slice = items.skip(row * columns).take(columns).toList();
          rows.add(
            Padding(
              padding: EdgeInsets.only(top: row == 0 ? 0 : 4),
              child: SizedBox(
                width: available,
                child: Row(
                  children: [
                    for (var col = 0; col < columns; col++) ...[
                      if (col > 0) const SizedBox(width: 4),
                      Expanded(
                        child: col < slice.length
                            ? _PicTile(
                                pic: slice[col],
                                hero: hero,
                                width: cellWidth > 0 ? cellWidth : null,
                                onTap: onOpen == null
                                    ? null
                                    : () => onOpen!(
                                        items,
                                        row * columns + col,
                                      ),
                                onLongPress: onLongPress == null
                                    ? null
                                    : () => onLongPress!(
                                        items,
                                        row * columns + col,
                                      ),
                              )
                            : const SizedBox.shrink(),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: rows,
        );
      },
    );
  }
}

/// 单图预览：按原图比例完整显示，竖图不裁切；列表内用 mw690 尺寸解码，看图页再拉原图。
class _SinglePic extends StatelessWidget {
  const _SinglePic({
    required this.pic,
    required this.aspectRatio,
    required this.width,
    this.hero = true,
    this.onTap,
    this.onLongPress,
  });

  final Pic pic;
  final double aspectRatio;
  final double width;
  final bool hero;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final raw = pic.large.isNotEmpty ? pic.large : pic.thumb;
    final url = sizedImageUrl(raw, 690);
    // 超长截屏在列表里只露出一小段比例框，限制解码宽度避免单张就打爆内存图片缓存。
    final isTallLong = pic.width > 0 && pic.height > pic.width * 3;
    Widget image = RemoteImage(
      url: url,
      width: width,
      maxCacheWidth: isTallLong ? 480 : 1080,
      fit: BoxFit.cover,
      filterQuality: FilterQuality.medium,
      placeholderColor: context.colorScheme.surfaceContainerHighest,
    );
    if (hero) {
      image = Hero(
        tag: picHeroTag(pic),
        createRectTween: _linearPicRectTween,
        flightShuttleBuilder: _picFlightShuttle,
        child: image,
      );
    }
    return GestureDetector(
      onTap: onTap,
      onLongPress: onLongPress,
      child: PressScale(
        scale: hoboMediaPressScale,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(context.corner(AppCorner.md)),
          child: AspectRatio(
            aspectRatio: aspectRatio,
            child: Stack(
              fit: StackFit.expand,
              children: [
                image,
                if (pic.isLive)
                  const Positioned(
                    right: 8,
                    top: 8,
                    child: _LiveBadge(),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _LiveBadge extends StatelessWidget {
  const _LiveBadge();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: const ShapeDecoration(
        color: Color(0x99000000),
        shape: AppShape.full,
      ),
      child: Text(
        'LIVE',
        style: AppTextStyle.caption2.of(context).copyWith(
          fontSize: 9,
          fontWeight: FontWeight.w700,
          color: const Color(0xFFFFFFFF),
        ),
      ),
    );
  }
}

class _PicTile extends StatelessWidget {
  const _PicTile({
    required this.pic,
    this.hero = true,
    this.width,
    this.onTap,
    this.onLongPress,
  });

  final Pic pic;
  final bool hero;
  final double? width;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final url = pic.thumb.isNotEmpty ? pic.thumb : pic.large;
    final isTallLong = pic.width > 0 && pic.height > pic.width * 3;
    Widget image = RemoteImage(
      url: url,
      width: width,
      height: null,
      maxCacheWidth: isTallLong ? 360 : 720,
      fit: BoxFit.cover,
      placeholderColor: context.colorScheme.surfaceContainerHighest,
    );
    if (hero) {
      image = Hero(
        tag: picHeroTag(pic),
        createRectTween: _linearPicRectTween,
        flightShuttleBuilder: _picFlightShuttle,
        child: image,
      );
    }
    return GestureDetector(
      onTap: onTap,
      onLongPress: onLongPress,
      child: PressScale(
        scale: hoboMediaPressScale,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(context.corner(AppCorner.md)),
          child: AspectRatio(
            aspectRatio: 1,
            child: Stack(
              fit: StackFit.expand,
              children: [
                image,
                if (pic.isLive)
                  const Positioned(
                    right: 6,
                    top: 6,
                    child: _LiveBadge(),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 卡片上的媒体区：按接口顺序铺图片与视频。
///
/// 一条微博可能是纯图、纯视频，也可能是「图 + 视频 + 图」的混排 ——
/// 相邻的同类媒体合成一块（多张图走九宫格，多个视频走视频墙），
/// 顺序与微博客户端一致。多视频微博在这里就能看到一共几个。
class StatusMediaView extends StatelessWidget {
  const StatusMediaView({
    super.key,
    required this.media,
    this.heroScope,
    this.onImage,
    this.onLongPressImage,
    this.onVideo,
  });

  final List<StatusMedia> media;

  /// Hero 作用域前缀；为空时本块不参与展开动画（避免同屏重图撞 tag）。
  final String? heroScope;
  final void Function(List<Pic> pics, int index)? onImage;
  final void Function(List<Pic> pics, int index)? onLongPressImage;

  /// 打开播放器：带上这条微博的全部视频与当前是第几个。
  final void Function(List<VideoInfo> videos, int index)? onVideo;

  @override
  Widget build(BuildContext context) {
    if (media.isEmpty) return const SizedBox.shrink();
    final videos = [
      for (final item in media)
        if (item.video != null) item.video!,
    ];
    final hero = heroScope != null && heroScope!.isNotEmpty;

    // 相邻同类合成一段：九宫格不能把视频插在中间，视频墙也不该被单张图劈开。
    final runs = <_MediaRun>[];
    for (final item in media) {
      if (runs.isNotEmpty && runs.last.isVideo == item.isVideo) {
        runs.last.add(item);
      } else {
        runs.add(_MediaRun(isVideo: item.isVideo, first: item));
      }
    }

    final blocks = <Widget>[];
    var videoCursor = 0;
    for (var run = 0; run < runs.length; run++) {
      final current = runs[run];
      if (current.isVideo) {
        final runVideos = [for (final item in current.items) item.video!];
        final start = videoCursor;
        videoCursor += runVideos.length;
        blocks.add(
          runVideos.length == 1
              ? _VideoBlock(
                  video: runVideos.single,
                  onTap: () => onVideo?.call(videos, start),
                )
              : _VideoGrid(
                  videos: runVideos,
                  startIndex: start,
                  total: videos.length,
                  onTap: (index) => onVideo?.call(videos, start + index),
                ),
        );
      } else {
        blocks.add(
          PicGrid(
            pics: [for (final item in current.items) item.pic!],
            // 只有一段图时沿用卡片作用域（和以前的多图微博完全一致）；
            // 混排时每段各加一个后缀，Hero tag 不会互相覆盖。
            heroScope: runs.length == 1 ? heroScope : '${heroScope ?? 'm'}#r$run',
            hero: hero,
            onOpen: onImage,
            onLongPress: onLongPressImage,
          ),
        );
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var i = 0; i < blocks.length; i++) ...[
          if (i > 0) const SizedBox(height: 4),
          blocks[i],
        ],
      ],
    );
  }
}

class _MediaRun {
  _MediaRun({required this.isVideo, required StatusMedia first}) {
    items.add(first);
  }

  final bool isVideo;
  final List<StatusMedia> items = [];

  void add(StatusMedia item) => items.add(item);
}

/// 视频墙：2 个两列、3 个以上三列。每格封面 + 播放角标 + 「第几个/共几个」，
/// 右下角补上时长 —— 多视频微博一眼能看出这条里有几段，点哪段都能进播放页。
class _VideoGrid extends StatelessWidget {
  const _VideoGrid({
    required this.videos,
    required this.startIndex,
    required this.total,
    required this.onTap,
  });

  final List<VideoInfo> videos;

  /// 本段第一个视频在整条微博视频序列里的位置。
  final int startIndex;
  final int total;
  final void Function(int index) onTap;

  int get _columns => videos.length == 2 ? 2 : 3;

  @override
  Widget build(BuildContext context) {
    final columns = _columns;
    return LayoutBuilder(
      builder: (context, constraints) {
        final full = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : MediaQuery.sizeOf(context).width - 64;
        final cellWidth =
            (mediaMaxWidthFor(full) - 4.0 * (columns - 1)) / columns;
        final rows = <Widget>[];
        for (var row = 0; row * columns < videos.length; row++) {
          final slice = videos.skip(row * columns).take(columns).toList();
          rows.add(
            Padding(
              padding: EdgeInsets.only(top: row == 0 ? 0 : 4),
              child: Row(
                children: [
                  for (var col = 0; col < columns; col++) ...[
                    if (col > 0) const SizedBox(width: 4),
                    Expanded(
                      child: col < slice.length
                          ? _VideoTile(
                              key: ValueKey(
                                'video-tile-${startIndex + row * columns + col + 1}',
                              ),
                              video: slice[col],
                              width: cellWidth > 0 ? cellWidth : null,
                              position: startIndex + row * columns + col + 1,
                              total: total,
                              onTap: () => onTap(row * columns + col),
                            )
                          : const SizedBox.shrink(),
                    ),
                  ],
                ],
              ),
            ),
          );
        }
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: rows);
      },
    );
  }
}

class _VideoTile extends StatelessWidget {
  const _VideoTile({
    super.key,
    required this.video,
    this.width,
    required this.position,
    required this.total,
    required this.onTap,
  });

  final VideoInfo video;
  final double? width;
  final int position;
  final int total;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final duration = video.durationLabel;
    return Semantics(
      button: true,
      label: total > 1 ? '第 $position 个视频，共 $total 个' : '播放视频',
      child: GestureDetector(
        onTap: onTap,
        child: PressScale(
          scale: hoboMediaPressScale,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(context.corner(AppCorner.md)),
            child: AspectRatio(
              aspectRatio: 16 / 9,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  RemoteImage(
                    url: video.cover,
                    width: width,
                    fit: BoxFit.cover,
                    placeholderColor: const Color(0xFF1A1A1A),
                  ),
                  const Center(child: _PlayBadge(size: 34)),
                  if (total > 1)
                    Positioned(
                      left: 6,
                      top: 6,
                      child: _MediaCounter(label: '$position/$total'),
                    ),
                  if (duration.isNotEmpty)
                    Positioned(
                      right: 6,
                      bottom: 6,
                      child: _MediaCounter(label: duration),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 视频封面上的小角标（序号 / 时长）：黑底白字，压在封面四个角上。
class _MediaCounter extends StatelessWidget {
  const _MediaCounter({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
      decoration: const ShapeDecoration(
        color: Color(0x99000000),
        shape: AppShape.full,
      ),
      child: Text(
        label,
        style: AppTextStyle.caption2.of(context).copyWith(
          fontSize: 9.5,
          fontWeight: FontWeight.w600,
          color: const Color(0xFFFFFFFF),
        ),
      ),
    );
  }
}

class _VideoBlock extends StatelessWidget {
  const _VideoBlock({required this.video, required this.onTap});

  final VideoInfo video;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : MediaQuery.sizeOf(context).width - 64;
        return GestureDetector(
          onTap: onTap,
          child: PressScale(
            scale: hoboMediaPressScale,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(context.corner(AppCorner.md)),
              child: AspectRatio(
                aspectRatio: 16 / 9,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    RemoteImage(
                      url: video.cover,
                      width: width,
                      fit: BoxFit.cover,
                      placeholderColor: const Color(0xFF1A1A1A),
                    ),
                    const Center(child: _PlayBadge()),
                    if (video.title.isNotEmpty)
                      Positioned(
                        left: 10,
                        right: 10,
                        bottom: 8,
                        child: Text(
                          video.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTextStyle.caption1.of(context).copyWith(
                            fontSize: 12,
                            color: const Color(0xFFFFFFFF),
                            shadows: const [
                              Shadow(color: Color(0x99000000), blurRadius: 4),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _PlayBadge extends StatelessWidget {
  const _PlayBadge({this.size = 46});

  final double size;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: const ShapeDecoration(
        color: Color(0x73000000),
        shape: AppShape.full,
      ),
      child: Padding(
        padding: const EdgeInsets.only(left: 3),
        child: GlyphIcon(
          HoboGlyphs.play,
          size: size * 0.48,
          color: const Color(0xFFFFFFFF),
        ),
      ),
    );
  }
}

class _BigPicBlock extends StatelessWidget {
  const _BigPicBlock({required this.bigPic, required this.onTap});

  final BigPicInfo bigPic;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : MediaQuery.sizeOf(context).width - 64;
        return GestureDetector(
          onTap: onTap,
          child: PressScale(
            scale: hoboMediaPressScale,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(context.corner(AppCorner.md)),
              child: AspectRatio(
                aspectRatio: 16 / 9,
                child: RemoteImage(
                  url: sizedImageUrl(bigPic.url, 690),
                  width: width,
                  fit: BoxFit.cover,
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _TopBadge extends StatelessWidget {
  const _TopBadge();

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: ShapeDecoration(
        color: scheme.primary.withValues(alpha: 0.14),
        shape: AppShape.full,
      ),
      child: Text(
        '置顶',
        style: AppTextStyle.caption2.of(context).copyWith(
          fontSize: 10.5,
          fontWeight: FontWeight.w600,
          color: scheme.primary,
        ),
      ),
    );
  }
}

class _ArticleCardBlock extends StatelessWidget {
  const _ArticleCardBlock({required this.article, required this.onTap});

  final ArticleCardInfo article;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: PressScale(
        scale: hoboMediaPressScale,
        child: Container(
          decoration: ShapeDecoration(
            color: scheme.surfaceContainerHigh.withValues(alpha: 0.65),
            shape: styleShape(context, AppCorner.md),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (article.cover.isNotEmpty)
                AspectRatio(
                  aspectRatio: 16 / 9,
                  child: RemoteImage(
                    url: article.cover,
                    fit: BoxFit.cover,
                  ),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 1.5,
                          ),
                          decoration: ShapeDecoration(
                            color: scheme.primary.withValues(alpha: 0.14),
                            shape: AppShape.full,
                          ),
                          child: Text(
                            '头条文章',
                            style: AppTextStyle.caption2.of(context).copyWith(
                              fontSize: 10,
                              fontWeight: FontWeight.w600,
                              color: scheme.primary,
                            ),
                          ),
                        ),
                        if (article.authorName.isNotEmpty) ...[
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              article.authorName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppTextStyle.caption2.of(context).copyWith(
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      article.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyle.subheadline
                          .of(context, emphasized: true)
                          .copyWith(color: scheme.onSurface, height: 1.32),
                    ),
                    if (article.summary.isNotEmpty) ...[
                      const SizedBox(height: 3),
                      Text(
                        article.summary,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: AppTextStyle.caption1.of(context).copyWith(
                          color: scheme.onSurfaceVariant,
                          height: 1.35,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _WebCardBlock extends StatelessWidget {
  const _WebCardBlock({required this.card, required this.onTap});

  final WebCardInfo card;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: PressScale(
        scale: hoboMediaPressScale,
        child: Container(
          padding: const EdgeInsets.all(10),
          decoration: ShapeDecoration(
            color: scheme.surfaceContainerHigh.withValues(alpha: 0.6),
            shape: styleShape(context, AppCorner.md),
          ),
          child: Row(
            children: [
              if (card.cover.isNotEmpty) ...[
                RemoteImage(
                  url: card.cover,
                  width: 56,
                  height: 56,
                  radius: context.corner(AppCorner.sm),
                  fit: BoxFit.cover,
                ),
                const SizedBox(width: 10),
              ] else ...[
                Container(
                  width: 44,
                  height: 44,
                  alignment: Alignment.center,
                  decoration: ShapeDecoration(
                    color: scheme.primary.withValues(alpha: 0.12),
                    shape: styleShape(context, AppCorner.sm),
                  ),
                  child: GlyphIcon(
                    HoboGlyphs.link,
                    size: 20,
                    color: scheme.primary,
                  ),
                ),
                const SizedBox(width: 10),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      card.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyle.footnote
                          .of(context, emphasized: true)
                          .copyWith(color: scheme.onSurface, height: 1.3),
                    ),
                    if (card.site.isNotEmpty) ...[
                      const SizedBox(height: 3),
                      Text(
                        card.site,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTextStyle.caption2.of(context).copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PoiTag extends StatelessWidget {
  const _PoiTag({required this.name, this.onTap});

  final String name;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final tag = Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: ShapeDecoration(
        color: scheme.surfaceContainerHighest.withValues(alpha: 0.65),
        shape: AppShape.full,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          GlyphIcon(HoboGlyphs.location, size: 12, color: scheme.primary),
          const SizedBox(width: 3),
          Flexible(
            child: Text(
              name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppTextStyle.caption2.of(context).copyWith(
                fontSize: 11,
                color: scheme.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
    );
    if (onTap == null) return tag;
    return GestureDetector(onTap: onTap, child: tag);
  }
}

class _VoteTag extends StatelessWidget {
  const _VoteTag({this.voteId});

  final String? voteId;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        GlyphIcon(
          HoboGlyphs.vote,
          size: 16,
          color: context.colorScheme.primary,
        ),
        const SizedBox(width: 6),
        Text(
          '投票',
          style: AppTextStyle.caption1.of(context).copyWith(
            fontSize: 12,
            color: context.colorScheme.primary,
          ),
        ),
      ],
    );
  }
}

class RetweetBlock extends StatelessWidget {
  const RetweetBlock({
    super.key,
    required this.status,
    this.heroScope,
    this.onOpen,
    this.onUser,
    this.onImage,
    this.onLongPressImage,
    this.onVideo,
    this.onLink,
    this.onEditHistory,
    this.collapsible = true,
  });

  final Status status;
  final String? heroScope;

  /// 点整块转发内容都进原微博，不只昵称可点。
  final VoidCallback? onOpen;
  final ValueChanged<User>? onUser;
  final void Function(List<Pic> pics, int index)? onImage;
  final void Function(List<Pic> pics, int index)? onLongPressImage;
  final void Function(List<VideoInfo> videos, int index)? onVideo;
  final ValueChanged<String>? onLink;
  final VoidCallback? onEditHistory;
  final bool collapsible;

  @override
  Widget build(BuildContext context) {
    final isM3 = context.isM3;
    return GestureDetector(
      onTap: onOpen,
      behavior: HitTestBehavior.opaque,
      child: Container(
        padding: const EdgeInsets.all(10),
        decoration: ShapeDecoration(
          color: isM3
              ? context.colorScheme.surfaceContainerHigh
              : context.colorScheme.surfaceContainerHigh.withValues(alpha: 0.6),
          shape: styleShape(context, isM3 ? M3Corner.md : AppCorner.md),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Flexible(
                  child: GestureDetector(
                    onTap: status.user == null
                        ? null
                        : () => onUser?.call(status.user!),
                    child: Text(
                      '@${remarkNameOf(context, status.user?.id ?? '', status.user?.name ?? '')}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.tuneText(
                        AppTextStyle.caption1,
                        FontCategory.author,
                        fontSize: 12,
                        color: context.colorScheme.primary,
                      ),
                    ),
                  ),
                ),
                if (status.isEdited) ...[
                  const SizedBox(width: 6),
                  _EditedTag(onTap: onEditHistory, compact: true),
                ],
              ],
            ),
            const SizedBox(height: 4),
            _CollapsibleWeiboText(
              html: status.textHtml,
              plainText: status.plainText,
              style: context.tuneText(
                AppTextStyle.body,
                FontCategory.retweet,
                fontSize: 14,
                height: 1.4,
                color: context.colorScheme.onSurfaceVariant,
              ),
              collapsedMaxLines: collapsible ? 6 : 400,
              collapsible: collapsible,
              onLink: onLink,
              onLinkSegment: onLink == null
                  ? null
                  : (url, text) {
                      if (_isViewImageLink(text)) {
                        final pics = _viewImageTargets(status, url);
                        if (pics.isNotEmpty) {
                          onImage?.call(pics, 0);
                          return;
                        }
                      }
                      onLink?.call(url);
                    },
            ),
            if (status.media.isNotEmpty) ...[
              const SizedBox(height: 6),
              StatusMediaView(
                media: status.media,
                heroScope: heroScope ?? (status.id.isNotEmpty ? 'rt:${status.id}' : null),
                onImage: onImage,
                onLongPressImage: onLongPressImage,
                onVideo: onVideo,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// 操作栏：转发 / 评论 / 赞（详情页再加收藏与更多）。
class ActionRow extends StatelessWidget {
  const ActionRow({
    super.key,
    required this.status,
    this.onLike,
    this.compact = true,
    this.onComment,
    this.onRepost,
    this.onFavorite,
    this.onMore,
  });

  final Status status;
  final VoidCallback? onLike;
  final bool compact;
  final VoidCallback? onComment;
  final VoidCallback? onRepost;
  final VoidCallback? onFavorite;
  final VoidCallback? onMore;

  @override
  Widget build(BuildContext context) {
    // 参考三组图标在卡片里均分宽度居中，右侧留给收藏与「更多」。
    final row = Row(
      children: [
        Expanded(
          child: Center(
            child: _ActionButton(
              glyph: HoboGlyphs.repost,
              label: compact ? '${status.reposts}' : '转发 ${status.reposts}',
              semanticLabel: '转发 ${status.reposts}',
              onPressed: onRepost,
            ),
          ),
        ),
        Expanded(
          child: Center(
            child: _ActionButton(
              glyph: HoboGlyphs.comment,
              label: compact ? '${status.comments}' : '评论 ${status.comments}',
              semanticLabel: '评论 ${status.comments}',
              onPressed: onComment,
            ),
          ),
        ),
        Expanded(
          child: Center(
            child: _ActionButton(
              glyph: HoboGlyphs.like,
              label: compact ? '${status.attitudes}' : '赞 ${status.attitudes}',
              semanticLabel: status.liked
                  ? '取消赞 ${status.attitudes}'
                  : '赞 ${status.attitudes}',
              filled: status.liked,
              animateFill: true,
              color: status.liked ? context.colorScheme.error : null,
              onPressed: onLike,
            ),
          ),
        ),
        if (onFavorite != null)
          Padding(
            padding: const EdgeInsets.only(left: 8),
            child: _ActionButton(
              glyph: HoboGlyphs.bookmark,
              label: status.favorited ? '已收藏' : '收藏',
              semanticLabel: status.favorited ? '取消收藏' : '收藏',
              filled: status.favorited,
              animateFill: true,
              color: status.favorited ? context.colorScheme.primary : null,
              onPressed: onFavorite,
            ),
          ),
        if (onMore != null)
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onMore,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              child: GlyphIcon(
                HoboGlyphs.more,
                size: 20,
                color: context.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
      ],
    );
    // 宽栏里三个按钮均分整行会被拉到彼此很远：限到 460 更像一条操作栏。
    // 手机上可用宽度本来就小于它，布局逐像素不变。
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: SizedBox(width: double.infinity, child: row),
      ),
    );
  }
}

class _ActionButton extends StatelessWidget {
  const _ActionButton({
    required this.glyph,
    required this.label,
    required this.semanticLabel,
    this.onPressed,
    this.color,
    this.filled = false,
    this.animateFill = false,
  });

  final Glyph glyph;
  final String label;
  final String semanticLabel;
  final VoidCallback? onPressed;
  final Color? color;

  /// 描边图标在点亮时由外向内填满，而不是换一枚图标硬切。
  final bool filled;

  /// 仅点赞 / 收藏等可切换状态的按钮才挂载 [AnimatedGlyph]（双 AnimationController）。
  final bool animateFill;

  @override
  Widget build(BuildContext context) {
    final tint = color ?? context.colorScheme.onSurfaceVariant;
    final content = SizedBox(
      height: 40,
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: context.isM3 ? 10 : 0),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _ActionGlyph(
              glyph: glyph,
              filled: filled,
              animateFill: animateFill,
              color: tint,
            ),
            const SizedBox(width: 4),
            Text(
              label,
              style: AppTextStyle.caption1.of(context).copyWith(
                fontSize: 12,
                color: tint,
              ),
            ),
          ],
        ),
      ),
    );
    return Semantics(
      button: true,
      label: semanticLabel,
      onTap: onPressed,
      excludeSemantics: true,
      child: context.isM3
          ? PressSurface(
              fill: const Color(0x00000000),
              shape: styleShape(context, M3Corner.full, isFull: true),
              inkColor: tint,
              onPressed: onPressed,
              child: content,
            )
          : GestureDetector(
              onTap: onPressed,
              behavior: HitTestBehavior.opaque,
              child: content,
            ),
    );
  }
}

/// 图标本体：可切换态用 prism 的 [AnimatedGlyph] 做填充过渡，普通按钮直接画静态描边。
class _ActionGlyph extends StatelessWidget {
  const _ActionGlyph({
    required this.glyph,
    required this.filled,
    required this.animateFill,
    required this.color,
  });

  final Glyph glyph;
  final bool filled;
  final bool animateFill;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final icon = IconTheme.merge(
      data: IconThemeData(color: color, size: 17),
      child: !animateFill || context.disableAnimations
          ? GlyphIcon(glyph, fill: filled ? 1 : 0)
          : AnimatedGlyph(glyph: glyph, filled: filled),
    );
    return icon;
  }
}
