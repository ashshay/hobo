import 'dart:async';

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../data/block_rules.dart';
import '../../data/models.dart';
import '../../data/repo.dart';
import '../../data/settings.dart';
import '../../data/store.dart';
import '../../data/translator.dart';
import '../routes.dart';
import '../theme.dart' show formatCount, statusSurface;
import '../widgets/capsule.dart';
import '../widgets/comment_tile.dart';
import '../widgets/common.dart';
import '../widgets/copy_dialog.dart';
import '../widgets/glyphs.dart';
import '../widgets/image_actions.dart';
import '../widgets/refresh.dart';
import '../widgets/remote_image.dart';
import '../widgets/reply_sheet.dart';
import '../widgets/status_card.dart';

enum _DetailTab { comments, reposts, likes }

/// 微博详情：正文 + 评论（热门 / 按时间两套排序）。
class DetailPage extends StatefulWidget {
  const DetailPage({
    super.key,
    required this.statusId,
    this.mid = '',
    this.status,
    this.initialDraft,
    this.focusComments = false,
    this.focusCommentId,
    this.focusRootCommentId,
  });

  final String statusId;
  final String mid;

  /// 列表里已经有的那一条：先铺出来再回源，平板分栏点开右栏不会是白的。
  final Status? status;

  /// 从草稿箱点进来继续编辑的评论 / 回复 / 转发草稿。
  final Draft? initialDraft;

  /// 从列表点「评论」进来：打开后直接滚到评论区顶部，而不是停在正文。
  final bool focusComments;

  /// 从消息页点评论通知进来：打开后滚到这一条评论的位置。
  final String? focusCommentId;

  /// 目标评论是楼中楼回复时，它所属的顶层评论（楼层）id：
  /// 详情页找到这一楼后自动打开楼中楼，并定位到 [focusCommentId]。
  final String? focusRootCommentId;

  @override
  State<DetailPage> createState() => _DetailPageState();
}

class _DetailPageState extends State<DetailPage> {
  final List<Comment> _comments = [];
  Status? _status;
  String? _translatedStatus;
  bool _translatingStatus = false;
  bool _loading = true;
  bool _loadingComments = true;
  bool _loadingMore = false;
  bool _end = false;
  String? _error;
  String _maxId = '';
  int _maxIdType = 0;
  int _page = 1;

  /// 连续几页没有一条新评论。热门 / 按时间翻页时页与页会重叠，
  /// 一页全重复不代表真到底了，给两页机会再收尾。
  int _dryMore = 0;
  CommentSort _sort = CommentSort.hot;
  _DetailTab _tab = _DetailTab.comments;

  // 转发列表分页状态。
  final List<Status> _reposts = [];
  bool _repostsLoaded = false;
  bool _loadingReposts = false;
  bool _repostsEnd = false;
  int _repostsPage = 1;
  String? _repostsError;

  // 赞列表分页状态。
  final List<AttitudeItem> _likes = [];
  bool _likesLoaded = false;
  bool _loadingLikes = false;
  bool _likesEnd = false;
  int _likesPage = 1;
  String? _likesError;

  /// 评论区请求序号：切排序 / 下拉刷新会开新请求，旧请求晚回来时整包丢掉，
  /// 不能拿「按热度」的结果盖到「按时间」的列表上。
  int _commentsRequest = 0;
  bool _draftOpened = false;
  final ValueNotifier<bool> _fabExtended = ValueNotifier<bool>(true);
  double _lastScrollPixels = 0;

  @override
  void dispose() {
    _fabExtended.dispose();
    super.dispose();
  }

  bool _onScrollNotification(ScrollNotification n) {
    if (n.metrics.axis != Axis.vertical) return false;
    final pixels = n.metrics.pixels;
    final delta = pixels - _lastScrollPixels;
    _lastScrollPixels = pixels;
    if (pixels <= 24) {
      if (!_fabExtended.value) _fabExtended.value = true;
    } else if (delta > 8 && _fabExtended.value) {
      _fabExtended.value = false;
    } else if (delta < -8 && !_fabExtended.value) {
      _fabExtended.value = true;
    }
    return false;
  }

  @override
  void initState() {
    super.initState();
    // 有列表带过来的这条就立刻显示，加载态只留给真正什么都没有的时候。
    final prefill = widget.status;
    if (prefill != null) {
      _status = prefill;
      _loading = false;
    }
    try {
      _sort = context.read<Settings>().defaultCommentSort;
    } on Object {
      _sort = CommentSort.hot;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadAll());
  }

  Future<void> _toggleTranslateStatus(Status status) async {
    if (_translatedStatus != null) {
      setState(() => _translatedStatus = null);
      return;
    }
    if (_translatingStatus) return;
    setState(() => _translatingStatus = true);
    try {
      final result = await Translator.translate(
        status.plainText,
        repo: context.read<Repo>(),
        settings: context.read<Settings>(),
      );
      if (!mounted) return;
      setState(() => _translatedStatus = result);
    } on Object catch (e) {
      if (mounted) {
        showHoboToast(
          context,
          '翻译失败：$e（可在设置里配置翻译引擎）',
          level: BannerLevel.warning,
        );
      }
    } finally {
      if (mounted) setState(() => _translatingStatus = false);
    }
  }

  Future<void> _loadAll() async {
    await Future.wait([
      _loadStatus(),
      _loadComments(),
      if (_tab == _DetailTab.reposts) _loadReposts(),
      if (_tab == _DetailTab.likes) _loadLikes(),
    ]);
    await _loadUntilTargetComment();
    _maybeOpenInitialDraft();
    _scheduleFocusComments();
  }

  /// 消息页点某条评论进来时，目标评论可能不在第一页，继续翻页把它找出来
  /// （最多翻 4 页，找不到就退回停在评论区顶部）。
  /// 要在顶层评论里找的目标：楼中楼回复找它所属的楼层，否则直接找评论本身。
  String get _focusLookupId {
    final root = widget.focusRootCommentId ?? '';
    if (root.isNotEmpty && root != '0') return root;
    return widget.focusCommentId ?? '';
  }

  Future<void> _loadUntilTargetComment() async {
    final target = _focusLookupId;
    if (target.isEmpty) return;
    var pages = 0;
    while (mounted &&
        pages < 4 &&
        !_end &&
        !_loadingComments &&
        !_comments.any((c) => c.id == target)) {
      pages++;
      await _loadComments(more: true);
    }
  }

  /// 评论区锚点：从列表点「评论」进来时滚到这颗胶囊（评论 / 转发 / 赞）顶端。
  final GlobalKey _commentsAnchor = GlobalKey();

  /// 目标评论的锚点：带 focusCommentId 进来时挂到那一条评论块上。
  final GlobalKey _targetCommentKey = GlobalKey();
  bool _didFocusComments = false;
  int _focusRetries = 0;

  bool get _wantsFocusComments =>
      widget.focusComments ||
      (widget.focusCommentId ?? '').isNotEmpty ||
      (widget.focusRootCommentId ?? '').isNotEmpty;

  /// 滚到目标评论 / 评论区顶部，只做一次；等评论布局完成后才滚。
  void _scheduleFocusComments() {
    if (!_wantsFocusComments || _didFocusComments) return;
    _focusRetries = 0;
    WidgetsBinding.instance.addPostFrameCallback((_) => _tryFocusComments());
  }

  void _tryFocusComments() {
    if (!mounted || _didFocusComments) return;
    final rootId = widget.focusRootCommentId ?? '';
    BuildContext? anchorContext;
    if (rootId.isNotEmpty && rootId != '0') {
      // 楼中楼回复：先找到它所属的楼层，再打开楼中楼并定位到那条回复。
      final floor = _comments.indexWhere((c) => c.id == rootId);
      if (floor >= 0) {
        _didFocusComments = true;
        final root = _comments[floor];
        openReplies(
          context,
          statusId: widget.statusId,
          mid: _status?.mid ?? widget.mid,
          comment: root,
          status: _status,
          authorId: _status?.user?.id ?? '',
          focusReplyId: widget.focusCommentId,
        );
        return;
      }
      // 楼层没找到（被删 / 被过滤）：退回停在评论区顶部。
      anchorContext = _commentsAnchor.currentContext;
    } else {
      final targetId = widget.focusCommentId ?? '';
      // 有目标评论且它确实在这一列里：等它的块挂载后再取锚点；
      // 实在挂不上（被屏蔽规则隐藏等）就退回评论区顶部。
      if (targetId.isNotEmpty && _comments.any((c) => c.id == targetId)) {
        anchorContext = _targetCommentKey.currentContext;
        if (anchorContext == null && _focusRetries < 20) {
          _focusRetries++;
          WidgetsBinding.instance.addPostFrameCallback(
            (_) => _tryFocusComments(),
          );
          WidgetsBinding.instance.scheduleFrame();
          return;
        }
      }
      anchorContext ??= _commentsAnchor.currentContext;
    }
    final anchor = anchorContext?.findRenderObject();
    if (anchorContext == null || anchor == null || !anchor.attached) return;
    final viewport = RenderAbstractViewport.maybeOf(anchor);
    final scrollable = Scrollable.maybeOf(anchorContext);
    if (viewport == null || scrollable == null) return;
    final position = scrollable.position;
    if (!position.hasPixels || !position.hasViewportDimension) return;
    _didFocusComments = true;
    // 详情页顶栏是浮在滚动内容上方的（body 从 y=0 开始，顶栏占掉 appBarInset），
    // 直接 ensureVisible(alignment: 0) 会把锚点顶到顶栏后面、内容被遮掉半截；
    // 这里把锚点对齐到顶栏下沿，再留 4dp 间距。
    final topChrome = context.appBarInset + 4;
    final reveal = viewport.getOffsetToReveal(anchor, 0.0).offset;
    final target = (reveal - topChrome)
        .clamp(position.minScrollExtent, position.maxScrollExtent)
        .toDouble();
    final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    unawaited(
      position.animateTo(
        target,
        duration: reduceMotion
            ? Duration.zero
            : const Duration(milliseconds: 240),
        curve: Curves.easeOutCubic,
      ),
    );
  }

  void _switchDetailTab(_DetailTab tab) {
    if (tab == _tab) return;
    setState(() => _tab = tab);
    if (tab == _DetailTab.reposts && !_repostsLoaded) {
      unawaited(_loadReposts());
    } else if (tab == _DetailTab.likes && !_likesLoaded) {
      unawaited(_loadLikes());
    }
  }

  Future<void> _loadReposts({bool more = false}) async {
    if (more && (_loadingReposts || _repostsEnd)) return;
    final repo = context.read<Repo>();
    final nextPage = more ? _repostsPage + 1 : 1;
    setState(() {
      _loadingReposts = true;
      if (!more) _repostsError = null;
    });
    try {
      final res = await repo.repostsTimeline(
        widget.statusId,
        page: nextPage,
        force: !more,
      );
      if (!mounted) return;
      setState(() {
        _repostsLoaded = true;
        if (more) {
          appendUnique(_reposts, res.items, (s) => s.id);
        } else {
          _reposts
            ..clear()
            ..addAll(res.items);
        }
        _repostsPage = nextPage;
        _repostsEnd = res.nextPage == 0 || res.items.isEmpty;
      });
    } on Object catch (e) {
      if (!mounted) return;
      setState(() {
        _repostsLoaded = true;
        _repostsError = e.toString();
      });
    } finally {
      if (mounted) setState(() => _loadingReposts = false);
    }
  }

  Future<void> _loadLikes({bool more = false}) async {
    if (more && (_loadingLikes || _likesEnd)) return;
    final repo = context.read<Repo>();
    final nextPage = more ? _likesPage + 1 : 1;
    setState(() {
      _loadingLikes = true;
      if (!more) _likesError = null;
    });
    try {
      final res = await repo.attitudesTimeline(
        widget.statusId,
        page: nextPage,
        force: !more,
      );
      if (!mounted) return;
      setState(() {
        _likesLoaded = true;
        if (more) {
          appendUnique(_likes, res.items, (item) => item.id);
        } else {
          _likes
            ..clear()
            ..addAll(res.items);
        }
        _likesPage = nextPage;
        _likesEnd = res.nextPage == 0 || res.items.isEmpty;
      });
    } on Object catch (e) {
      if (!mounted) return;
      setState(() {
        _likesLoaded = true;
        _likesError = e.toString();
      });
    } finally {
      if (mounted) setState(() => _loadingLikes = false);
    }
  }

  Future<void> _deleteComment(Comment comment) async {
    final ok = await showHoboConfirm(
      context,
      title: '删除这条评论？',
      message: '删除后无法恢复',
      confirmText: '删除',
      destructive: true,
    );
    if (ok != true || !mounted) return;
    try {
      await context.read<Repo>().deleteComment(comment.id);
      if (!mounted) return;
      setState(() {
        _comments.removeWhere((c) => c.id == comment.id);
        final status = _status;
        if (status != null && status.comments > 0) {
          _status = status.copyWith(comments: status.comments - 1);
        }
      });
      showHoboToast(context, '评论已删除');
    } on Object catch (e) {
      if (!mounted) return;
      showHoboToast(context, '删除失败：$e', level: BannerLevel.error);
    }
  }

  void _maybeOpenInitialDraft() {
    final draft = widget.initialDraft;
    if (draft == null || _draftOpened || !mounted) return;
    final status = _status;
    if (status == null) return;
    _draftOpened = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      switch (draft.kind) {
        case DraftKind.comment:
          unawaited(
            _openCommentSheet(
              initialText: draft.text,
              alsoToggle: draft.alsoForwardOrComment,
            ),
          );
        case DraftKind.repost:
          unawaited(
            _openRepostSheet(
              initialText: draft.text,
              alsoToggle: draft.alsoForwardOrComment,
            ),
          );
        case DraftKind.reply:
          final cid = draft.targetParentId;
          final target = Comment(
            id: cid,
            textHtml: draft.targetSnippet,
            createdAt: '',
            likes: 0,
            liked: false,
            user: User(id: '', name: draft.targetName, avatar: ''),
          );
          unawaited(
            _openReplySheet(
              target,
              initialText: draft.text,
              alsoToggle: draft.alsoForwardOrComment,
            ),
          );
        case DraftKind.compose:
        case DraftKind.chat:
          break;
      }
    });
  }

  Future<void> _loadStatus() async {
    final repo = context.read<Repo>();
    try {
      final status = await repo.detail(widget.statusId, force: true);
      if (!mounted) return;
      final prevReads = _status?.reads ?? 0;
      final merged = (status != null && status.reads == 0 && prevReads > 0)
          ? status.copyWith(reads: prevReads)
          : status;
      if (merged != null) context.read<Store>().addStatusHistory(merged);
      setState(() {
        _status = merged;
        _loading = false;
      });
      if (merged != null && merged.reads == 0) {
        unawaited(_fillReadsFromDesktop(merged.id));
      }
    } on Object catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString();
          _loading = false;
        });
      }
    }
  }

  /// 移动端 `statuses/show` 部分微博不返回 `reads_count`；静默向桌面端补一次阅读量。
  Future<void> _fillReadsFromDesktop(String id) async {
    if (id.isEmpty) return;
    try {
      final desktop = await context.read<Repo>().detailDesktop(id);
      if (!mounted || desktop == null || desktop.reads <= 0) return;
      final current = _status;
      if (current == null || current.id != id || current.reads > 0) return;
      setState(() => _status = current.copyWith(reads: desktop.reads));
    } on Object {
      // 补拉失败不影响正文与评论浏览。
    }
  }

  Future<void> _loadComments({bool more = false}) async {
    final repo = context.read<Repo>();
    final status = _status;
    if (more && (_end || _loadingMore)) return;
    final sort = _sort;
    final request = ++_commentsRequest;
    setState(() {
      if (more) {
        _loadingMore = true;
      } else {
        _loadingComments = true;
        _loadingMore = false;
      }
    });
    try {
      final prevMaxId = _maxId;
      final page = await repo.comments(
        widget.statusId,
        mid: status?.mid ?? widget.mid,
        uid: status?.user?.id ?? '',
        sort: sort,
        maxId: more && prevMaxId.isNotEmpty ? prevMaxId : null,
        maxIdType: _maxIdType,
        page: more && sort == CommentSort.time && prevMaxId.isEmpty
            ? _page + 1
            : 1,
      );
      if (!mounted || request != _commentsRequest) return;
      var added = page.items.length;
      setState(() {
        if (more) {
          added = appendUnique(_comments, page.items, (comment) => comment.id);
          _dryMore = added == 0 ? _dryMore + 1 : 0;
          if (sort == CommentSort.time) {
            final ordered = sortCommentsByTime(_comments);
            _comments
              ..clear()
              ..addAll(ordered);
          }
        } else {
          _dryMore = 0;
          // 整表换了（切排序 / 发完评论重拉），预览缓存跟着一起清，
          // 否则同一批评论再回来时不会补拉楼中楼。
          _previewFilled.clear();
          _comments
            ..clear()
            ..addAll(
              sort == CommentSort.time
                  ? sortCommentsByTime(page.items)
                  : page.items,
            );
        }
        final usesCursor =
            sort == CommentSort.hot ||
            page.maxId.isNotEmpty ||
            (page.nextPage == 0 && (!more || prevMaxId.isNotEmpty));
        if (usesCursor) {
          final nextMax = page.maxId;
          // 游标不往前走就是到底了；一页全是拿过的（翻页重叠）再给一页机会。
          _end =
              _end ||
              page.items.isEmpty ||
              nextMax.isEmpty ||
              (more && nextMax == prevMaxId) ||
              _dryMore >= 2;
          _maxId = nextMax.isEmpty ? (more ? prevMaxId : '') : nextMax;
          _maxIdType = page.maxIdType;
        } else {
          _maxId = '';
          _page = more ? _page + 1 : 1;
          _end = page.nextPage == 0 || page.items.isEmpty || _dryMore >= 2;
        }
      });
      // 这一页里「有回复数、但列表没带楼中楼预览」的评论，补一次预览：
      // 热门榜与按时间流都会有部分评论未内联前几条，补上后卡片 / 融合两种样式都能直接看到。
      unawaited(_fillReplyPreviews(page.items, request));
    } on Object catch (e) {
      if (!mounted || request != _commentsRequest) return;
      if (!more) setState(() => _error = e.toString());
    } finally {
      if (mounted && request == _commentsRequest) {
        setState(() {
          _loadingComments = false;
          _loadingMore = false;
        });
      }
    }
  }

  /// 这一页里还没带楼中楼预览的评论（`回复数 > 0` 且 `replies` 为空），
  /// 逐条补一次首屏回复；一次最多补 [maxPreviewFills] 条，别把评论列表打成爬虫。
  static const maxPreviewFills = 6;
  final Set<String> _previewFilled = {};

  Future<void> _fillReplyPreviews(List<Comment> page, int request) async {
    final repo = context.read<Repo>();
    final authorUid = _status?.user?.id ?? '';
    final targets = <Comment>[];
    for (final comment in page) {
      if (targets.length >= maxPreviewFills) break;
      if (comment.replyCount <= 0 || comment.replies.isNotEmpty) continue;
      if (comment.id.isEmpty || _previewFilled.contains(comment.id)) continue;
      _previewFilled.add(comment.id);
      targets.add(comment);
    }
    if (targets.isEmpty) return;
    var dirty = false;
    for (final target in targets) {
      if (!mounted || request != _commentsRequest) return;
      try {
        final replies = await repo.commentReplies(target.id, uid: authorUid);
        if (!mounted || request != _commentsRequest) return;
        final preview = replies.items.take(3).toList();
        if (preview.isEmpty) continue;
        final index = _comments.indexWhere((c) => c.id == target.id);
        if (index < 0) continue;
        final current = _comments[index];
        final nextTotal = replies.nextPage > current.replyCount
            ? replies.nextPage
            : current.replyCount;
        _comments[index] = current.copyWith(
          replies: preview,
          replyCount: nextTotal,
        );
        dirty = true;
      } on Object {
        // 单条预览失败不影响其它评论，也不弹提示：点进楼中楼还能看全。
      }
    }
    if (dirty && mounted && request == _commentsRequest) setState(() {});
  }

  void _switchSort(CommentSort sort) {
    if (sort == _sort) return;
    setState(() {
      _sort = sort;
      _comments.clear();
      _maxId = '';
      _maxIdType = 0;
      _page = 1;
      _dryMore = 0;
      _end = false;
    });
    _loadComments();
  }

  Future<void> _toggleFavorite() async {
    final status = _status;
    if (status == null) return;
    final repo = context.read<Repo>();
    // 本机先落，界面立刻有反馈；登录态下再写微博收藏夹，失败只提示不回滚。
    final result = await repo.toggleFavorite(status);
    if (!mounted) return;
    setState(() => _status = status.copyWith(favorited: result.favorited));
    final label = result.favorited ? '已收藏' : '已取消收藏';
    final error = result.syncError;
    showHoboToast(
      context,
      error == null ? label : '$label，微博收藏失败：$error',
      level: error == null ? BannerLevel.info : BannerLevel.warning,
    );
  }

  Future<void> _comment() => _openCommentSheet();

  Future<void> _openCommentSheet({
    String initialText = '',
    bool? alsoToggle,
  }) async {
    final status = _status;
    if (status == null) return;
    final result = await showReplySheet(
      context,
      mode: ReplySheetMode.comment,
      status: status,
      initialText: initialText,
      initialAlsoToggle: alsoToggle,
    );
    if (result == null || !mounted) return;
    showHoboToast(context, result.alsoReposted ? '评论已发送并转发' : '评论已发送');
    _loadComments();
  }

  Future<void> _reply(Comment comment) => _openReplySheet(comment);

  Future<void> _openReplySheet(
    Comment comment, {
    String initialText = '',
    bool? alsoToggle,
  }) async {
    final status = _status;
    if (status == null) return;
    final result = await showReplySheet(
      context,
      mode: ReplySheetMode.reply,
      status: status,
      targetComment: comment,
      initialText: initialText,
      initialAlsoToggle: alsoToggle,
    );
    if (result == null || !mounted) return;
    showHoboToast(context, result.alsoReposted ? '回复已发送并转发' : '回复已发送');
    _loadComments();
  }

  Future<void> _openRepostSheet({
    String initialText = '',
    bool? alsoToggle,
  }) async {
    final status = _status;
    if (status == null) return;
    final result = await showReplySheet(
      context,
      mode: ReplySheetMode.repost,
      status: status,
      initialText: initialText,
      initialAlsoToggle: alsoToggle,
    );
    if (result == null || !mounted) return;
    showHoboToast(context, result.alsoCommented ? '已转发并评论' : '已转发');
    _loadStatus();
  }

  @override
  Widget build(BuildContext context) {
    final status = _status;
    return HoboPage(
      title: '微博',
      leading: const HoboBackButton(),
      actions: [
        if (status != null) ...[
          IconButton(
            onPressed: () => openLongImage(context, status),
            tooltip: '生成长图',
            icon: const GlyphIcon(HoboGlyphs.longImage, size: 20),
          ),
          IconButton(
            onPressed: () => showStatusActions(context, status),
            tooltip: '更多',
            icon: const GlyphIcon(HoboGlyphs.more, size: 22),
          ),
        ],
      ],
      // Prism 与 MD Glass 都要有评论入口：之前只在 MD 下挂 FAB，
      // Prism 详情页右下角没有任何地方能开始评论。
      floatingActionButton: status != null
          ? ValueListenableBuilder<bool>(
              valueListenable: _fabExtended,
              builder: (_, extended, _) => HoboGlassFab(
                onPressed: _comment,
                label: const Text('评论'),
                extended: extended,
                tooltip: '评论',
                icon: const GlyphIcon(HoboGlyphs.comment, size: 22),
              ),
            )
          : null,
      body: NotificationListener<ScrollNotification>(
        onNotification: _onScrollNotification,
        child: _buildBody(status),
      ),
    );
  }

  Widget _buildBody(Status? status) {
    if (_loading && status == null) {
      return const HoboLoading(label: '正在加载…');
    }
    if (status == null) {
      return HoboEmpty(
        title: _error ?? '微博不见了',
        message: '可能已经被删除或仅自己可见',
        action: TextButton(onPressed: _loadStatus, child: const Text('重试')),
      );
    }
    final (:commentStyle, :commentSpacing, :monetColors) = context
        .select<
          Settings,
          ({
            CommentStyle commentStyle,
            double commentSpacing,
            bool monetColors,
          })
        >(
          (s) => (
            commentStyle: s.commentStyle,
            commentSpacing: s.commentSpacing,
            monetColors: s.statusColorsMonetActive,
          ),
        );
    final side = statusSideOf(context);
    final padding = EdgeInsets.fromLTRB(side, pageTopInset(context), side, 24);
    BlockMatcher matcher = BlockMatcher.empty;
    try {
      matcher = context.watch<BlockList>().matcher;
    } on Object {
      matcher = BlockMatcher.empty;
    }
    final visibleComments = matcher.isActive
        ? [
            for (final c in _comments)
              if (!matcher.shouldBlockComment(c))
                c.copyWith(
                  replies: [
                    for (final r in c.replies)
                      if (!matcher.shouldBlockComment(r)) r,
                  ],
                ),
          ]
        : _comments;
    final isFavorited =
        context.read<Repo>().isFavorited(status.id) || status.favorited;
    final headerWidgets = <Widget>[
      StatusCard(
        status: status,
        detail: true,
        showActions: false,
        translatedText: _translatedStatus,
        onOpen: null,
        onOpenQuoted: (quoted) => openStatus(context, quoted),
        onOpenArticle: (article) => openArticle(context, article),
        onUser: (user) => openUser(context, user),
        onImage: (pics, index) => openImages(context, pics: pics, index: index),
        onLongPressImage: (pics, index) =>
            showImageActions(context, pics: pics, index: index),
        onVideo: (videos, index) => openVideos(context, videos, index: index),
        // 长按正文直接进复制面板；排序行与顶栏「更多」里也是同一个入口。
        onLongPress: () => showHoboCopyDialog(context, statusCopyText(status)),
        onLink: (url) => handleLink(context, url),
        onEditHistory: () => openStatusEditHistory(context, status),
        onQuotedEditHistory: (quoted) => openStatusEditHistory(context, quoted),
      ),
      if (status.isEdited) ...[
        const SizedBox(height: 10),
        HoboCard(
          onPressed: () => openStatusEditHistory(context, status),
          child: Row(
            children: [
              GlyphIcon(
                HoboGlyphs.edit,
                size: 18,
                color: context.colorScheme.primary,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text: status.editCount > 0
                            ? '已编辑 ${status.editCount} 次'
                            : '已编辑',
                        style: AppTextStyle.footnote
                            .of(context)
                            .copyWith(
                              fontSize: 13.5,
                              color: context.colorScheme.onSurface,
                            ),
                      ),
                      TextSpan(
                        text: ' · 查看编辑历史',
                        style: AppTextStyle.footnote
                            .of(context)
                            .copyWith(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w500,
                              color: context.colorScheme.primary,
                            ),
                      ),
                    ],
                  ),
                ),
              ),
              GlyphIcon(
                Glyphs.chevronForward,
                size: 18,
                color: context.colorScheme.onSurfaceVariant,
              ),
            ],
          ),
        ),
      ],
      if (status.isVote && status.voteId != null) ...[
        const SizedBox(height: 10),
        HoboCard(
          onPressed: () => openVote(context, status.voteId!, status: status),
          child: Row(
            children: [
              GlyphIcon(
                HoboGlyphs.vote,
                size: 20,
                color: context.colorScheme.primary,
              ),
              const SizedBox(width: 10),
              const Expanded(child: Text('参与投票')),
              GlyphIcon(
                Glyphs.chevronForward,
                size: 18,
                color: context.colorScheme.onSurfaceVariant,
              ),
            ],
          ),
        ),
      ],
      const SizedBox(height: 14),
      KeyedSubtree(
        key: _commentsAnchor,
        child: HoboCapsule<_DetailTab>(
          value: _tab,
          onChanged: _switchDetailTab,
          height: 38,
          segments: [
            (_DetailTab.comments, '评论 ${formatCount(status.comments)}'),
            (_DetailTab.reposts, '转发 ${formatCount(status.reposts)}'),
            (_DetailTab.likes, '赞 ${formatCount(status.attitudes)}'),
          ],
        ),
      ),
      const SizedBox(height: 8),
      ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 36),
        child: Row(
          children: [
            Text(
              switch (_tab) {
                _DetailTab.comments => '共 ${formatCount(status.comments)} 条评论',
                _DetailTab.reposts => '共 ${formatCount(status.reposts)} 条转发',
                _DetailTab.likes => '共 ${formatCount(status.attitudes)} 个赞',
              },
              style: AppTextStyle.footnote
                  .of(context)
                  .copyWith(
                    fontSize: 12.5,
                    color: context.colorScheme.onSurfaceVariant,
                  ),
            ),
            const Spacer(),
            if (_tab == _DetailTab.comments) ...[
              IconButton(
                onPressed: _translatingStatus
                    ? null
                    : () => unawaited(_toggleTranslateStatus(status)),
                tooltip: _translatedStatus != null ? '隐藏译文' : '翻译正文',
                icon: GlyphIcon(
                  HoboGlyphs.link,
                  size: 17,
                  color: _translatedStatus != null
                      ? context.colorScheme.primary
                      : context.colorScheme.onSurfaceVariant,
                ),
              ),
              // 官方评论区那样：右侧一个「按热度 / 按时间」的切换。
              context.isM3
                  ? FilterChip(
                      label: _sort == CommentSort.hot ? '按热度' : '按时间',
                      selected: false,
                      showCheckmark: false,
                      avatar: const GlyphIcon(Glyphs.sort, size: 16),
                      onSelected: (_) => _switchSort(
                        _sort == CommentSort.hot
                            ? CommentSort.time
                            : CommentSort.hot,
                      ),
                    )
                  : GestureDetector(
                      onTap: () => _switchSort(
                        _sort == CommentSort.hot
                            ? CommentSort.time
                            : CommentSort.hot,
                      ),
                      behavior: HitTestBehavior.opaque,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 4,
                          vertical: 6,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              _sort == CommentSort.hot ? '按热度' : '按时间',
                              style: AppTextStyle.footnote
                                  .of(context)
                                  .copyWith(
                                    fontSize: 13,
                                    color: context.colorScheme.onSurfaceVariant,
                                  ),
                            ),
                            const SizedBox(width: 4),
                            GlyphIcon(
                              Glyphs.sort,
                              size: 16,
                              color: context.colorScheme.onSurfaceVariant,
                            ),
                          ],
                        ),
                      ),
                    ),
              const SizedBox(width: 6),
            ],
            Semantics(
              button: true,
              label: isFavorited ? '取消收藏' : '收藏',
              child: GestureDetector(
                onTap: _toggleFavorite,
                behavior: HitTestBehavior.opaque,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 6,
                  ),
                  child: GlyphIcon(
                    isFavorited
                        ? HoboGlyphs.bookmark
                        : HoboGlyphs.bookmarkOutline,
                    size: 18,
                    // 已收藏用实心书签，未收藏保留双层线轮廓。
                    fill: isFavorited ? 1 : 0,
                    color: isFavorited
                        ? context.colorScheme.primary
                        : context.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ),
            Semantics(
              button: true,
              label: '更多操作',
              child: GestureDetector(
                onTap: () => showStatusActions(context, status),
                behavior: HitTestBehavior.opaque,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(6, 6, 4, 6),
                  child: GlyphIcon(
                    HoboGlyphs.more,
                    size: 18,
                    color: context.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
      const SizedBox(height: 4),
    ];
    final ownUid = context.read<Repo>().session?.uid ?? '';
    // 消息页点某条评论进来时要定位到它：这一条挂上锚点 key。
    final focusTargetId = widget.focusCommentId ?? '';
    Widget buildCommentTile(int i) {
      final comment = visibleComments[i];
      final isOwn = ownUid.isNotEmpty && ownUid == comment.user?.id;
      final isTarget = focusTargetId.isNotEmpty && comment.id == focusTargetId;
      return CommentTile(
        key: isTarget
            ? _targetCommentKey
            : ValueKey(comment.id.isEmpty ? 'c$i' : comment.id),
        comment: comment,
        floor: i + 1,
        authorId: status.user?.id ?? '',
        style: commentStyle,
        spacing: commentSpacing,
        onReply: () => _reply(comment),
        onLike: () => _likeComment(comment),
        onUser: (user) => openUser(context, user),
        onLink: (url) => handleLink(context, url),
        onOpenImage: (pics, index) =>
            openImages(context, pics: pics, index: index),
        onLongPressImage: (pics, index) =>
            showImageActions(context, pics: pics, index: index),
        // 长按一条评论取文字，点按仍是点赞 / 回复那一排。
        onLongPress: () => showCommentActions(
          context,
          comment,
          onReply: () => _reply(comment),
          isOwn: isOwn,
          onDelete: isOwn ? () => _deleteComment(comment) : null,
          status: status,
          statusId: status.id,
        ),
        // 「查看全部 N 条回复」展开这一层的全部回复。
        onOpenReplies: () => openReplies(
          context,
          statusId: status.id,
          mid: status.mid,
          comment: comment,
          status: status,
          authorId: status.user?.id ?? '',
        ),
      );
    }

    final body = HoboRefresh(
      onRefresh: _loadAll,
      topInset: padding.top,
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(
          parent: ClampingScrollPhysics(),
        ),
        slivers: [
          SliverPadding(
            padding: EdgeInsets.fromLTRB(
              padding.left,
              padding.top,
              padding.right,
              0,
            ),
            // 整块 header 一次性构建（而不是 SliverList 懒构建）：评论区胶囊在长文时
            // 位于首屏之外，只有始终建好才能拿到锚点做 ensureVisible 定位。
            sliver: SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: headerWidgets,
              ),
            ),
          ),
          if (_tab == _DetailTab.comments) ...[
            if (_loadingComments && visibleComments.isEmpty)
              const SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.symmetric(vertical: 24),
                  child: Center(child: ActivityIndicator(size: 22)),
                ),
              )
            else if (visibleComments.isEmpty)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 28),
                  child: Center(
                    child: Text(
                      _comments.isEmpty ? '还没有评论' : '评论已被屏蔽规则隐藏',
                      style: AppTextStyle.footnote
                          .of(context)
                          .copyWith(
                            color: context.colorScheme.onSurfaceVariant,
                          ),
                    ),
                  ),
                ),
              )
            else if (focusTargetId.isEmpty)
              SliverPadding(
                padding: EdgeInsets.symmetric(horizontal: padding.left),
                sliver: SliverList.builder(
                  itemCount: visibleComments.length,
                  itemBuilder: (context, i) => buildCommentTile(i),
                ),
              )
            else
              // 带目标评论进来时整列一次性构建：SliverList 懒构建会让屏幕外的
              // 目标评论块根本没挂载，拿不到锚点也就滚不过去。
              SliverPadding(
                padding: EdgeInsets.symmetric(horizontal: padding.left),
                sliver: SliverToBoxAdapter(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (var i = 0; i < visibleComments.length; i++)
                        buildCommentTile(i),
                    ],
                  ),
                ),
              ),
            if (_comments.isNotEmpty)
              SliverToBoxAdapter(
                child: Center(
                  child: _end
                      ? Text(
                          '没有更多评论了',
                          style: AppTextStyle.caption1
                              .of(context)
                              .copyWith(
                                color: context.colorScheme.onSurfaceVariant,
                              ),
                        )
                      : TextButton(
                          onPressed: _loadingMore
                              ? null
                              : () => _loadComments(more: true),
                          child: _loadingMore
                              ? const ActivityIndicator(size: 16)
                              : const Text('加载更多评论'),
                        ),
                ),
              ),
          ] else if (_tab == _DetailTab.reposts) ...[
            if (_loadingReposts && _reposts.isEmpty)
              const SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.symmetric(vertical: 24),
                  child: Center(child: ActivityIndicator(size: 22)),
                ),
              )
            else if (_reposts.isEmpty)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 28),
                  child: Center(
                    child: Text(
                      _repostsError ?? '还没有转发',
                      style: AppTextStyle.footnote
                          .of(context)
                          .copyWith(
                            color: context.colorScheme.onSurfaceVariant,
                          ),
                    ),
                  ),
                ),
              )
            else
              SliverPadding(
                padding: EdgeInsets.symmetric(horizontal: padding.left),
                sliver: SliverList.builder(
                  itemCount: _reposts.length,
                  itemBuilder: (context, i) {
                    final item = _reposts[i];
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: HoboCard(
                        padding: const EdgeInsets.all(12),
                        onPressed: () => openStatus(context, item),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Avatar(
                              url: item.user?.avatar ?? '',
                              size: 34,
                              onTap: item.user == null
                                  ? null
                                  : () => openUser(context, item.user!),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Flexible(
                                        child: Text(
                                          item.user?.name ?? '微博用户',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: AppTextStyle.footnote
                                              .of(context, emphasized: true)
                                              .copyWith(
                                                color: context
                                                    .colorScheme
                                                    .onSurface,
                                              ),
                                        ),
                                      ),
                                      const SizedBox(width: 6),
                                      Text(
                                        formatWeiboTime(item.createdAt),
                                        style: AppTextStyle.caption2
                                            .of(context)
                                            .copyWith(
                                              color: context
                                                  .colorScheme
                                                  .onSurfaceVariant,
                                            ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    item.plainText.isEmpty
                                        ? '转发微博'
                                        : item.plainText,
                                    style: AppTextStyle.subheadline
                                        .of(context)
                                        .copyWith(
                                          color: context.colorScheme.onSurface,
                                          height: 1.4,
                                        ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
            if (_reposts.isNotEmpty)
              SliverToBoxAdapter(
                child: Center(
                  child: _repostsEnd
                      ? Text(
                          '没有更多转发了',
                          style: AppTextStyle.caption1
                              .of(context)
                              .copyWith(
                                color: context.colorScheme.onSurfaceVariant,
                              ),
                        )
                      : TextButton(
                          onPressed: _loadingReposts
                              ? null
                              : () => _loadReposts(more: true),
                          child: _loadingReposts
                              ? const ActivityIndicator(size: 16)
                              : const Text('加载更多转发'),
                        ),
                ),
              ),
          ] else ...[
            if (_loadingLikes && _likes.isEmpty)
              const SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.symmetric(vertical: 24),
                  child: Center(child: ActivityIndicator(size: 22)),
                ),
              )
            else if (_likes.isEmpty)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 28),
                  child: Center(
                    child: Text(
                      _likesError ?? '还没有人点赞',
                      style: AppTextStyle.footnote
                          .of(context)
                          .copyWith(
                            color: context.colorScheme.onSurfaceVariant,
                          ),
                    ),
                  ),
                ),
              )
            else
              SliverPadding(
                padding: EdgeInsets.symmetric(horizontal: padding.left),
                sliver: SliverList.builder(
                  itemCount: _likes.length,
                  itemBuilder: (context, i) {
                    final item = _likes[i];
                    final u = item.user;
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: HoboCard(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 10,
                        ),
                        onPressed: u == null
                            ? null
                            : () => openUser(context, u),
                        child: Row(
                          children: [
                            Avatar(url: u?.avatar ?? '', size: 34),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    u?.name ?? '微博用户',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: AppTextStyle.subheadline
                                        .of(context, emphasized: true)
                                        .copyWith(
                                          color: context.colorScheme.onSurface,
                                        ),
                                  ),
                                  if (item.createdAt.isNotEmpty)
                                    Text(
                                      formatWeiboTime(item.createdAt),
                                      style: AppTextStyle.caption2
                                          .of(context)
                                          .copyWith(
                                            color: context
                                                .colorScheme
                                                .onSurfaceVariant,
                                          ),
                                    ),
                                ],
                              ),
                            ),
                            GlyphIcon(
                              HoboGlyphs.like,
                              size: 16,
                              color: context.colorScheme.primary,
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
            if (_likes.isNotEmpty)
              SliverToBoxAdapter(
                child: Center(
                  child: _likesEnd
                      ? Text(
                          '没有更多点赞了',
                          style: AppTextStyle.caption1
                              .of(context)
                              .copyWith(
                                color: context.colorScheme.onSurfaceVariant,
                              ),
                        )
                      : TextButton(
                          onPressed: _loadingLikes
                              ? null
                              : () => _loadLikes(more: true),
                          child: _loadingLikes
                              ? const ActivityIndicator(size: 16)
                              : const Text('加载更多'),
                        ),
                ),
              ),
          ],
          SliverToBoxAdapter(
            child: SizedBox(
              height: padding.bottom + 8 + MediaQuery.paddingOf(context).bottom,
            ),
          ),
        ],
      ),
    );
    // 两种微博展示风格都用同一层 Monet 底色，卡片模式不再退回中性页面底。
    // 设置里关掉「微博底色跟随 Monet」后恢复中性页面底，不再额外铺层。
    final base = SurfaceLevel.page.colorOf(
      context.colorScheme,
      m3: context.isM3,
    );
    final surface = monetColors
        ? statusSurface(context.colorScheme, isM3: context.isM3)
        : base;
    // 纯黑 / 单色主题与背景图半透明模式不额外铺层，避免多实一层盖住底图。
    if (surface == base) return body;
    return ColoredBox(
      color: surface,
      child: body,
    );
  }

  Future<void> _likeComment(Comment comment) async {
    final repo = context.read<Repo>();
    final index = _comments.indexWhere((c) => c.id == comment.id);
    if (index < 0) return;
    final next = !comment.liked;
    setState(() {
      _comments[index] = comment.copyWith(
        liked: next,
        likes: comment.likes + (next ? 1 : -1),
      );
    });
    try {
      await repo.likeComment(comment.id, liked: comment.liked);
    } on Object catch (e) {
      if (!mounted) return;
      setState(() => _comments[index] = comment);
      showHoboToast(context, e.toString(), level: BannerLevel.error);
    }
  }
}
