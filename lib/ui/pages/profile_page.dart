import 'dart:async';

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../data/block_rules.dart';
import '../../data/custom_images.dart';
import '../../data/follow_tags.dart';
import '../../data/models.dart';
import '../../data/repo.dart';
import '../../data/settings.dart';
import '../chrome.dart';
import '../routes.dart';
import '../theme.dart' show formatCount;
import '../widgets/captcha_dialog.dart';
import '../widgets/common.dart';
import '../widgets/custom_cover_actions.dart';
import '../widgets/date_range_picker.dart';
import '../widgets/feed_list.dart';
import '../widgets/glyphs.dart';
import '../widgets/image_actions.dart';
import '../widgets/pager.dart';
import '../widgets/profile_about.dart';
import '../widgets/profile_album.dart';
import '../widgets/profile_header.dart';
import '../widgets/profile_status_grid.dart';
import '../widgets/profile_tabs.dart';
import '../widgets/refresh.dart';
import '../widgets/status_card.dart';

/// 博主主页的「微博」流只该出现这位博主自己的微博（含本人转发 / 推广）。
/// 接口偶尔会把推荐、热门等其它作者的 mblog 混进 list / card_group，直接展示
/// 看起来就像主页串号了。
List<Status> onlyProfileAuthorStatuses(List<Status> items, String uid) {
  final clean = uid.trim();
  if (clean.isEmpty) return items;
  return [
    for (final status in items)
      if ((status.user?.id ?? '').isEmpty || status.user!.id == clean) status,
  ];
}

/// 用户主页：折叠资料头 + 可滑动切换胶囊分类（关于 / 微博 / 相册 / 精选 / 视频）。
class ProfilePage extends StatefulWidget {
  const ProfilePage({super.key, this.uid = '', this.showBack = true});

  /// 为空表示看自己。
  final String uid;

  /// 「我」这一栏没有上一页，不摆返回箭头。
  final bool showBack;

  @override
  State<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends State<ProfilePage>
    with TickerProviderStateMixin {
  final ScrollController _scroll = ScrollController();
  final GlobalKey _introKey = GlobalKey();
  final Map<ProfileTab, double> _tabOffsets = {};

  ProfileTab _tab = ProfileTab.weibo;
  ProfileFilter _filter = ProfileFilter.all;
  WeiboTimeSelection _timeSelection = WeiboTimeSelection.any;

  /// 胶囊分类条与个人页横向滑动共用同一条弹簧。
  late final HoboPagerController _pager = HoboPagerController(
    vsync: this,
    initialPage: _tab.index,
    count: ProfileTab.values.length,
  );

  /// 「微博」栏目的列表 / 网格。
  bool _grid = false;

  User? _user;
  String _uid = '';
  bool _loading = true;
  String? _error;
  bool _loginRequired = false;
  bool _following = false;
  bool _localHidden = false;

  FeedController? _feed;
  FeedController? _timeFeed;
  FeedController? _featured;
  FeedController? _video;
  FeedController? _likes;
  AlbumController? _album;

  FeedController? get _activeWeiboFeed =>
      _timeSelection.isActive ? _timeFeed : _feed;

  double _lastPixels = 0;
  double _scrollAccum = 0;
  bool _loadQueued = false;
  bool _fillQueued = false;
  bool _restoringScroll = false;
  double _swipeDx = 0;
  double _swipeFrom = 0;

  /// 「我」这一栏和底栏共用外壳的显隐；push 进来的主页只管自己。
  bool get _isTab => !widget.showBack;

  bool get _disableAnimations =>
      MediaQuery.maybeDisableAnimationsOf(context) ?? false;

  bool get _isSelf =>
      _uid.isNotEmpty && _uid == context.read<Repo>().session?.uid;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_isTab) context.read<ChromeController>().setHidden(false);
      _load();
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    _pager.dispose();
    _feed?.dispose();
    _timeFeed?.dispose();
    _featured?.dispose();
    _video?.dispose();
    _likes?.dispose();
    _album?.dispose();
    super.dispose();
  }

  void _setHidden(bool value) {
    if (_isTab) {
      context.read<ChromeController>().setHidden(value);
    } else if (_localHidden != value) {
      setState(() => _localHidden = value);
    }
  }

  /// 和首页一样：连续同向滑动累计超过阈值再藏/露底栏，避免手指微抖反复切态。
  void _handleScroll(double delta, bool atTop) {
    if (_restoringScroll) return;
    if (atTop) {
      _scrollAccum = 0;
      _setHidden(false);
      return;
    }
    if (delta == 0) {
      _scrollAccum = 0;
      return;
    }
    if ((delta > 0 && _scrollAccum < 0) || (delta < 0 && _scrollAccum > 0)) {
      _scrollAccum = 0;
    }
    _scrollAccum += delta;
    final pixels = _scroll.hasClients ? _scroll.position.pixels : 0;
    if (_scrollAccum > 24 && pixels > 240) {
      _scrollAccum = 0;
      _setHidden(true);
    } else if (_scrollAccum < -16) {
      _scrollAccum = 0;
      _setHidden(false);
    }
  }

  // ---- 数据 ----

  void _onControllersChanged() {
    if (mounted) setState(() {});
  }

  T _attach<T extends ChangeNotifier>(T controller) {
    controller.addListener(_onControllersChanged);
    return controller;
  }

  /// 第一次切到某个栏目时才建它的控制器，别一进主页就把四个接口全打一遍。
  void _ensureTab(ProfileTab tab) {
    final repo = context.read<Repo>();
    switch (tab) {
      case ProfileTab.about:
        break;
      case ProfileTab.weibo:
        _activeWeiboFeed?.ensureLoaded();
        break;
      case ProfileTab.featured:
        _featured ??= _attach(
          FeedController.paged(
            (page, {required force}) =>
                repo.userFeatured(_uid, page: page, force: force),
          ),
        );
        _featured!.ensureLoaded();
        break;
      case ProfileTab.video:
        _video ??= _attach(
          FeedController(
            (cursor, {required force}) =>
                repo.userVideos(_uid, sinceId: cursor, force: force),
          ),
        );
        _video!.ensureLoaded();
        break;
      case ProfileTab.album:
        _album ??= _attach(
          AlbumController(
            (cursor, {required force}) =>
                repo.userPhotos(_uid, sinceId: cursor, force: force),
          ),
        );
        _album!.ensureLoaded();
        break;
      case ProfileTab.likes:
        _likes ??= _attach(
          FeedController.paged(
            (page, {required force}) =>
                repo.userLikes(_uid, page: page, force: force),
          ),
        );
        _likes!.ensureLoaded();
        break;
    }
  }

  Future<void> _load() async {
    final repo = context.read<Repo>();
    setState(() {
      _loading = true;
      _error = null;
      _loginRequired = false;
    });
    try {
      final uid = widget.uid.isNotEmpty ? widget.uid : await repo.ownUid();
      if (!mounted) return;
      if (uid.isEmpty) {
        // 拿不到自己的 uid 不是“找不到这个人”，多半是登录态已失效。
        final loggedIn = await repo.verifyLogin();
        if (!mounted) return;
        setState(() {
          _loading = false;
          _loginRequired = !loggedIn;
          _error = loggedIn ? '无法获取当前账号信息' : null;
        });
        return;
      }
      final user = await repo.profile(uid);
      if (!mounted) return;
      if (user == null && (widget.uid.isEmpty || uid == repo.session?.uid)) {
        // 自己的主页取不到资料：先用 /api/config 复核登录态。
        // 会话已失效就退回登录入口，不能让人卡在“找不到这个人”。
        final loggedIn = await repo.verifyLogin();
        if (!mounted) return;
        if (!loggedIn) {
          setState(() {
            _loading = false;
            _loginRequired = true;
          });
          return;
        }
      }
      final feed = _attach(
        FeedController(
          (cursor, {required force}) =>
              repo.userStatuses(uid, sinceId: cursor, force: force),
        ),
      );
      _timeFeed?.dispose();
      setState(() {
        _uid = uid;
        _user = user;
        _following = user?.following ?? false;
        _loading = false;
        _feed = feed;
        _timeFeed = null;
        _timeSelection = WeiboTimeSelection.any;
      });
      feed.ensureLoaded();
    } on Object catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  /// 下拉刷新：资料和当前栏目一起换新。
  Future<void> _refresh() async {
    _setHidden(false);
    final repo = context.read<Repo>();
    final tasks = <Future<void>>[];
    if (_uid.isNotEmpty) {
      tasks.add(() async {
        try {
          final user = await repo.profile(_uid, force: true);
          if (!mounted || user == null) return;
          setState(() {
            _user = user;
            _following = user.following;
          });
        } on Object {
          // 资料刷新失败不影响微博流。
        }
      }());
    }
    final tabTask = switch (_tab) {
      ProfileTab.weibo => _activeWeiboFeed?.refresh(),
      ProfileTab.featured => _featured?.refresh(),
      ProfileTab.video => _video?.refresh(),
      ProfileTab.album => _album?.refresh(),
      ProfileTab.likes => _likes?.refresh(),
      ProfileTab.about => null,
    };
    if (tabTask != null) tasks.add(tabTask);
    await Future.wait(tasks);
  }

  Future<void> _toggleFollow() async {
    final repo = context.read<Repo>();
    final next = !_following;
    var verification = const <String, String>{};
    var verificationChannel = VerificationChannel.mobile;
    // 关注/取关都可能被风控要求先验证；弹出官方易盾/极验人机验证或网页验证，
    // 取消就直接收手，通过后带上验证凭据重发同一次操作，最多连续验证三次。
    for (var attempt = 0; attempt < 3; attempt++) {
      if (!mounted) return;
      setState(() => _following = next);
      try {
        await repo.follow(
          _uid,
          follow: next,
          user: _user,
          verification: verification,
          verificationChannel: verificationChannel,
        );
        if (mounted) showHoboToast(context, next ? '已关注' : '已取消关注');
        return;
      } on VerificationRequired catch (e) {
        if (!mounted) return;
        setState(() => _following = !next);
        final isDesktop = e.channel == VerificationChannel.desktop;
        final result = await showHoboCaptchaDialog(
          context,
          message: e.message,
          captchaId: e.captchaId,
          validateType: e.validateType,
          verifyUrl: e.verifyUrl,
          fallbackUrl: 'https://m.weibo.cn/u/$_uid',
          baseUrl: isDesktop ? 'https://weibo.com/' : 'https://m.weibo.cn/',
        );
        if (!mounted || result == null) return;
        if (result.completedInWeb) {
          // 用户在内置微博网页完成了验证（甚至可能顺手点了关注），先同步 Cookie 再回源同步状态。
          await repo.syncCookiesFromWebView();
          try {
            final refreshed = await repo.profile(_uid, force: true);
            if (!mounted) return;
            if (refreshed != null) {
              setState(() {
                _user = refreshed;
                _following = refreshed.following;
              });
              if (refreshed.following == next) {
                showHoboToast(context, next ? '已关注' : '已取消关注');
                return;
              }
            }
          } on Object {
            // 资料刷新失败就继续尝试直接重发一次关注。
          }
          verification = const {};
          verificationChannel = VerificationChannel.mobile;
          continue;
        }
        if (!result.hasFields) return;
        verification = {...e.extraFields, ...result.fields};
        verificationChannel = e.channel;
      } on FollowEnvironmentException catch (e) {
        if (!mounted) return;
        setState(() => _following = !next);
        final openedWeb = await showFollowEnvironmentFallbackDialog(
          context,
          message: e.message,
          follow: next,
          targetUrl: 'https://m.weibo.cn/u/$_uid',
          pageTitle: (_user?.name.isNotEmpty ?? false) ? _user!.name : '微博主页',
        );
        if (!mounted || !openedWeb) return;
        await repo.syncCookiesFromWebView();
        try {
          final refreshed = await repo.profile(_uid, force: true);
          if (!mounted) return;
          if (refreshed != null) {
            setState(() {
              _user = refreshed;
              _following = refreshed.following;
            });
            if (refreshed.following == next) {
              showHoboToast(context, next ? '已关注' : '已取消关注');
            }
          }
        } on Object {
          // 资料刷新失败不打断界面，用户可下拉刷新确认。
        }
        return;
      } on Object catch (e) {
        if (!mounted) return;
        setState(() => _following = !next);
        showHoboToast(context, e.toString(), level: BannerLevel.error);
        return;
      }
    }
    if (mounted) {
      setState(() => _following = !next);
      showHoboToast(
        context,
        '验证没有通过，请稍后再试',
        level: BannerLevel.warning,
      );
    }
  }

  // ---- 栏目切换 ----

  double _pinnedOffset() {
    final topInset = MediaQuery.paddingOf(context).top;
    final nameLine = ProfileHeaderDelegate.nameLineOf(context);
    final headerRange =
        ProfileHeaderDelegate.expandedExtent(topInset, nameLine) -
        ProfileHeaderDelegate.collapsedExtent(topInset);
    final introBox =
        _introKey.currentContext?.findRenderObject() as RenderBox?;
    return headerRange + (introBox?.size.height ?? 0);
  }

  void _selectTab(ProfileTab tab, {bool syncPager = true}) {
    if (tab == _tab) return;
    final previous = _tab;
    final pinnedOffset = _pinnedOffset();
    final wasPinned = _scroll.hasClients && _scroll.offset > pinnedOffset;
    if (wasPinned) {
      _tabOffsets[previous] = _scroll.offset;
    }
    setState(() => _tab = tab);
    if (syncPager &&
        (!_pager.isAnimating || (_pager.targetPage - tab.index).abs() > 0.01)) {
      _pager.goToPage(
        tab.index,
        velocity: _pager.velocity,
        animate: !_disableAnimations,
      );
    }
    _ensureTab(tab);
    _setHidden(false);
    if (wasPinned) {
      final target = _tabOffsets[tab] ?? pinnedOffset;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_scroll.hasClients) return;
        final pos = _scroll.position;
        final clamped = target.clamp(pos.minScrollExtent, pos.maxScrollExtent);
        if ((pos.pixels - clamped).abs() < 0.5) return;
        _restoringScroll = true;
        try {
          _scroll.jumpTo(clamped);
          _lastPixels = clamped;
        } finally {
          _restoringScroll = false;
        }
      });
    }
  }

  void _onSwipeStart(DragStartDetails details) {
    _swipeDx = 0;
    _swipeFrom = _pager.page;
    _pager.beginDrag();
  }

  void _onSwipeUpdate(DragUpdateDetails details) {
    final width = MediaQuery.sizeOf(context).width;
    if (width <= 0) return;
    _swipeDx += details.delta.dx;
    _pager.dragTo(
      _swipeFrom - _swipeDx / width,
      velocity: -details.delta.dx * 60 / width,
      animate: !_disableAnimations,
    );
  }

  void _onSwipeEnd(DragEndDetails details) {
    final width = MediaQuery.sizeOf(context).width;
    final velocity = width > 0 ? -(details.primaryVelocity ?? 0) / width : 0.0;
    _swipeDx = 0;
    final landed = _pager.endDrag(velocity, animate: !_disableAnimations);
    final next = ProfileTab.values[landed];
    if (next != _tab) {
      HapticFeedback.selectionClick();
      _selectTab(next, syncPager: false);
    }
  }

  void _onSwipeCancel() {
    _swipeDx = 0;
    _pager.endDrag(0, animate: !_disableAnimations);
  }

  SearchMediaType _profileMediaType() => switch (_filter) {
    ProfileFilter.all => SearchMediaType.all,
    ProfileFilter.original => SearchMediaType.original,
    ProfileFilter.image => SearchMediaType.image,
    ProfileFilter.video => SearchMediaType.video,
  };

  SearchFilter _profileSearchFilter() =>
      _timeSelection.applyTo(SearchFilter(mediaType: _profileMediaType()));

  void _rebuildTimeFeed() {
    _timeFeed?.dispose();
    if (!_timeSelection.isActive || _uid.isEmpty) {
      _timeFeed = null;
      return;
    }
    final repo = context.read<Repo>();
    final uid = _uid;
    final filter = _profileSearchFilter();
    final controller = _attach(
      FeedController(
        (cursor, {required force}) => repo.searchUserStatusesByFilter(
          uid,
          cursor: cursor,
          filter: filter,
          force: force,
        ),
      ),
    );
    _timeFeed = controller;
    controller.ensureLoaded();
  }

  void _applyTimeSelection(WeiboTimeSelection next) {
    if (next == _timeSelection) return;
    setState(() {
      _timeSelection = next;
      _rebuildTimeFeed();
    });
  }

  Future<void> _pickTimeRange() async {
    final name = _user?.name.trim() ?? '';
    final picked = await showWeiboTimeRangeSheet(
      context,
      initial: _timeSelection,
      title: name.isEmpty ? '按时间查找微博' : '按时间查找 $name 的微博',
    );
    if (picked == null || !mounted) return;
    _applyTimeSelection(picked);
  }

  Future<void> _pickFilter() async {
    await showHoboActionSheet(
      context,
      title: '筛选微博',
      actions: [
        for (final filter in ProfileFilter.values)
          (
            filter == _filter ? '✓ ${filter.label}' : filter.label,
            () {
              if (!mounted || filter == _filter) return;
              setState(() {
                _filter = filter;
                if (_timeSelection.isActive) {
                  _rebuildTimeFeed();
                }
              });
            },
          ),
      ],
    );
  }

  void _toggleGrid() => setState(() => _grid = !_grid);

  /// 筛选到「视频」「图片」这类少见的类型时，第一页可能一条都不匹配。
  /// 内容为空就自动续页，直到列表里有东西或者真的到底。
  List<Status> _visibleWeiboItems(FeedController feed) =>
      onlyProfileAuthorStatuses(_filter.apply(feed.items), _uid);

  void _ensureFilteredContent(FeedController feed) {
    if (feed.loading ||
        feed.loadingMore ||
        feed.atEnd ||
        feed.error != null ||
        _fillQueued) {
      return;
    }
    if (_visibleWeiboItems(feed).isNotEmpty) return;
    _fillQueued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _fillQueued = false;
      if (!mounted || _tab != ProfileTab.weibo) return;
      if (_visibleWeiboItems(feed).isEmpty &&
          !feed.atEnd &&
          feed.error == null) {
        feed.loadMore();
      }
    });
  }

  // ---- 滚动到底加载下一页 ----

  bool _onScroll(ScrollNotification notification) {
    if (notification.metrics.axis != Axis.vertical) return false;
    if (notification is ScrollUpdateNotification) {
      final pixels = notification.metrics.pixels;
      final delta = pixels - _lastPixels;
      _lastPixels = pixels;
      if (delta.abs() > 0.5) {
        _handleScroll(delta, pixels <= 8);
      }
    } else if (notification is ScrollEndNotification) {
      _handleScroll(0, notification.metrics.pixels <= 8);
    }
    if (notification.metrics.extentAfter < 600) {
      _scheduleLoadMore();
    }
    return false;
  }

  /// 滚动通知有时是在布局里派发的，这期间控制器一 notify 就是「帧内调度重建」，
  /// 所以把续页推到帧末。
  void _scheduleLoadMore() {
    if (_loadQueued) return;
    _loadQueued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _loadQueued = false;
      if (!mounted) return;
      final controller = switch (_tab) {
        ProfileTab.weibo => _activeWeiboFeed,
        ProfileTab.featured => _featured,
        ProfileTab.video => _video,
        ProfileTab.album => _album,
        ProfileTab.likes => _likes,
        ProfileTab.about => null,
      };
      if (controller is FeedController) controller.loadMore();
      if (controller is AlbumController) controller.loadMore();
    });
  }

  // ---- 交互 ----

  void _openStatus(Status status) => openStatus(context, status);

  void _openUser(User user) => openUserById(context, user.id);

  void _openPhoto(int index) {
    final photos = _album?.photos ?? const <AlbumPhoto>[];
    if (index < 0 || index >= photos.length) return;
    final photo = photos[index];
    if (photo.isVideo && photo.mid.isNotEmpty) {
      openStatusById(context, photo.mid, photo.mid);
      return;
    }
    final pics = <Pic>[];
    final mids = <String>[];
    var start = 0;
    for (var i = 0; i < photos.length; i++) {
      if (photos[i].isVideo) continue;
      if (i == index) start = pics.length;
      pics.add(photos[i].toPic().withHeroTag('album:${photos[i].pid}'));
      mids.add(photos[i].mid);
    }
    if (pics.isEmpty) return;
    openImages(
      context,
      pics: pics,
      index: start,
      sourceCornerRadius: 3,
      statusIds: mids,
    );
  }

  void _longPressPhoto(int index) {
    final photos = _album?.photos ?? const <AlbumPhoto>[];
    if (index < 0 || index >= photos.length) return;
    if (photos[index].isVideo) return;
    final pics = <Pic>[];
    var start = 0;
    for (var i = 0; i < photos.length; i++) {
      if (photos[i].isVideo) continue;
      if (i == index) start = pics.length;
      pics.add(photos[i].toPic());
    }
    if (pics.isEmpty) return;
    showImageActions(
      context,
      pics: pics,
      index: start,
    );
  }

  void _openRelations(RelationKind kind) =>
      openRelations(context, uid: _uid, name: _user?.name ?? '', kind: kind);

  void _copyLink() => copyText(context, 'https://m.weibo.cn/u/$_uid');

  void _openLinkInBrowser() => openWeb(
    context,
    'https://m.weibo.cn/u/$_uid',
    title: _user?.name ?? '主页',
  );

  // ---- 构建 ----

  @override
  Widget build(BuildContext context) {
    final user = _user;
    if (_loading || user == null) {
      final hidden = _isTab
          ? context.select<ChromeController, bool>((c) => c.hidden)
          : _localHidden;
      return HoboPage(
        title: user?.name ?? '主页',
        leading: widget.showBack ? const HoboBackButton() : null,
        hidden: hidden,
        body: _loading
            ? const HoboLoading(label: '正在加载主页…')
            : _loginRequired
            ? HoboEmpty(
                title: '登录已失效',
                message: '请重新登录后再查看个人主页',
                action: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    FilledButton(
                      onPressed: () => openLogin(context),
                      child: const Text('重新登录'),
                    ),
                    const SizedBox(height: 8),
                    TextButton(onPressed: _load, child: const Text('重试')),
                  ],
                ),
              )
            : HoboEmpty(
                title:
                    _error ??
                    (widget.uid.isEmpty ? '主页暂时打不开' : '找不到这个人'),
                message: widget.uid.isEmpty
                    ? '可能触发了风控，稍后重试'
                    : '可能注销了，或者触发了风控',
                action: TextButton(onPressed: _load, child: const Text('重试')),
              ),
      );
    }
    final topInset = MediaQuery.paddingOf(context).top;
    final customCover = context.select<Settings, String>(
      (settings) => settings.profileCoverFor(_uid),
    );
    final isSelf = _isSelf;
    final actions = <ProfileHeaderAction>[
      (
        glyph: Glyphs.search,
        tooltip: '搜 TA 的微博',
        onPressed: () => openUserSearch(context, user),
      ),
      (glyph: HoboGlyphs.more, tooltip: '更多', onPressed: () => _showMore(user)),
      if (!widget.showBack)
        (
          glyph: HoboGlyphs.wrench,
          tooltip: '设置',
          onPressed: () => openSettings(context),
        ),
    ];
    return PrismScaffold(
      bar: const _ZeroBar(),
      body: HoboRefresh(
        onRefresh: _refresh,
        topInset: topInset + ProfileHeaderDelegate.barHeight + 8,
        child: GestureDetector(
          behavior: HitTestBehavior.translucent,
          onHorizontalDragStart: _onSwipeStart,
          onHorizontalDragUpdate: _onSwipeUpdate,
          onHorizontalDragEnd: _onSwipeEnd,
          onHorizontalDragCancel: _onSwipeCancel,
          child: NotificationListener<ScrollNotification>(
            onNotification: _onScroll,
            child: CustomScrollView(
              controller: _scroll,
              physics: const AlwaysScrollableScrollPhysics(
                parent: ClampingScrollPhysics(),
              ),
              slivers: [
                SliverPersistentHeader(
                  pinned: true,
                  delegate: ProfileHeaderDelegate(
                    topInset: topInset,
                    nameLine: ProfileHeaderDelegate.nameLineOf(context),
                    user: user,
                    showBack: widget.showBack,
                    onBack: () => Navigator.of(context).maybePop(),
                    actions: actions,
                    avatarAnchorTag: 'avatar:$_uid',
                    onAvatarTap: user.avatar.isEmpty
                        ? null
                        : () => openImages(
                            context,
                            pics: [
                              Pic(
                                thumb: user.avatar,
                                large: user.avatar,
                                heroTag: 'avatar:$_uid',
                              ),
                            ],
                          ),
                    customCoverPath: customCover,
                    onCoverTap: isSelf
                        ? () => chooseProfileCover(context, _uid)
                        : null,
                  ),
                ),
                SliverToBoxAdapter(child: _intro(user)),
                SliverPersistentHeader(
                  pinned: true,
                  delegate: ProfileTabBarDelegate(
                    selected: _tab,
                    weiboCount: user.statuses,
                    pageController: _pager,
                    onSelect: _selectTab,
                  ),
                ),
                for (final sliver in _contentSlivers(user))
                  _SliverSlide(
                    pager: _pager,
                    index: _tab.index,
                    enabled: !_disableAnimations,
                    sliver: sliver,
                  ),
                SliverToBoxAdapter(
                  child: SizedBox(height: pageBottomInset(context)),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _intro(User user) {
    return Padding(
      key: _introKey,
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _StatsRow(
            user: user,
            isSelf: _isSelf,
            following: _following,
            onOpenRelations: _openRelations,
            onFollow: _toggleFollow,
            onMessage: _isSelf || user.id.isEmpty
                ? null
                : () => openChat(
                    context,
                    uid: user.id,
                    gid: '',
                    name: user.name,
                    avatar: user.avatar,
                  ),
          ),
          if (user.description.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(
              user.description,
              maxLines: 4,
              overflow: TextOverflow.ellipsis,
              style: AppTextStyle.footnote
                  .of(context)
                  .copyWith(
                    fontSize: 13,
                    height: 1.4,
                    color: context.colorScheme.onSurfaceVariant,
                  ),
            ),
          ],
        ],
      ),
    );
  }

  List<Widget> _contentSlivers(User user) {
    return switch (_tab) {
      ProfileTab.about => [
        SliverToBoxAdapter(
          child: ProfileAbout(
            user: user,
            isSelf: _isSelf,
            onOpenRelations: _openRelations,
            onCommonFollows: _isSelf
                ? null
                : () => openCommonFollows(
                    context,
                    uid: _uid,
                    name: user.name,
                  ),
            onCopyLink: _copyLink,
            onOpenWeb: _openLinkInBrowser,
            onRefresh: _refresh,
          ),
        ),
      ],
      ProfileTab.weibo => _weiboSlivers(),
      ProfileTab.featured => _feedSlivers(
        _featured,
        emptyTitle: '还没有精选内容',
        emptyMessage: '这个人还没有热门微博',
      ),
      ProfileTab.video => _feedSlivers(
        _video,
        emptyTitle: '还没有视频',
        emptyMessage: '发过的视频会出现在这里',
      ),
      ProfileTab.album => _albumSlivers(),
      ProfileTab.likes => _feedSlivers(
        _likes,
        emptyTitle: '还没有赞过的微博',
        emptyMessage: _isSelf ? '点赞过的微博会出现在这里' : 'TA 可能未公开赞过的微博',
      ),
    };
  }

  Widget _statusCard(FeedController controller, Status status) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      key: ValueKey(status.id.isEmpty ? status.mid : status.id),
      child: StatusCard(
        status: status,
        showTopBadge: true,
        onOpen: () => _openStatus(status),
        onOpenQuoted: _openStatus,
        onOpenArticle: (article) => openArticle(context, article),
        onUser: _openUser,
        onImage: (pics, index) => openImages(
          context,
          pics: pics,
          index: index,
          status: status,
        ),
        onLongPressImage: (pics, index) =>
            showImageActions(context, pics: pics, index: index),
        onVideo: (videos, index) => openVideos(context, videos, index: index),
        onLink: (url) => handleLink(context, url),
        onLike: () => toggleStatusLike(context, controller, status),
        onRepost: () => repostStatus(context, controller, status),
        onComment: () => _openStatus(status),
        onEditHistory: () => openStatusEditHistory(context, status),
        onQuotedEditHistory: (quoted) => openStatusEditHistory(context, quoted),
        onLongPress: () => showStatusActions(context, status),
      ),
    );
  }

  List<Widget> _weiboSlivers() {
    final feed = _activeWeiboFeed;
    if (feed == null ||
        (feed.items.isEmpty && (feed.loading || !feed.started))) {
      return [
        if (_timeSelection.isActive) SliverToBoxAdapter(child: _filterRow()),
        _loadingSliver(),
      ];
    }
    final items = _visibleWeiboItems(feed);
    if (items.isEmpty && !feed.atEnd) {
      _ensureFilteredContent(feed);
    }
    final side = statusSideOf(context);
    return [
      SliverToBoxAdapter(child: _filterRow()),
      if (feed.items.isEmpty)
        _timeSelection.isActive
            ? _emptySliver(
                title:
                    feed.error ??
                    '在「${_timeSelection.shortLabel()}」没有找到微博',
                message: feed.error != null
                    ? '下拉或点重试再试一次'
                    : '可更换时间范围，或确认博主是否仅展示半年内微博',
                action: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextButton(
                      onPressed: _pickTimeRange,
                      child: const Text('更换时间'),
                    ),
                    TextButton(
                      onPressed: () =>
                          _applyTimeSelection(WeiboTimeSelection.any),
                      child: const Text('查看全部'),
                    ),
                  ],
                ),
              )
            : _emptySliver(
                title: feed.error ?? '还没有微博',
                message: feed.error != null
                    ? '下拉或点刷新再试一次'
                    : (_isSelf ? '发一条试试' : null),
                action: feed.error == null
                    ? null
                    : TextButton(
                        onPressed: feed.refresh,
                        child: const Text('重试'),
                      ),
              )
      else if (items.isEmpty)
        _emptySliver(title: '没有「${_filter.label}」的微博', message: '换个筛选看看')
      else if (_grid)
        ProfileStatusGrid(
          statuses: items,
          onOpen: _openStatus,
          onLongPress: (status) => showStatusActions(context, status),
        )
      else
        SliverPadding(
          padding: EdgeInsets.fromLTRB(
            side,
            0,
            side,
            0,
          ),
          sliver: SliverList.builder(
            itemCount: items.length,
            itemBuilder: (context, index) => _statusCard(feed, items[index]),
          ),
        ),
      _footerSliver(feed.loadingMore, feed.atEnd && !feed.loading),
    ];
  }

  List<Widget> _feedSlivers(
    FeedController? feed, {
    required String emptyTitle,
    String? emptyMessage,
  }) {
    if (feed == null ||
        (feed.items.isEmpty && (feed.loading || !feed.started))) {
      return [_loadingSliver()];
    }
    final side = statusSideOf(context);
    return [
      if (feed.items.isEmpty)
        _emptySliver(
          title: feed.error ?? emptyTitle,
          message: feed.error != null ? '下拉或点刷新再试一次' : emptyMessage,
          action: feed.error == null
              ? null
              : TextButton(onPressed: feed.refresh, child: const Text('重试')),
        )
      else
        SliverPadding(
          padding: EdgeInsets.fromLTRB(
            side,
            10,
            side,
            0,
          ),
          sliver: SliverList.builder(
            itemCount: feed.items.length,
            itemBuilder: (context, index) =>
                _statusCard(feed, feed.items[index]),
          ),
        ),
      _footerSliver(feed.loadingMore, feed.atEnd && !feed.loading),
    ];
  }

  List<Widget> _albumSlivers() {
    final album = _album;
    if (album == null ||
        (album.photos.isEmpty && (album.loading || !album.started))) {
      return [_loadingSliver()];
    }
    if (album.photos.isEmpty) {
      return [
        _emptySliver(
          title: album.error ?? '还没有照片',
          message: album.error != null ? '下拉或点刷新再试一次' : '发过的照片会出现在这里',
          action: album.error == null
              ? null
              : TextButton(onPressed: album.refresh, child: const Text('重试')),
        ),
        _footerSliver(false, true),
      ];
    }
    return [
      ProfileAlbumGrid(
        photos: album.photos,
        onOpen: _openPhoto,
        onLongPress: _longPressPhoto,
      ),
      _footerSliver(album.loadingMore, album.atEnd),
    ];
  }

  Widget _filterRow() {
    final scheme = context.colorScheme;
    final color = scheme.onSurfaceVariant;
    final side = statusSideOf(context);
    final rightPad = (side - 6).clamp(0.0, double.infinity);
    return Padding(
      padding: EdgeInsets.fromLTRB(side, 6, rightPad, 4),
      child: Row(
        children: [
          Expanded(
            child: Align(
              alignment: Alignment.centerLeft,
              child: WeiboTimeFilterPill(
                key: const ValueKey('profile-time-filter-pill'),
                selection: _timeSelection,
                onTap: _pickTimeRange,
                onClear: _timeSelection.isActive
                    ? () => _applyTimeSelection(WeiboTimeSelection.any)
                    : null,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Semantics(
            container: true,
            button: true,
            label: '筛选微博，当前${_filter.label}',
            excludeSemantics: true,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: _pickFilter,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      _filter.label,
                      style: AppTextStyle.footnote
                          .of(context)
                          .copyWith(fontSize: 13, color: color),
                    ),
                    const SizedBox(width: 1),
                    GlyphIcon(Glyphs.caretDown, size: 16, color: color),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(width: 2),
          Semantics(
            container: true,
            button: true,
            label: _grid ? '切换为列表' : '切换为网格',
            excludeSemantics: true,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: _toggleGrid,
              child: Padding(
                padding: const EdgeInsets.all(6),
                child: GlyphIcon(
                  _grid ? HoboGlyphs.list : HoboGlyphs.grid,
                  size: 20,
                  color: color,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _loadingSliver() {
    return const SliverToBoxAdapter(
      child: Padding(
        padding: EdgeInsets.symmetric(vertical: 56),
        child: HoboLoading(label: '正在加载…'),
      ),
    );
  }

  Widget _emptySliver({
    required String title,
    String? message,
    Widget? action,
  }) {
    return SliverFillRemaining(
      hasScrollBody: false,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: HoboEmpty(title: title, message: message, action: action),
      ),
    );
  }

  Widget _footerSliver(bool loading, bool atEnd) {
    return SliverToBoxAdapter(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: HoboListFooter(loading: loading, atEnd: atEnd),
      ),
    );
  }

  Future<void> _showMore(User user) async {
    final repo = context.read<Repo>();
    final tags = context.read<FollowTags>();
    final settings = context.read<Settings>();
    final current = tags.tagOf(user.id);
    final actions = <(String, VoidCallback)>[];
    final self = _isSelf;
    if (!self && user.id.isNotEmpty) {
      actions.add(('关注', () => _toggleFollow()));
      actions.add((
        '发私信',
        () => openChat(
          context,
          uid: user.id,
          gid: '',
          name: user.name,
          avatar: user.avatar,
        ),
      ));
      actions.add(('设置关注分组', () => _pickFollowGroup(user)));
      actions.add(('设置备注', () => _editRemark(user)));
      for (final tag in FollowTag.values) {
        actions.add((
          current == tag ? '取消${tag.menuLabel}' : '标记为${tag.menuLabel}',
          () {
            final nextTag = current == tag ? null : tag;
            tags.set(user.id, nextTag);
            if (nextTag == null) {
              repo.removeTaggedUser(user.id);
            } else {
              repo.rememberTaggedUser(user);
            }
          },
        ));
      }
      final blockList = context.read<BlockList>();
      final localBlocked = blockList.isUserBlocked(user.id);
      actions.add((
        localBlocked ? '取消本地屏蔽' : '屏蔽该用户（本地）',
        () {
          final nowBlocked = blockList.toggleBlockUser(user);
          showHoboToast(context, nowBlocked ? '已屏蔽 @${user.name}' : '已取消屏蔽');
        },
      ));
      actions.add(('在微博拉黑', () => _setOnlineBlock(user, block: true)));
      actions.add(('取消微博拉黑', () => _setOnlineBlock(user, block: false)));
    }
    if (self && user.id.isNotEmpty) {
      actions.add((
        '编辑资料',
        () async {
          final updated = await openEditProfile(context, user);
          if (updated == true && mounted) unawaited(_refresh());
        },
      ));
      final hasCustomCover = storedImageExists(
        settings.profileCoverFor(user.id),
      );
      actions.add((
        hasCustomCover ? '更换个人页头图' : '设置个人页头图',
        () {
          unawaited(pickProfileCover(context, user.id));
        },
      ));
      if (hasCustomCover) {
        actions.add((
          '恢复默认头图',
          () {
            unawaited(resetProfileCover(context, user.id));
          },
        ));
      }
    }
    actions.addAll([('复制主页链接', _copyLink), ('刷新主页', _refresh)]);
    await showHoboActionSheet(context, title: user.name, actions: actions);
  }

  Future<void> _pickFollowGroup(User user) async {
    final repo = context.read<Repo>();
    if (!repo.hasSession()) {
      showHoboToast(context, '请先登录后管理关注分组', level: BannerLevel.warning);
      return;
    }
    List<FollowGroup> groups;
    try {
      groups = await repo.followGroups(force: true);
    } on Object catch (e) {
      if (mounted) showHoboToast(context, e.toString(), level: BannerLevel.error);
      return;
    }
    if (!mounted) return;
    if (groups.isEmpty) {
      showHoboToast(context, '暂无可用的关注分组');
      return;
    }
    final picked = await showHoboChoices<FollowGroup>(
      context,
      title: '加入关注分组',
      choices: [
        for (final g in groups) HoboChoice(value: g, label: g.title),
      ],
    );
    if (picked == null || !mounted) return;
    try {
      await repo.assignFollowGroup(user.id, picked.gid, add: true);
      if (mounted) showHoboToast(context, '已加入「${picked.title}」');
    } on Object catch (e) {
      if (mounted) showHoboToast(context, e.toString(), level: BannerLevel.warning);
    }
  }

  Future<void> _setOnlineBlock(User user, {required bool block}) async {
    final repo = context.read<Repo>();
    if (!repo.hasSession()) {
      showHoboToast(context, '请先登录后操作', level: BannerLevel.warning);
      return;
    }
    if (block) {
      final ok = await showHoboConfirm(
        context,
        title: '在微博拉黑 @${user.name}？',
        message: '对方将无法关注或私信你，也可在微博黑名单中取消。',
        confirmText: '拉黑',
        destructive: true,
      );
      if (ok != true || !mounted) return;
    }
    try {
      await repo.setUserBlock(user.id, block: block);
      if (mounted) {
        showHoboToast(context, block ? '已在微博拉黑 @${user.name}' : '已取消拉黑');
      }
    } on Object catch (e) {
      if (mounted) showHoboToast(context, e.toString(), level: BannerLevel.warning);
    }
  }

  /// 本地备注：留空输入框即清除；只存本机，不写回微博。
  Future<void> _editRemark(User user) async {
    final settings = context.read<Settings>();
    final value = await showHoboInputDialog(
      context,
      title: '设置备注',
      initial: settings.remarkForUser(user.id),
      hint: '留空清除备注',
    );
    if (value == null || !mounted) return;
    settings.applyUserRemark(user.id, value);
  }
}

/// 个人页不用 prism 的浮动顶栏：资料头自己画返回按钮和更多按钮，
/// 给 scaffold 一个零高度的 bar，body 就能从屏幕最顶上开始画封面。
class _ZeroBar extends StatelessWidget implements PreferredSizeWidget {
  const _ZeroBar();

  @override
  Size get preferredSize => Size.zero;

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

/// 关注 / 粉丝 / 微博三条数字，右侧是非本人的关注按钮。
class _StatsRow extends StatelessWidget {
  const _StatsRow({
    required this.user,
    required this.isSelf,
    required this.following,
    required this.onOpenRelations,
    required this.onFollow,
    this.onMessage,
  });

  final User user;
  final bool isSelf;
  final bool following;
  final ValueChanged<RelationKind> onOpenRelations;
  final VoidCallback onFollow;
  final VoidCallback? onMessage;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    return Row(
      children: [
        _Stat(
          value: formatCount(user.friends),
          label: '关注',
          onTap: () => onOpenRelations(RelationKind.following),
        ),
        const SizedBox(width: 22),
        _Stat(
          value: formatCount(user.followers),
          label: '粉丝',
          onTap: () => onOpenRelations(RelationKind.followers),
        ),
        const SizedBox(width: 22),
        _Stat(value: formatCount(user.statuses), label: '微博'),
        const Spacer(),
        if (!isSelf) ...[
          if (onMessage != null) ...[
            PressSurface(
              fill: scheme.surfaceContainerHigh,
              shape: AppShape.full,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              onPressed: onMessage,
              child: GlyphIcon(
                HoboGlyphs.messages,
                size: 16,
                color: scheme.onSurface,
              ),
            ),
            const SizedBox(width: 8),
          ],
          _FollowButton(
            following: following,
            mutual: following && user.followMe,
            onPressed: onFollow,
          ),
        ],
      ],
    );
  }
}

class _FollowButton extends StatelessWidget {
  const _FollowButton({
    required this.following,
    this.mutual = false,
    required this.onPressed,
  });

  final bool following;
  final bool mutual;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final label = following ? (mutual ? '互相关注' : '已关注') : '关注';
    return GestureDetector(
      onTap: onPressed,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        decoration: ShapeDecoration(
          color: following
              ? context.colorScheme.surfaceContainerHighest
              : context.colorScheme.primary,
          shape: AppShape.full,
        ),
        child: Text(
          label,
          style: AppTextStyle.footnote
              .of(context)
              .copyWith(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: following
                    ? context.colorScheme.onSurfaceVariant
                    : context.colorScheme.onPrimary,
              ),
        ),
      ),
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat({required this.value, required this.label, this.onTap});

  final String value;
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        children: [
          Text(
            value,
            style: AppTextStyle.subheadline
                .of(context)
                .copyWith(
                  fontSize: 15,
                  fontWeight: FontWeightScope.resolve(context, FontWeight.w700),
                  color: context.colorScheme.onSurface,
                ),
          ),
          const SizedBox(width: 4),
          Text(
            label,
            style: AppTextStyle.footnote
                .of(context)
                .copyWith(
                  fontSize: 12,
                  color: context.colorScheme.onSurfaceVariant,
                ),
          ),
        ],
      ),
    );
  }
}

/// 跟着 [HoboPagerController] 连续位置做轻微横向位移的 sliver 包装：
/// 直接监听控制器刷新绘制层，切栏与横滑期间不触发下方列表重建。
class _SliverSlide extends SingleChildRenderObjectWidget {
  const _SliverSlide({
    required this.pager,
    required this.index,
    required this.enabled,
    required Widget sliver,
  }) : super(child: sliver);

  final HoboPagerController pager;
  final int index;
  final bool enabled;

  @override
  _RenderSliverSlide createRenderObject(BuildContext context) =>
      _RenderSliverSlide(pager, index, enabled);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderSliverSlide renderObject,
  ) {
    renderObject
      ..pager = pager
      ..index = index
      ..enabled = enabled;
  }
}

class _RenderSliverSlide extends RenderProxySliver {
  _RenderSliverSlide(this._pager, this._index, this._enabled);

  static const double _maxShift = 36;

  HoboPagerController _pager;
  set pager(HoboPagerController value) {
    if (identical(_pager, value)) return;
    if (attached) _pager.removeListener(markNeedsPaint);
    _pager = value;
    if (attached) _pager.addListener(markNeedsPaint);
    markNeedsPaint();
  }

  int _index;
  set index(int value) {
    if (_index == value) return;
    _index = value;
    markNeedsPaint();
  }

  bool _enabled;
  set enabled(bool value) {
    if (_enabled == value) return;
    _enabled = value;
    markNeedsPaint();
  }

  double get _dx {
    if (!_enabled) return 0;
    final delta = (_index - _pager.page).clamp(-1.0, 1.0);
    if (delta.abs() < 1e-4) return 0;
    return delta * _maxShift;
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _pager.addListener(markNeedsPaint);
  }

  @override
  void detach() {
    _pager.removeListener(markNeedsPaint);
    super.detach();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (child == null) return;
    final dx = _dx;
    context.paintChild(child!, dx == 0 ? offset : offset + Offset(dx, 0));
  }

  @override
  bool hitTestChildren(
    SliverHitTestResult result, {
    required double mainAxisPosition,
    required double crossAxisPosition,
  }) {
    return super.hitTestChildren(
      result,
      mainAxisPosition: mainAxisPosition,
      crossAxisPosition: crossAxisPosition - _dx,
    );
  }

  @override
  void applyPaintTransform(RenderObject child, Matrix4 transform) {
    final dx = _dx;
    if (dx != 0) transform.translateByDouble(dx, 0, 0, 1);
    super.applyPaintTransform(child, transform);
  }
}
