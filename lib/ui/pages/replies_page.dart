import 'dart:async';

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../core/comment_tree.dart';
import '../../data/block_rules.dart';
import '../../data/models.dart';
import '../../data/repo.dart';
import '../../data/settings.dart';
import '../routes.dart';
import '../widgets/comment_tile.dart';
import '../widgets/common.dart';
import '../widgets/glyphs.dart';
import '../widgets/image_actions.dart';
import '../widgets/reply_sheet.dart';
import '../widgets/threaded_comment.dart';

/// 楼中楼：一层评论下的全部回复。
class RepliesPage extends StatefulWidget {
  const RepliesPage({
    super.key,
    required this.statusId,
    required this.mid,
    required this.comment,
    this.status,
    this.authorId = '',
    this.focusReplyId,
    this.resolveRoot = false,
  });

  final String statusId;
  final String mid;
  final Comment comment;

  /// 评论所属的原微博。通知直达时即使楼层评论还在回源，也能生成评论长图。
  final Status? status;
  final String authorId;

  /// 从回复通知进来时要定位的那条楼中楼回复 id。
  final String? focusReplyId;

  /// [comment] 只是带 id 的占位（从通知直接进楼中楼时没有楼层正文），
  /// 需要本页回源拉取这条楼层评论的完整内容。
  final bool resolveRoot;

  @override
  State<RepliesPage> createState() => _RepliesPageState();
}

class _RepliesPageState extends State<RepliesPage> {
  static const int _autoFetchCap = 100;
  static const Duration _autoFetchDelay = Duration(milliseconds: 150);

  final List<Comment> _replies = [];
  final Set<String> _collapsedIds = {};
  final List<String> _focusStack = [];
  late Comment _root = widget.comment;
  String _maxId = '0';
  int _maxIdType = 0;
  int _total = 0;
  bool _loading = true;
  bool _loadingMore = false;
  bool _atEnd = false;
  bool _autoFetching = false;
  double _autoFetchProgress = 0;
  int _loadGeneration = 0;
  int _lastMaxDepth = CommentTreeBuilder.phoneMaxDepth;
  bool _anchorFocusApplied = false;
  bool _didInitialTargetLookup = false;

  /// 楼中楼排序方式：默认按时间（与微博 `buildComments?fetch_level=1` 一致），
  /// 切到「按热度」时不再使用线程式评论区，避免打散热度排行。
  CommentSort _sort = CommentSort.time;

  /// 连续几页没有新回复：游标翻页的页与页之间会重叠，一页全重复不算到底。
  int _dryMore = 0;
  String? _error;

  /// 目标回复的锚点：带 focusReplyId 进来时挂到那一条回复块上。
  final GlobalKey _targetReplyKey = GlobalKey();
  bool _didFocusReply = false;
  int _focusRetries = 0;

  /// 楼层评论是否已经拉到完整内容（resolveRoot 为 false 时天然就是完整的）。
  bool _rootReady = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  /// 从通知直接进楼中楼时没有楼层正文：回源翻几页顶层评论把这一层找出来。
  Future<void> _resolveRoot() async {
    if (!widget.resolveRoot || _rootReady) return;
    final target = _root.id;
    final repo = context.read<Repo>();
    try {
      var page = await repo.comments(widget.statusId, mid: widget.mid);
      Comment? found = _findRoot(page.items, target);
      var pages = 0;
      while (found == null &&
          mounted &&
          pages < 4 &&
          page.maxId.isNotEmpty &&
          page.maxId != '0') {
        pages++;
        page = await repo.comments(
          widget.statusId,
          mid: widget.mid,
          maxId: page.maxId,
          maxIdType: page.maxIdType,
          page: pages + 1,
        );
        found = _findRoot(page.items, target);
      }
      if (!mounted) return;
      setState(() {
        if (found != null) _root = found;
        _rootReady = found != null;
      });
    } on Object {
      // 楼层没拉到不影响看回复：只是顶部不显示楼层评论块。
      if (mounted) setState(() => _rootReady = false);
    }
  }

  Comment? _findRoot(List<Comment> items, String target) {
    for (final c in items) {
      if (c.id == target) return c;
    }
    return null;
  }

  BlockMatcher _blockMatcher() {
    try {
      return context.read<BlockList>().matcher;
    } on Object {
      return BlockMatcher.empty;
    }
  }

  double _computeAutoProgress(int loadedCount) {
    final total = _root.replyCount > 0
        ? _root.replyCount.clamp(1, _autoFetchCap)
        : _autoFetchCap;
    return (loadedCount / total).clamp(0.0, 1.0);
  }

  bool _isThreadedActive(Settings settings) =>
      _sort == CommentSort.time && settings.commentThreaded;

  /// 线程模式下后台节流拉齐最多 100 条，避免深层回复因为只加载了第一页
  /// 而被当成孤儿挂到顶层。失败时静默保留已加载内容，仍可手动翻页。
  Future<void> _autoFillThreadPages(int generation) async {
    if (!mounted || generation != _loadGeneration) return;
    if (!_isThreadedActive(context.read<Settings>())) return;
    setState(() {
      _autoFetching = true;
      _autoFetchProgress = _computeAutoProgress(_replies.length);
    });
    try {
      while (mounted &&
          generation == _loadGeneration &&
          _sort == CommentSort.time &&
          !_atEnd &&
          _maxId.isNotEmpty &&
          _replies.length < _autoFetchCap) {
        await Future<void>.delayed(_autoFetchDelay);
        if (!mounted ||
            generation != _loadGeneration ||
            _sort != CommentSort.time) {
          break;
        }
        final prevMax = _maxId;
        final page = await context.read<Repo>().commentReplies(
          widget.comment.id,
          uid: widget.authorId,
          sort: _sort,
          maxId: prevMax,
          maxIdType: _maxIdType,
        );
        if (!mounted ||
            generation != _loadGeneration ||
            _sort != CommentSort.time) {
          break;
        }
        final seen = {for (final c in _replies) c.id};
        var added = 0;
        setState(() {
          for (final item in page.items) {
            if (seen.add(item.id)) {
              _replies.add(item);
              added++;
            }
          }
          _dryMore = added == 0 ? _dryMore + 1 : 0;
          _maxId = page.maxId;
          _maxIdType = page.maxIdType;
          if (page.nextPage > 0) _total = page.nextPage;
          _atEnd =
              page.items.isEmpty ||
              _dryMore >= 2 ||
              page.maxId.isEmpty ||
              page.maxId == prevMax;
          _autoFetchProgress = _atEnd
              ? 1.0
              : _computeAutoProgress(_replies.length);
        });
      }
    } on Object {
      // 后台自动拉齐失败时静默停下。
    } finally {
      if (mounted && generation == _loadGeneration) {
        setState(() {
          _autoFetching = false;
          _autoFetchProgress = _atEnd
              ? 1.0
              : _computeAutoProgress(_replies.length);
        });
      }
    }
  }

  void _applyAnchorExpandAndFocus(String anchorId) {
    final matcher = _blockMatcher();
    final tree = CommentTreeBuilder.build(
      rawComments: _replies,
      rootCommentId: _root.id,
      rootAuthor: _root.user,
      orderBy: 'score',
      maxVisualDepth: _lastMaxDepth,
      isBlocked: matcher.isActive ? matcher.shouldBlockComment : null,
    );
    final ancestors = tree.ancestorsById[anchorId];
    if (ancestors != null) {
      _collapsedIds.removeAll(ancestors);
    }
    _collapsedIds.remove(anchorId);
    if (!_anchorFocusApplied) {
      _anchorFocusApplied = true;
      final neededFocus = tree.focusStackForAnchor(
        anchorId,
        maxVisualDepth: _lastMaxDepth,
      );
      if (neededFocus.isNotEmpty) {
        _focusStack
          ..clear()
          ..addAll(neededFocus);
      }
    }
  }

  Future<void> _load({bool more = false}) async {
    if (more && (_loadingMore || _atEnd || _autoFetching)) return;
    if (!more) _loadGeneration++;
    final generation = _loadGeneration;
    final sort = _sort;
    setState(() {
      if (more) {
        _loadingMore = true;
      } else {
        _loading = true;
        _error = null;
        _autoFetching = false;
        _autoFetchProgress = 0;
        _focusStack.clear();
        _anchorFocusApplied = false;
      }
    });
    if (!more) await _resolveRoot();
    if (!mounted || generation != _loadGeneration || sort != _sort) return;
    try {
      final prevMax = _maxId;
      final page = await context.read<Repo>().commentReplies(
        widget.comment.id,
        uid: widget.authorId,
        sort: sort,
        maxId: more ? prevMax : null,
        maxIdType: _maxIdType,
      );
      if (!mounted || generation != _loadGeneration || sort != _sort) return;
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
      if (!more) {
        if (!_didInitialTargetLookup) {
          _didInitialTargetLookup = true;
          // 目标回复可能在后几页；找到后等它布局出来再定位。
          await _loadUntilTargetReply();
          _scheduleFocusReply();
        }
        if (mounted && generation == _loadGeneration && sort == _sort) {
          final threaded = _isThreadedActive(context.read<Settings>());
          final target = widget.focusReplyId ?? '';
          if (threaded && target.isNotEmpty) {
            _applyAnchorExpandAndFocus(target);
          }
          if (threaded &&
              !_atEnd &&
              _maxId.isNotEmpty &&
              _replies.length < _autoFetchCap) {
            unawaited(_autoFillThreadPages(generation));
          }
        }
      }
    } on Object catch (e) {
      if (!mounted || generation != _loadGeneration || sort != _sort) return;
      setState(() {
        _error = e.toString();
        _loading = false;
        _loadingMore = false;
      });
    }
  }

  void _switchSort(CommentSort sort) {
    if (sort == _sort) return;
    setState(() {
      _sort = sort;
      _replies.clear();
      _maxId = '0';
      _maxIdType = 0;
      _dryMore = 0;
      _atEnd = false;
      _error = null;
      _loading = true;
      _loadingMore = false;
      _autoFetching = false;
      _autoFetchProgress = 0;
      _focusStack.clear();
      _collapsedIds.clear();
      _anchorFocusApplied = false;
    });
    unawaited(_load());
  }

  Future<void> _loadUntilTargetReply() async {
    final target = widget.focusReplyId ?? '';
    if (target.isEmpty) return;
    var pages = 0;
    while (mounted &&
        pages < 4 &&
        !_atEnd &&
        !_loadingMore &&
        !_replies.any((r) => r.id == target)) {
      pages++;
      await _load(more: true);
    }
  }

  void _scheduleFocusReply() {
    final target = widget.focusReplyId ?? '';
    if (target.isEmpty || _didFocusReply) return;
    _focusRetries = 0;
    WidgetsBinding.instance.addPostFrameCallback((_) => _tryFocusReply());
  }

  void _tryFocusReply() {
    if (!mounted || _didFocusReply) return;
    final target = widget.focusReplyId ?? '';
    if (target.isEmpty || !_replies.any((r) => r.id == target)) return;
    final anchorContext = _targetReplyKey.currentContext;
    final anchor = anchorContext?.findRenderObject();
    if (anchorContext == null || anchor == null || !anchor.attached) {
      if (_focusRetries < 20) {
        _focusRetries++;
        WidgetsBinding.instance.addPostFrameCallback((_) => _tryFocusReply());
        WidgetsBinding.instance.scheduleFrame();
      }
      return;
    }
    final viewport = RenderAbstractViewport.maybeOf(anchor);
    final scrollable = Scrollable.maybeOf(anchorContext);
    if (viewport == null || scrollable == null) return;
    final position = scrollable.position;
    if (!position.hasPixels || !position.hasViewportDimension) return;
    _didFocusReply = true;
    // 顶栏浮在滚动内容上方：把目标回复对齐到顶栏下沿，再留 4dp。
    final topChrome = context.appBarInset + 4;
    final reveal = viewport.getOffsetToReveal(anchor, 0.0).offset;
    final offset = (reveal - topChrome)
        .clamp(position.minScrollExtent, position.maxScrollExtent)
        .toDouble();
    final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    unawaited(
      position.animateTo(
        offset,
        duration: reduceMotion
            ? Duration.zero
            : const Duration(milliseconds: 240),
        curve: Curves.easeOutCubic,
      ),
    );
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
      targetComment: target,
    );
    if (result == null || !mounted) return;
    final rawCreated = result.comment;
    // 服务端偶尔不回填 reply_comment；线程模式下本地补上父节点，
    // 保证新回复原地插在刚才点「回复」的那条下面，而不是跑到顶层。
    final created =
        rawCreated != null && target.id != _root.id && rawCreated.reply == null
        ? rawCreated.copyWith(rootId: _root.id, reply: target)
        : rawCreated;
    if (created != null) {
      setState(() {
        _replies.insert(0, created);
        if (_total < _replies.length) _total = _replies.length;
        if (_isThreadedActive(context.read<Settings>())) {
          _collapsedIds.remove(target.id);
          final matcher = _blockMatcher();
          final tree = CommentTreeBuilder.build(
            rawComments: _replies,
            rootCommentId: _root.id,
            rootAuthor: _root.user,
            orderBy: 'score',
            maxVisualDepth: _lastMaxDepth,
            isBlocked: matcher.isActive ? matcher.shouldBlockComment : null,
          );
          final ancestors = tree.ancestorsById[created.id];
          if (ancestors != null) {
            _collapsedIds.removeAll(ancestors);
          }
        }
      });
    } else {
      _load();
    }
    showHoboToast(context, result.alsoReposted ? '回复已发送并转发' : '回复已发送');
  }

  void _toggleThreadedMode(bool currentThreaded) {
    if (_sort != CommentSort.time) return;
    final next = !currentThreaded;
    context.read<Settings>().applyCommentThreaded(next);
    if (!next) {
      _loadGeneration++;
      setState(() {
        _autoFetching = false;
        _focusStack.clear();
      });
    } else if (!_atEnd &&
        _maxId.isNotEmpty &&
        _replies.length < _autoFetchCap &&
        !_autoFetching) {
      unawaited(_autoFillThreadPages(_loadGeneration));
    }
  }

  void _toggleCollapse(String commentId) {
    setState(() {
      if (!_collapsedIds.add(commentId)) {
        _collapsedIds.remove(commentId);
      }
    });
  }

  void _collapseAncestor(String ancestorId) {
    setState(() => _collapsedIds.add(ancestorId));
  }

  void _enterFocus(String commentId) {
    setState(() {
      _focusStack.add(commentId);
      _collapsedIds.remove(commentId);
    });
  }

  void _popFocus() {
    if (_focusStack.isEmpty) return;
    setState(() => _focusStack.removeLast());
  }

  void _clearFocus() {
    if (_focusStack.isEmpty) return;
    setState(_focusStack.clear);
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
        _focusStack.removeWhere((id) => id == target.id);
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
    final settings = context.watch<Settings>();
    final threaded = _isThreadedActive(settings);
    final commentStyle = settings.commentStyle;
    final commentSpacing = settings.commentSpacing;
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
    final focusReplyId = widget.focusReplyId ?? '';
    final focusId = _focusStack.isNotEmpty ? _focusStack.last : null;

    return LayoutBuilder(
      builder: (context, constraints) {
        final maxDepth = CommentTreeBuilder.maxDepthForWidth(
          constraints.maxWidth,
        );
        _lastMaxDepth = maxDepth;
        final tree = threaded
            ? CommentTreeBuilder.build(
                rawComments: _replies,
                rootCommentId: _root.id,
                rootAuthor: _root.user,
                orderBy: 'score',
                maxVisualDepth: maxDepth,
                collapsedIds: _collapsedIds,
                focusCommentId: focusId,
                isBlocked: matcher.isActive ? matcher.shouldBlockComment : null,
              )
            : null;
        final focusComment = tree?.focusComment;
        final total = _total > 0 ? _total : _root.replyCount;
        final replyCount = threaded
            ? (total > tree!.visibleCount ? total : tree.visibleCount)
            : (total > visibleReplies.length ? total : visibleReplies.length);

        Widget buildReplyTile(int index) {
          final reply = visibleReplies[index];
          final isTarget = focusReplyId.isNotEmpty && reply.id == focusReplyId;
          return CommentTile(
            key: isTarget
                ? _targetReplyKey
                : ValueKey(reply.id.isEmpty ? 'r$index' : reply.id),
            comment: reply,
            authorId: widget.authorId,
            nested: true,
            style: commentStyle,
            spacing: commentSpacing,
            threadedStyle: false,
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
              status: widget.status,
              statusId: widget.statusId,
            ),
            onReply: () => _replyTo(reply),
            onLike: () => _likeComment(reply),
          );
        }

        Widget buildTopComment(Comment comment, {required bool isRoot}) {
          return CommentTile(
            key: ValueKey(
              isRoot ? 'replies-root' : 'thread-focus-${comment.id}',
            ),
            comment: comment,
            authorId: widget.authorId,
            // 整页下面就是全部回复，原评论里再摆一遍预览会重复。
            showReplies: false,
            style: commentStyle,
            spacing: commentSpacing,
            threadedStyle: false,
            onUser: (user) => openUser(context, user),
            onLink: (url) => handleLink(context, url),
            onOpenImage: (pics, index) =>
                openImages(context, pics: pics, index: index),
            onLongPressImage: (pics, index) =>
                showImageActions(context, pics: pics, index: index),
            onLongPress: () => showCommentActions(
              context,
              comment,
              onReply: () => _replyTo(comment),
              isOwn: ownUid.isNotEmpty && ownUid == comment.user?.id,
              onDelete: isRoot
                  ? () => _deleteReply(comment, isRoot: true)
                  : () => _deleteReply(comment),
              status: widget.status,
              statusId: widget.statusId,
            ),
            onReply: () => _replyTo(comment),
            onLike: () => _likeComment(comment),
          );
        }

        Widget buildThreadEntry(int index) {
          final entry = tree!.entries[index];
          if (entry is ContinueThreadEntry) {
            return ContinueThreadTile(
              key: ValueKey('continue-thread-${entry.parentComment.id}'),
              entry: entry,
              merged: commentStyle == CommentStyle.merged,
              onCollapseAncestor: _collapseAncestor,
              onContinue: () => _enterFocus(entry.parentComment.id),
            );
          }
          final item = entry as ThreadedCommentItem;
          final comment = item.comment;
          final isTarget =
              focusReplyId.isNotEmpty && comment.id == focusReplyId;
          final tile = ThreadedCommentTile(
            key: ValueKey('threaded-comment-${comment.id}'),
            item: item,
            merged: commentStyle == CommentStyle.merged,
            authorId: widget.authorId,
            highlighted: isTarget,
            onToggleCollapse: () => _toggleCollapse(comment.id),
            onCollapseAncestor: _collapseAncestor,
            onLike: () => _likeComment(comment),
            onReply: () => _replyTo(comment),
            onUser: (user) => openUser(context, user),
            onLink: (url) => handleLink(context, url),
            onMoreTap: () => showCommentActions(
              context,
              comment,
              onReply: () => _replyTo(comment),
              isOwn: ownUid.isNotEmpty && ownUid == comment.user?.id,
              onDelete: () => _deleteReply(comment),
              status: widget.status,
              statusId: widget.statusId,
            ),
            onImageTap: (pics, index) =>
                openImages(context, pics: pics, index: index),
            onLongPressImage: (pics, index) =>
                showImageActions(context, pics: pics, index: index),
          );
          if (!isTarget) return tile;
          return KeyedSubtree(key: _targetReplyKey, child: tile);
        }

        return PopScope(
          canPop: _focusStack.isEmpty,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop && _focusStack.isNotEmpty) _popFocus();
          },
          child: HoboPage(
            title: focusComment != null ? '对话分支' : '共 $replyCount 条回复',
            leading: const HoboBackButton(),
            body: CustomScrollView(
              slivers: [
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(
                    16,
                    pageTopInset(context),
                    16,
                    0,
                  ),
                  sliver: SliverToBoxAdapter(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (focusComment != null) ...[
                          Row(
                            children: [
                              PressSurface(
                                fill: const Color(0x00000000),
                                shape: AppShape.all(
                                  context.corner(AppCorner.sm),
                                ),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 4,
                                ),
                                onPressed: _popFocus,
                                child: Text(
                                  '← 返回上一层',
                                  style: AppTextStyle.footnote
                                      .of(context)
                                      .copyWith(
                                        fontSize: 13,
                                        color: context.colorScheme.primary,
                                      ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              if (_focusStack.length >= 2)
                                PressSurface(
                                  fill: const Color(0x00000000),
                                  shape: AppShape.all(
                                    context.corner(AppCorner.sm),
                                  ),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                    vertical: 4,
                                  ),
                                  onPressed: _clearFocus,
                                  child: Text(
                                    '回到主评论',
                                    style: AppTextStyle.footnote
                                        .of(context)
                                        .copyWith(
                                          fontSize: 13,
                                          color: context.colorScheme.primary,
                                        ),
                                  ),
                                ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          buildTopComment(focusComment, isRoot: false),
                        ] else if (!widget.resolveRoot || _rootReady)
                          // 被回复的那一层评论放在最上面；从通知直接进楼中楼时，
                          // 楼层正文还没拉回来（或没找到）就先不摆空块。
                          buildTopComment(_root, isRoot: true),
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 10),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  focusComment != null ? '当前分支回复' : '全部回复',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: AppTextStyle.headline
                                      .of(context)
                                      .copyWith(
                                        fontSize: 15,
                                        color: context.colorScheme.onSurface,
                                      ),
                                ),
                              ),
                              if (_loadingMore || _autoFetching) ...[
                                const ActivityIndicator(size: 14),
                                const SizedBox(width: 6),
                              ],
                              if (_sort == CommentSort.time) ...[
                                PressSurface(
                                  key: const ValueKey(
                                    'toggle-threaded-comments',
                                  ),
                                  fill: const Color(0x00000000),
                                  shape: AppShape.all(
                                    context.corner(AppCorner.sm),
                                  ),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 5,
                                    vertical: 4,
                                  ),
                                  onPressed: () =>
                                      _toggleThreadedMode(threaded),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      GlyphIcon(
                                        HoboGlyphs.comment,
                                        size: 14,
                                        color: context.colorScheme.primary,
                                      ),
                                      const SizedBox(width: 3),
                                      Text(
                                        threaded ? '线程' : '平铺',
                                        style: AppTextStyle.footnote
                                            .of(context)
                                            .copyWith(
                                              fontSize: 13,
                                              color:
                                                  context.colorScheme.primary,
                                            ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 2),
                              ],
                              PressSurface(
                                key: const ValueKey('toggle-replies-sort'),
                                fill: const Color(0x00000000),
                                shape: AppShape.all(
                                  context.corner(AppCorner.sm),
                                ),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 5,
                                  vertical: 4,
                                ),
                                onPressed: () => _switchSort(
                                  _sort == CommentSort.hot
                                      ? CommentSort.time
                                      : CommentSort.hot,
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    GlyphIcon(
                                      Glyphs.sort,
                                      size: 14,
                                      color: context.colorScheme.primary,
                                    ),
                                    const SizedBox(width: 3),
                                    Text(
                                      _sort == CommentSort.hot ? '按热度' : '按时间',
                                      style: AppTextStyle.footnote
                                          .of(context)
                                          .copyWith(
                                            fontSize: 13,
                                            color: context.colorScheme.primary,
                                          ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 2),
                              PressSurface(
                                fill: const Color(0x00000000),
                                shape: AppShape.all(
                                  context.corner(AppCorner.sm),
                                ),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 5,
                                  vertical: 4,
                                ),
                                onPressed: () => openStatusById(
                                  context,
                                  widget.statusId,
                                  widget.mid,
                                ),
                                child: Text(
                                  '查看原微博',
                                  style: AppTextStyle.footnote
                                      .of(context)
                                      .copyWith(
                                        fontSize: 13,
                                        color: context.colorScheme.primary,
                                      ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (_autoFetching)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(2),
                              child: LinearProgressIndicator(
                                value: _autoFetchProgress,
                                minHeight: 2,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                if (_loading && _replies.isEmpty)
                  const SliverToBoxAdapter(
                    child: Padding(
                      padding: EdgeInsets.symmetric(vertical: 24),
                      child: Center(child: ActivityIndicator(size: 22)),
                    ),
                  )
                else if (threaded
                    ? tree!.entries.isEmpty
                    : visibleReplies.isEmpty)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 24),
                      child: Center(
                        child: Text(
                          _error ?? (_replies.isEmpty ? '还没有回复' : '回复已被屏蔽规则隐藏'),
                          style: AppTextStyle.footnote
                              .of(context)
                              .copyWith(
                                color: context.colorScheme.onSurfaceVariant,
                              ),
                        ),
                      ),
                    ),
                  )
                else if (threaded && focusReplyId.isEmpty)
                  SliverPadding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    sliver: SliverList.builder(
                      itemCount: tree!.entries.length,
                      itemBuilder: (context, index) => buildThreadEntry(index),
                    ),
                  )
                else if (threaded)
                  // 线程模式带目标回复进来时同样整列构建，保证深层目标已挂载
                  // 并拿得到锚点，否则 SliverList 懒构建会一直停在顶部。
                  SliverPadding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    sliver: SliverToBoxAdapter(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (var i = 0; i < tree!.entries.length; i++)
                            buildThreadEntry(i),
                        ],
                      ),
                    ),
                  )
                else if (focusReplyId.isEmpty)
                  SliverPadding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    sliver: SliverList.builder(
                      itemCount: visibleReplies.length,
                      itemBuilder: (context, index) => buildReplyTile(index),
                    ),
                  )
                else
                  // 带目标回复进来时整列一次性构建：SliverList 懒构建会让屏幕外的
                  // 目标回复块根本没挂载，拿不到锚点也就滚不过去。
                  SliverPadding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    sliver: SliverToBoxAdapter(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (var i = 0; i < visibleReplies.length; i++)
                            buildReplyTile(i),
                        ],
                      ),
                    ),
                  ),
                if (_replies.isNotEmpty && !_atEnd && !_autoFetching)
                  SliverToBoxAdapter(
                    child: Center(
                      child: TextButton(
                        onPressed: _loadingMore
                            ? null
                            : () => _load(more: true),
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
                          style: AppTextStyle.caption1
                              .of(context)
                              .copyWith(
                                color: context.colorScheme.onSurfaceVariant,
                              ),
                        ),
                      ),
                    ),
                  ),
                const SliverToBoxAdapter(child: SizedBox(height: 24)),
              ],
            ),
          ),
        );
      },
    );
  }
}
