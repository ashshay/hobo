import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../data/block_rules.dart';
import '../../data/models.dart';
import '../../data/repo.dart';
import '../../data/settings.dart';
import '../routes.dart' show openArticle;
import 'common.dart';
import 'image_actions.dart';
import 'refresh.dart';
import 'reply_sheet.dart';
import 'status_card.dart';

/// 一条可以一直往下翻的微博流。分页游标就是接口回的那个 `since_id` / `max_id`；
/// 消息中心这类接口回的是页码，用 [FeedController.paged] 建。
class FeedController extends ChangeNotifier {
  FeedController(
    this._loader, {
    this.pageSize = 20,
    this.keepPreviousOnRefresh = false,
  }) : _paged = null;

  /// 页码翻页的源：没有游标，到底没有由 [FeedPage.hasMore] 说明。
  FeedController.paged(
    this._paged, {
    this.pageSize = 20,
    this.keepPreviousOnRefresh = false,
  }) : _loader = null;

  final Future<FeedPage> Function(String? cursor, {required bool force})?
  _loader;
  final Future<FeedPage> Function(int page, {required bool force})? _paged;
  final int pageSize;

  /// 下拉刷新时是否保留原有内容并在新旧交界处插入分割条。
  final bool keepPreviousOnRefresh;

  final List<Status> items = [];
  String? _cursor;
  int _page = 0;
  bool _started = false;
  bool _disposed = false;
  bool loading = false;
  bool loadingMore = false;
  bool refreshing = false;
  bool atEnd = false;
  String? error;

  /// 刷新保留旧内容后，插入「以下是上次看到的内容」分割线的目标微博 id。
  String? newItemsDividerBeforeId;
  int lastNewCount = 0;

  void clearNewItemsDivider() {
    if (newItemsDividerBeforeId == null && lastNewCount == 0) return;
    newItemsDividerBeforeId = null;
    lastNewCount = 0;
    _notify();
  }

  bool get started => _started;
  bool get isEmpty => items.isEmpty;
  String? get cursor => _cursor;
  int get page => _page;

  /// 页面在请求还没回来时被关掉是很常见的事，别让回来的那一帧再撞上去。
  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  Future<void> ensureLoaded() async {
    if (_started) return;
    await refresh();
  }

  /// 用上次落盘的列表 / 游标恢复：不发起网络请求，用户下拉刷新才回源。
  ///
  /// 列表原样铺回来，所以上次刷到的那条、以及它前面的内容都还在；
  /// 续页接着上次的游标与页码走，不会从第一页重新拉一遍。
  void restore(
    List<Status> saved, {
    String? cursor,
    int page = 1,
    bool atEnd = false,
  }) {
    items.clear();
    final seen = <String>{};
    for (final status in saved) {
      final id = status.id;
      if (id.isNotEmpty && !seen.add(id)) continue;
      items.add(status);
    }
    _cursor = cursor;
    _page = page < 1 ? 1 : page;
    this.atEnd = atEnd;
    _started = true;
    error = null;
    _notify();
  }

  Future<void> refresh() async {
    if (loading || refreshing) return;
    _started = true;
    refreshing = loading = true;
    error = null;
    _notify();
    try {
      final paged = _paged;
      final page = paged != null
          ? await paged(1, force: true)
          : await _loader!(null, force: true);
      final oldItems = List<Status>.of(items);
      final freshAll = _dedupeList(page.items);
      if (keepPreviousOnRefresh && oldItems.isNotEmpty) {
        final merged = mergeRefreshedStatuses(oldItems, freshAll);
        items
          ..clear()
          ..addAll(merged.items);
        newItemsDividerBeforeId = merged.dividerBeforeId;
        lastNewCount = merged.newCount;
        // 仅在旧内容完全为空或新首屏本来就能衔接续页时覆盖游标，防止丢掉旧列表后面的续页锚点。
        if (_cursor == null || merged.newCount == 0) {
          _page = 1;
          _cursor = page.sinceId ?? _cursor;
          atEnd = paged != null
              ? page.hasMore == false || page.items.isEmpty
              : page.sinceId == null || page.items.isEmpty;
        }
      } else {
        items
          ..clear()
          ..addAll(freshAll);
        newItemsDividerBeforeId = null;
        lastNewCount = 0;
        _page = 1;
        _cursor = page.sinceId;
        atEnd = paged != null
            ? page.hasMore == false || page.items.isEmpty
            : page.sinceId == null || page.items.isEmpty;
      }
    } on Object catch (e) {
      error = e.toString();
    } finally {
      loading = false;
      refreshing = false;
      _notify();
    }
  }

  Future<void> loadMore() async {
    if (loading || loadingMore || atEnd) return;
    loadingMore = true;
    _notify();
    try {
      final paged = _paged;
      final page = paged != null
          ? await paged(_page + 1, force: false)
          : await _loader!(_cursor, force: false);
      final fresh = _dedupe(page.items);
      items.addAll(fresh);
      if (paged != null) {
        _page += 1;
        if (page.hasMore == false || page.items.isEmpty) atEnd = true;
      } else {
        final next = page.sinceId;
        if (next == null ||
            next.isEmpty ||
            page.items.isEmpty ||
            (next == _cursor && fresh.isEmpty)) {
          atEnd = true;
        }
        _cursor = next ?? _cursor;
      }
    } on Object catch (e) {
      error = e.toString();
    } finally {
      loadingMore = false;
      _notify();
    }
  }

  List<Status> _dedupe(List<Status> page) {
    final seen = items.map((s) => s.id).toSet();
    return [
      for (final status in page)
        if (!seen.contains(status.id)) status,
    ];
  }

  List<Status> _dedupeList(List<Status> page) {
    final seen = <String>{};
    return [
      for (final status in page)
        if (status.id.isEmpty || seen.add(status.id)) status,
    ];
  }

  void replace(Status status) {
    final index = items.indexWhere((s) => s.id == status.id);
    if (index < 0) return;
    items[index] = status;
    _notify();
  }

  void remove(String id) {
    items.removeWhere((s) => s.id == id || s.mid == id);
    _notify();
  }
}

/// 点赞：先改本地卡片，失败再撤回。列表本身没有独立状态，乐观更新最顺手。
///
/// 个人主页的几个栏目各有自己的 [FeedController]，但行为要跟信息流一致，
/// 所以抽成顶层函数共用。
Future<void> toggleStatusLike(
  BuildContext context,
  FeedController controller,
  Status status,
) async {
  final repo = context.read<Repo>();
  final settings = context.read<Settings>();
  // 刚被微博限流过就别再「先点亮再回弹」了，直接说清楚。
  if (repo.likeBlocked) {
    showHoboToast(context, '点赞太频繁，稍后再试', level: BannerLevel.warning);
    return;
  }
  if (settings.confirmLike && !status.liked) {
    final ok = await showHoboConfirm(
      context,
      title: '给 @${status.user?.name ?? '这条'} 点个赞？',
      confirmText: '点赞',
    );
    if (ok != true || !context.mounted) return;
  }
  final next = !status.liked;
  controller.replace(
    status.copyWith(
      liked: next,
      attitudes: (status.attitudes + (next ? 1 : -1)).clamp(0, 1 << 30),
    ),
  );
  try {
    await repo.like(status.id, liked: status.liked);
  } on Object catch (e) {
    if (!context.mounted) return;
    controller.replace(status);
    showHoboToast(
      context,
      e.toString(),
      level: repo.likeBlocked ? BannerLevel.warning : BannerLevel.error,
    );
  }
}

/// 转发：打开半屏转发面板，成功后把卡片上的转发数 +1。
Future<void> repostStatus(
  BuildContext context,
  FeedController controller,
  Status status,
) async {
  final result = await showReplySheet(
    context,
    mode: ReplySheetMode.repost,
    status: status,
  );
  if (result == null || !context.mounted) return;
  controller.replace(status.copyWith(reposts: status.reposts + 1));
  showHoboToast(context, result.alsoCommented ? '已转发并评论' : '已转发');
}

/// 微博列表：滚动到底自动翻页，空态与错误态统一。
class StatusList extends StatefulWidget {
  const StatusList({
    super.key,
    required this.controller,
    this.scrollController,
    this.onScroll,
    this.leading = const [],
    this.headerSliver,
    this.header,
    this.padding,
    this.onOpenStatus,
    this.onOpenUser,
    this.onOpenImage,
    this.onOpenVideo,
    this.onLongPressStatus,
    this.onEditHistory,
    this.onOpenArticle,
    this.onLink,
    this.emptyTitle = '这里还没有内容',
    this.emptyMessage,
    this.emptyAction,
    this.dockInset = true,
    this.onRefresh,
    this.refreshInset,
    this.lastReadBeforeId,
    this.applyBlockFilter = true,
    this.hiddenSuperTopicId,
  });

  final FeedController controller;

  /// 外层注入的滚动控制器（保存 / 恢复位置、刷新后回顶）；不传则内部自建。
  final ScrollController? scrollController;

  /// 每次滚动回报 `(delta, atTop)`：delta > 0 是往下翻。
  final void Function(double delta, bool atTop)? onScroll;
  final List<Widget> leading;

  /// 钉在列表顶部的 sliver（个人页的折叠头）。给了它就用 CustomScrollView，
  /// 其余页面仍然是 ListView，行为不变。
  final Widget? headerSliver;
  final Widget? header;
  final EdgeInsets? padding;
  final ValueChanged<Status>? onOpenStatus;
  final ValueChanged<User>? onOpenUser;
  final void Function(List<Pic> pics, int index)? onOpenImage;
  /// 点视频封面：`(这条微博的全部视频, 当前第几个)`，多视频微博靠它从任意一段进播放页。
  final void Function(List<VideoInfo> videos, int index)? onOpenVideo;
  final ValueChanged<Status>? onLongPressStatus;
  final ValueChanged<Status>? onEditHistory;
  final ValueChanged<ArticleCardInfo>? onOpenArticle;

  /// 正文里的链接（`@`、话题、网页、「查看图片」）。
  final ValueChanged<String>? onLink;
  final String emptyTitle;
  final String? emptyMessage;
  final Widget? emptyAction;
  final bool dockInset;

  /// 下拉刷新；不传就刷这个列表自己的控制器。
  final Future<void> Function()? onRefresh;

  /// 刷新指示器的落点；不传按内容留白算。折叠头这种「顶部被固定占住」的
  /// 页面要显式给，否则药丸会压在封面上。
  final double? refreshInset;

  /// 在指定微博前面插一行「上次刷到这里」。值为那条微博的 id；
  /// 刷新到最新后由列表页清空。
  final String? lastReadBeforeId;

  /// 是否应用屏蔽与白名单过滤（自己的主页等场景可关闭）。
  final bool applyBlockFilter;

  /// 当前正在浏览的超话容器 ID（透传给卡片避免重复显示同名超话眉标）。
  final String? hiddenSuperTopicId;

  @override
  State<StatusList> createState() => _StatusListState();
}

class _StatusListState extends State<StatusList> {
  ScrollController? _ownedScroll;
  double _lastPixels = 0;
  bool _loadMoreQueued = false;

  ScrollController get _scroll => widget.scrollController ?? (_ownedScroll ??= ScrollController());

  /// 点赞：先改本地卡片，失败再撤回。列表页没有独立状态，乐观更新最顺手。
  Future<void> _toggleLike(Status status) =>
      toggleStatusLike(context, widget.controller, status);

  /// 转发：弹输入框，成功后把卡片上的转发数 +1。
  Future<void> _repost(Status status) =>
      repostStatus(context, widget.controller, status);

  void _openComments(Status status) => widget.onOpenStatus?.call(status);

  void _longPressImage(List<Pic> pics, int index) =>
      showImageActions(context, pics: pics, index: index);


  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onChanged);
  }

  @override
  void didUpdateWidget(covariant StatusList oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onChanged);
      widget.controller.addListener(_onChanged);
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onChanged);
    _ownedScroll?.dispose();
    super.dispose();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  bool _onScroll(ScrollNotification notification) {
    if (notification.metrics.axis != Axis.vertical) return false;
    if (notification is ScrollUpdateNotification) {
      final pixels = notification.metrics.pixels;
      final delta = pixels - _lastPixels;
      _lastPixels = pixels;
      if (delta.abs() > 0.5) {
        widget.onScroll?.call(delta, pixels <= 8);
      }
    } else if (notification is ScrollEndNotification) {
      widget.onScroll?.call(0, notification.metrics.pixels <= 8);
    }
    final controller = widget.controller;
    if (notification.metrics.extentAfter < 600 &&
        !controller.loading &&
        !controller.loadingMore &&
        !controller.atEnd) {
      _scheduleLoadMore(controller);
    }
    return false;
  }

  /// 滚动通知有时是在布局里派发的（列表刚变长就起了一次轮），那期间
  /// 控制器一 notify 就是「帧内调度重建」，所以把续页推到帧末。
  void _scheduleLoadMore(FeedController controller) {
    if (_loadMoreQueued) return;
    _loadMoreQueued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _loadMoreQueued = false;
      if (mounted) controller.loadMore();
    });
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final hasHeader = widget.headerSliver != null;
    BlockMatcher matcher = BlockMatcher.empty;
    BlockList? blockList;
    if (widget.applyBlockFilter) {
      try {
        blockList = context.watch<BlockList>();
        matcher = blockList.matcher;
      } on Object {
        blockList = null;
        matcher = BlockMatcher.empty;
      }
    }
    final List<Status> visibleItems;
    if (matcher.isActive) {
      final filtered = <Status>[];
      for (final status in controller.items) {
        if (matcher.shouldBlockStatus(status)) {
          final hitRuleId = matcher.matchedBlackRuleIdForStatus(status);
          if (hitRuleId != null && blockList != null) {
            blockList.recordHit(hitRuleId, status.id);
          }
          continue;
        }
        filtered.add(status);
      }
      visibleItems = filtered;
    } else {
      visibleItems = controller.items;
    }
    if (controller.loading && controller.items.isEmpty && !hasHeader) {
      return const HoboLoading(label: '正在加载…');
    }
    // 平板双栏：右栏正在显示哪一条。手机上没有 [DetailPaneScope]，恒为 null。
    final selection = DetailPaneScope.maybeOf(context)?.selection;
    final padding =
        widget.padding ??
        EdgeInsets.fromLTRB(
          16,
          pageTopInset(context),
          16,
          (widget.dockInset ? pageBottomInset(context) : 24),
        );
    return HoboRefresh(
      onRefresh: widget.onRefresh ?? controller.refresh,
      refreshing: controller.refreshing && controller.items.isNotEmpty,
      // 指示器别落在浮动顶栏底下：列表自己的留白不够时按顶栏高度兜底。
      topInset:
          widget.refreshInset ??
          (padding.top < pageTopInset(context)
              ? pageTopInset(context)
              : padding.top),
      child: hasHeader
          ? _buildWithHeader(controller, visibleItems, padding, selection, matcher)
          : visibleItems.isEmpty
          ? _EmptyScrollable(
              padding: padding,
              child: _empty(controller),
            )
          : _buildList(controller, visibleItems, padding, selection, matcher),
    );
  }

  Widget _empty(FeedController controller) {
    return HoboEmpty(
      title: controller.error ?? widget.emptyTitle,
      message: controller.error == null
          ? widget.emptyMessage
          : '下拉或点刷新再试一次',
      action: widget.emptyAction,
    );
  }

  /// 折叠头是 pinned sliver，头部之外的内容全走 sliver，空态也要能下拉。
  Widget _buildWithHeader(
    FeedController controller,
    List<Status> visibleItems,
    EdgeInsets padding,
    Object? selection,
    BlockMatcher matcher,
  ) {
    final header = widget.headerSliver!;
    final sliver = controller.loading && controller.items.isEmpty
        ? const SliverFillRemaining(
            hasScrollBody: false,
            child: HoboLoading(label: '正在加载…'),
          )
        : visibleItems.isEmpty
        ? SliverFillRemaining(
            hasScrollBody: false,
            child: Padding(padding: padding, child: _empty(controller)),
          )
        : SliverPadding(
            padding: padding,
            sliver: SliverList.builder(
              itemCount: widget.leading.length + visibleItems.length + 1,
              itemBuilder: (context, index) =>
                  _itemAt(controller, visibleItems, index, selection, matcher),
            ),
          );
    return NotificationListener<ScrollNotification>(
      onNotification: _onScroll,
      child: CustomScrollView(
        controller: _scroll,
        scrollCacheExtent: const ScrollCacheExtent.pixels(600),
        physics: const AlwaysScrollableScrollPhysics(
          parent: ClampingScrollPhysics(),
        ),
        slivers: [header, sliver],
      ),
    );
  }

  /// 下标 → 列表项：先是 [StatusList.leading]，再是微博，最后是底部状态。
  Widget _itemAt(
    FeedController controller,
    List<Status> visibleItems,
    int index,
    Object? selection,
    BlockMatcher matcher,
  ) {
    final leadingCount = widget.leading.length;
    if (index < leadingCount) return widget.leading[index];
    final itemIndex = index - leadingCount;
    if (itemIndex >= visibleItems.length) {
      return HoboListFooter(
        loading: controller.loadingMore,
        atEnd: controller.atEnd,
      );
    }
    final status = visibleItems[itemIndex];
    final showNewDivider =
        controller.newItemsDividerBeforeId != null &&
        controller.newItemsDividerBeforeId == status.id;
    final showLastRead =
        !showNewDivider &&
        widget.lastReadBeforeId != null &&
        widget.lastReadBeforeId == status.id;
    final quotedBlocked =
        status.retweeted != null && matcher.shouldBlockQuoted(status.retweeted!);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      // 按 id 复用 State：刷新后按位置复用会把按压态、图片、动画串到别的微博上。
      key: ValueKey(status.id.isEmpty ? 'i$itemIndex' : status.id),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (showNewDivider)
            NewContentDivider(
              newCount: controller.lastNewCount,
              onTap: controller.clearNewItemsDivider,
            )
          else if (showLastRead)
            const LastReadDivider(),
          StatusCard(
            status: status,
            selected: selection != null && selection == status.id,
            quotedBlocked: quotedBlocked,
            hiddenSuperTopicId: widget.hiddenSuperTopicId,
            onOpen: () => widget.onOpenStatus?.call(status),
            onOpenQuoted: quotedBlocked ? null : widget.onOpenStatus,
            onOpenArticle: widget.onOpenArticle ??
                (article) => openArticle(context, article),
            onUser: widget.onOpenUser,
            onImage: widget.onOpenImage,
            onLongPressImage: _longPressImage,
            onVideo: widget.onOpenVideo,
            onLink: widget.onLink,
            onLike: () => _toggleLike(status),
            onRepost: () => _repost(status),
            onComment: () => _openComments(status),
            onEditHistory: widget.onEditHistory == null
                ? null
                : () => widget.onEditHistory!(status),
            onQuotedEditHistory: widget.onEditHistory,
            onLongPress: widget.onLongPressStatus == null
                ? null
                : () => widget.onLongPressStatus!(status),
          ),
        ],
      ),
    );
  }

  Widget _buildList(
    FeedController controller,
    List<Status> visibleItems,
    EdgeInsets padding,
    Object? selection,
    BlockMatcher matcher,
  ) {
    return NotificationListener<ScrollNotification>(
      onNotification: _onScroll,
      child: ListView.builder(
        controller: _scroll,
        scrollCacheExtent: const ScrollCacheExtent.pixels(600),
        padding: padding,
        // 内容不满一屏时也要能下拉，否则空列表刷不了。
        physics: const AlwaysScrollableScrollPhysics(
          parent: ClampingScrollPhysics(),
        ),
        itemCount: widget.leading.length + visibleItems.length + 1,
        itemBuilder: (context, index) =>
            _itemAt(controller, visibleItems, index, selection, matcher),
      ),
    );
  }
}

/// 下拉刷新保留旧内容后的新旧合并算法（供 [FeedController] 与单测共用）。
///
/// - 新鲜条目中未在旧列表出现的放在最前面；
/// - 旧列表全部保留，并用新鲜数据同步同一条微博的互动计数/点赞态；
/// - 若存在新增条目，返回旧列表首条的 id 作为「以下是上次看到的内容」分割锚点。
({List<Status> items, String? dividerBeforeId, int newCount})
mergeRefreshedStatuses(List<Status> oldItems, List<Status> freshItems) {
  if (oldItems.isEmpty) {
    return (items: freshItems, dividerBeforeId: null, newCount: 0);
  }
  if (freshItems.isEmpty) {
    return (items: oldItems, dividerBeforeId: null, newCount: 0);
  }
  final freshById = <String, Status>{
    for (final s in freshItems)
      if (s.id.isNotEmpty) s.id: s,
  };
  final oldIds = <String>{
    for (final s in oldItems)
      if (s.id.isNotEmpty) s.id,
  };
  final newHead = <Status>[
    for (final s in freshItems)
      if (s.id.isEmpty || !oldIds.contains(s.id)) s,
  ];
  final refreshedOld = <Status>[
    for (final s in oldItems) freshById[s.id] ?? s,
  ];
  if (newHead.isEmpty) {
    return (items: refreshedOld, dividerBeforeId: null, newCount: 0);
  }
  final anchorId = refreshedOld.first.id;
  return (
    items: [...newHead, ...refreshedOld],
    dividerBeforeId: anchorId.isEmpty ? null : anchorId,
    newCount: newHead.length,
  );
}

/// 「以下是上次看到的内容」分隔条：下拉刷新保留旧内容时插在新旧交界处。
class NewContentDivider extends StatelessWidget {
  const NewContentDivider({super.key, this.newCount = 0, this.onTap});

  final int newCount;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final line = scheme.primary.withValues(alpha: 0.35);
    final label = newCount > 0 ? '新增 $newCount 条 · 以下是上次看到的内容' : '以下是上次看到的内容';
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Padding(
        padding: const EdgeInsets.only(top: 2, bottom: 10),
        child: Row(
          children: [
            Expanded(child: Container(height: 1, color: line)),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: Text(
                label,
                style: AppTextStyle.caption1.of(context).copyWith(
                  fontSize: 12,
                  color: scheme.primary,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
            Expanded(child: Container(height: 1, color: line)),
          ],
        ),
      ),
    );
  }
}

/// 「上次刷到这里」分隔条：贴在恢复位置那条微博的上面。
class LastReadDivider extends StatelessWidget {
  const LastReadDivider({super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final line = scheme.outlineVariant.withValues(alpha: 0.55);
    return Padding(
      padding: const EdgeInsets.only(top: 2, bottom: 10),
      child: Row(
        children: [
          Expanded(child: Container(height: 1, color: line)),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Text(
              '上次刷到这里',
              style: AppTextStyle.caption1.of(context).copyWith(
                fontSize: 12,
                color: scheme.onSurfaceVariant,
              ),
            ),
          ),
          Expanded(child: Container(height: 1, color: line)),
        ],
      ),
    );
  }
}

/// 空态 / 错误态也要能下拉：套一层撑满一屏的滚动容器。
class _EmptyScrollable extends StatelessWidget {
  const _EmptyScrollable({required this.padding, required this.child});

  final EdgeInsets padding;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) => SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(
          parent: ClampingScrollPhysics(),
        ),
        padding: padding,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            minHeight: (constraints.maxHeight - padding.vertical).clamp(
              0.0,
              double.infinity,
            ),
          ),
          child: child,
        ),
      ),
    );
  }
}
