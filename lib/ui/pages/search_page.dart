import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../data/block_rules.dart';
import '../../data/follow_tags.dart';
import '../../data/followed_search.dart';
import '../../data/font_scale.dart';
import '../../data/models.dart';
import '../../data/repo.dart';
import '../../data/settings.dart';
import '../chrome.dart';
import '../font_tuning.dart';
import '../routes.dart';
import '../widgets/capsule.dart';
import '../widgets/common.dart';
import '../widgets/date_range_picker.dart';
import '../widgets/feed_list.dart';
import '../widgets/glyphs.dart';
import '../widgets/pager.dart';
import '../widgets/refresh.dart';
import '../widgets/remote_image.dart';
import '../widgets/user_list.dart';
import 'hot_search_page.dart';

enum _SearchMode { feed, users, topics }

/// 发现页的两个内容页：热搜榜与推荐博文，用胶囊横向分页。
enum _DiscoverTab { hot, posts }

/// 发现页：搜索、热搜榜、搜索历史。
class SearchPage extends StatefulWidget {
  const SearchPage({
    super.key,
    this.initialQuery = '',
    this.showBack = true,
    this.expandSearch = false,
    this.popOnBack = false,
  });

  final String initialQuery;
  final bool showBack;

  /// 打开即展开并聚焦搜索框（顶栏搜索按钮直达搜索框，不先展示热搜 / 推荐博文胶囊）。
  final bool expandSearch;

  /// 返回时直接退回上一页（从发现页点热搜另起结果页时为 true，直接回到原发现页与滚动位置）。
  final bool popOnBack;

  @override
  State<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends State<SearchPage>
    with WidgetsBindingObserver, TickerProviderStateMixin {
  late final TextEditingController _input = TextEditingController(
    text: widget.initialQuery,
  );
  final FocusNode _focus = FocusNode();
  Timer? _debounce;

  /// 胶囊与三个结果页共用的一条弹簧。
  late final HoboPagerController _pager = HoboPagerController(
    vsync: this,
    count: _SearchMode.values.length,
  );

  /// 只挂载点过的分类：三个结果列表一起请求没必要。
  final Set<_SearchMode> _mounted = {_SearchMode.feed};

  String _query = '';
  String _draft = '';
  bool _updatingInput = false;
  int _suggestSeq = 0;
  _SearchMode _mode = _SearchMode.feed;
  SearchSort _sort = SearchSort.comprehensive;
  SearchFilter _filter = SearchFilter.empty;
  List<String> _suggestions = const [];
  List<User> _followedCandidates = const [];
  List<HotItem> _hot = const [];
  HotBoard _hotBoard = HotBoard.realtime;
  bool _loadingHot = true;
  String? _hotError;
  bool _historyCollapsed = false;

  _DiscoverTab _discoverTab = _DiscoverTab.hot;

  /// 热搜 / 推荐博文两页与胶囊共用的一条弹簧。
  late final HoboPagerController _discoverPager = HoboPagerController(
    vsync: this,
    count: _DiscoverTab.values.length,
  );

  /// 发现页两个内容页：只挂载访问过的页，避免打开搜索框时把离屏推荐博文整棵树一起建出来。
  final Set<_DiscoverTab> _mountedDiscover = {_DiscoverTab.hot};

  /// 发现页推荐博文流（对标官方版发现页热搜下方推荐微博）。
  DiscoverChannel _discoverChannel = DiscoverChannel.hot;
  final Map<DiscoverChannel, FeedController> _discoverFeeds = {};
  final ScrollController _hotScroll = _PersistentScrollController();
  final ScrollController _discoverScroll = _PersistentScrollController();

  /// 发现页搜索框展开 / 收起动画。收起后不保留 SearchField 的焦点与键盘。
  /// 160ms 既保留展开视觉过渡，也大幅缩短点击发现页搜索按钮后等待弹键盘的延迟。
  static const Duration _searchMotion = Duration(milliseconds: 160);
  static const double _toolbarHeight = 56;
  late final AnimationController _searchAnim;
  bool _searchOpen = false;
  bool _collapsing = false;
  bool _focusAfterExpand = false;
  bool _metricsScheduled = false;
  Timer? _warmFollowedTimer;

  /// 系统键盘是否曾经弹起：它落下而搜索框还开着，就是系统返回收起了键盘。
  bool _keyboardWasVisible = false;

  /// 发现页两个列表的滚动显隐累计位移；方向反转或到达顶部时清零。
  double _discoverScrollAccum = 0;
  double _hotLastPixels = 0;

  /// 发现页底栏刷新指示器（与首页同款）的滚动累计与命令游标。
  ChromeController? _chrome;
  int _seenDiscoverTopRequests = 0;
  int _seenDiscoverRefreshRequests = 0;
  bool _discoverRefreshBusy = false;
  double _discoverIndicatorScrollAccum = 0;

  FeedController? _feed;
  UserListController? _users;
  List<TopicItem> _topics = const [];
  bool _loadingTopics = false;

  @override
  void initState() {
    super.initState();
    _searchOpen =
        widget.initialQuery.trim().isNotEmpty || widget.expandSearch;
    _searchAnim =
        AnimationController(
            vsync: this,
            duration: _searchMotion,
            value: _searchOpen ? 1 : 0,
          )
          ..addStatusListener(_onSearchAnimStatus);
    WidgetsBinding.instance.addObserver(this);
    _draft = widget.initialQuery.trim();
    // 带着关键词直接进搜索结果时还没有请求热搜；留待清空 / 返回时再补拉。
    if (widget.initialQuery.trim().isNotEmpty) _loadingHot = false;
    if (widget.expandSearch && widget.initialQuery.trim().isEmpty) {
      _focusAfterExpand = true;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      // 延后预热已关注列表，避免页面转场与弹出输入法首帧被同步读盘 JSON 抢占主线程。
      _warmFollowedTimer = Timer(const Duration(milliseconds: 450), () {
        if (mounted) unawaited(context.read<Repo>().warmFollowedUsers());
      });
      if (widget.initialQuery.isNotEmpty) {
        _submit(widget.initialQuery);
      } else {
        _loadHot();
        if (_focusAfterExpand &&
            _searchOpen &&
            !_collapsing &&
            _query.isEmpty) {
          _focusAfterExpand = false;
          // 独立搜索页已关闭随键盘压缩与整页重建，首帧直接请求焦点，
          // 不再等待 CardPageRoute 弹簧拖尾（约 450–550ms）才弹输入法。
          _focus.requestFocus();
        }
      }
    });
    _input.addListener(_onInputChanged);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _chrome?.removeListener(_handleChromeCommand);
    _warmFollowedTimer?.cancel();
    _debounce?.cancel();
    _searchAnim.dispose();
    _input.dispose();
    _focus.dispose();
    _pager.dispose();
    _discoverPager.dispose();
    _feed?.dispose();
    _users?.dispose();
    _hotScroll.dispose();
    _discoverScroll.dispose();
    for (final c in _discoverFeeds.values) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final chrome = context.read<ChromeController>();
    if (!identical(chrome, _chrome)) {
      _chrome?.removeListener(_handleChromeCommand);
      _chrome = chrome..addListener(_handleChromeCommand);
      _seenDiscoverTopRequests = chrome.discoverTopRequests;
      _seenDiscoverRefreshRequests = chrome.discoverRefreshRequests;
    }
  }

  /// 底栏「发现」格的点击命令：回顶 / 刷新当前发现页内容。
  void _handleChromeCommand() {
    final chrome = _chrome;
    if (chrome == null) return;
    final wantRefresh =
        chrome.discoverRefreshRequests != _seenDiscoverRefreshRequests;
    final wantTop = chrome.discoverTopRequests != _seenDiscoverTopRequests;
    _seenDiscoverRefreshRequests = chrome.discoverRefreshRequests;
    _seenDiscoverTopRequests = chrome.discoverTopRequests;
    // 独立搜索页不接管底栏「发现」按钮。
    if (widget.showBack) return;
    // 正在搜索时不刷新被结果页盖住的发现页内容。
    if (_searchOpen || _query.isNotEmpty || _draft.isNotEmpty) return;
    if (wantRefresh) {
      chrome.setHidden(false);
      unawaited(_refreshDiscoverFromTop());
    } else if (wantTop) {
      chrome.setHidden(false);
      unawaited(_handleDiscoverTop());
    }
  }

  /// 非订阅读取当前键盘高度：严禁在回调里调 `MediaQuery.maybeViewInsetsOf(context)`，
  /// 否则会把整棵 SearchPage 订阅到 viewInsets，键盘弹起动画每一帧都整页重建。
  double _currentKeyboardInset() {
    final viewBottom = View.maybeOf(context)?.viewInsets.bottom ?? 0;
    if (viewBottom > 0) return viewBottom;
    final mq =
        context
                .getElementForInheritedWidgetOfExactType<MediaQuery>()
                ?.widget
            as MediaQuery?;
    return mq?.data.viewInsets.bottom ?? 0;
  }

  /// 系统键盘收起时同步把搜索框反向收缩：有些机型（尤其手势返回）不会
  /// 把焦点从输入框上移走，只把软键盘落下去，仅靠 PopScope 兜不住。
  @override
  void didChangeMetrics() {
    if (_metricsScheduled) return;
    _metricsScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _metricsScheduled = false;
      if (!mounted) return;
      if (ModalRoute.of(context)?.isCurrent != true) {
        _keyboardWasVisible = false;
        return;
      }
      final visible = _currentKeyboardInset() > 0;
      if (visible) {
        // 只有本页搜索框尚未提交结果且真正持有焦点时，键盘才算由它唤起。
        // 带 initialQuery 打开的结果页或已提交搜索词后，键盘收起途中残余帧不应置位，
        // 否则会误以为本页键盘被系统返回收起并自动退回浏览页。
        if (_query.isEmpty && _searchOpen && _focus.hasFocus) {
          _keyboardWasVisible = true;
        }
        return;
      }
      if (!_keyboardWasVisible) return;
      _keyboardWasVisible = false;
      if (_searchOpen && !_collapsing) {
        // 搜索框里已有输入字符（草稿或结果词）时，收起输入法只释放焦点，
        // 不自动清空输入内容或折叠搜索栏。
        if (_hasSearchText || _input.text.isNotEmpty) {
          _focus.unfocus();
          return;
        }
        _collapseSearch();
      }
    });
  }

  /// 横滑经过哪一格就先挂上哪一格，松手落格时内容已经在了。
  void _mount(int index) {
    final mode = _SearchMode.values[index];
    if (_mounted.contains(mode)) return;
    setState(() => _mounted.add(mode));
  }

  void _onInputChanged() {
    if (_updatingInput) return;
    final text = _input.text.trim();
    if (text == _draft && _query.isEmpty) return;
    if (text == _query && _query.isNotEmpty) return;
    _debounce?.cancel();
    final seq = ++_suggestSeq;
    if (text.isEmpty) {
      setState(() {
        _draft = '';
        _query = '';
        _suggestions = const [];
        _followedCandidates = const [];
      });
      if (_hot.isEmpty && !_loadingHot) _loadHot();
      return;
    }
    final repo = context.read<Repo>();
    final localFollowed = repo.matchFollowedUsersLocally(text);
    setState(() {
      _draft = text;
      // 编辑关键词时回到候选项视图，随时能看到已关注博主推荐与关键词联想。
      _query = '';
      _suggestions = const [];
      _followedCandidates = localFollowed;
    });
    _debounce = Timer(const Duration(milliseconds: 280), () async {
      if (!mounted || seq != _suggestSeq) return;
      final results = await Future.wait<Object?>([
        repo.suggest(text).catchError((_) => const <String>[]),
        repo.matchFollowedUsers(text).catchError((_) => localFollowed),
      ]);
      if (!mounted || seq != _suggestSeq || _query.isNotEmpty) return;
      setState(() {
        _suggestions = (results[0] as List<String>?) ?? const [];
        _followedCandidates = (results[1] as List<User>?) ?? localFollowed;
      });
    });
  }

  Future<void> _loadHot() async {
    setState(() {
      _loadingHot = true;
      _hotError = null;
    });
    try {
      final repo = context.read<Repo>();
      final items = await repo.hot(board: _hotBoard);
      if (!mounted) return;
      setState(() {
        _hot = items;
        _loadingHot = false;
      });
    } on Object catch (e) {
      if (!mounted) return;
      setState(() {
        _hotError = e.toString();
        _loadingHot = false;
      });
    }
  }

  void _setChromeHidden(bool hidden) {
    context.read<ChromeController>().setHidden(hidden);
  }

  /// 从右侧小胶囊展开成完整搜索框；焦点等展开动画结束后才请求。
  void _expandSearch() => _revealSearch(focus: true);

  void _revealSearch({required bool focus}) {
    final disabled = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    _discoverScrollAccum = 0;
    _discoverIndicatorScrollAccum = 0;
    if (!widget.showBack) _chrome?.setDiscoverRefreshPrompt(false);
    _setChromeHidden(false);
    if (_searchOpen && !_collapsing) {
      // 已经在展开途中时不再提前抢焦点，等动画结束的统一回调。
      if (focus) {
        _focusAfterExpand = true;
        if (_searchAnim.value >= 1) _focus.requestFocus();
      }
      return;
    }
    setState(() {
      _searchOpen = true;
      _collapsing = false;
      _focusAfterExpand = focus;
    });
    _searchAnim.duration = disabled ? Duration.zero : _searchMotion;
    if (disabled) {
      _searchAnim.value = 1;
    } else {
      _searchAnim.forward(from: _searchAnim.value);
    }
  }

  /// 主动释放搜索框与路由当前焦点，避免提交热搜或从详情页返回时自动弹起输入法。
  void _unfocusSearch() {
    _focusAfterExpand = false;
    _focus.unfocus();
    final primary = FocusManager.instance.primaryFocus;
    if (primary != null && primary != _focus) {
      primary.unfocus();
    }
  }

  /// 收起搜索框：键盘落下、输入清空，动画反向收缩到右侧小胶囊。
  void _collapseSearch() {
    if (!_searchOpen || _collapsing) return;
    _keyboardWasVisible = false;
    final disabled = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    _setChromeHidden(false);
    _debounce?.cancel();
    _suggestSeq++;
    _unfocusSearch();
    _updatingInput = true;
    _input.clear();
    _updatingInput = false;
    _collapsing = true;
    setState(() {
      _draft = '';
      _query = '';
      _suggestions = const [];
      _followedCandidates = const [];
    });
    // 独立搜索页可能是带着关键词直接进来的：回到搜索浏览页时补拉热搜。
    if (_hot.isEmpty && !_loadingHot) _loadHot();
    if (_mountedDiscover.contains(_DiscoverTab.posts) &&
        _discoverFeeds.isEmpty) {
      _ensureDiscoverFeed(_discoverChannel);
    }
    _searchAnim.duration = disabled ? Duration.zero : _searchMotion;
    if (disabled) {
      _searchAnim.value = 0;
    } else {
      _searchAnim.reverse();
    }
  }

  void _onSearchAnimStatus(AnimationStatus status) {
    if (!mounted) return;
    if (status == AnimationStatus.completed) {
      if (!_focusAfterExpand || _query.isNotEmpty) {
        _focusAfterExpand = false;
        return;
      }
      _focusAfterExpand = false;
      // 等 SearchField 这一帧真正挂上 FocusNode 再请求焦点。
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _searchOpen && !_collapsing && _query.isEmpty) {
          _focus.requestFocus();
        }
      });
    } else if (status == AnimationStatus.dismissed && _searchOpen) {
      setState(() {
        _searchOpen = false;
        _collapsing = false;
      });
    }
  }

  /// 有搜索词 / 草稿时，返回与点搜索框清空按钮一致：先回到搜索浏览页；
  /// 没有输入时再真正退回上一页（发现页则收起搜索框）。
  bool get _hasSearchText => _query.isNotEmpty || _draft.isNotEmpty;

  /// 返回时是否应先在页内收起搜索态，而不是直接弹出当前路由：
  /// - 发现页（无上一页）：搜索框展开时先收起搜索框；
  /// - 从发现页点热搜另起的结果页（[SearchPage.popOnBack]）：直接退回原发现页，
  ///   保留发现页的榜单、搜索历史折叠状态与滚动位置，不再叠出第二层热搜页；
  /// - 其他独立搜索页（如顶栏直达搜索）：有搜索词 / 草稿时先回到本页热搜列表（issue #54）。
  bool get _shouldCollapseOnBack =>
      widget.showBack ? (!widget.popOnBack && _hasSearchText) : _searchOpen;

  void _handleBack() {
    if (_shouldCollapseOnBack) {
      _collapseSearch();
      return;
    }
    Navigator.of(context).maybePop();
  }

  /// 发现页两个内容页共用：向下滚动累计超过阈值才藏顶栏/底栏，
  /// 反向滚动或回到顶部立即恢复。阈值与首页 FeedPage 保持一致。
  void _handleDiscoverScroll(double delta, bool atTop) {
    final chrome = _chrome;
    final trackIndicator = chrome != null && !widget.showBack;
    if (_searchOpen || _query.isNotEmpty || _draft.isNotEmpty) {
      _discoverScrollAccum = 0;
      _discoverIndicatorScrollAccum = 0;
      if (trackIndicator) chrome.setDiscoverRefreshPrompt(false);
      _setChromeHidden(false);
      return;
    }
    if (atTop) {
      _discoverScrollAccum = 0;
      _discoverIndicatorScrollAccum = 0;
      if (trackIndicator) chrome.setDiscoverRefreshPrompt(false);
      _setChromeHidden(false);
      return;
    }
    if (delta == 0) {
      _discoverScrollAccum = 0;
      return;
    }
    if ((delta > 0 && _discoverScrollAccum < 0) ||
        (delta < 0 && _discoverScrollAccum > 0)) {
      _discoverScrollAccum = 0;
    }
    _discoverScrollAccum += delta;
    final scroll = _discoverTab == _DiscoverTab.hot
        ? _hotScroll
        : _discoverScroll;
    final pixels = scroll.hasClients ? scroll.position.pixels : 0.0;
    if (trackIndicator) {
      _updateDiscoverIndicatorOnScroll(
        chrome: chrome,
        delta: delta,
        pixels: pixels,
      );
    }
    if (_discoverScrollAccum > 24 && pixels > 240) {
      _discoverScrollAccum = 0;
      _setChromeHidden(true);
    } else if (_discoverScrollAccum < -16) {
      _discoverScrollAccum = 0;
      _setChromeHidden(false);
    }
  }

  /// 向下浏览发现页后把底栏「发现」按钮切成刷新按钮（与首页普通模式同一规则）。
  void _updateDiscoverIndicatorOnScroll({
    required ChromeController chrome,
    required double delta,
    required double pixels,
  }) {
    if (chrome.discoverIndicator == HomeIndicatorMode.refreshing ||
        chrome.discoverIndicator == HomeIndicatorMode.count) {
      _discoverIndicatorScrollAccum = 0;
      return;
    }
    if (delta > 0) {
      _discoverIndicatorScrollAccum += delta;
      if (pixels > 120 && _discoverIndicatorScrollAccum >= 48) {
        _discoverIndicatorScrollAccum = 0;
        chrome.setDiscoverRefreshPrompt(true);
      }
    } else if (delta < 0) {
      _discoverIndicatorScrollAccum = 0;
    }
  }

  bool _onHotScroll(ScrollNotification notification) {
    if (notification.metrics.axis != Axis.vertical) return false;
    if (notification is ScrollStartNotification) {
      _hotLastPixels = notification.metrics.pixels;
    } else if (notification is ScrollUpdateNotification) {
      final pixels = notification.metrics.pixels;
      final delta = pixels - _hotLastPixels;
      _hotLastPixels = pixels;
      if (delta.abs() > 0.5) {
        _handleDiscoverScroll(delta, pixels <= 8);
      }
    } else if (notification is ScrollEndNotification) {
      _handleDiscoverScroll(0, notification.metrics.pixels <= 8);
    }
    return false;
  }

  void _submit(String text) {
    final query = text.trim();
    if (query.isEmpty) return;
    // 提交后主动失焦收键盘是正常操作，不能走 didChangeMetrics 的
    // 「系统返回收起键盘就一并收起搜索框」分支。
    _keyboardWasVisible = false;
    _setChromeHidden(false);
    // 发现页是底栏的一级页面，自己没有路由可退：点热搜就另起一页搜索，
    // 返回时直接弹回发现页（保留原热搜列表滚动位置），而不是把整个 App 退掉。
    if (!widget.showBack) {
      _collapseSearch();
      context.read<Settings>().pushSearchHistory(query);
      openSearch(context, query: query, popOnBack: true);
      return;
    }
    _debounce?.cancel();
    _suggestSeq++;
    _updatingInput = true;
    _input
      ..text = query
      ..selection = TextSelection.collapsed(offset: query.length);
    _updatingInput = false;
    _keyboardWasVisible = false;
    _unfocusSearch();
    context.read<Settings>().pushSearchHistory(query);
    _feed?.dispose();
    _users?.dispose();
    setState(() {
      _query = query;
      _draft = query;
      _suggestions = const [];
      _followedCandidates = const [];
      _mode = _SearchMode.feed;
      _mounted
        ..clear()
        ..add(_SearchMode.feed);
      _feed = _createSearchFeed(query, _sort, _filter);
      _users = null;
      _topics = const [];
    });
    _pager.jumpToPage(0);
    // 从榜单直接搜时搜索框原本是收起的：展开成搜索框展示当前关键词。
    if (!_searchOpen || _collapsing) _revealSearch(focus: false);
    _feed?.ensureLoaded();
  }

  FeedController _ensureDiscoverFeed(DiscoverChannel channel) {
    final existing = _discoverFeeds[channel];
    if (existing != null) {
      unawaited(existing.ensureLoaded());
      return existing;
    }
    final repo = context.read<Repo>();
    final controller = FeedController(
      (cursor, {required force}) =>
          repo.discoverFeed(channel, sinceId: cursor, force: force),
      // 推荐流不是时间线：刷新就用最新一页整体替换，不能沿用「保留旧列表 +
      // 断档补拉」——推荐条目与旧列表不重叠时会一路沿游标补到末尾，
      // 一次刷新发出十几页请求、刷新药丸长时间不落，列表还会被撑到几百条。
      keepPreviousOnRefresh: false,
    );
    _discoverFeeds[channel] = controller;
    unawaited(controller.ensureLoaded());
    return controller;
  }

  void _switchDiscoverChannel(DiscoverChannel channel) {
    if (channel == _discoverChannel) return;
    setState(() => _discoverChannel = channel);
    _ensureDiscoverFeed(channel);
  }

  void _mountDiscover(int index) {
    if (index < 0 || index >= _DiscoverTab.values.length) return;
    final tab = _DiscoverTab.values[index];
    if (_mountedDiscover.contains(tab)) return;
    setState(() => _mountedDiscover.add(tab));
    if (tab == _DiscoverTab.posts) {
      _ensureDiscoverFeed(_discoverChannel);
    }
  }

  void _switchDiscoverTab(_DiscoverTab tab) {
    if (tab == _discoverTab) return;
    _discoverScrollAccum = 0;
    _discoverIndicatorScrollAccum = 0;
    _setChromeHidden(false);
    setState(() {
      _discoverTab = tab;
      _mountedDiscover.add(tab);
    });
    if (tab == _DiscoverTab.posts) {
      _ensureDiscoverFeed(_discoverChannel);
    }
    final chrome = _chrome;
    if (chrome != null && !widget.showBack) {
      if (chrome.discoverIndicator != HomeIndicatorMode.refreshing) {
        chrome.resetDiscoverIndicator();
        final scroll = tab == _DiscoverTab.hot ? _hotScroll : _discoverScroll;
        if (scroll.hasClients && scroll.position.pixels > 120) {
          chrome.setDiscoverRefreshPrompt(true);
        }
      }
    }
  }

  Future<void> _refreshDiscoverFeed() async {
    await _refreshDiscoverContent();
  }

  /// 刷新发现页当前内容（热搜 / 推荐博文），并把过程反馈到底栏「发现」指示器。
  Future<void> _refreshDiscoverContent() async {
    final chrome = _chrome;
    if (chrome == null || widget.showBack || _discoverRefreshBusy) return;
    _discoverRefreshBusy = true;
    final wasPrompt = chrome.discoverIndicator == HomeIndicatorMode.refresh;
    chrome.beginDiscoverRefresh();
    try {
      if (_discoverTab == _DiscoverTab.hot) {
        if (_loadingHot) {
          chrome.cancelDiscoverRefresh(restoreRefresh: wasPrompt);
          return;
        }
        await _loadHot();
        if (!mounted) return;
        if (_hotError != null) {
          chrome.cancelDiscoverRefresh(restoreRefresh: wasPrompt);
        } else {
          chrome.completeDiscoverRefresh(0);
        }
        return;
      }
      final feed = _ensureDiscoverFeed(_discoverChannel);
      if (feed.loading || feed.refreshing) {
        // 首次加载 / 上一次刷新还在进行：别把指示器提前切成「0 条」。
        chrome.cancelDiscoverRefresh(restoreRefresh: wasPrompt);
        return;
      }
      await feed.refresh();
      if (!mounted) return;
      if (feed.error != null) {
        chrome.cancelDiscoverRefresh(restoreRefresh: wasPrompt);
      } else {
        _discoverIndicatorScrollAccum = 0;
        chrome.completeDiscoverRefresh(feed.lastRefreshNewCount);
      }
    } finally {
      _discoverRefreshBusy = false;
    }
  }

  /// 单击底栏「发现」：刷新按钮态直接刷新；滚在下方先回顶；已在顶部则刷新。
  Future<void> _handleDiscoverTop() async {
    final chrome = _chrome;
    if (chrome == null || widget.showBack) return;
    if (chrome.discoverIndicator == HomeIndicatorMode.refresh) {
      await _refreshDiscoverContent();
      return;
    }
    final scroll = _discoverTab == _DiscoverTab.hot
        ? _hotScroll
        : _discoverScroll;
    if (scroll.hasClients && scroll.position.pixels > 8) {
      if (MediaQuery.maybeDisableAnimationsOf(context) == true) {
        scroll.jumpTo(0);
      } else {
        await scroll.animateTo(
          0,
          duration: const Duration(milliseconds: 240),
          curve: Curves.easeOutCubic,
        );
      }
      return;
    }
    await _refreshDiscoverContent();
  }

  /// 双击底栏「发现」：先平滑回顶，再刷新当前发现页内容。
  Future<void> _refreshDiscoverFromTop() async {
    final scroll = _discoverTab == _DiscoverTab.hot
        ? _hotScroll
        : _discoverScroll;
    if (scroll.hasClients && scroll.position.pixels > 1) {
      if (MediaQuery.maybeDisableAnimationsOf(context) == true) {
        scroll.jumpTo(0);
      } else {
        await scroll.animateTo(
          0,
          duration: const Duration(milliseconds: 240),
          curve: Curves.easeOutCubic,
        );
      }
      if (!mounted) return;
    }
    await _refreshDiscoverContent();
  }

  FeedController _createSearchFeed(
    String query,
    SearchSort sort,
    SearchFilter filter,
  ) {
    return FeedController((cursor, {required force}) async {
      final page = int.tryParse(cursor ?? '1') ?? 1;
      final result = await context.read<Repo>().search(
        query,
        page: page,
        sort: sort,
        filter: filter,
        force: force,
      );
      return FeedPage(
        result.items,
        result.hasMore == false ? null : '${page + 1}',
        hasMore: result.hasMore,
      );
    });
  }

  void _switchSort(SearchSort sort) {
    if (sort == _sort || _query.isEmpty) return;
    _feed?.dispose();
    setState(() {
      _sort = sort;
      _feed = _createSearchFeed(_query, sort, _filter);
    });
    _feed?.ensureLoaded();
  }

  Future<void> _openFilterSheet() async {
    final next = await _showSearchFilterSheet(context, _filter);
    if (next == null || !mounted) return;
    _applySearchFilter(next);
  }

  Future<void> _openTimeRangeSheet() async {
    final picked = await showWeiboTimeRangeSheet(
      context,
      initial: WeiboTimeSelection.fromFilter(_filter),
      title: '按时间查找微博',
    );
    if (picked == null || !mounted) return;
    _applySearchFilter(_filter.withTimeSelection(picked));
  }

  void _applySearchFilter(SearchFilter next) {
    _feed?.dispose();
    setState(() {
      _filter = next;
      if (_query.isNotEmpty) {
        _feed = _createSearchFeed(_query, _sort, _filter);
      }
    });
    _feed?.ensureLoaded();
  }

  void _switchMode(_SearchMode mode) {
    setState(() {
      _mode = mode;
      _mounted.add(mode);
      if (mode == _SearchMode.users && _users == null) {
        final query = _query;
        _users = UserListController(
          (page, {required force}) =>
              context.read<Repo>().searchUsers(query, page: page, force: force),
        );
        _users!.ensureLoaded();
      }
      if (mode == _SearchMode.topics &&
          _topics.isEmpty &&
          !_loadingTopics) {
        _loadTopics();
      }
    });
  }

  Future<void> _loadTopics() async {
    final query = _query;
    if (query.isEmpty) return;
    setState(() => _loadingTopics = true);
    try {
      final topics = await context.read<Repo>().searchTopics(query);
      if (mounted) {
        setState(() {
          _topics = topics;
          _loadingTopics = false;
        });
      }
    } on Object catch (e) {
      if (!mounted) return;
      setState(() => _loadingTopics = false);
      showHoboToast(context, e.toString(), level: BannerLevel.error);
    }
  }

  @override
  Widget build(BuildContext context) {
    // 只有作为底栏一级页面的发现页跟随 ChromeController 的滚动显隐；
    // 独立搜索页（有路由可退）不该被壳层的隐藏状态带跑。
    final chromeHidden = widget.showBack
        ? false
        : context.select<ChromeController, bool>((c) => c.hidden);
    final searchActive = _query.isNotEmpty || _draft.isNotEmpty;
    final leading = _buildBarLeading();
    return PopScope(
      // 有搜索词 / 草稿时，系统返回与点搜索框清空按钮一致：先回到搜索浏览页，
      // 而不是把整个搜索页弹回微博首页（issue #54）。
      // 从发现页点热搜另起的结果页（popOnBack）则直接弹回发现页，保留原滚动位置。
      // 发现页是底栏一级页面：搜索框展开时，返回先收起搜索框而不是退出 App。
      canPop: !_shouldCollapseOnBack,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_shouldCollapseOnBack) {
          _collapseSearch();
        }
      },
      child: PrismScaffold(
        // 搜索框固定在顶栏、正文均为可滚动列表；关闭随键盘逐帧压缩页面高度，
        // 避免软键盘弹出动画期间每帧触发布局重排与整页重绘导致掉帧卡顿。
        resizeToAvoidBottomInset: false,
        bar: HoboAppBar(
          leading: leading,
          // 顶栏内容自己留了左右对称的 44dp 槽位（返回 / 搜索），标题铺满整条
          // 顶栏后再居中，胶囊才会落在屏幕正中，而不是落在返回键右侧的空档里。
          centerTitle: true,
          title: _buildBarTitle(),
          titleSpacing: 0,
          toolbarHeight: _toolbarHeight,
          hidden: chromeHidden && !_searchOpen && !searchActive,
          bottom: _query.isEmpty
              ? null
              : PreferredSize(
                  preferredSize: const Size.fromHeight(48),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 264),
                        child: HoboCapsule<_SearchMode>(
                          segments: const [
                            (_SearchMode.feed, '综合'),
                            (_SearchMode.users, '用户'),
                            (_SearchMode.topics, '话题'),
                          ],
                          value: _mode,
                          onChanged: _switchMode,
                          pageController: _pager,
                        ),
                      ),
                    ),
                  ),
                ),
        ),
        // 点内容区空白：输入框为空时收起搜索栏；已有文字时仅收起键盘、保留内容。
        body: RepaintBoundary(
          child: GestureDetector(
            behavior: HitTestBehavior.translucent,
            onTap: !_searchOpen
                ? null
                : () {
                    if (_hasSearchText || _input.text.isNotEmpty) {
                      _unfocusSearch();
                    } else {
                      _collapseSearch();
                    }
                  },
            child: Builder(builder: _buildBody),
          ),
        ),
      ),
    );
  }

  Widget? _buildBarLeading() {
    if (!widget.showBack) {
      if (!_searchOpen) return null;
      return IconButton(
        onPressed: _collapseSearch,
        tooltip: '返回',
        icon: const GlyphIcon(Glyphs.chevronBack, size: 26),
      );
    }
    return HoboBackButton(onPressed: _handleBack);
  }

  Widget _buildBarTitle() {
    final fullWidth = MediaQuery.sizeOf(context).width;
    return AnimatedBuilder(
      animation: _searchAnim,
      builder: (context, _) {
        // 展开 320ms、easeOutCubic：从右侧小胶囊向两侧放大铺满顶栏。
        final t = Curves.easeOutCubic.transform(
          _searchAnim.value.clamp(0.0, 1.0),
        );
        return SizedBox(
          height: 48,
          width: double.infinity,
          child: OverflowBox(
            // AppBar 会把带 leading 的标题槽位从 44dp 之后开始；按整屏宽度铺开并
            // 右对齐，胶囊与搜索框才能以整条顶栏（而不是剩余空档）为基准排版。
            alignment: Alignment.centerRight,
            minWidth: fullWidth,
            maxWidth: fullWidth,
            child: SizedBox(
              height: 48,
              width: fullWidth,
              child: Stack(
                alignment: Alignment.centerLeft,
                children: [
                  if (t < 1)
                    Positioned.fill(
                      child: Opacity(
                        opacity: 1 - t,
                        child: IgnorePointer(
                          ignoring: t > 0,
                          child: _buildDiscoverTabSwitcher(),
                        ),
                      ),
                    ),
                  if (_searchOpen && t > 0)
                    Positioned.fill(
                      // 右侧留一点生长余量：左边缘向左推、右边缘也向右略张。
                      child: Padding(
                        // 标题现在铺满整条顶栏，展开的搜索框要避开左侧 44dp 返回键。
                        padding: EdgeInsets.only(
                          left: 44,
                          right: (1 - t) * 20,
                        ),
                        child: IgnorePointer(
                          ignoring: t < 1,
                          child: Align(
                            alignment: Alignment.centerRight,
                            child: ClipRect(
                              child: Align(
                                alignment: Alignment.centerRight,
                                widthFactor: t,
                                child: Transform.scale(
                                  alignment: Alignment.centerRight,
                                  scaleX: 0.86 + 0.14 * t,
                                  scaleY: 0.72 + 0.28 * t,
                                  child: Opacity(
                                    opacity: t,
                                    child: Focus(
                                      canRequestFocus: t >= 1,
                                      descendantsAreFocusable: t >= 1,
                                      child: _buildSearchField(),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  /// 顶栏左侧的「热搜 / 推荐博文」胶囊，与下方内容页共用一条弹簧。
  Widget _buildDiscoverTabSwitcher() {
    return Row(
      children: [
        // 与返回键 / 右侧搜索键等宽的占位，保证中间胶囊相对整条顶栏居中。
        const SizedBox(width: 44),
        Expanded(
          child: Align(
            alignment: Alignment.center,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 280),
              child: HoboCapsule<_DiscoverTab>(
                key: const ValueKey('discover-tab-capsule'),
                segments: const [
                  (_DiscoverTab.hot, '热搜'),
                  (_DiscoverTab.posts, '推荐博文'),
                ],
                value: _discoverTab,
                onChanged: _switchDiscoverTab,
                pageController: _discoverPager,
                height: 38,
              ),
            ),
          ),
        ),
        SizedBox(
          width: 44,
          height: 44,
          child: IconButton(
            key: const ValueKey('discover-search-button'),
            onPressed: _expandSearch,
            tooltip: '搜索',
            padding: EdgeInsets.zero,
            icon: const GlyphIcon(Glyphs.search, size: 22),
          ),
        ),
      ],
    );
  }

  Widget _buildSearchField() {
    return SearchField(
      key: const ValueKey('discover-search-field'),
      controller: _input,
      focusNode: _focus,
      // 首次从顶栏进搜索页由 initState 首帧回调显式请求焦点；不要长期开启
      // autofocus，否则收起后再点热搜展开搜索框或从详情页返回时会把输入法重新弹起。
      autofocus: false,
      hintText: '搜索微博、用户、话题',
      onSubmitted: () => _submit(_input.text),
      onChanged: (_) {},
    );
  }

  Widget _buildBody(BuildContext context) {
    if (_query.isEmpty) {
      return _draft.isNotEmpty
          ? _buildCandidates(context)
          : _buildDiscover(context);
    }
    return HoboPager(
      controller: _pager,
      index: _mode.index,
      onIndexChanged: (index) => _switchMode(_SearchMode.values[index]),
      onNeedsPage: _mount,
      children: [
        for (final mode in _SearchMode.values)
          _mounted.contains(mode)
              ? _resultsFor(context, mode)
              : const SizedBox.shrink(),
      ],
    );
  }

  Widget _resultsFor(BuildContext context, _SearchMode mode) {
    final topInset = pageTopInset(context);
    switch (mode) {
      case _SearchMode.feed:
        final feed = _feed;
        if (feed == null) return const SizedBox.shrink();
        return StatusList(
          controller: feed,
          padding: EdgeInsets.fromLTRB(16, topInset, 16, 24),
          refreshInset: topInset,
          dockInset: false,
          leading: [
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Row(
                children: [
                  Expanded(
                    child: SizedBox(
                      height: 36,
                      child: ListView(
                        scrollDirection: Axis.horizontal,
                        children: [
                          for (final sort in SearchSort.values) ...[
                            if (context.isM3)
                              FilterChip(
                                label: sort.label,
                                selected: sort == _sort,
                                onSelected: (_) => _switchSort(sort),
                              )
                            else
                              Chip(
                                label: sort.label,
                                selected: sort == _sort,
                                onPressed: () => _switchSort(sort),
                              ),
                            const SizedBox(width: 8),
                          ],
                          WeiboTimeFilterPill(
                            key: const ValueKey('search-time-filter-pill'),
                            selection: WeiboTimeSelection.fromFilter(_filter),
                            onTap: _openTimeRangeSheet,
                            onClear: _filter.hasTimeFilter
                                ? () => _applySearchFilter(
                                    _filter.withTimeSelection(
                                      WeiboTimeSelection.any,
                                    ),
                                  )
                                : null,
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  _buildFilterPill(context),
                ],
              ),
            ),
          ],
          emptyTitle: '没有找到「$_query」',
          onOpenStatus: (status) {
            _unfocusSearch();
            openStatus(context, status);
          },
          onOpenUser: (user) {
            _unfocusSearch();
            openUser(context, user);
          },
          onOpenImage: (pics, index) {
            _unfocusSearch();
            openImages(context, pics: pics, index: index);
          },
          onOpenVideo: (videos, index) {
            _unfocusSearch();
            openVideos(context, videos, index: index);
          },
          onLink: (url) {
            _unfocusSearch();
            handleLink(context, url);
          },
          onOpenArticle: (article) {
            _unfocusSearch();
            openArticle(context, article);
          },
          onEditHistory: (status) {
            _unfocusSearch();
            openStatusEditHistory(context, status);
          },
          onLongPressStatus: (status) {
            _unfocusSearch();
            return showStatusActions(context, status);
          },
        );
      case _SearchMode.users:
        final users = _users;
        if (users == null) return const SizedBox.shrink();
        return UserListView(
          controller: users,
          topInset: topInset,
          onOpen: (user) {
            _unfocusSearch();
            openUser(context, user);
          },
          emptyTitle: '没有找到相关用户',
        );
      case _SearchMode.topics:
        if (_loadingTopics) return const HoboLoading(label: '正在搜索话题…');
        if (_topics.isEmpty) {
          return HoboEmpty(
            title: '没有找到相关话题',
            message: '换个关键词试试',
            icon: HoboGlyphs.tag,
          );
        }
        return ListView.separated(
          padding: EdgeInsets.fromLTRB(
            16,
            topInset,
            16,
            pageBottomInset(context),
          ),
          itemCount: _topics.length,
          separatorBuilder: (_, _) => const SizedBox(height: 8),
          itemBuilder: (context, index) {
            final topic = _topics[index];
            return HoboCard(
              onPressed: () {
                _unfocusSearch();
                openTopic(context, topic.title);
              },
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '#${topic.title}#',
                    style: AppTextStyle.body.of(context).copyWith(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: context.colorScheme.onSurface,
                    ),
                  ),
                  if (topic.desc1.isNotEmpty || topic.desc2.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      [topic.desc1, topic.desc2]
                          .where((s) => s.isNotEmpty)
                          .join(' · '),
                      style: AppTextStyle.caption1.of(context).copyWith(
                        fontSize: 11,
                        color: context.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ],
              ),
            );
          },
        );
    }
  }

  Widget _buildCandidates(BuildContext context) {
    final tags = context.watch<FollowTags>();
    final draft = _draft;
    final followed = _followedCandidates;
    final suggestions = _suggestions.take(8).toList();
    final hasExactSuggestion = suggestions.any(
      (item) => item.trim().toLowerCase() == draft.toLowerCase(),
    );
    final children = <Widget>[];

    if (followed.isNotEmpty) {
      children.add(
        Text(
          '已关注博主',
          style: AppTextStyle.headline.of(context).copyWith(
            fontSize: 15,
            color: context.colorScheme.onSurface,
          ),
        ),
      );
      children.add(const SizedBox(height: 8));
      children.add(
        HoboCard(
          padding: EdgeInsets.zero,
          child: ClipRSuperellipse(
            borderRadius: BorderRadius.circular(context.corner(hoboCardRadius)),
            child: Column(
              children: [
                for (var i = 0; i < followed.length; i++) ...[
                  if (i > 0)
                    Container(
                      height: 0.5,
                      margin: const EdgeInsets.only(left: 64),
                      color: context.colorScheme.outlineVariant.withValues(
                        alpha: 0.4,
                      ),
                    ),
                  _FollowedCandidateRow(
                    user: followed[i],
                    query: draft,
                    tag: tags.tagOf(followed[i].id),
                    onPressed: () {
                      _keyboardWasVisible = false;
                      _focus.unfocus();
                      openUser(context, followed[i]);
                    },
                  ),
                ],
              ],
            ),
          ),
        ),
      );
      children.add(const SizedBox(height: 20));
    }

    if (suggestions.isNotEmpty) {
      children.add(
        Text(
          '联想',
          style: AppTextStyle.headline.of(context).copyWith(
            fontSize: 15,
            color: context.colorScheme.onSurface,
          ),
        ),
      );
      children.add(const SizedBox(height: 8));
      children.add(
        HoboCard(
          padding: EdgeInsets.zero,
          child: ClipRSuperellipse(
            borderRadius: BorderRadius.circular(context.corner(hoboCardRadius)),
            child: Column(
              children: [
                for (final suggestion in suggestions)
                  HoboRow(
                    title: suggestion,
                    leading: const GlyphIcon(Glyphs.search, size: 18),
                    onPressed: () => _submit(suggestion),
                  ),
              ],
            ),
          ),
        ),
      );
      children.add(const SizedBox(height: 12));
    }

    if (!hasExactSuggestion) {
      children.add(
        HoboCard(
          padding: EdgeInsets.zero,
          child: ClipRSuperellipse(
            borderRadius: BorderRadius.circular(context.corner(hoboCardRadius)),
            child: HoboRow(
              title: '搜索「$draft」',
              leading: const GlyphIcon(Glyphs.search, size: 18),
              onPressed: () => _submit(draft),
            ),
          ),
        ),
      );
    }

    children.add(const _KeyboardBottomSpacer());

    return ListView(
      padding: EdgeInsets.fromLTRB(
        16,
        pageTopInset(context),
        16,
        pageBottomInset(context),
      ),
      children: children,
    );
  }

  Widget _buildFilterPill(BuildContext context) {
    final active = _filter.activeCount;
    final label = active > 0 ? '筛选 · $active' : '筛选';
    if (context.isM3) {
      return FilterChip(
        label: label,
        selected: active > 0,
        onSelected: (_) => unawaited(_openFilterSheet()),
      );
    }
    return Chip(
      label: label,
      selected: active > 0,
      onPressed: () => unawaited(_openFilterSheet()),
    );
  }

  Widget _buildDiscover(BuildContext context) {
    final settings = context.watch<Settings>();
    final bottomPad = pageBottomInset(context);
    BlockMatcher matcher = BlockMatcher.empty;
    try {
      matcher = context.watch<BlockList>().matcher;
    } on Object {
      matcher = BlockMatcher.empty;
    }

    // 顶栏胶囊已移到 AppBar，内容区直接铺满；搜索历史只在热搜页自己的列表里。
    return HoboPager(
      controller: _discoverPager,
      index: _discoverTab.index,
      onIndexChanged: (index) =>
          _switchDiscoverTab(_DiscoverTab.values[index]),
      onNeedsPage: _mountDiscover,
      children: [
        _buildHotPage(context, settings, matcher, bottomPad),
        _mountedDiscover.contains(_DiscoverTab.posts)
            ? _buildPostsPage(context, bottomPad)
            : const SizedBox.shrink(),
      ],
    );
  }

  /// 搜索历史：整段可折叠（默认展开），清空后收起状态复位。
  Widget _buildSearchHistory(Settings settings) {
    final history = settings.searchHistory;
    if (history.isEmpty) return const SizedBox.shrink();
    final scheme = context.colorScheme;
    return Column(
      key: const ValueKey('discover-search-history'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Semantics(
                button: true,
                expanded: !_historyCollapsed,
                label: '搜索历史',
                excludeSemantics: true,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () =>
                      setState(() => _historyCollapsed = !_historyCollapsed),
                  child: Padding(
                    key: const ValueKey('discover-history-title-padding'),
                    padding: const EdgeInsets.symmetric(vertical: 3),
                    child: Row(
                      children: [
                        Text(
                          '搜索历史',
                          style: AppTextStyle.headline.of(context).copyWith(
                            fontSize: 15,
                            color: scheme.onSurface,
                          ),
                        ),
                        const SizedBox(width: 2),
                        AnimatedRotation(
                          turns: _historyCollapsed ? 0 : 0.5,
                          duration: const Duration(milliseconds: 180),
                          child: GlyphIcon(
                            Glyphs.chevronDown,
                            size: 18,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            HoboBarAction(
              label: '清空',
              onPressed: () {
                setState(() => _historyCollapsed = false);
                settings.clearSearchHistory();
              },
            ),
          ],
        ),
        if (!_historyCollapsed) ...[
          const SizedBox(height: 2),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final item in history)
                HoboRemovableChip(
                  label: item,
                  onPressed: () => _submit(item),
                  onDeleted: () => settings.removeSearchHistory(item),
                ),
            ],
          ),
        ],
        const SizedBox(
          key: ValueKey('discover-history-bottom-gap'),
          height: 4,
        ),
      ],
    );
  }

  Widget _buildHotPage(
    BuildContext context,
    Settings settings,
    BlockMatcher matcher,
    double bottomPad,
  ) {
    final boards = HotBoard.values
        .where((board) => settings.hotBoards.contains(board))
        .toList();
    final children = <Widget>[];
    if (settings.searchHistory.isNotEmpty) {
      children.add(_buildSearchHistory(settings));
      // 搜索历史与榜单区之间只留 4dp。
      children.add(
        const SizedBox(
          key: ValueKey('discover-history-board-gap'),
          height: 4,
        ),
      );
    }
    if (boards.isEmpty) {
      children.add(
        const Padding(
          padding: EdgeInsets.only(top: 36),
          child: HoboEmpty(
            title: '没有开启热搜榜单',
            message: '可在 设置 → 浏览与显示 里选择要显示的热搜榜',
          ),
        ),
      );
    } else {
      children.add(
        Row(
          children: [
            Expanded(
              child: SizedBox(
                height: 40,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: boards.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 8),
                  itemBuilder: (context, index) {
                    final board = boards[index];
                    void onPick() {
                      if (board == _hotBoard) return;
                      // 换榜先清空：旧榜的条目停在新胶囊下面会被当成「这榜就这些」。
                      setState(() {
                        _hotBoard = board;
                        _hot = const [];
                      });
                      _loadHot();
                    }

                    if (context.isM3) {
                      return FilterChip(
                        label: board.label,
                        selected: board == _hotBoard,
                        onSelected: (_) => onPick(),
                      );
                    }
                    return Chip(
                      label: board.label,
                      selected: board == _hotBoard,
                      onPressed: onPick,
                    );
                  },
                ),
              ),
            ),
            IconButton(
              onPressed: _loadingHot ? null : _loadHot,
              tooltip: '刷新热搜',
              icon: const GlyphIcon(HoboGlyphs.refresh, size: 18),
            ),
          ],
        ),
      );
      children.add(const SizedBox(height: 8));
      if (_loadingHot && _hot.isEmpty) {
        children.add(
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 20),
            child: Center(child: ActivityIndicator(size: 22)),
          ),
        );
      } else if (_hotError != null && _hot.isEmpty) {
        children.add(
          HoboEmpty(
            title: '热搜加载失败',
            message: _hotError,
            action: TextButton(onPressed: _loadHot, child: const Text('重试')),
          ),
        );
      } else {
        final visibleHot = matcher.isActive
            ? [
                for (final item in _hot)
                  if (!matcher.shouldBlockHotItem(item)) item,
              ]
              : _hot;
        if (visibleHot.isEmpty) {
          children.add(
            const Padding(
              padding: EdgeInsets.only(top: 12),
              child: HoboEmpty(title: '暂时没有热搜', message: '下拉刷新试试'),
            ),
          );
        } else {
          children.add(
            HoboCard(
              padding: EdgeInsets.zero,
              child: Column(
                children: [
                  for (var i = 0; i < visibleHot.length; i++)
                    HotRankRow(
                      item: visibleHot[i],
                      showDivider: i != visibleHot.length - 1,
                      onPressed: () => _submit(visibleHot[i].title),
                    ),
                ],
              ),
            ),
          );
          children.add(const SizedBox(height: 14));
          children.add(
            Center(
              child: Text(
                '共 ${visibleHot.length} 条 · ${_hotBoard.label} · 下拉刷新',
                style: AppTextStyle.caption2.of(context).copyWith(
                  color: context.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          );
          children.add(const SizedBox(height: 8));
        }
      }
    }

    return HoboRefresh(
      onRefresh: _loadHot,
      topInset: 0,
      child: NotificationListener<ScrollNotification>(
        onNotification: _onHotScroll,
        child: ListView(
          key: const ValueKey('discover-hot-list'),
          controller: _hotScroll,
          physics: const AlwaysScrollableScrollPhysics(
            parent: ClampingScrollPhysics(),
          ),
          // 列表作为内容区第一层：自己避开顶栏，比 pageTopInset 再收紧 4dp。
          padding: EdgeInsets.fromLTRB(
            16,
            pageTopInset(context) - 4,
            16,
            bottomPad,
          ),
          children: children,
        ),
      ),
    );
  }

  Widget _buildPostsPage(BuildContext context, double bottomPad) {
    final discoverFeed = _ensureDiscoverFeed(_discoverChannel);
    return StatusList(
      key: const ValueKey('discover-posts-list'),
      controller: discoverFeed,
      scrollController: _discoverScroll,
      onScroll: _handleDiscoverScroll,
      onRefresh: _refreshDiscoverFeed,
      // 列表自身不再算顶栏避让；只保留频道胶囊头一份顶栏留白。
      padding: EdgeInsets.only(bottom: bottomPad),
      dockInset: false,
      // 刷新药丸单独定位，不能跟着内容 padding 一起归零，否则会藏在悬浮
      // 顶栏后面；这里与列表首项留白对齐，下拉和点按钮都能看到等待动画。
      refreshInset: pageTopInset(context),
      headerSliver: SliverToBoxAdapter(
        child: Padding(
          key: const ValueKey('discover-posts-channel-header'),
          padding: EdgeInsets.fromLTRB(
            16,
            pageTopInset(context),
            16,
            10,
          ),
          child: Row(
            children: [
              Expanded(
                child: SizedBox(
                  height: 40,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: DiscoverChannel.values.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 8),
                    itemBuilder: (context, index) {
                      final channel = DiscoverChannel.values[index];
                      final selected = channel == _discoverChannel;
                      if (context.isM3) {
                        return FilterChip(
                          label: channel.label,
                          selected: selected,
                          onSelected: (_) => _switchDiscoverChannel(channel),
                        );
                      }
                      return Chip(
                        label: channel.label,
                        selected: selected,
                        onPressed: () => _switchDiscoverChannel(channel),
                      );
                    },
                  ),
                ),
              ),
              IconButton(
                onPressed: _refreshDiscoverFeed,
                tooltip: '刷新推荐',
                icon: const GlyphIcon(HoboGlyphs.refresh, size: 18),
              ),
            ],
          ),
        ),
      ),
      emptyTitle: '暂时没有推荐博文',
      emptyMessage: '下拉或换个频道试试',
      onOpenStatus: (status) => openStatus(context, status),
      onOpenUser: (user) => openUser(context, user),
      onOpenImage: (pics, index) =>
          openImages(context, pics: pics, index: index),
      onOpenVideo: (videos, index) => openVideos(context, videos, index: index),
      onLink: (url) => handleLink(context, url),
      onOpenArticle: (article) => openArticle(context, article),
      onEditHistory: (status) => openStatusEditHistory(context, status),
      onLongPressStatus: (status) => showStatusActions(context, status),
    );
  }
}

Future<SearchFilter?> _showSearchFilterSheet(
  BuildContext context,
  SearchFilter initial,
) {
  var current = initial;
  return showSheet<SearchFilter>(
    context: context,
    builder: (sheetContext) => StatefulBuilder(
      builder: (ctx, setSheetState) {
        Widget sectionTitle(String text) => Padding(
          padding: const EdgeInsets.only(top: 12, bottom: 8),
          child: Text(
            text,
            style: AppTextStyle.subheadline.of(ctx).copyWith(
              fontWeight: FontWeight.w600,
              color: ctx.colorScheme.onSurface,
            ),
          ),
        );

        return SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      '高级搜索筛选',
                      style: AppTextStyle.title3.of(ctx).copyWith(
                        fontWeight: FontWeight.w700,
                        color: ctx.colorScheme.onSurface,
                      ),
                    ),
                    const Spacer(),
                    TextButton(
                      onPressed: () =>
                          setSheetState(() => current = SearchFilter.empty),
                      child: const Text('重置'),
                    ),
                  ],
                ),
                sectionTitle('发布时间'),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final range in SearchTimeRange.values)
                      Chip(
                        label: range.label,
                        selected: current.timeRange == range,
                        onPressed: () async {
                          if (range == SearchTimeRange.custom) {
                            final picked = await showWeiboTimeRangeSheet(
                              ctx,
                              initial: WeiboTimeSelection.fromFilter(current),
                              title: '选择发布时间',
                            );
                            if (picked != null && ctx.mounted) {
                              setSheetState(
                                () => current = current.withTimeSelection(
                                  picked,
                                ),
                              );
                            }
                            return;
                          }
                          setSheetState(() {
                            current = current.copyWith(
                              timeRange: range,
                              clearDates: true,
                            );
                          });
                        },
                      ),
                  ],
                ),
                if (current.timeRange == SearchTimeRange.custom) ...[
                  const SizedBox(height: 8),
                  SizedBox(
                    width: double.infinity,
                    child: TextButton(
                      onPressed: () async {
                        final picked = await showWeiboTimeRangeSheet(
                          ctx,
                          initial: WeiboTimeSelection.fromFilter(current),
                          title: '选择发布时间',
                        );
                        if (picked != null && ctx.mounted) {
                          setSheetState(
                            () => current = current.withTimeSelection(picked),
                          );
                        }
                      },
                      child: Text(
                        current.hasTimeFilter
                            ? '${WeiboTimeSelection.fromFilter(current).detailLabel()}（点击修改）'
                            : '点击打开日历 / 年月选择器',
                      ),
                    ),
                  ),
                ],
                sectionTitle('内容类型'),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final media in SearchMediaType.values)
                      Chip(
                        label: media.label,
                        selected: current.mediaType == media,
                        onPressed: () => setSheetState(
                          () => current = current.copyWith(mediaType: media),
                        ),
                      ),
                  ],
                ),
                sectionTitle('用户范围'),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final scope in SearchUserScope.values)
                      Chip(
                        label: scope.label,
                        selected: current.userScope == scope,
                        onPressed: () => setSheetState(
                          () => current = current.copyWith(userScope: scope),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 18),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: () => Navigator.of(sheetContext).pop(current),
                    child: const Text('应用筛选'),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    ),
  );
}

/// 搜索候选项中的已关注博主推荐行：展示头像、高亮昵称、关注身份标签与简介，点按直达主页。
class _FollowedCandidateRow extends StatelessWidget {
  const _FollowedCandidateRow({
    required this.user,
    required this.query,
    required this.tag,
    required this.onPressed,
  });

  final User user;
  final String query;
  final FollowTag? tag;
  final VoidCallback onPressed;

  String get _badgeLabel {
    if (tag != null) return tag!.menuLabel;
    if (user.specialFollow) return '特别关注';
    return '已关注';
  }

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final nameStyle = context.tuneText(
      AppTextStyle.subheadline,
      FontCategory.author,
      emphasized: true,
      fontSize: 15,
      color: scheme.onSurface,
    );
    final subStyle = AppTextStyle.caption1.of(context).copyWith(
      fontSize: 12,
      color: scheme.onSurfaceVariant,
    );
    final subtitleText = user.remark.isNotEmpty
        ? '备注：${user.remark}'
        : user.verifiedReason.isNotEmpty
        ? user.verifiedReason
        : user.description;

    return PressSurface(
      fill: const Color(0x00000000),
      shape: AppShape.none,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      onPressed: onPressed,
      child: Row(
        children: [
          Avatar(url: user.avatar, size: 38),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: _HighlightedText(
                        text: user.name,
                        query: query,
                        style: nameStyle,
                        highlightColor: scheme.primary,
                      ),
                    ),
                    if (user.verified) ...[
                      const SizedBox(width: 4),
                      const VerifiedBadge(size: 13),
                    ],
                    if (user.membership != Membership.none) ...[
                      const SizedBox(width: 4),
                      MemberBadge(svip: user.membership == Membership.svip),
                    ],
                    const SizedBox(width: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 1.5,
                      ),
                      decoration: ShapeDecoration(
                        color: scheme.primary.withValues(alpha: 0.12),
                        shape: AppShape.full,
                      ),
                      child: Text(
                        _badgeLabel,
                        style: AppTextStyle.caption2.of(context).copyWith(
                          fontSize: 10.5,
                          height: 1.15,
                          fontWeight: FontWeight.w600,
                          color: scheme.primary,
                        ),
                      ),
                    ),
                  ],
                ),
                if (subtitleText.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  user.remark.isNotEmpty
                      ? _HighlightedText(
                          text: subtitleText,
                          query: query,
                          style: subStyle,
                          highlightColor: scheme.primary,
                        )
                      : Text(
                          subtitleText,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: subStyle,
                        ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 8),
          GlyphIcon(
            Glyphs.chevronForward,
            size: 16,
            color: scheme.onSurfaceVariant,
          ),
        ],
      ),
    );
  }
}

class _HighlightedText extends StatelessWidget {
  const _HighlightedText({
    required this.text,
    required this.query,
    required this.style,
    required this.highlightColor,
  });

  final String text;
  final String query;
  final TextStyle style;
  final Color highlightColor;

  @override
  Widget build(BuildContext context) {
    final slices = highlightMatchSlices(text, query);
    return Text.rich(
      TextSpan(
        style: style,
        children: [
          for (final slice in slices)
            TextSpan(
              text: slice.text,
              style: slice.hit ? TextStyle(color: highlightColor) : null,
            ),
        ],
      ),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
  }
}

/// 话题页：一个关键词的多种排序。
class TopicPage extends StatefulWidget {
  const TopicPage({super.key, required this.query});

  final String query;

  @override
  State<TopicPage> createState() => _TopicPageState();
}

class _TopicPageState extends State<TopicPage> with TickerProviderStateMixin {
  static const _channels = TopicChannel.values;

  TopicChannel _channel = TopicChannel.comprehensive;
  final Map<TopicChannel, FeedController> _feeds = {};
  final Set<TopicChannel> _mounted = {TopicChannel.comprehensive};

  /// 胶囊与六个频道页共用的一条弹簧。
  late final HoboPagerController _pager = HoboPagerController(
    vsync: this,
    count: _channels.length,
  );

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _feedFor(_channel));
  }

  @override
  void dispose() {
    _pager.dispose();
    for (final feed in _feeds.values) {
      feed.dispose();
    }
    super.dispose();
  }

  void _mount(int index) {
    final channel = _channels[index];
    if (_mounted.contains(channel)) return;
    setState(() => _mounted.add(channel));
  }

  /// 每个频道一条流：切回来时已加载的内容和滚动位置都还在。
  FeedController _feedFor(TopicChannel channel) {
    return _feeds.putIfAbsent(channel, () {
      final controller = FeedController(
        (cursor, {required force}) => context.read<Repo>().topicChannelFeed(
          widget.query,
          channel,
          cursor: cursor,
          force: force,
        ),
      );
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (mounted) await controller.ensureLoaded();
      });
      return controller;
    });
  }

  void _selectChannel(TopicChannel channel) {
    if (channel == _channel) return;
    setState(() {
      _channel = channel;
      _mounted.add(channel);
    });
  }

  @override
  Widget build(BuildContext context) {
    final label = widget.query.startsWith('#')
        ? widget.query
        : '#${widget.query}#';
    return HoboPage(
      title: label,
      leading: const HoboBackButton(),
      bottom: PreferredSize(
        preferredSize: const Size.fromHeight(48),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: HoboCapsule<TopicChannel>(
            segments: [for (final channel in _channels) (channel, channel.label)],
            value: _channel,
            onChanged: _selectChannel,
            pageController: _pager,
          ),
        ),
      ),
      body: Builder(
        builder: (context) => HoboPager(
          controller: _pager,
          index: _channels.indexOf(_channel),
          onIndexChanged: (index) => _selectChannel(_channels[index]),
          onNeedsPage: _mount,
          children: [
            for (final channel in _channels)
              _mounted.contains(channel)
                  ? _listFor(context, channel)
                  : const SizedBox.shrink(),
          ],
        ),
      ),
    );
  }

  Widget _listFor(BuildContext context, TopicChannel channel) {
    final topInset = pageTopInset(context);
    return StatusList(
      controller: _feedFor(channel),
      padding: EdgeInsets.fromLTRB(16, topInset, 16, 24),
      refreshInset: topInset,
      dockInset: false,
      emptyTitle: '这个话题还没有内容',
      onOpenStatus: (status) => openStatus(context, status),
      onOpenUser: (user) => openUser(context, user),
      onOpenImage: (pics, index) =>
          openImages(context, pics: pics, index: index),
      onOpenVideo: (videos, index) => openVideos(context, videos, index: index),
      onLink: (url) => handleLink(context, url),
      onEditHistory: (status) => openStatusEditHistory(context, status),
      onLongPressStatus: (status) => showStatusActions(context, status),
    );
  }
}

/// 仅在候选列表尾部订阅键盘高度，让最后几项候选能滚出键盘上方，
/// 同时不把整棵 SearchPage 订阅到 `MediaQuery.viewInsets`。
class _KeyboardBottomSpacer extends StatelessWidget {
  const _KeyboardBottomSpacer();

  @override
  Widget build(BuildContext context) {
    return SizedBox(height: MediaQuery.viewInsetsOf(context).bottom);
  }
}

/// 列表因切换候选 / 搜索结果页而短暂卸载时记住滚动位置，重新挂载首帧即恢复。
class _PersistentScrollController extends ScrollController {
  _PersistentScrollController() : super(keepScrollOffset: false);

  double _savedOffset = 0;

  @override
  ScrollPosition createScrollPosition(
    ScrollPhysics physics,
    ScrollContext context,
    ScrollPosition? oldPosition,
  ) {
    return ScrollPositionWithSingleContext(
      physics: physics,
      context: context,
      initialPixels: _savedOffset,
      keepScrollOffset: false,
      oldPosition: oldPosition,
      debugLabel: debugLabel,
    );
  }

  @override
  void attach(ScrollPosition position) {
    super.attach(position);
    position.addListener(_rememberOffset);
  }

  @override
  void detach(ScrollPosition position) {
    if (position.hasPixels) {
      _savedOffset = position.pixels;
    }
    position.removeListener(_rememberOffset);
    super.detach(position);
  }

  void _rememberOffset() {
    if (positions.length == 1 && position.hasPixels) {
      _savedOffset = position.pixels;
    }
  }
}
