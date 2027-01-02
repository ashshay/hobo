import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../core/comment_tree.dart';
import '../../data/font_scale.dart';
import '../../data/models.dart';
import '../../data/settings.dart';
import '../font_tuning.dart';
import '../theme.dart';
import 'author_remark.dart';
import 'common.dart';
import 'glyphs.dart';
import 'press_scale.dart';
import 'remote_image.dart';
import 'sex_badge.dart';
import 'status_card.dart' show PicGrid;
import 'weibo_text.dart';

bool _monetColorsEnabled(BuildContext context) {
  try {
    return context.select<Settings, bool>((s) => s.monetColorEnabled);
  } on ProviderNotFoundException {
    return true;
  }
}

bool _threadedCommentsEnabled(BuildContext context) {
  try {
    return context.select<Settings, bool>((s) => s.commentThreaded);
  } on ProviderNotFoundException {
    return false;
  }
}

/// 一条评论，按 TiebaFrosted 的楼层卡片排版：
///
/// 头像 + 昵称 + 身份标签 +「楼层 · 时间 · 来源」在顶上，正文、配图、
/// 被回复内容、楼中楼预览依次往下，底部一排胶囊按钮（赞 / 回复）。
/// [nested] 是楼中楼里的单条回复，同一个排版收小一号。
class CommentTile extends StatelessWidget {
  const CommentTile({
    super.key,
    required this.comment,
    this.authorId = '',
    this.floor,
    this.onReply,
    this.onLike,
    this.onUser,
    this.onLink,
    this.onOpenImage,
    this.onLongPressImage,
    this.onOpenReplies,
    this.onLongPress,
    this.nested = false,
    this.showReplies = true,
    this.style = CommentStyle.card,
    this.spacing = 1,
    this.threadedStyle,
    this.isCommentBlocked,
  });

  final Comment comment;

  /// 微博作者 uid：用来在评论和回复上打「博主」标。
  final String authorId;

  /// 楼层号（详情页从 1 开始）。楼中楼的单条回复不显示。
  final int? floor;

  final VoidCallback? onReply;
  final VoidCallback? onLike;
  final ValueChanged<User>? onUser;
  final ValueChanged<String>? onLink;

  /// 点评论配图；长按出「看原图 / 存到相册」。
  final void Function(List<Pic> pics, int index)? onOpenImage;
  final void Function(List<Pic> pics, int index)? onLongPressImage;
  final VoidCallback? onOpenReplies;
  final VoidCallback? onLongPress;
  final bool nested;

  /// 一级评论是否内联楼中楼预览 /「查看全部 N 条回复」入口。
  ///
  /// 楼中楼整页顶部的那条原评论要关掉它：整页下面就是
  /// 「全部回复」列表，预览里的那几条回复会在页面上再出现一遍。
  final bool showReplies;

  /// 一级评论的排版；楼中楼里的单条回复固定用小卡片。
  final CommentStyle style;

  /// 外层列表可将 `commentThreaded` 订阅提升到循环外并传入，缺省时窄订阅该字段。
  final bool? threadedStyle;

  /// 线程预览里用于静默隐藏被屏蔽回复的判定（与详情页的屏蔽规则一致）。
  final bool Function(Comment comment)? isCommentBlocked;

  /// 评论区松紧（设置里的「行距与留白」，1.0 是默认那套）。
  ///
  /// 只缩放**纵向**的楼间距与楼内留白；字号、头像与横向内边距都不动，
  /// 所以拖到 160% 也不会把正文挤窄。
  final double spacing;

  bool get _isAuthor => authorId.isNotEmpty && comment.user?.id == authorId;

  @override
  Widget build(BuildContext context) {
    final threaded = threadedStyle ?? _threadedCommentsEnabled(context);
    // 楼中楼里的单条回复保持小卡片，只有一级评论跟随「评论区样式」。
    if (style == CommentStyle.merged && !nested) {
      return _buildMerged(context, threaded: threaded);
    }
    return _buildCard(context, threaded: threaded);
  }

  Widget _buildCard(BuildContext context, {required bool threaded}) {
    final nameStyle = context.tuneText(
      AppTextStyle.subheadline,
      FontCategory.author,
      emphasized: true,
      fontSize: nested ? 14 : 15,
      color: context.colorScheme.onSurface,
    );
    return Padding(
      padding: EdgeInsets.only(bottom: (nested ? 8 : 10) * spacing),
      child: HoboCard(
        fill: nested
            ? monetSubPostSurface(
                context.colorScheme,
                context.surfaceLevel.next,
                isM3: context.isM3,
                monetEnabled: _monetColorsEnabled(context),
              )
            : null,
        padding: EdgeInsets.fromLTRB(
          nested ? 12 : 14,
          (nested ? 10 : 12) * spacing,
          nested ? 12 : 14,
          (nested ? 6 : 6) * spacing,
        ),
        onLongPress: onLongPress,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _avatar(context),
                const SizedBox(width: 10),
                Expanded(
                  child: _nameRow(
                    context,
                    showMeta: true,
                    nameStyle: nameStyle,
                  ),
                ),
              ],
            ),
            SizedBox(height: (nested ? 6 : 8) * spacing),
            _content(context, threaded: threaded),
            SizedBox(height: 4 * spacing),
            _actions(context),
          ],
        ),
      ),
    );
  }

  /// 融合样式：没有卡片底，头像、昵称、正文、时间与点赞顺排，楼中楼收成一条圆角横条。
  /// 字号与卡片样式及主微博保持同一套层级（主微博 16pt > 评论 15pt > 楼中楼 14pt > 元信息 12pt）。
  Widget _buildMerged(BuildContext context, {required bool threaded}) {
    final scheme = context.colorScheme;
    final meta = _metaText();
    final replyTotal = comment.replyCount > 0
        ? comment.replyCount
        : comment.replies.length;
    final nameStyle = context.tuneText(
      AppTextStyle.subheadline,
      FontCategory.author,
      emphasized: true,
      fontSize: 15,
      color: scheme.onSurface,
    );
    final bodyStyle = context.tuneText(
      AppTextStyle.subheadline,
      FontCategory.comment,
      fontSize: 15,
      height: 1.45,
      color: scheme.onSurface,
    );
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onLongPress: onLongPress,
      child: Padding(
        padding: EdgeInsets.fromLTRB(0, 2 * spacing, 0, 16 * spacing),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _avatar(context, size: 36),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _nameRow(context, showMeta: false, nameStyle: nameStyle),
                  SizedBox(height: 5 * spacing),
                  _content(
                    context,
                    bodyStyle: bodyStyle,
                    inlineReplies: false,
                    threaded: threaded,
                  ),
                  SizedBox(height: 6 * spacing),
                  Row(
                    children: [
                      if (meta.isNotEmpty)
                        Expanded(
                          child: Text(
                            meta,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTextStyle.caption1
                                .of(context)
                                .copyWith(
                                  fontSize: 12,
                                  color: scheme.onSurfaceVariant,
                                ),
                          ),
                        )
                      else
                        const Spacer(),
                      const SizedBox(width: 8),
                      // 融合样式不该少能力：卡片有的「回复」这里也补齐，
                      // 两颗按钮都带固定计数位，所以在每一楼都停在同一列。
                      if (onReply != null) ...[
                        _MergedReplyButton(total: replyTotal, onTap: onReply!),
                        const SizedBox(width: 4),
                      ],
                      _MergedLikeButton(
                        likes: comment.likes,
                        liked: comment.liked,
                        onTap: onLike,
                      ),
                    ],
                  ),
                  if (showReplies &&
                      (replyTotal > 0 || comment.replies.isNotEmpty)) ...[
                    SizedBox(height: 8 * spacing),
                    // 与卡片样式同一份楼中楼预览：最多三行回复 +「查看全部 N 条回复」。
                    // 只拉到计数、还没拉到预览时，退回原来那条「查看全部」横条。
                    if (comment.replies.isNotEmpty)
                      if (threaded)
                        ThreadedPreviewList(
                          rootComment: comment,
                          onTap: onOpenReplies,
                          isCommentBlocked: isCommentBlocked,
                        )
                      else
                        _ReplyBlock(
                          replies: comment.replies,
                          total: replyTotal,
                          authorId: authorId,
                          onOpenReplies: onOpenReplies,
                          level: SurfaceLevel.page,
                        )
                    else if (onOpenReplies != null)
                      _RepliesBar(
                        total: replyTotal,
                        onPressed: onOpenReplies,
                        level: SurfaceLevel.page,
                      ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _avatar(BuildContext context, {double? size}) {
    final user = comment.user;
    final side = size ?? (nested ? 30.0 : 36.0);
    final url = user?.avatar ?? '';
    // 没头像的账号（以及设置里的预览样例）给一颗首字圆片，别留一个空洞。
    final Widget avatar = url.isEmpty
        ? Container(
            width: side,
            height: side,
            alignment: Alignment.center,
            decoration: ShapeDecoration(
              color: context.colorScheme.surfaceContainerHighest,
              shape: AppShape.full,
            ),
            child: Text(
              user != null && user.name.isNotEmpty
                  ? user.name.substring(0, 1)
                  : '评',
              style: TextStyle(
                fontSize: side * 0.4,
                fontWeight: FontWeight.w600,
                color: context.colorScheme.onSurfaceVariant,
              ),
            ),
          )
        : Avatar(url: url, size: side);
    if (user == null) return avatar;
    return GestureDetector(onTap: () => onUser?.call(user), child: avatar);
  }

  Widget _nameRow(
    BuildContext context, {
    required bool showMeta,
    TextStyle? nameStyle,
  }) {
    final scheme = context.colorScheme;
    final user = comment.user;
    final uid = user?.id ?? '';
    final displayName = remarkNameOf(
      context,
      uid,
      user?.name.isNotEmpty == true ? user!.name : '评论',
    );
    final hasRemark = hasRemarkOf(context, uid);
    final meta = _metaText();
    final style =
        nameStyle ??
        context.tuneText(
          AppTextStyle.subheadline,
          FontCategory.author,
          emphasized: true,
          fontSize: nested ? 14 : 15,
          color: scheme.onSurface,
        );
    return GestureDetector(
      onTap: user == null ? null : () => onUser?.call(user),
      behavior: HitTestBehavior.opaque,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Flexible(
                child: Text(
                  displayName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: style,
                ),
              ),
              if (hasRemark)
                AuthorRemarkMark(color: scheme.onSurfaceVariant),
              if (user != null && SexBadge.supports(user.sex)) ...[
                const SizedBox(width: 4),
                SexBadge(sex: user.sex, size: nested ? 10 : 11),
              ],
              if (user?.verified == true) ...[
                const SizedBox(width: 4),
                const VerifiedBadge(size: 13),
              ],
              if (user != null && user.membership != Membership.none) ...[
                const SizedBox(width: 4),
                MemberBadge(svip: user.membership == Membership.svip),
              ],
              if ((comment.fanBadge ?? user?.fanBadge) case final fanBadge?) ...[
                const SizedBox(width: 4),
                FanBadgeChip(badge: fanBadge, compact: nested),
              ],
              if (_isAuthor) ...[
                const SizedBox(width: 6),
                const _AuthorBadge(),
              ],
              if (comment.isTop) ...[
                const SizedBox(width: 6),
                const _MetaPillBadge(label: '置顶', highlight: true),
              ],
              if (comment.isLikedByAuthor) ...[
                const SizedBox(width: 6),
                const _MetaPillBadge(label: '博主赞过'),
              ],
            ],
          ),
          if (showMeta && meta.isNotEmpty) ...[
            const SizedBox(height: 3),
            Text(
              meta,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppTextStyle.caption1
                  .of(context)
                  .copyWith(fontSize: 12, color: scheme.onSurfaceVariant),
            ),
          ],
        ],
      ),
    );
  }

  Widget _content(
    BuildContext context, {
    TextStyle? bodyStyle,
    bool inlineReplies = true,
    bool threaded = false,
  }) {
    final scheme = context.colorScheme;
    final style =
        bodyStyle ??
        context.tuneText(
          AppTextStyle.subheadline,
          nested ? FontCategory.subcomment : FontCategory.comment,
          fontSize: nested ? 14 : 15,
          height: 1.45,
          color: scheme.onSurface,
        );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        WeiboText(
          html: comment.textHtml,
          style: style,
          onLink: onLink,
          maxLines: 40,
        ),
        if (comment.pics.isNotEmpty) ...[
          const SizedBox(height: 8),
          // 评论配图比正文小一号，长按也能存原图。
          PicGrid(
            pics: comment.pics,
            heroScope: comment.id.isNotEmpty ? 'c:${comment.id}' : null,
            onOpen: onOpenImage,
            onLongPress: onLongPressImage,
            hero: comment.id.isNotEmpty,
            maxWidthFactor: nested ? 0.6 : 0.78,
          ),
        ],
        if (!nested && comment.reply != null) ...[
          const SizedBox(height: 8),
          WeiboText(
            html: _replyHtml(comment.reply!),
            maxLines: 3,
            onLink: onLink,
            style: context.tuneText(
              AppTextStyle.footnote,
              FontCategory.subcomment,
              fontSize: 12.5,
              height: 1.4,
              color: scheme.onSurfaceVariant,
            ),
          ),
        ],
        if (showReplies &&
            inlineReplies &&
            !nested &&
            comment.replies.isNotEmpty) ...[
          const SizedBox(height: 8),
          if (threaded)
            ThreadedPreviewList(
              rootComment: comment,
              onTap: onOpenReplies,
              isCommentBlocked: isCommentBlocked,
            )
          else
            _ReplyBlock(
              replies: comment.replies,
              total: comment.replyCount,
              authorId: authorId,
              onOpenReplies: onOpenReplies,
            ),
        ] else if (showReplies &&
            inlineReplies &&
            !nested &&
            comment.replyCount > 0 &&
            onOpenReplies != null) ...[
          // 只有计数、预览还没拉到时，两种样式给同一个入口，不会一种有、一种没有。
          const SizedBox(height: 8),
          _RepliesBar(total: comment.replyCount, onPressed: onOpenReplies),
        ],
      ],
    );
  }

  Widget _actions(BuildContext context) {
    final scheme = context.colorScheme;
    // 「赞」与「回复」两颗按钮的宽度由固定计数位保证恒定：没有赞数、1 位、2 位
    // 都占同样宽度，所以「回复」在每一楼都停在同一列（TiebaFrosted 1.4.2 同款）。
    return Row(
      children: [
        _CommentAction(
          glyph: HoboGlyphs.like,
          label: '赞',
          count: comment.likes,
          active: comment.liked,
          activeColor: scheme.error,
          animateFill: true,
          onTap: onLike,
        ),
        const SizedBox(width: 10),
        _CommentAction(glyph: HoboGlyphs.comment, label: '回复', onTap: onReply),
      ],
    );
  }

  String _replyHtml(Comment reply) {
    final user = reply.user;
    final name = user?.name ?? '';
    final target = user != null && user.id.isNotEmpty
        ? '<a href="/u/${user.id}">@$name</a>'
        : (name.isNotEmpty ? '<a href="/n/$name">@$name</a>' : '');
    final body = reply.textHtml.isNotEmpty ? reply.textHtml : reply.plainText;
    return target.isEmpty ? body : '回复 $target：$body';
  }

  String _metaText() {
    final parts = <String>[
      if (floor != null && !nested) '$floor楼',
      if (comment.createdAt.isNotEmpty) formatWeiboTime(comment.createdAt),
      if (comment.source.isNotEmpty) comment.source,
      if (comment.region.isNotEmpty) '来自 ${comment.region}',
    ];
    return parts.where((part) => part.isNotEmpty).join(' · ');
  }
}

/// 计数位的固定宽度：没有计数、1 位、2 位都占同样横向空间。
///
/// 没有它，「赞」和「回复」会因为赞数位数不同而每楼错开几像素，
/// 一列看下来像没对齐（TiebaFrosted 1.4.2 的评论区对齐修法）。
const double _countSlotWidth = 18;

/// 数字展示：万/亿 这种短写法，避免长数字把按钮撑开。
String formatCountOf(int value) {
  if (value < 10000) return '$value';
  final wan = value / 10000;
  final text = wan >= 1000 ? wan.toStringAsFixed(0) : wan.toStringAsFixed(1);
  return '${text.endsWith('.0') ? text.substring(0, text.length - 2) : text}万';
}

class _CountSlot extends StatelessWidget {
  const _CountSlot({this.child});

  final Widget? child;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: _countSlotWidth,
      child: child == null
          ? null
          : Align(alignment: AlignmentDirectional.centerStart, child: child),
    );
  }
}

/// 楼层卡片底部那排胶囊按钮：图标 + 计数，激活时整颗变色。
class _CommentAction extends StatelessWidget {
  const _CommentAction({
    required this.glyph,
    required this.label,
    this.count = 0,
    this.active = false,
    this.animateFill = false,
    this.activeColor,
    this.onTap,
  });

  final Glyph glyph;
  final String label;

  /// 计数：0 也占住那个字位，别让按钮随数字位数变宽。
  final int count;
  final bool active;
  final bool animateFill;
  final Color? activeColor;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final color = active
        ? (activeColor ?? scheme.primary)
        : scheme.onSurfaceVariant;
    return PressScale(
      scale: 0.94,
      enabled: onTap != null,
      child: PressSurface(
        fill: const Color(0x00000000),
        shape: AppShape.full,
        onPressed: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 34, minWidth: 44),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconTheme.merge(
                  data: IconThemeData(size: 16, color: color),
                  child: !animateFill || context.disableAnimations
                      ? GlyphIcon(glyph, fill: active ? 1 : 0)
                      : AnimatedGlyph(glyph: glyph, filled: active),
                ),
                const SizedBox(width: 5),
                Text(
                  label,
                  style: AppTextStyle.footnote
                      .of(context)
                      .copyWith(
                        color: color,
                        fontWeight: active ? FontWeight.w600 : FontWeight.w400,
                      ),
                ),
                _CountSlot(
                  child: count > 0
                      ? Text(
                          formatCountOf(count),
                          maxLines: 1,
                          style: AppTextStyle.footnote
                              .of(context)
                              .copyWith(
                                color: color,
                                fontWeight: active
                                    ? FontWeight.w600
                                    : FontWeight.w400,
                              ),
                        )
                      : null,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 楼中楼卡片的底色：磨砂风格的灰调 Monet 取色（见 [monetSubPostSurface]）。
///
/// 浅色从亮一档的容器阶起调、深色不往更暗里压；叠加比例也压低，
/// 壁纸 Monet、自定义强调色与色相循环都会自动反映进来，但不会发深。
Color subPostMonetFill(
  ColorScheme scheme, {
  SurfaceLevel level = SurfaceLevel.card,
  bool isM3 = false,
  bool monetEnabled = true,
}) => monetSubPostSurface(
  scheme,
  level.next,
  isM3: isM3,
  monetEnabled: monetEnabled,
);

/// 楼中楼卡片的形状：圆角 + 中性细描边（磨砂面感，不再用主色勾边）。
/// 横条与展开后的块共用，保证是同一个面。
OutlinedBorder replyCardShape(ColorScheme scheme) => AppShape.all(AppCorner.md)
    .copyWith(
      side: BorderSide(
        color: scheme.outlineVariant.withValues(
          alpha: scheme.brightness == Brightness.dark ? 0.30 : 0.50,
        ),
        width: 0.8,
      ),
    );

/// 楼中楼预览：比卡片再深一档的圆角块，蓝名前缀，底部「查看全部 N 条回复」。
class _ReplyBlock extends StatelessWidget {
  const _ReplyBlock({
    required this.replies,
    required this.total,
    required this.authorId,
    this.onOpenReplies,
    this.level = SurfaceLevel.card,
  });

  final List<Comment> replies;
  final int total;
  final String authorId;
  final VoidCallback? onOpenReplies;

  /// 这一块铺在什么底色之上：卡片样式铺在卡面上（[SurfaceLevel.card]），
  /// 融合样式直接铺在页面底色上（[SurfaceLevel.page]）。
  ///
  /// 块色取的是这个层级的下一档。融合样式若仍按 card 起跳，浅色主题下
  /// `block` 与 `page` 是同一个颜色，看起来就像「楼中楼没有背景」。
  final SurfaceLevel level;

  @override
  Widget build(BuildContext context) {
    return SurfaceScope(
      level: level,
      child: Builder(
        builder: (context) {
          final scheme = context.colorScheme;
          // 磨砂风格：亮底上薄叠一层低彩度 Monet 容器色（不再用过深的容器阶）。
          final fill = subPostMonetFill(
            scheme,
            level: level,
            isM3: context.isM3,
            monetEnabled: _monetColorsEnabled(context),
          );
          final shape = replyCardShape(scheme);
          final bodyStyle = context.tuneText(
            AppTextStyle.subheadline,
            FontCategory.subcomment,
            fontSize: 14,
            height: 1.42,
            color: scheme.onSurface,
          );
          final nameStyle = context.tuneText(
            AppTextStyle.subheadline,
            FontCategory.author,
            emphasized: true,
            fontSize: 14,
            height: 1.42,
            color: scheme.primary,
          );
          // 撑满正文宽度：块里是几行长短不一的回复，按内容收缩的话每层卡片
          // 宽窄都不一样，一列看下来像没对齐。
          return SizedBox(
            width: double.infinity,
            // 底色两层保险：外层 DecoratedBox 直接画色，内层按压面只管水波/描边。
            // 这样即使 PressSurface 的填色被某个主题/动画吃掉，块也不会隐形。
            child: DecoratedBox(
              decoration: ShapeDecoration(color: fill, shape: shape),
              child: PressSurface(
                fill: fill,
                shape: shape,
                // 按压面默认是「围着内容收紧」的，这里要整块铺满、字从左边起排。
                childFills: true,
                onPressed: onOpenReplies,
                child: Padding(
                  padding: const EdgeInsets.all(10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (var i = 0; i < replies.take(3).length; i++) ...[
                        if (i > 0) const SizedBox(height: 6),
                        SizedBox(
                          width: double.infinity,
                          child: Text.rich(
                            TextSpan(
                              children: [
                                TextSpan(
                                  text: remarkNameOf(
                                    context,
                                    replies[i].user?.id ?? '',
                                    replies[i].user?.name ?? '',
                                  ),
                                  style: nameStyle,
                                ),
                                if (authorId.isNotEmpty &&
                                    replies[i].user?.id == authorId)
                                  TextSpan(
                                    text: ' 楼主',
                                    style: nameStyle.copyWith(
                                      fontSize:
                                          (nameStyle.fontSize ?? 14) * 0.82,
                                    ),
                                  ),
                                if ((replies[i].fanBadge ??
                                        replies[i].user?.fanBadge)
                                    case final subBadge?)
                                  WidgetSpan(
                                    alignment: PlaceholderAlignment.middle,
                                    child: Padding(
                                      padding: const EdgeInsets.only(left: 4),
                                      child: FanBadgeChip(
                                        badge: subBadge,
                                        compact: true,
                                      ),
                                    ),
                                  ),
                                if (replies[i].reply?.user?.name.isNotEmpty ==
                                    true)
                                  TextSpan(
                                    text:
                                        ' 回复 ${remarkNameOf(context, replies[i].reply!.user!.id, replies[i].reply!.user!.name)}',
                                    style: bodyStyle.copyWith(
                                      color: scheme.onSurfaceVariant,
                                    ),
                                  ),
                                TextSpan(text: '：', style: bodyStyle),
                                TextSpan(
                                  text: replies[i].plainText,
                                  style: bodyStyle,
                                ),
                              ],
                            ),
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.start,
                          ),
                        ),
                      ],
                      if (total > replies.take(3).length ||
                          replies.isEmpty) ...[
                        if (replies.isNotEmpty) const SizedBox(height: 6),
                        Text(
                          replies.isEmpty ? '查看 $total 条回复' : '查看全部 $total 条回复',
                          style: AppTextStyle.footnote
                              .of(context, emphasized: true)
                              .copyWith(color: scheme.primary),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _AuthorBadge extends StatelessWidget {
  const _AuthorBadge();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
      decoration: ShapeDecoration(
        color: context.colorScheme.primary.withValues(alpha: 0.14),
        shape: AppShape.xs,
      ),
      child: Text(
        '博主',
        style: AppTextStyle.caption2
            .of(context)
            .copyWith(
              fontSize: 9.5,
              height: 1.1,
              fontWeight: FontWeight.w600,
              color: context.colorScheme.primary,
            ),
      ),
    );
  }
}

class _MetaPillBadge extends StatelessWidget {
  const _MetaPillBadge({required this.label, this.highlight = false});

  final String label;
  final bool highlight;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
      decoration: ShapeDecoration(
        color: highlight
            ? scheme.primary.withValues(alpha: 0.14)
            : scheme.surfaceContainerHighest,
        shape: AppShape.xs,
      ),
      child: Text(
        label,
        style: AppTextStyle.caption2.of(context).copyWith(
          fontSize: 9.5,
          height: 1.1,
          fontWeight: FontWeight.w600,
          color: highlight ? scheme.primary : scheme.onSurfaceVariant,
        ),
      ),
    );
  }
}

/// 融合样式的回复：与点赞同一套「文字 + 固定计数位 + 图标」的排法。
class _MergedReplyButton extends StatelessWidget {
  const _MergedReplyButton({required this.total, required this.onTap});

  final int total;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = context.colorScheme.onSurfaceVariant;
    final style = AppTextStyle.caption1
        .of(context)
        .copyWith(fontSize: 12, color: color);
    return PressScale(
      scale: 0.94,
      child: PressSurface(
        fill: const Color(0x00000000),
        shape: AppShape.full,
        onPressed: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('回复', style: style),
              _CountSlot(
                child: total > 0
                    ? Text(formatCountOf(total), maxLines: 1, style: style)
                    : null,
              ),
              const SizedBox(width: 4),
              GlyphIcon(HoboGlyphs.comment, size: 16, color: color),
            ],
          ),
        ),
      ),
    );
  }
}

/// 融合样式的点赞：文字在前、拇指在后，贴在同一行右端（与 TiebaFrosted 一致）。
class _MergedLikeButton extends StatelessWidget {
  const _MergedLikeButton({
    required this.likes,
    required this.liked,
    this.onTap,
  });

  final int likes;
  final bool liked;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final color = liked ? scheme.error : scheme.onSurfaceVariant;
    return PressScale(
      scale: 0.94,
      enabled: onTap != null,
      child: PressSurface(
        fill: const Color(0x00000000),
        shape: AppShape.full,
        onPressed: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '赞',
                style: AppTextStyle.caption1
                    .of(context)
                    .copyWith(fontSize: 12, color: color),
              ),
              _CountSlot(
                child: likes > 0
                    ? Text(
                        formatCountOf(likes),
                        maxLines: 1,
                        style: AppTextStyle.caption1
                            .of(context, emphasized: liked)
                            .copyWith(fontSize: 12, color: color),
                      )
                    : null,
              ),
              const SizedBox(width: 4),
              if (context.disableAnimations)
                GlyphIcon(
                  HoboGlyphs.like,
                  size: 16,
                  color: color,
                  fill: liked ? 1 : 0,
                )
              else
                IconTheme(
                  data: IconThemeData(size: 16, color: color),
                  child: AnimatedGlyph(glyph: HoboGlyphs.like, filled: liked),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 融合样式的楼中楼入口：一条铺满的圆角横条，取代卡片里的预览块。
/// 「查看全部 N 条回复」入口：和展开后的楼中楼块**是同一张卡**——
/// 同底色、同描边、同圆角。这样预览数据没回来时看到的这一条，与拉到数据后
/// 展开的块是同一个面，不会出现「展开后底色不见了」。
class _RepliesBar extends StatelessWidget {
  const _RepliesBar({
    required this.total,
    this.onPressed,
    this.level = SurfaceLevel.card,
  });

  final int total;
  final VoidCallback? onPressed;

  /// 与 [_ReplyBlock] 同义：这一条铺在什么底色之上。
  final SurfaceLevel level;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final fill = subPostMonetFill(
      scheme,
      level: level,
      isM3: context.isM3,
      monetEnabled: _monetColorsEnabled(context),
    );
    final shape = replyCardShape(scheme);
    return SizedBox(
      width: double.infinity,
      child: DecoratedBox(
        decoration: ShapeDecoration(color: fill, shape: shape),
        child: PressSurface(
          fill: fill,
          shape: shape,
          onPressed: onPressed,
          childFills: true,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            child: Text(
              '查看全部 $total 条回复',
              style: AppTextStyle.footnote
                  .of(context, emphasized: true)
                  .copyWith(color: scheme.primary),
            ),
          ),
        ),
      ),
    );
  }
}

/// 多轨线程竖线色：固定中性灰 / 主题单色细线（浅 / 深 / OLED 纯黑均清晰克制）。
Color threadRailColor(BuildContext context, {bool highlighted = false}) {
  final scheme = context.colorScheme;
  if (highlighted) {
    return scheme.primary.withValues(alpha: 0.68);
  }
  final dark = scheme.brightness == Brightness.dark;
  return scheme.outlineVariant.withValues(alpha: dark ? 0.72 : 0.88);
}

/// 一级评论里的线程式楼中楼预览：用多轨细竖线表达父子层级，
/// 点击整块进入该楼层的全部回复页。
class ThreadedPreviewList extends StatelessWidget {
  const ThreadedPreviewList({
    super.key,
    required this.rootComment,
    this.isCommentBlocked,
    this.onTap,
  });

  final Comment rootComment;
  final bool Function(Comment comment)? isCommentBlocked;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final wide = MediaQuery.sizeOf(context).width >= 520;
    final rows = CommentTreeBuilder.buildPreviewThreadRows(
      previewComments: rootComment.replies,
      rootCommentId: rootComment.id,
      rootAuthor: rootComment.user,
      limit: 6,
      maxDepth: wide ? 5 : 4,
      isBlocked: isCommentBlocked,
    );
    final total = rootComment.replyCount > 0
        ? rootComment.replyCount
        : rootComment.replies.length;
    final railColor = threadRailColor(context);

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var i = 0; i < rows.length; i++)
            _PreviewThreadLine(
              row: rows[i],
              railColor: railColor,
              isLast: i == rows.length - 1 && total <= rows.length,
            ),
          if (total > rows.length || rows.isEmpty)
            Stack(
              children: [
                Padding(
                  padding: EdgeInsets.only(
                    left: 16,
                    top: rows.isNotEmpty ? 4 : 2,
                    bottom: 2,
                  ),
                  child: Text(
                    total > 0 ? '查看全部 $total 条回复 ›' : '查看全部回复 ›',
                    style: AppTextStyle.footnote
                        .of(context, emphasized: true)
                        .copyWith(color: scheme.primary),
                  ),
                ),
                Positioned(
                  left: 0,
                  top: 0,
                  bottom: 0,
                  child: SizedBox(
                    width: 10,
                    child: Center(
                      child: Container(
                        width: 1.5,
                        height: double.infinity,
                        color: railColor,
                      ),
                    ),
                  ),
                ),
              ],
            ),
        ],
      ),
    );
  }
}

class _PreviewThreadLine extends StatelessWidget {
  const _PreviewThreadLine({
    required this.row,
    required this.railColor,
    required this.isLast,
  });

  final PreviewThreadRow row;
  final Color railColor;
  final bool isLast;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final child = row.comment;
    final body = child.plainText;
    final displayText = body.isNotEmpty
        ? (child.pics.isNotEmpty ? '$body [图片]' : body)
        : (child.pics.isNotEmpty ? '[图片]' : '');
    final baseStyle = context.tuneText(
      AppTextStyle.footnote,
      FontCategory.subcomment,
      height: 1.4,
      color: scheme.onSurface,
    );
    final user = child.user;
    final displayName = remarkNameOf(
      context,
      user?.id ?? '',
      user?.name.isNotEmpty == true ? user!.name : '评论',
    );
    final replyTo = child.reply?.user;

    // 至少保留 1 根根竖线，表达「属于当前主评的子回复」；每深一级增加 1 根细竖线。
    final railCount = row.depth + 1;

    return Stack(
      children: [
        Padding(
          padding: EdgeInsets.only(
            left: railCount * 10.0 + 6,
            top: 2,
            bottom: isLast ? 2 : 5,
          ),
          child: Text.rich(
            TextSpan(
              style: baseStyle,
              children: [
                TextSpan(
                  text: displayName,
                  style: context.tuneText(
                    AppTextStyle.footnote,
                    FontCategory.author,
                    emphasized: true,
                    height: 1.4,
                    color: scheme.primary,
                  ),
                ),
                if (row.isFloorOwner)
                  TextSpan(
                    text: ' [楼主]',
                    style: AppTextStyle.caption1
                        .of(context, emphasized: true)
                        .copyWith(color: scheme.primary),
                  ),
                if (row.showReplyTo && replyTo != null)
                  TextSpan(
                    text:
                        ' ▸ ${remarkNameOf(context, replyTo.id, replyTo.name)}'
                        '${row.replyToIsFloorOwner ? ' [楼主]' : ''}',
                    style: baseStyle.copyWith(color: scheme.onSurfaceVariant),
                  ),
                TextSpan(text: '：$displayText'),
              ],
            ),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        Positioned(
          left: 0,
          top: 0,
          bottom: 0,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < railCount; i++)
                SizedBox(
                  width: 10,
                  height: double.infinity,
                  child: Center(
                    child: Container(
                      width: 1.5,
                      height: double.infinity,
                      color: railColor,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
