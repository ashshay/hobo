import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import '../../core/comment_tree.dart';
import '../../data/font_scale.dart';
import '../../data/models.dart';
import '../font_tuning.dart';
import '../theme.dart';
import 'author_remark.dart';
import 'comment_tile.dart';
import 'glyphs.dart';
import 'press_scale.dart';
import 'remote_image.dart';
import 'status_card.dart' show PicGrid;
import 'weibo_text.dart';

/// 每列多轨祖先竖线的点击热区宽度（dp）。
const double threadRailWidth = 14.0;

/// 线程竖线实际绘制粗细（dp）。
const double threadRailThickness = 1.5;

Widget _wrapThreadRowSurface({
  required BuildContext context,
  required ThreadGroupPosition position,
  required bool merged,
  required bool highlighted,
  required Widget child,
}) {
  final scheme = context.colorScheme;
  final isLastInGroup =
      position == ThreadGroupPosition.last ||
      position == ThreadGroupPosition.single;
  final isFirstInGroup =
      position == ThreadGroupPosition.first ||
      position == ThreadGroupPosition.single;

  if (merged) {
    final content = highlighted
        ? ColoredBox(
            color: Color.alphaBlend(
              scheme.primary.withValues(
                alpha: scheme.brightness == Brightness.dark ? 0.14 : 0.08,
              ),
              context.pageFill,
            ),
            child: child,
          )
        : child;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        content,
        if (isLastInGroup)
          Padding(
            padding: const EdgeInsets.only(top: 4, bottom: 4),
            child: Container(
              height: 0.5,
              color: scheme.outlineVariant.withValues(alpha: 0.45),
            ),
          ),
      ],
    );
  }

  final radiusValue = context.isM3 ? M3Corner.md : AppCorner.lg;
  final topRadius = isFirstInGroup ? Radius.circular(radiusValue) : Radius.zero;
  final bottomRadius = isLastInGroup
      ? Radius.circular(radiusValue)
      : Radius.zero;
  final cardBg = context.cardFill;
  final fill = highlighted
      ? Color.alphaBlend(
          scheme.primary.withValues(
            alpha: scheme.brightness == Brightness.dark ? 0.14 : 0.08,
          ),
          cardBg,
        )
      : cardBg;
  final borderRadius = BorderRadius.only(
    topLeft: topRadius,
    topRight: topRadius,
    bottomLeft: bottomRadius,
    bottomRight: bottomRadius,
  );

  return Padding(
    padding: EdgeInsets.only(bottom: isLastInGroup ? 10 : 0),
    child: DecoratedBox(
      decoration: BoxDecoration(color: fill, borderRadius: borderRadius),
      child: ClipRRect(
        borderRadius: borderRadius,
        child: Stack(
          children: [
            child,
            if (highlighted)
              Positioned(
                left: 0,
                top: 0,
                bottom: 0,
                width: 3,
                child: ColoredBox(color: scheme.primary),
              ),
            if (!isLastInGroup)
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                height: 0.5,
                child: ColoredBox(
                  color: scheme.outlineVariant.withValues(alpha: 0.35),
                ),
              ),
          ],
        ),
      ),
    ),
  );
}

/// 多轨祖先竖线区：每列对应一个祖先分支，点击任意一列直接折叠该祖先整棵子树。
class ThreadRailGutter extends StatelessWidget {
  const ThreadRailGutter({
    super.key,
    required this.ancestorIds,
    required this.onCollapseAncestor,
    this.leftPadding = 0,
    this.highlightId,
  });

  final List<String> ancestorIds;
  final ValueChanged<String>? onCollapseAncestor;
  final double leftPadding;
  final String? highlightId;

  @override
  Widget build(BuildContext context) {
    if (ancestorIds.isEmpty) {
      return SizedBox(width: leftPadding);
    }
    return Padding(
      padding: EdgeInsets.only(left: leftPadding),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < ancestorIds.length; i++)
            _RailColumn(
              key: ValueKey('thread-rail-${ancestorIds[i]}-col-$i'),
              ancestorId: ancestorIds[i],
              highlighted: highlightId == ancestorIds[i],
              onTap: onCollapseAncestor == null
                  ? null
                  : () {
                      HapticFeedback.selectionClick();
                      onCollapseAncestor!(ancestorIds[i]);
                    },
            ),
        ],
      ),
    );
  }
}

class _RailColumn extends StatelessWidget {
  const _RailColumn({
    super.key,
    required this.ancestorId,
    required this.highlighted,
    this.onTap,
  });

  final String ancestorId;
  final bool highlighted;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final lineColor = threadRailColor(context, highlighted: highlighted);
    return Semantics(
      button: onTap != null,
      label: '折叠上层回复',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: SizedBox(
          width: threadRailWidth,
          child: Center(
            child: Container(width: threadRailThickness, color: lineColor),
          ),
        ),
      ),
    );
  }
}

/// 多轨线程式楼中楼回复行（支持展开态、紧凑折叠态、点击竖线折上层、点击本体折自身）。
class ThreadedCommentTile extends StatelessWidget {
  const ThreadedCommentTile({
    super.key,
    required this.item,
    required this.merged,
    required this.onToggleCollapse,
    required this.onCollapseAncestor,
    required this.onLike,
    required this.onReply,
    required this.onUser,
    required this.onLink,
    this.onMoreTap,
    this.onImageTap,
    this.onLongPressImage,
    this.authorId = '',
    this.highlighted = false,
  });

  final ThreadedCommentItem item;
  final bool merged;
  final VoidCallback onToggleCollapse;
  final ValueChanged<String> onCollapseAncestor;
  final VoidCallback onLike;
  final VoidCallback onReply;
  final ValueChanged<User> onUser;
  final ValueChanged<String> onLink;
  final VoidCallback? onMoreTap;
  final void Function(List<Pic> pics, int index)? onImageTap;
  final void Function(List<Pic> pics, int index)? onLongPressImage;

  /// 微博作者 uid：用来在回复上打「博主」标。
  final String authorId;
  final bool highlighted;

  bool get _isAuthor {
    final uid = item.comment.user?.id ?? '';
    return authorId.isNotEmpty && uid == authorId;
  }

  @override
  Widget build(BuildContext context) {
    final row = item.isCollapsed
        ? _buildCollapsedBody(context)
        : _buildExpandedBody(context);

    return _wrapThreadRowSurface(
      context: context,
      position: item.groupPosition,
      merged: merged,
      highlighted: highlighted,
      child: row,
    );
  }

  Widget _buildCollapsedBody(BuildContext context) {
    final scheme = context.colorScheme;
    final comment = item.comment;
    final summary = comment.plainText.trim().isNotEmpty
        ? comment.plainText.trim().replaceAll('\n', ' ')
        : (comment.pics.isNotEmpty ? '[图片/表情]' : '');
    final gutterLeft = merged ? 4.0 : 8.0;
    final isLast =
        item.groupPosition == ThreadGroupPosition.last ||
        item.groupPosition == ThreadGroupPosition.single;
    final isFirst =
        item.groupPosition == ThreadGroupPosition.first ||
        item.groupPosition == ThreadGroupPosition.single;
    final hiddenTotal = item.hiddenDescendantCount;
    final user = comment.user;
    final displayName = remarkNameOf(
      context,
      user?.id ?? '',
      user?.name.isNotEmpty == true ? user!.name : '评论',
    );

    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ThreadRailGutter(
            ancestorIds: item.ancestorIds,
            onCollapseAncestor: onCollapseAncestor,
            leftPadding: gutterLeft,
          ),
          Expanded(
            child: Semantics(
              button: true,
              label: '展开回复',
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  HapticFeedback.selectionClick();
                  onToggleCollapse();
                },
                onLongPress: onMoreTap == null
                    ? null
                    : () {
                        HapticFeedback.mediumImpact();
                        onMoreTap!();
                      },
                child: Padding(
                  padding: EdgeInsets.fromLTRB(
                    item.ancestorIds.isEmpty ? (merged ? 2 : 4) : 4,
                    isFirst ? 10 : 8,
                    merged ? 4 : 12,
                    isLast ? 10 : 8,
                  ),
                  child: Row(
                    children: [
                      Avatar(url: user?.avatar ?? '', size: 20),
                      const SizedBox(width: 6),
                      Flexible(
                        flex: 0,
                        child: Text(
                          displayName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: context.tuneText(
                            AppTextStyle.caption1,
                            FontCategory.author,
                            emphasized: true,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                      if (item.isFloorOwner) ...[
                        const SizedBox(width: 4),
                        const _ThreadBadge(label: '楼主'),
                      ],
                      if (summary.isNotEmpty) ...[
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            summary,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTextStyle.caption1
                                .of(context)
                                .copyWith(
                                  color: scheme.onSurfaceVariant.withValues(
                                    alpha: 0.78,
                                  ),
                                ),
                          ),
                        ),
                      ] else
                        const Spacer(),
                      const SizedBox(width: 6),
                      DecoratedBox(
                        decoration: ShapeDecoration(
                          color: scheme.primary.withValues(alpha: 0.12),
                          shape: styleShape(
                            context,
                            AppCorner.full,
                            isFull: true,
                          ),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 2,
                          ),
                          child: Text(
                            hiddenTotal > 0 ? '+$hiddenTotal' : '已折叠',
                            style: AppTextStyle.caption2
                                .of(context, emphasized: true)
                                .copyWith(color: scheme.primary),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildExpandedBody(BuildContext context) {
    final scheme = context.colorScheme;
    final comment = item.comment;
    final user = comment.user;
    final displayName = remarkNameOf(
      context,
      user?.id ?? '',
      user?.name.isNotEmpty == true ? user!.name : '评论',
    );
    final likeColor = comment.liked ? scheme.primary : scheme.onSurfaceVariant;
    final timeMeta = joinMeta([
      formatWeiboTime(comment.createdAt),
      comment.source,
      comment.region,
    ]);
    final avatarSize = item.depth == 0 ? 30.0 : 24.0;
    final gutterLeft = merged ? 4.0 : 8.0;
    final isFirst =
        item.groupPosition == ThreadGroupPosition.first ||
        item.groupPosition == ThreadGroupPosition.single;
    final isLast =
        item.groupPosition == ThreadGroupPosition.last ||
        item.groupPosition == ThreadGroupPosition.single;
    final contentLeft = item.ancestorIds.isEmpty ? (merged ? 2.0 : 4.0) : 6.0;
    final replyTo = comment.reply?.user;

    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ThreadRailGutter(
            ancestorIds: item.ancestorIds,
            onCollapseAncestor: onCollapseAncestor,
            leftPadding: gutterLeft,
          ),
          Expanded(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {
                HapticFeedback.selectionClick();
                onToggleCollapse();
              },
              onLongPress: onMoreTap == null
                  ? null
                  : () {
                      HapticFeedback.mediumImpact();
                      onMoreTap!();
                    },
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  contentLeft,
                  isFirst ? 11 : 9,
                  merged ? 4 : 12,
                  isLast ? 8 : 6,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        GestureDetector(
                          onTap: user == null ? null : () => onUser(user),
                          child: Avatar(
                            url: user?.avatar ?? '',
                            size: avatarSize,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Row(
                            children: [
                              Flexible(
                                child: GestureDetector(
                                  onTap: user == null
                                      ? null
                                      : () => onUser(user),
                                  child: Text(
                                    displayName,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: context.tuneText(
                                      AppTextStyle.footnote,
                                      FontCategory.author,
                                      emphasized: true,
                                      color: scheme.onSurface,
                                    ),
                                  ),
                                ),
                              ),
                              if (_isAuthor) ...[
                                const SizedBox(width: 5),
                                const _ThreadBadge(label: '博主'),
                              ],
                              if (item.isFloorOwner) ...[
                                const SizedBox(width: 5),
                                const _ThreadBadge(label: '楼主'),
                              ],
                              if (comment.isTop) ...[
                                const SizedBox(width: 5),
                                _ThreadBadge(label: '置顶', color: scheme.error),
                              ],
                              if (item.showReplyTo && replyTo != null) ...[
                                const SizedBox(width: 5),
                                Flexible(
                                  child: Text(
                                    item.replyToIsFloorOwner
                                        ? '▸ ${remarkNameOf(context, replyTo.id, replyTo.name)} [楼主]'
                                        : '▸ ${remarkNameOf(context, replyTo.id, replyTo.name)}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: AppTextStyle.caption1
                                        .of(context)
                                        .copyWith(
                                          color: scheme.onSurfaceVariant,
                                        ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                        if (onMoreTap != null) ...[
                          const SizedBox(width: 2),
                          SizedBox(
                            width: 28,
                            height: 22,
                            child: IconButton(
                              onPressed: onMoreTap,
                              tooltip: '更多操作',
                              iconSize: 15,
                              padding: EdgeInsets.zero,
                              icon: GlyphIcon(
                                HoboGlyphs.more,
                                size: 15,
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    if (comment.textHtml.trim().isNotEmpty) ...[
                      const SizedBox(height: 5),
                      WeiboText(
                        html: comment.textHtml,
                        style: context.tuneText(
                          AppTextStyle.subheadline,
                          FontCategory.subcomment,
                          height: 1.46,
                          color: scheme.onSurface,
                        ),
                        onLink: onLink,
                        maxLines: 80,
                      ),
                    ] else if (comment.pics.isEmpty) ...[
                      const SizedBox(height: 5),
                      Text(
                        '[图片/表情]',
                        style: context.tuneText(
                          AppTextStyle.subheadline,
                          FontCategory.subcomment,
                          height: 1.46,
                          color: scheme.onSurface,
                        ),
                      ),
                    ],
                    if (comment.pics.isNotEmpty) ...[
                      const SizedBox(height: 7),
                      PicGrid(
                        pics: comment.pics,
                        heroScope: comment.id.isNotEmpty
                            ? 'c:${comment.id}'
                            : null,
                        onOpen: onImageTap,
                        onLongPress: onLongPressImage,
                        hero: comment.id.isNotEmpty,
                        maxWidthFactor: 0.78,
                      ),
                    ],
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            timeMeta,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTextStyle.caption1
                                .of(context)
                                .copyWith(color: scheme.onSurfaceVariant),
                          ),
                        ),
                        const SizedBox(width: 6),
                        _ThreadAction(
                          label: '回复',
                          glyph: HoboGlyphs.comment,
                          color: scheme.onSurfaceVariant,
                          onTap: onReply,
                        ),
                        const SizedBox(width: 2),
                        _ThreadAction(
                          label: comment.likes > 0
                              ? formatCount(comment.likes)
                              : '赞',
                          glyph: HoboGlyphs.like,
                          color: likeColor,
                          active: comment.liked,
                          onTap: onLike,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ThreadAction extends StatelessWidget {
  const _ThreadAction({
    required this.label,
    required this.glyph,
    required this.color,
    required this.onTap,
    this.active = false,
  });

  final String label;
  final Glyph glyph;
  final Color color;
  final VoidCallback onTap;
  final bool active;

  @override
  Widget build(BuildContext context) {
    return PressScale(
      scale: 0.94,
      child: PressSurface(
        fill: const Color(0x00000000),
        shape: styleShape(context, AppCorner.full, isFull: true),
        onPressed: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              GlyphIcon(glyph, size: 14, color: color, fill: active ? 1 : 0),
              const SizedBox(width: 4),
              Text(
                label,
                style: AppTextStyle.caption1
                    .of(context, emphasized: active)
                    .copyWith(color: color),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ThreadBadge extends StatelessWidget {
  const _ThreadBadge({required this.label, this.color});

  final String label;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final tint = color ?? scheme.primary;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
      decoration: ShapeDecoration(
        color: tint.withValues(alpha: 0.14),
        shape: AppShape.xs,
      ),
      child: Text(
        label,
        style: AppTextStyle.caption2
            .of(context)
            .copyWith(
              fontSize: 9.5,
              height: 1.1,
              fontWeight: FontWeight.w600,
              color: tint,
            ),
      ),
    );
  }
}

/// 深层嵌套超过舒适宽度上限时展示的「继续查看此对话 ›」钻取入口。
class ContinueThreadTile extends StatelessWidget {
  const ContinueThreadTile({
    super.key,
    required this.entry,
    required this.merged,
    required this.onCollapseAncestor,
    required this.onContinue,
  });

  final ContinueThreadEntry entry;
  final bool merged;
  final ValueChanged<String> onCollapseAncestor;
  final VoidCallback onContinue;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final gutterLeft = merged ? 4.0 : 8.0;
    final row = IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ThreadRailGutter(
            ancestorIds: entry.ancestorIds,
            onCollapseAncestor: onCollapseAncestor,
            leftPadding: gutterLeft,
          ),
          Expanded(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onContinue,
              child: Padding(
                padding: EdgeInsets.fromLTRB(6, 8, merged ? 4 : 12, 10),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      entry.hiddenCount > 0
                          ? '继续查看此对话 (${entry.hiddenCount} 条) ›'
                          : '继续查看此对话 ›',
                      style: AppTextStyle.footnote
                          .of(context, emphasized: true)
                          .copyWith(color: scheme.primary),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );

    return _wrapThreadRowSurface(
      context: context,
      position: entry.groupPosition,
      merged: merged,
      highlighted: false,
      child: row,
    );
  }
}
