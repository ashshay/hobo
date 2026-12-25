import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../data/block_rules.dart';
import '../../data/models.dart';
import '../../data/repo.dart';
import '../../data/settings.dart';
import '../routes.dart';
import '../widgets/comment_tile.dart';
import '../widgets/common.dart';
import '../widgets/image_actions.dart';
import '../widgets/reply_sheet.dart';

/// 楼中楼：一层评论下的全部回复。
class RepliesPage extends StatefulWidget {
  const RepliesPage({
    super.key,
    required this.statusId,
    required this.mid,
    required this.comment,
    this.authorId = '',
  });

  final String statusId;
  final String mid;
  final Comment comment;
  final String authorId;

  @override
  State<RepliesPage> createState() => _RepliesPageState();
}

class _RepliesPageState extends State<RepliesPage> {
  final List<Comment> _replies = [];
  late Comment _root = widget.comment;
  String _maxId = '0';
  int _maxIdType = 0;
  int _total = 0;
  bool _loading = true;
  bool _loadingMore = false;
  bool _atEnd = false;

  /// 连续几页没有新回复：游标翻页的页与页之间会重叠，一页全重复不算到底。
  int _dryMore = 0;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load({bool more = false}) async {
    if (more && (_loadingMore || _atEnd)) return;
    setState(() {
      if (more) {
        _loadingMore = true;
      } else {
        _loading = true;
        _error = null;
      }
    });
    try {
      final prevMax = _maxId;
      final page = await context.read<Repo>().commentReplies(
        widget.comment.id,
        uid: widget.authorId,
        maxId: more ? prevMax : null,
        maxIdType: _maxIdType,
      );
      if (!mounted) return;
      var added = page.items.length;
      setState(() {
        if (more) {
          added = appendUnique(_replies, page.items, (comment) => comment.id);
          _dryMore = added == 0 ? _dryMore + 1 : 0;
        } else {
          _dryMore = 0;
          _replies
            ..clear()
            ..addAll(page.items);
        }
        _maxId = page.maxId;
        _maxIdType = page.maxIdType;
        if (page.nextPage > 0) _total = page.nextPage;
        _atEnd =
            page.items.isEmpty ||
            _dryMore >= 2 ||
            page.maxId.isEmpty ||
            (more && page.maxId == prevMax);
        _loading = false;
        _loadingMore = false;
      });
    } on Object catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
        _loadingMore = false;
      });
    }
  }

  Future<void> _replyTo(Comment target) async {
    final pseudoStatus = Status(
      id: widget.statusId,
      mid: widget.mid,
      textHtml: _root.textHtml,
      createdAt: '',
      source: '',
      user: _root.user,
    );
    final result = await showReplySheet(
      context,
      mode: ReplySheetMode.reply,
      status: pseudoStatus,
      targetComment: target.id == _root.id ? target : _root,
    );
    if (result == null || !mounted) return;
    final created = result.comment;
    if (created != null) {
      setState(() {
        _replies.insert(0, created);
        _total = _replies.length;
      });
    } else {
      _load();
    }
    showHoboToast(context, result.alsoReposted ? '回复已发送并转发' : '回复已发送');
  }

  /// 楼中楼和顶上那条被回复的评论共用同一套点赞逻辑：先乐观更新，
  /// 失败时把原值放回去。之前这里的 CommentTile 没有传 onLike，
  /// 按钮画出来了但点下去什么都不发生。
  Future<void> _likeComment(Comment target) async {
    final repo = context.read<Repo>();
    final next = !target.liked;
    final updated = target.copyWith(
      liked: next,
      likes: target.likes + (next ? 1 : -1),
    );
    final previousRoot = _root;
    final previousReplies = List<Comment>.of(_replies);
    setState(() {
      if (target.id == _root.id) {
        _root = updated;
      } else {
        final index = _replies.indexWhere((r) => r.id == target.id);
        if (index >= 0) _replies[index] = updated;
      }
    });
    try {
      await repo.likeComment(target.id, liked: target.liked);
    } on Object catch (e) {
      if (!mounted) return;
      setState(() {
        _root = previousRoot;
        _replies
          ..clear()
          ..addAll(previousReplies);
      });
      showHoboToast(context, e.toString(), level: BannerLevel.error);
    }
  }

  Future<void> _deleteReply(Comment target, {bool isRoot = false}) async {
    final ok = await showHoboConfirm(
      context,
      title: '删除这条评论？',
      message: '删除后无法恢复',
      confirmText: '删除',
      destructive: true,
    );
    if (ok != true || !mounted) return;
    try {
      await context.read<Repo>().deleteComment(target.id);
      if (!mounted) return;
      if (isRoot) {
        showHoboToast(context, '评论已删除');
        Navigator.of(context).pop();
        return;
      }
      setState(() {
        _replies.removeWhere((r) => r.id == target.id);
        if (_total > 0) _total -= 1;
      });
      showHoboToast(context, '回复已删除');
    } on Object catch (e) {
      if (!mounted) return;
      showHoboToast(context, '删除失败：$e', level: BannerLevel.error);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ownUid = context.read<Repo>().session?.uid ?? '';
    final total = _total > 0 ? _total : _root.replyCount;
    final (:commentStyle, :commentSpacing) = context.select<
      Settings,
      ({CommentStyle commentStyle, double commentSpacing})
    >((s) => (commentStyle: s.commentStyle, commentSpacing: s.commentSpacing));
    BlockMatcher matcher = BlockMatcher.empty;
    try {
      matcher = context.watch<BlockList>().matcher;
    } on Object {
      matcher = BlockMatcher.empty;
    }
    final visibleReplies = matcher.isActive
        ? [
            for (final r in _replies)
              if (!matcher.shouldBlockComment(r)) r,
          ]
        : _replies;
    return HoboPage(
      title: '共 $total 条回复',
      leading: const HoboBackButton(),
      body: CustomScrollView(
        slivers: [
          SliverPadding(
            padding: EdgeInsets.fromLTRB(16, pageTopInset(context), 16, 0),
            sliver: SliverList(
              delegate: SliverChildListDelegate([
                // 被回复的那一层评论放在最上面。
                CommentTile(
                  comment: _root,
                  authorId: widget.authorId,
                  // 整页下面就是全部回复，原评论里再摆一遍预览会重复。
                  showReplies: false,
                  style: commentStyle,
                  spacing: commentSpacing,
                  onUser: (user) => openUser(context, user),
                  onLink: (url) => handleLink(context, url),
                  onOpenImage: (pics, index) =>
                      openImages(context, pics: pics, index: index),
                  onLongPressImage: (pics, index) =>
                      showImageActions(context, pics: pics, index: index),
                  onLongPress: () => showCommentActions(
                    context,
                    _root,
                    onReply: () => _replyTo(_root),
                    isOwn: ownUid.isNotEmpty &&
                        ownUid == _root.user?.id,
                    onDelete: () =>
                        _deleteReply(_root, isRoot: true),
                  ),
                  onReply: () => _replyTo(_root),
                  onLike: () => _likeComment(_root),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  child: Row(
                    children: [
                      Text(
                        '全部回复',
                        style: AppTextStyle.headline.of(context).copyWith(
                          fontSize: 15,
                          color: context.colorScheme.onSurface,
                        ),
                      ),
                      const Spacer(),
                      if (_loadingMore) const ActivityIndicator(size: 14),
                    ],
                  ),
                ),
              ]),
            ),
          ),
          if (_loading && _replies.isEmpty)
            const SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.symmetric(vertical: 24),
                child: Center(child: ActivityIndicator(size: 22)),
              ),
            )
          else if (visibleReplies.isEmpty)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 24),
                child: Center(
                  child: Text(
                    _error ?? (_replies.isEmpty ? '还没有回复' : '回复已被屏蔽规则隐藏'),
                    style: AppTextStyle.footnote.of(context).copyWith(
                      color: context.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              sliver: SliverList.builder(
                itemCount: visibleReplies.length,
                itemBuilder: (context, index) {
                  final reply = visibleReplies[index];
                  return CommentTile(
                    key: ValueKey(reply.id.isEmpty ? 'r$index' : reply.id),
                    comment: reply,
                    authorId: widget.authorId,
                    nested: true,
                    style: commentStyle,
                    spacing: commentSpacing,
                    onUser: (user) => openUser(context, user),
                    onLink: (url) => handleLink(context, url),
                    onOpenImage: (pics, index) =>
                        openImages(context, pics: pics, index: index),
                    onLongPressImage: (pics, index) =>
                        showImageActions(context, pics: pics, index: index),
                    onLongPress: () => showCommentActions(
                      context,
                      reply,
                      onReply: () => _replyTo(reply),
                      isOwn: ownUid.isNotEmpty && ownUid == reply.user?.id,
                      onDelete: () => _deleteReply(reply),
                    ),
                    onReply: () => _replyTo(reply),
                    onLike: () => _likeComment(reply),
                  );
                },
              ),
            ),
          if (_replies.isNotEmpty && !_atEnd)
            SliverToBoxAdapter(
              child: Center(
                child: TextButton(
                  onPressed: _loadingMore ? null : () => _load(more: true),
                  child: const Text('加载更多回复'),
                ),
              ),
            ),
          if (_atEnd && _replies.isNotEmpty)
            SliverToBoxAdapter(
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    '没有更多回复了',
                    style: AppTextStyle.caption1.of(context).copyWith(
                      color: context.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
            ),
          const SliverToBoxAdapter(child: SizedBox(height: 24)),
        ],
      ),
    );
  }
}
