import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../data/models.dart' hide FeedPage;
import '../../data/models.dart' as models show FeedPage;
import '../../data/repo.dart';
import '../../data/settings.dart';
import '../../data/store.dart';
import '../chrome.dart';
import '../routes.dart';
import '../widgets/capsule.dart';
import '../widgets/common.dart';
import '../widgets/feed_list.dart';
import '../widgets/glyphs.dart';
import '../widgets/pager.dart';
import '../widgets/press_scale.dart';
import '../widgets/scroll_anchor.dart';

/// 首页：一条按栏目切换的微博流。顶栏胶囊与信息流共用一条弹簧，左右滑也能翻。
class FeedPage extends StatefulWidget {
  const FeedPage({super.key});

  @override
  State<FeedPage> createState() => _FeedPageState();
}

class _FeedPageState extends State<FeedPage>
    with WidgetsBindingObserver, TickerProviderStateMixin {
  static const double _toolbarHeight = 56;
  static const double _tabsHeight = 46;
  final ValueNotifier<bool> _scrolledUnder = ValueNotifier<bool>(false);

  final Map<String, FeedController> _controllers = {};
  final Map<String, ScrollController> _scrolls = {};
  final Map<String, GlobalKey<StatusListState>> _listKeys = {};
  final Set<String> _restoredKeys = {};
  final Set<String> _autoRefreshedKeys = {};

  /// 从磁盘快照恢复时记下的锚点（停在哪条微博、项内偏移多少）。
  final Map<String, ({String id, int offset})> _snapshotAnchors = {};

  /// 每个栏目当前要显示的「上次刷到这里」分隔条（贴在锚点微博上方）；
  /// 下拉刷新到最新后清掉。
  final Map<String, String> _lastReadMarkers = {};

  /// 上次写进磁盘的列表签名：滚动停手只更新位置，列表没变就不重复编码整批微博。
  final Map<String, String> _snapshotSignatures = {};

  /// 已经挂载过的栏目：没点过的栏目等滑到跟前再挂，别一进 App 就拉全部。
  final Set<String> _mounted = {};
  List<FollowGroup> _groups = const [];
  bool _groupsLoaded = false;
  bool _groupsNetworkLoaded = false;
  bool _hasGroupsCache = false;
  String? _groupsOwner;
  ChromeController? _chrome;
  Settings? _settings;
  Repo? _repo;
  Store? _store;
  Timer? _saveTimer;
  int _seenHomeTopRequests = 0;
  int _seenHomeRequests = 0;
  bool _restoring = false;
  bool _scrollingToTop = false;
  bool _homeRefreshBusy = false;
  int _scrollToTopEpoch = 0;
  String _displayedTabKey = '';
  String? _nearbySignature;
  double _scrollAccum = 0;
  double _indicatorScrollAccum = 0;

  /// 折叠模式下顶栏「全部栏目」是否展开（胶囊行原地展开在顶栏下方）。
  bool _foldedTabsExpanded = false;

  /// 顶栏胶囊与信息流共用的一条弹簧。
  /// 信息流的栏目左右滑首尾相接，滑过最后一栏接回第一栏。
  late final HoboPagerController _pager = HoboPagerController(
    vsync: this,
    loop: true,
  );

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _settings = context.read<Settings>();
    _repo = context.read<Repo>();
    _store = context.read<Store>();
    _syncGroupsOwner(
      hasSession: _repo?.hasSession() == true,
      uid: _owner(),
    );
    final chrome = context.read<ChromeController>();
    if (!identical(chrome, _chrome)) {
      _chrome?.removeListener(_handleChromeCommand);
      _chrome = chrome..addListener(_handleChromeCommand);
      _seenHomeTopRequests = chrome.homeTopRequests;
      _seenHomeRequests = chrome.homeRequests;
    }
  }

  void _syncGroupsOwner({required bool hasSession, required String uid}) {
    final ownerKey = hasSession ? 'user:$uid' : 'guest';
    if (_groupsOwner == ownerKey) return;
    _groupsOwner = ownerKey;
    _groupsLoaded = false;
    _groupsNetworkLoaded = false;
    _hasGroupsCache = hasSession && (_repo?.hasCachedFollowGroups() ?? false);
    _groups = hasSession ? (_repo?.cachedFollowGroups() ?? const []) : const [];
    if (hasSession) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _loadGroups());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _saveTimer?.cancel();
    _saveAnchor();
    _chrome?.removeListener(_handleChromeCommand);
    _scrolledUnder.dispose();
    _pager.dispose();
    for (final controller in _controllers.values) {
      controller.dispose();
    }
    for (final scroll in _scrolls.values) {
      scroll.dispose();
    }
    super.dispose();
  }

  /// 退到后台就记一次位置：进程被系统杀掉时 dispose 不一定会跑。
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive) {
      _saveTimer?.cancel();
      _saveAnchor();
    }
  }

  /// 单击 / 双击底栏「微博」：
  /// - 单击：不在顶部时立即平滑回顶（不等网络），已在顶部时顺手刷新；
  /// - 双击：先平滑回顶，到达顶部后再刷新到最新一条（期间浮出顶部刷新药丸）。
  void _handleChromeCommand() {
    final chrome = _chrome;
    if (chrome == null) return;
    final wantRefresh = chrome.homeRequests != _seenHomeRequests;
    final wantTop = chrome.homeTopRequests != _seenHomeTopRequests;
    _seenHomeRequests = chrome.homeRequests;
    _seenHomeTopRequests = chrome.homeTopRequests;
    if (wantRefresh) {
      chrome.setHidden(false);
      unawaited(_refreshToLatest());
    } else if (wantTop) {
      chrome.setHidden(false);
      unawaited(_handleHomeTop(fromNavBar: true));
    }
  }

  /// 平滑滚回当前栏目顶部。
  ///
  /// 深刷几十条以后直接整段 `animateTo(0)` 会沿途构建、解码几十张离屏卡片导致掉帧卡顿；
  /// 超过约两屏半时先跳过中间离屏段到 1.5 屏处，再以平滑减速曲线一路滑进顶部，
  /// 返回值表示最终是否确实停在顶部（用户中途手动滑走时返回 false）。
  Future<bool> _scrollToTop([String? tabKey]) async {
    final key = tabKey ?? _activeTabKey;
    final scroll = _scrolls[key];
    if (scroll == null || !scroll.hasClients) return true;
    final pixels = scroll.position.pixels;
    if (pixels <= 1) return true;
    final epoch = ++_scrollToTopEpoch;
    _scrollingToTop = true;
    try {
      if (MediaQuery.maybeDisableAnimationsOf(context) == true) {
        scroll.jumpTo(0);
        return true;
      }
      final viewport = scroll.position.viewportDimension > 0
          ? scroll.position.viewportDimension
          : 800.0;
      final jumpThreshold = viewport * 2.2;
      final springStart = viewport * 1.5;
      if (pixels > jumpThreshold) {
        scroll.jumpTo(springStart.clamp(0.0, scroll.position.maxScrollExtent));
      }
      final distance = scroll.position.pixels;
      if (distance <= 1) return true;
      final durationMs =
          (220 + (distance / jumpThreshold).clamp(0.0, 1.0) * 160).round();
      await scroll.animateTo(
        0,
        duration: Duration(milliseconds: durationMs),
        curve: const Cubic(0.22, 1.0, 0.36, 1.0),
      );
      return mounted &&
          epoch == _scrollToTopEpoch &&
          scroll.hasClients &&
          scroll.position.pixels <= 16;
    } finally {
      if (epoch == _scrollToTopEpoch) _scrollingToTop = false;
    }
  }

  /// 当前真正显示的栏目：设置里的栏目被隐藏时会落到可见的第一个。
  String get _activeTabKey => _displayedTabKey.isNotEmpty
      ? _displayedTabKey
      : (_settings?.feedTabKey ?? '');

  /// 单击底栏「微博」或当前分组胶囊：
  /// - 逆序浏览：直接在原地刷新，不改变当前阅读位置，并通过首页按钮展示本次刷新数量；
  /// - 首页按钮已切换为「刷新按钮」时（[fromNavBar]）：回顶并刷新，刷新完成后展示数量指示器；
  /// - 普通模式未切为刷新按钮但滚在下方时：平滑回顶；已在顶部时刷新。
  Future<void> _handleHomeTop({bool fromNavBar = false}) async {
    final key = _activeTabKey;
    final controller = _controllers[key];
    // 逆序浏览时单击当前栏目直接在原地刷新：新微博插在当前阅读位置上方，
    // 不先把人拉回列表顶部。
    if (controller != null && controller.reverseBrowseActive) {
      await _refreshCurrent(key, showIndicator: true);
      return;
    }
    if (fromNavBar && _chrome?.homeIndicator == HomeIndicatorMode.refresh) {
      await _refreshToLatest(key);
      return;
    }
    final scroll = _scrolls[key];
    if (scroll != null && scroll.hasClients && scroll.position.pixels > 8) {
      await _scrollToTop(key);
      if (mounted) _saveTab(key);
      return;
    }
    await _refreshToLatest(key);
  }

  /// 双击底栏「微博」/ 点击刷新按钮 / 发布成功后：先立即平滑回顶（0ms 响应且避免中途替换列表跳帧），
  /// 到顶后再刷新当前栏目（顶部浮出刷新药丸，同时通过首页按钮指示器反馈刷新中与新微博数量）。
  Future<void> _refreshToLatest([String? tabKey]) async {
    final key = tabKey ?? _activeTabKey;
    final controller = _controllers[key];
    if (controller == null || _homeRefreshBusy) return;
    final isCurrent = key == _activeTabKey;
    final chrome = _chrome;
    final wasRefreshPrompt =
        chrome?.homeIndicator == HomeIndicatorMode.refresh;
    _homeRefreshBusy = true;
    if (isCurrent) chrome?.beginHomeRefresh();
    try {
      final reachedTop = await _scrollToTop(key);
      if (!mounted || !reachedTop) {
        if (isCurrent && mounted) {
          chrome?.cancelHomeRefresh(restoreRefresh: wasRefreshPrompt);
        }
        return;
      }
      await _refreshCurrent(
        key,
        showIndicator: isCurrent,
        restoreRefreshOnError: wasRefreshPrompt,
      );
    } finally {
      _homeRefreshBusy = false;
    }
  }

  /// 刷新当前栏目到最新，成功后清掉旧标记并记下新的浏览位置。
  Future<void> _refreshCurrent(
    String key, {
    bool showIndicator = false,
    bool? restoreRefreshOnError,
  }) async {
    final controller = _controllers[key];
    if (controller == null) return;
    if (controller.loading || controller.refreshing) return;
    final chrome = _chrome;
    final report = showIndicator && key == _activeTabKey;
    final prevRefreshPrompt =
        restoreRefreshOnError ??
        (chrome?.homeIndicator == HomeIndicatorMode.refresh);
    if (report) chrome?.beginHomeRefresh();
    await _refreshWithAnchor(controller, key);
    if (!mounted) return;
    if (controller.error != null) {
      if (report) {
        final scroll = _scrolls[key];
        final stillScrolled =
            scroll != null && scroll.hasClients && scroll.position.pixels > 120;
        chrome?.cancelHomeRefresh(
          restoreRefresh: controller.reverseBrowseActive
              ? prevRefreshPrompt
              : stillScrolled,
        );
      }
      return;
    }
    _clearLastReadMarker(key);
    if (report) {
      _indicatorScrollAccum = 0;
      chrome?.completeHomeRefresh(controller.lastRefreshNewCount);
    }
    if (mounted) {
      _snapshotSignatures.remove(key);
      _saveTab(key);
    }
  }

  /// 刷新一个栏目，并在逆序浏览真正前插了新微博后，把刷新前最上面那条
  /// 微博放回原视口位置：新内容留在它上方，用户从下往上读。
  Future<void> _refreshWithAnchor(
    FeedController controller,
    String key,
  ) async {
    final list = _listKeys[key]?.currentState;
    final anchor = controller.reverseBrowseActive
        ? list?.capturePrependAnchor()
        : null;
    await controller.refresh();
    if (!mounted || anchor == null) return;
    if (controller.lastReversePrependCount <= 0) return;
    _restoring = true;
    try {
      await list?.restorePrependAnchor(anchor);
    } finally {
      _restoring = false;
    }
  }

  /// 横滑经过哪一栏就先把它挂上，松手落格时内容已经在了。
  void _mount(int index) {
    final tabs = _tabsFor();
    if (index < 0 || index >= tabs.length) return;
    final key = tabs[index].key;
    if (_mounted.contains(key)) return;
    setState(() => _mounted.add(key));
  }

  /// 下滑藏起顶栏与底栏，上滑或到顶重新露出。
  /// 连续同向滑动累计超过阈值再切换，避免手指微抖反复触发显隐动画。
  void _handleScroll(double delta, bool atTop) {
    _scheduleSave(reset: delta == 0);
    final activeScroll = _scrolls[_activeTabKey];
    final under =
        activeScroll != null &&
        activeScroll.hasClients &&
        activeScroll.position.pixels > 2.0;
    if (_scrolledUnder.value != under) {
      _scrolledUnder.value = under;
    }
    final chrome = _chrome;
    // 冷启动恢复位置或程序回顶也是一次滚动，别把它当成用户下滑而藏起顶栏和底栏。
    if (chrome == null || _restoring || _scrollingToTop) return;
    final scroll = _scrolls[_activeTabKey];
    final pixels = scroll != null && scroll.hasClients
        ? scroll.position.pixels
        : 0.0;
    final reverseBrowse =
        _controllers[_activeTabKey]?.reverseBrowseActive ?? false;
    _updateHomeIndicatorOnScroll(
      chrome: chrome,
      delta: delta,
      atTop: atTop,
      pixels: pixels,
      reverseBrowse: reverseBrowse,
    );
    if (atTop) {
      _scrollAccum = 0;
      chrome.setHidden(false);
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
    if (_scrollAccum > 24 && pixels > 240) {
      _scrollAccum = 0;
      // 下滑藏顶栏前先把展开的栏目胶囊收起来，否则列表顶部会留出一段空白。
      if (_foldedTabsExpanded) setState(() => _foldedTabsExpanded = false);
      chrome.setHidden(true);
    } else if (_scrollAccum < -16) {
      _scrollAccum = 0;
      chrome.setHidden(false);
    }
  }

  /// 根据信息流滚动方向驱动首页按钮指示器：
  /// - 普通模式：向下浏览（`delta > 0`）离开顶部超过阈值后变为刷新按钮，手动滚回最顶恢复首页按钮；
  /// - 逆序浏览：向上浏览（`delta < 0`）累计超过阈值后变为刷新按钮，滚到顶仍保留方便直接拉新。
  void _updateHomeIndicatorOnScroll({
    required ChromeController chrome,
    required double delta,
    required bool atTop,
    required double pixels,
    required bool reverseBrowse,
  }) {
    if (chrome.homeIndicator == HomeIndicatorMode.refreshing ||
        chrome.homeIndicator == HomeIndicatorMode.count) {
      _indicatorScrollAccum = 0;
      return;
    }
    if (reverseBrowse) {
      if (delta < 0) {
        _indicatorScrollAccum += -delta;
        if (_indicatorScrollAccum >= 96) {
          _indicatorScrollAccum = 0;
          chrome.setHomeRefreshPrompt(true);
        }
      } else if (delta > 0) {
        _indicatorScrollAccum = 0;
      }
      return;
    }
    if (atTop) {
      _indicatorScrollAccum = 0;
      chrome.setHomeRefreshPrompt(false);
      return;
    }
    if (delta > 0) {
      _indicatorScrollAccum += delta;
      if (pixels > 120 && _indicatorScrollAccum >= 48) {
        _indicatorScrollAccum = 0;
        chrome.setHomeRefreshPrompt(true);
      }
    } else if (delta < 0) {
      _indicatorScrollAccum = 0;
    }
  }

  Future<void> _loadGroups() async {
    if (_groupsLoaded || !mounted) return;
    _groupsLoaded = true;
    final repo = _repo ?? context.read<Repo>();
    if (!repo.hasSession()) return;
    final ownerAtStart = _groupsOwner;
    try {
      final groups = await repo.followGroups();
      if (!mounted || !repo.hasSession() || _groupsOwner != ownerAtStart) return;
      final currentKey = _displayedTabKey;
      final nextTabs = _tabsFor(
        groupsOverride: groups,
        networkLoadedOverride: true,
        hasGroupsCacheOverride: true,
      );
      final nextIndex = nextTabs.indexWhere((tab) => tab.key == currentKey);
      setState(() {
        _groups = groups;
        _groupsNetworkLoaded = true;
        _hasGroupsCache = true;
        if (nextIndex >= 0 && !_pager.isDragging && !_pager.isAnimating) {
          _pager.setCount(nextTabs.length);
          _pager.jumpToPage(nextIndex);
        }
      });
      final savedTab = _settings?.feedTab;
      if (savedTab != null &&
          savedTab.isGroup &&
          !groups.any((g) => g.gid == savedTab.group!.gid)) {
        _settings?.clearGroupFeedTab();
      }
    } on Object {
      // 分组拉不到不影响内置栏目与本地缓存分组。
    }
  }

  List<FeedTabSelection> _tabsFor({
    List<FollowGroup>? groupsOverride,
    bool? networkLoadedOverride,
    bool? hasGroupsCacheOverride,
  }) {
    final repo = _repo ?? context.read<Repo>();
    final guest = !repo.hasSession();
    final activeGroups = groupsOverride ?? _groups;
    final networkLoaded = networkLoadedOverride ?? _groupsNetworkLoaded;
    final hasGroupsCache = hasGroupsCacheOverride ?? _hasGroupsCache;
    final groups = <FollowGroup>[...activeGroups];
    // 首次升级或本地尚未缓存完整分组列表时，先用已落盘的上次选中分组占位，
    // 避免冷启动首帧找不到该分组而先落到「关注」再跳过去。
    // 若本地已落盘过完整分组列表（哪怕为空或不包含该分组），说明该分组已不存在，不再占位。
    if (!guest && !networkLoaded && !hasGroupsCache) {
      final savedTab = _settings?.feedTab;
      final savedGroup = savedTab?.group;
      if (savedTab != null &&
          savedTab.isGroup &&
          savedGroup != null &&
          savedGroup.gid.isNotEmpty &&
          !groups.any((g) => g.gid == savedGroup.gid)) {
        groups.add(savedGroup);
      }
    }
    final baseTabs = <FeedTabSelection>[
      const FeedTabSelection(FeedTabItem.follow),
      const FeedTabSelection(FeedTabItem.recommend),
      if (!guest) const FeedTabSelection(FeedTabItem.original),
      if (!guest) const FeedTabSelection(FeedTabItem.circle),
      if (!guest) const FeedTabSelection(FeedTabItem.special),
      if (!guest) const FeedTabSelection(FeedTabItem.secret),
      if (!guest) const FeedTabSelection(FeedTabItem.local),
      const FeedTabSelection(FeedTabItem.favorites),
      const FeedTabSelection(FeedTabItem.nearby),
      for (final group in groups) FeedTabSelection(FeedTabItem.group, group),
    ];
    final tabs = orderFeedTabs(
      baseTabs,
      (tab) => tab.key,
      _settings?.feedTabOrder,
    );
    final visible = _settings?.visibleFeedTabs;
    if (visible != null) {
      tabs.removeWhere((tab) => !visible.contains(tab.key));
      if (tabs.isEmpty) {
        tabs.add(
          FeedTabSelection(guest ? FeedTabItem.recommend : FeedTabItem.follow),
        );
      }
    }
    return tabs;
  }

  bool _requiresLogin(FeedTabItem item) => switch (item) {
    FeedTabItem.follow ||
    FeedTabItem.original ||
    FeedTabItem.circle ||
    FeedTabItem.special ||
    FeedTabItem.secret ||
    FeedTabItem.local ||
    FeedTabItem.group => true,
    _ => false,
  };

  FeedController _controllerFor(FeedTabSelection selection) {
    final key = selection.key;
    return _controllers.putIfAbsent(key, () {
      final controller = _createController(selection);
      // 上次落盘的列表先原样铺回来（不联网），所以停在哪条、那条前面的内容都还在。
      final snapshot = _store?.feedSnapshot(_owner(), key);
      if (snapshot != null) {
        controller.restore(
          snapshot.items,
          cursor: snapshot.cursor,
          page: snapshot.page,
          atEnd: snapshot.atEnd,
          pageStarts: snapshot.pageStarts,
          headId: snapshot.headId,
        );
        _snapshotAnchors[key] = (
          id: snapshot.anchorId,
          offset: snapshot.offset,
        );
      }
      return controller;
    });
  }

  Future<models.FeedPage> _loadOriginalFeed(
    Repo repo,
    String? cursor, {
    required bool force,
  }) async {
    final originals = <Status>[];
    final seen = <String>{};
    var nextCursor = cursor;
    for (var round = 0; round < 3; round++) {
      final page = await repo.friends(
        maxId: nextCursor,
        force: force && round == 0,
      );
      for (final status in page.items) {
        if (status.retweeted != null) continue;
        if (status.id.isNotEmpty && !seen.add(status.id)) continue;
        originals.add(status);
      }
      final prev = nextCursor;
      nextCursor = page.sinceId;
      if (originals.length >= 10 ||
          page.items.isEmpty ||
          nextCursor == null ||
          nextCursor.isEmpty ||
          nextCursor == prev) {
        break;
      }
    }
    return models.FeedPage(originals, nextCursor);
  }

  FeedController _createController(FeedTabSelection selection) {
    final repo = context.read<Repo>();
    switch (selection.item) {
      case FeedTabItem.follow:
        return FeedController(
          (cursor, {required force}) =>
              repo.friends(maxId: cursor, force: force),
          gapLoader: (cursor, {required force, required count}) =>
              repo.friends(maxId: cursor, force: force, count: count),
          keepPreviousOnRefresh: true,
          supportsReverseBrowse: true,
          reverseBrowseEnabled: () => _settings?.reverseBrowse ?? false,
        );
      case FeedTabItem.circle:
        return FeedController(
          (cursor, {required force}) =>
              repo.circle(maxId: cursor, force: force),
          keepPreviousOnRefresh: true,
          supportsReverseBrowse: true,
          reverseBrowseEnabled: () => _settings?.reverseBrowse ?? false,
        );
      case FeedTabItem.recommend:
        return FeedController(
          (cursor, {required force}) =>
              repo.container('102803', sinceId: cursor, force: force),
          keepPreviousOnRefresh: true,
        );
      case FeedTabItem.original:
        return FeedController(
          (cursor, {required force}) =>
              _loadOriginalFeed(repo, cursor, force: force),
          keepPreviousOnRefresh: true,
          supportsReverseBrowse: true,
          reverseBrowseEnabled: () => _settings?.reverseBrowse ?? false,
        );
      case FeedTabItem.special:
        return FeedController(
          (cursor, {required force}) =>
              repo.special(maxId: cursor, force: force),
          keepPreviousOnRefresh: true,
          supportsReverseBrowse: true,
          reverseBrowseEnabled: () => _settings?.reverseBrowse ?? false,
        );
      case FeedTabItem.secret:
        return FeedController(
          (cursor, {required force}) =>
              repo.secret(maxId: cursor, force: force),
          keepPreviousOnRefresh: true,
          supportsReverseBrowse: true,
          reverseBrowseEnabled: () => _settings?.reverseBrowse ?? false,
        );
      case FeedTabItem.local:
        return FeedController(
          (cursor, {required force}) =>
              repo.localFollows(maxId: cursor, force: force),
          keepPreviousOnRefresh: true,
          supportsReverseBrowse: true,
          reverseBrowseEnabled: () => _settings?.reverseBrowse ?? false,
        );
      case FeedTabItem.favorites:
        return FeedController(
          (cursor, {required force}) =>
              repo.favoriteFeed(cursor: cursor, force: force),
        );
      case FeedTabItem.nearby:
        return FeedController((cursor, {required force}) {
          final s = context.read<Settings>();
          return repo.nearby(
            s.nearbyCustom ? '${s.nearbyPlaceLat}' : '31.2304',
            s.nearbyCustom ? '${s.nearbyPlaceLon}' : '121.4737',
            maxId: cursor,
            force: force,
          );
        }, keepPreviousOnRefresh: true);
      case FeedTabItem.group:
        final gid = selection.group?.gid ?? '';
        return FeedController(
          (cursor, {required force}) => repo.groupFeed(gid, maxId: cursor),
          gapLoader: (cursor, {required force, required count}) =>
              repo.groupFeed(gid, maxId: cursor, count: count),
          keepPreviousOnRefresh: true,
          supportsReverseBrowse: true,
          reverseBrowseEnabled: () => _settings?.reverseBrowse ?? false,
        );
      case FeedTabItem.none:
        return FeedController(
          (cursor, {required force}) =>
              repo.container('102803', sinceId: cursor, force: force),
          keepPreviousOnRefresh: true,
        );
    }
  }

  ScrollController _scrollFor(String key) =>
      _scrolls.putIfAbsent(key, ScrollController.new);

  void _ensureLoaded(FeedController controller, String key) {
    if (controller.started || controller.loading) return;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      await controller.ensureLoaded();
      // 列表加载完才有下标可落位：FeedPage 不监听控制器，这里主动补一次。
      if (mounted) _maybeRestore(controller, key);
    });
  }

  /// 回到上次停下的那条微博。
  ///
  /// 位置以每次停滚都会更新的 [Settings.feedAnchor] 为准；它指向的那条不在
  /// 当前列表里时，才退回快照里自带的锚点，最后才是旧版的下标兜底。
  void _maybeRestore(FeedController controller, String key) {
    if (_restoredKeys.contains(key)) return;
    if (!controller.started || controller.items.isEmpty) return;
    _restoredKeys.add(key);

    final saved = _settings?.feedAnchor(_owner(), key);
    final snapshot = _snapshotAnchors[key];
    var index = -1;
    var offset = 0.0;
    String? markerId;

    if (saved != null) {
      index = controller.items.indexWhere((status) => status.id == saved.id);
      if (index >= 0) {
        markerId = saved.id;
        offset = saved.offset.toDouble();
      }
    }

    if (index < 0 && snapshot != null) {
      index = controller.items.indexWhere((status) => status.id == snapshot.id);
      if (index >= 0) {
        markerId = snapshot.id;
        offset = snapshot.offset.toDouble();
      }
    }

    if (index < 0 && saved != null) {
      index = saved.index.clamp(0, controller.items.length - 1);
      offset = saved.offset.toDouble();
    }
    if (index < 0) return;
    if (index == 0 && offset <= 0) {
      _maybeAutoRefreshRestored(key, controller);
      return;
    }
    // 分隔条要露在顶端，落点按这一项的开头算（而不是上次滚到一半的偏移）。
    if (markerId != null) offset = 0;

    if (markerId != null) {
      _lastReadMarkers[key] = markerId;
      // 从网络首屏加载完再回到这儿时（没有快照的旧安装），这次 build 已经过去，
      // 补一帧 setState 才能把分隔条画出来。
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() {});
      });
    }
    final scroll = _scrollFor(key);
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      _restoring = true;
      try {
        await restoreScrollTo(scroll, index, offset);
      } finally {
        _restoring = false;
      }
      _maybeAutoRefreshRestored(key, controller);
    });
  }

  /// 冷启动从本地快照恢复关注流后，等续看位置落稳，再自动向最新做一次完整
  /// 增量刷新。首帧仍直接显示快照，不等待网络；刷新只把快照头之后的新微博
  /// 插到上方，旧内容继续保留。
  void _maybeAutoRefreshRestored(String key, FeedController controller) {
    if (!mounted ||
        key != FeedTabItem.follow.key ||
        !_snapshotAnchors.containsKey(key) ||
        !_autoRefreshedKeys.add(key)) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || controller.loading || controller.refreshing) return;
      unawaited(_refreshCurrent(key));
    });
  }

  String _owner() => _repo?.session?.uid ?? '';

  void _scheduleSave({bool reset = true}) {
    if (!reset && (_saveTimer?.isActive ?? false)) return;
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 700), _saveAnchor);
  }

  static const _snapshotMaxItems = 60;
  static const _snapshotLeadItems = 15;

  void _saveAnchor() {
    _saveTimer = null;
    _saveTab(_activeTabKey);
  }

  /// 记下某个栏目此刻的锚点，并把当前列表 / 游标一起存成续看快照。
  void _saveTab(String key) {
    final settings = _settings;
    final store = _store;
    final scroll = _scrolls[key];
    if (settings == null ||
        store == null ||
        scroll == null ||
        !scroll.hasClients) {
      return;
    }
    final controller = _controllers[key];
    if (controller == null || controller.items.isEmpty) return;
    final anchor = firstVisibleAnchor(scroll);
    if (anchor == null) return;
    final index = anchor.index;
    if (index < 0 || index >= controller.items.length) return;
    final items = controller.items;
    var from = 0;
    var to = items.length;
    if (to - from > _snapshotMaxItems) {
      final maxStart = items.length - _snapshotMaxItems;
      from = (index - _snapshotLeadItems).clamp(0, maxStart);
      to = from + _snapshotMaxItems;
      // 切片末尾所在页的起点在切片之前时，页起始游标会把切片上方已经看过
      // 的内容重新补到列表底部；这种情况改存最底部的 60 条，游标 / atEnd 才准。
      if (controller.pageStartOf(to - 1) < from) {
        to = items.length;
        from = (to - _snapshotMaxItems).clamp(0, to);
      }
    }
    final slice = items.sublist(from, to);
    final anchorIndex = (index - from).clamp(0, slice.length - 1);
    final anchorId = slice[anchorIndex].id.isNotEmpty
        ? slice[anchorIndex].id
        : items[index].id;
    final offset = anchor.offset.round();
    settings.applyFeedAnchor(_owner(), key, items[index].id, index, offset);
    final reachesBottom = to == items.length;
    final savedCursor = reachesBottom
        ? controller.cursor
        : controller.pageStartCursorOf(to - 1);
    final savedAtEnd = reachesBottom ? controller.atEnd : false;
    final sliceStarts = <({int start, String? cursor})>[
      for (final pageStart in controller.pageStarts)
        if (pageStart.start > from && pageStart.start < to)
          (start: pageStart.start - from, cursor: pageStart.cursor),
    ];
    final startsSignature = sliceStarts
        .map((pageStart) => '${pageStart.start}:${pageStart.cursor}')
        .join(',');
    final signature =
        '${_owner()}:$from:$to:${items.length}:${slice.first.id}:${slice.last.id}:'
        '${savedCursor ?? ''}:${controller.page}:$savedAtEnd:$startsSignature';
    if (_snapshotSignatures[key] == signature) return;
    _snapshotSignatures[key] = signature;
    store.saveFeedSnapshot(
      _owner(),
      key,
      FeedSnapshot(
        items: slice,
        anchorId: anchorId,
        index: anchorIndex,
        offset: offset,
        cursor: savedCursor,
        page: controller.page,
        atEnd: savedAtEnd,
        pageStarts: sliceStarts,
        headId: controller.knownNewestId ?? items.first.id,
      ),
    );
  }

  void _clearLastReadMarker(String key) {
    if (_lastReadMarkers.remove(key) == null) return;
    if (mounted) setState(() {});
  }

  void _select(FeedTabSelection selection) {
    if (selection.key == _displayedTabKey) return;
    _saveTimer?.cancel();
    _saveAnchor();
    _indicatorScrollAccum = 0;
    final settings = context.read<Settings>();
    settings.applyFeedTab(selection);
    settings.applyFeedTabKey(selection.key);
    final chrome = context.read<ChromeController>();
    chrome
      ..setHidden(false)
      ..resetHomeIndicator();
    final targetScroll = _scrolls[selection.key];
    final targetReverse =
        _controllers[selection.key]?.reverseBrowseActive ?? false;
    if (!targetReverse &&
        targetScroll != null &&
        targetScroll.hasClients &&
        targetScroll.position.pixels > 120) {
      chrome.setHomeRefreshPrompt(true);
    }
    setState(() {
      _mounted.add(selection.key);
      _foldedTabsExpanded = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    // visibleFeedTabs 每次返回新的 Set.unmodifiable 视图，转成值相等的字符串签名，
    // 避免无关设置项通知时误判变化而重建整棵信息流。
    final (
      :feedTabKey,
      :visibleSignature,
      :nearbySignature,
      :nearbyLabel,
      :feedTabLayout,
      :topBarButtons
    ) = context.select<
      Settings,
      ({
        String feedTabKey,
        String visibleSignature,
        String nearbySignature,
        String nearbyLabel,
        FeedTabLayout feedTabLayout,
        String topBarButtons,
      })
    >(
      (s) => (
        feedTabKey: s.feedTab.key,
        // 带上数量前缀：即使旧数据把可见栏目存成空集合，签名也不会是空串
        //（否则 debug 的 assert(visibleSignature.isNotEmpty) 会红屏）。
        visibleSignature:
            '${s.visibleFeedTabs == null ? '*' : '${s.visibleFeedTabs!.length}:${s.visibleFeedTabs!.join('\x00')}'}'
            '|${s.feedTabOrder == null ? '*' : s.feedTabOrder!.join('\x00')}',
        nearbySignature:
            '${s.nearbyCustom}|${s.nearbyPlaceName}|${s.nearbyPlaceLat}|${s.nearbyPlaceLon}',
        nearbyLabel: s.nearbyCustom && s.nearbyPlaceName.isNotEmpty
            ? '当前城市：${s.nearbyPlaceName}'
            : '默认位置（上海）',
        feedTabLayout: s.feedTabLayout,
        // 顶栏按钮配置也转成字符串签名，避免每次通知都因新 List 身份重建整棵信息流。
        topBarButtons: s.feedTopBarButtons.map((b) => b.key).join(','),
      ),
    );
    if (_nearbySignature != null && _nearbySignature != nearbySignature) {
      final nearbyKey = FeedTabItem.nearby.key;
      final existing = _controllers[nearbyKey];
      _lastReadMarkers.remove(nearbyKey);
      _snapshotSignatures.remove(nearbyKey);
      _snapshotAnchors.remove(nearbyKey);
      if (existing != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          unawaited(_refreshToLatest(nearbyKey));
        });
      }
    }
    _nearbySignature = nearbySignature;
    final (hasSession, sessionUid) = context.select<Repo, (bool, String)>(
      (r) => (r.hasSession(), r.session?.uid ?? ''),
    );
    _syncGroupsOwner(hasSession: hasSession, uid: sessionUid);
    // 必须在这里（build 内）订阅：下面 Selector.builder 里的 context 还是本 state
    // 的 context，等 ChromeController 变化触发 Selector 重建时再调 context.select
    // 就不在 build 方法里了，debug 会直接触发 provider 的断言红屏。
    final topBarHidesOnScroll = context.select<Settings, bool>(
      (settings) => settings.topBarHidesOnScroll,
    );
    final tabs = _tabsFor();
    var selected = tabs.firstWhere(
      (tab) => tab.key == feedTabKey,
      orElse: () => tabs.first,
    );
    if (!tabs.any((tab) => tab.key == selected.key)) {
      selected = tabs.first;
    }
    final guest = !hasSession;
    // 纯本地模式没有关注关系，落在「关注」只会看到空态，直接给推荐流。
    if (guest && _requiresLogin(selected.item)) {
      selected = tabs.firstWhere(
        (tab) => tab.item == FeedTabItem.recommend,
        orElse: () => tabs.first,
      );
    }
    assert(visibleSignature.isNotEmpty);
    _displayedTabKey = selected.key;
    _mounted.add(selected.key);
    _pager.setCount(tabs.length);
    final selectedIndex = tabs
        .indexWhere((tab) => tab.key == selected.key)
        .clamp(0, tabs.length - 1);

    // 只给已挂载的栏目建控制器 / 取数据，滑到跟前才挂。
    for (final tab in tabs) {
      if (!_mounted.contains(tab.key)) continue;
      final controller = _controllerFor(tab);
      _ensureLoaded(controller, tab.key);
      _maybeRestore(controller, tab.key);
    }

    final topPadding = MediaQuery.paddingOf(context).top;
    final isM3 = context.isM3;
    final toolbarHeight = isM3 ? m3ToolbarHeight : _toolbarHeight;
    final visibleTopButtons = <FeedTopBarButton>[
      for (final key in topBarButtons.split(','))
        ?FeedTopBarButton.fromKey(key),
    ];
    final foldedTabs = feedTabLayout == FeedTabLayout.folded;
    // 平铺模式没有固定按钮时，连「微博」标题所在的一级顶栏一起收掉，
    // 只保留栏目行，内容从状态栏下方直接开始。
    final showTopToolbar = foldedTabs || visibleTopButtons.isNotEmpty;
    if (!foldedTabs) _foldedTabsExpanded = false;
    final expandMotion = context.disableAnimations
        ? Duration.zero
        : const Duration(milliseconds: 220);
    // 折叠时顶栏左侧换成「当前栏目（高亮）+ 下一个栏目」双胶囊，右侧图标保持原有尺寸与间距；
    // 胶囊组可收缩以吸收窄屏空间，避免 Row 溢出出现黄黑条纹。
    // 顶栏与栏目胶囊/FilterChip 合成一整块：隐藏时一起滑走，不留遮罩盖在信息流上。
    // 折叠时栏目区收进顶栏胶囊，展开时原地出现在顶栏下方。
    final headerHeight =
        topPadding +
        (showTopToolbar ? toolbarHeight : 0.0) +
        (foldedTabs ? 0.0 : _tabsHeight);
    final headerContent = Padding(
      padding: EdgeInsets.only(top: topPadding),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (showTopToolbar)
            SizedBox(
              key: const ValueKey('feed-top-toolbar'),
              height: toolbarHeight,
              child: Row(
                children: [
                  const SizedBox(width: 16),
                  if (foldedTabs)
                    // 折叠时由 Expanded 独占左侧剩余空间，不再用 Spacer：
                    // 否则 Flexible 收缩后的空间不会回补给 Spacer，右侧图标整体左移、右边留白。
                    Expanded(
                      child: _FeedTabSwitcher(
                        tabs: tabs,
                        selected: selected,
                        expanded: _foldedTabsExpanded,
                        // 没有固定图标时，栏目胶囊组（含展开箭头）在整条顶栏居中。
                        centered: visibleTopButtons.isEmpty,
                        onExpandedChanged: (value) =>
                            setState(() => _foldedTabsExpanded = value),
                        onSelect: _select,
                        onReselected: () {
                          context.read<ChromeController>().setHidden(false);
                          unawaited(_handleHomeTop());
                        },
                      ),
                    )
                  else if (isM3)
                    Text(
                      '微博',
                      style: AppTextStyle.pageTitle
                          .of(context)
                          .copyWith(color: context.colorScheme.onSurface),
                    ),
                  if (!foldedTabs) const Spacer(),
                  for (final button in visibleTopButtons)
                    PressScale(
                      scale: 0.88,
                      child: IconButton(
                        onPressed: () => _onTopBarButton(context, button),
                        tooltip: button.label,
                        icon: GlyphIcon(_topBarButtonIcon(button), size: 22),
                      ),
                    ),
                  SizedBox(
                    width: foldedTabs && visibleTopButtons.isEmpty ? 16 : 6,
                  ),
                ],
              ),
            ),
          if (!foldedTabs)
          SizedBox(
            height: _tabsHeight,
            child: isM3
                ? ListView.separated(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.fromLTRB(16, 6, 16, 8),
                    itemCount: tabs.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 8),
                    itemBuilder: (context, index) {
                      final tab = tabs[index];
                      final isSelected = tab.key == selected.key;
                      return FilterChip(
                        label: tab.label,
                        selected: isSelected,
                        onSelected: (_) {
                          if (isSelected) {
                            context.read<ChromeController>().setHidden(false);
                            unawaited(_handleHomeTop());
                          } else {
                            _select(tab);
                          }
                        },
                      );
                    },
                  )
                : Padding(
                    padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
                    child: Center(
                      child: HoboCapsule<String>(
                        segments: [
                          for (final tab in tabs) (tab.key, tab.label),
                        ],
                        value: selected.key,
                        onChanged: (key) => _select(
                          tabs.firstWhere(
                            (tab) => tab.key == key,
                            orElse: () => selected,
                          ),
                        ),
                        onReselected: (_) {
                          context.read<ChromeController>().setHidden(false);
                          unawaited(_handleHomeTop());
                        },
                        pageController: _pager,
                        height: 38,
                        scrollable: true,
                      ),
                    ),
                  ),
          ),
          if (foldedTabs)
            AnimatedSize(
              duration: expandMotion,
              curve: Curves.easeOutCubic,
              alignment: Alignment.topCenter,
              child: _foldedTabsExpanded
                  ? SizedBox(
                      height: _tabsHeight,
                      child: _FeedTabCapsuleList(
                        tabs: tabs,
                        selected: selected,
                        onSelect: (tab) {
                          setState(() => _foldedTabsExpanded = false);
                          _select(tab);
                        },
                        onReselected: () {
                          setState(() => _foldedTabsExpanded = false);
                          context.read<ChromeController>().setHidden(false);
                          unawaited(_handleHomeTop());
                        },
                      ),
                    )
                  : const SizedBox(width: double.infinity, height: 0),
            ),
        ],
      ),
    );
    final headerBar = ValueListenableBuilder<bool>(
      valueListenable: _scrolledUnder,
      child: headerContent,
      builder: (_, under, child) =>
          HoboBlurBar(scrolledUnder: under, child: child!),
    );
    return Surface(
      color: SurfaceLevel.page.colorOf(context.colorScheme, m3: isM3),
      child: Stack(
        children: [
          Positioned.fill(
            child: AnimatedPadding(
              duration: expandMotion,
              curve: Curves.easeOutCubic,
              padding: EdgeInsets.only(
                top: foldedTabs && _foldedTabsExpanded ? _tabsHeight : 0,
              ),
              child: HoboPager(
                controller: _pager,
                index: selectedIndex,
                onIndexChanged: (index) {
                  if (index >= 0 && index < tabs.length) _select(tabs[index]);
                },
                onNeedsPage: _mount,
                children: [
                  for (final tab in tabs)
                    _mounted.contains(tab.key)
                        ? _tabPage(
                            tab,
                            headerHeight: headerHeight,
                            guest: guest,
                            nearbyLabel: nearbyLabel,
                          )
                        : const SizedBox.shrink(),
                ],
              ),
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            top: 0,
            child: Selector<ChromeController, bool>(
              selector: (_, chrome) => chrome.hidden,
              child: headerBar,
              builder: (_, hidden, child) => HoboSlideHidden(
                hidden: hidden && topBarHidesOnScroll,
                child: child!,
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// 首页顶栏固定按钮的图标：与按钮枚举一一对应。
  Glyph _topBarButtonIcon(FeedTopBarButton button) => switch (button) {
    FeedTopBarButton.superTopic => HoboGlyphs.superTopic,
    FeedTopBarButton.history => HoboGlyphs.clock,
    FeedTopBarButton.favorites => HoboGlyphs.star,
    FeedTopBarButton.search => Glyphs.search,
    FeedTopBarButton.settings => HoboGlyphs.wrench,
  };

  /// 首页顶栏固定按钮的点击动作。
  void _onTopBarButton(BuildContext context, FeedTopBarButton button) {
    switch (button) {
      case FeedTopBarButton.superTopic:
        openSuperTopicHub(context);
      case FeedTopBarButton.history:
        openHistory(context);
      case FeedTopBarButton.favorites:
        openFavorites(context);
      case FeedTopBarButton.search:
        // 顶栏搜索直达搜索框，不再先展示热搜 / 推荐博文胶囊页。
        openSearch(context, expand: true);
      case FeedTopBarButton.settings:
        openSettings(context);
    }
  }

  Widget _tabPage(
    FeedTabSelection tab, {
    required double headerHeight,
    required bool guest,
    required String nearbyLabel,
  }) {
    final needsLogin = guest && _requiresLogin(tab.item);
    if (needsLogin) {
      return Padding(
        padding: EdgeInsets.only(top: headerHeight),
        child: HoboEmpty(
          title: '登录后可以看关注流',
          message: '纯本地模式只能浏览推荐与收藏',
          action: TextButton(
            onPressed: () => openLogin(context),
            child: const Text('去登录'),
          ),
        ),
      );
    }
    final leading = tab.item == FeedTabItem.nearby
        ? <Widget>[
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: GestureDetector(
                onTap: () => openNearbyCities(context),
                behavior: HitTestBehavior.opaque,
                child: HoboCard(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                  child: Row(
                    children: [
                      GlyphIcon(
                        HoboGlyphs.location,
                        size: 16,
                        color: context.colorScheme.primary,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          nearbyLabel,
                          style: AppTextStyle.footnote
                              .of(context)
                              .copyWith(
                                fontSize: 12,
                                color: context.colorScheme.onSurfaceVariant,
                              ),
                        ),
                      ),
                      Text(
                        '切换城市',
                        style: AppTextStyle.footnote
                            .of(context)
                            .copyWith(
                              fontSize: 12,
                              color: context.colorScheme.primary,
                            ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ]
        : const <Widget>[];
    final side = statusSideOf(context);
    return StatusList(
      key: _listKeys.putIfAbsent(
        tab.key,
        () => GlobalKey<StatusListState>(),
      ),
      controller: _controllerFor(tab),
      scrollController: _scrollFor(tab.key),
      onScroll: _handleScroll,
      leading: leading,
      dockInset: true,
      padding: EdgeInsets.fromLTRB(
        side,
        headerHeight + 8,
        side,
        pageBottomInset(context),
      ),
      emptyTitle: tab.item == FeedTabItem.nearby
          ? '附近暂时没有内容'
          : (guest ? '这里还没有内容' : '还没有微博'),
      emptyMessage: tab.item == FeedTabItem.nearby
          ? '可以切换其他城市或下拉刷新试试'
          : (guest ? '登录后内容会更全' : '下拉刷新试试'),
      onRefresh: () async {
        context.read<ChromeController>().setHidden(false);
        await _refreshCurrent(tab.key, showIndicator: true);
      },
      onAfterLoadGap: () {
        if (!mounted) return;
        _snapshotSignatures.remove(tab.key);
        _saveTab(tab.key);
      },
      lastReadBeforeId: _lastReadMarkers[tab.key],
      onOpenStatus: (status) => openStatus(context, status),
      // 点操作栏「评论」：进详情并直接落到评论区。
      onOpenComments: (status) => openStatusComments(context, status),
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

/// 折叠模式下的顶栏栏目指示器：显示「当前栏目（高亮）+ 后面能放下的栏目」，
/// 点后面的胶囊直接切换；右侧小箭头展开/收起全部栏目（顶栏下方原地展开）。
/// 顶栏有空位（宽屏、隐藏了部分顶栏按钮、字号较小时）会继续补入后续栏目，
/// 不再固定只显示两个；空间不足时仍至少保留当前 + 下一个，由 FittedBox 缩小。
/// 栏目顺序与「微博页栏目」的选择、排序、关注分组完全一致（同一份 `_tabsFor()`）。
class _FeedTabSwitcher extends StatefulWidget {
  const _FeedTabSwitcher({
    required this.tabs,
    required this.selected,
    required this.expanded,
    required this.onExpandedChanged,
    required this.onSelect,
    required this.onReselected,
    this.centered = false,
  });

  final List<FeedTabSelection> tabs;
  final FeedTabSelection selected;
  final bool expanded;
  final ValueChanged<bool> onExpandedChanged;
  final ValueChanged<FeedTabSelection> onSelect;
  final VoidCallback onReselected;

  /// 没有固定图标时让胶囊组在整条顶栏里居中（展开箭头仍贴右）。
  final bool centered;

  @override
  State<_FeedTabSwitcher> createState() => _FeedTabSwitcherState();
}

class _FeedTabSwitcherState extends State<_FeedTabSwitcher> {
  /// 展开 / 收起箭头的宽度（PressSurface minWidth 24）与它左侧的间距。
  static const double _expandWidth = 24;
  static const double _expandGap = 2;
  static const double _capsuleGap = 4;
  static const double _capsulePadding = 20;

  /// 胶囊窗口的切换方向：true 表示切到后一个栏目（新胶囊从右侧滑入）。
  bool _forward = true;
  late int _lastIndex;

  int get _index =>
      widget.tabs.indexWhere((tab) => tab.key == widget.selected.key);

  @override
  void initState() {
    super.initState();
    _lastIndex = _index < 0 ? 0 : _index;
  }

  @override
  void didUpdateWidget(covariant _FeedTabSwitcher oldWidget) {
    super.didUpdateWidget(oldWidget);
    final index = _index;
    if (index < 0 || index == _lastIndex || widget.tabs.length < 2) return;
    if (oldWidget.selected.key == widget.selected.key) {
      _lastIndex = index;
      return;
    }
    final count = widget.tabs.length;
    final forward = (index - _lastIndex + count) % count;
    final backward = (count - forward) % count;
    _forward = forward <= backward;
    _lastIndex = index;
  }

  /// 单个胶囊在未缩放时需要的宽度：文字宽 + 左右内边距。
  double _capsuleWidth(BuildContext context, String label, {required bool selected}) {
    final style = AppTextStyle.subheadline.of(context).copyWith(
      fontSize: 13,
      height: 1.2,
      fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
    );
    final painter = TextPainter(
      text: TextSpan(text: label, style: style),
      maxLines: 1,
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    )..layout();
    final width = painter.width;
    painter.dispose();
    return width.ceilToDouble() + _capsulePadding;
  }

  @override
  Widget build(BuildContext context) {
    final tabs = widget.tabs;
    final index = _index;
    final motion = context.disableAnimations
        ? Duration.zero
        : const Duration(milliseconds: 240);
    return LayoutBuilder(
      builder: (context, constraints) {
        // 先按原有规则确定最少显示几个：窄屏放不下两个时只保留当前胶囊。
        // 之后在剩余宽度里继续补入后续栏目，直到放不下为止。
        // 居中模式左右各留出箭头 + 间距，保证胶囊组的中心落在整条顶栏中线上。
        final reserved =
            (_expandWidth + _expandGap) * (widget.centered ? 2 : 1);
        final available = constraints.maxWidth - reserved;
        final minimum = tabs.length > 1 && constraints.maxWidth >= 94 ? 2 : 1;
        final visible = <FeedTabSelection>[];
        if (index >= 0) {
          var used = 0.0;
          for (var step = 0; step < tabs.length; step++) {
            final tab = tabs[(index + step) % tabs.length];
            final width = _capsuleWidth(
              context,
              tab.label,
              selected: step == 0,
            );
            final gap = step == 0 ? 0.0 : _capsuleGap;
            if (step >= minimum && used + gap + width > available) break;
            visible.add(tab);
            used += gap + width;
          }
        }
        final pair = AnimatedSwitcher(
          duration: motion,
          switchInCurve: Curves.easeOutCubic,
          switchOutCurve: Curves.easeInCubic,
          layoutBuilder: (currentChild, previousChildren) => Stack(
            alignment:
                widget.centered ? Alignment.center : Alignment.centerLeft,
            children: [...previousChildren, ?currentChild],
          ),
          transitionBuilder: (child, animation) => _CapsulePairTransition(
            animation: animation,
            forward: _forward,
            child: child,
          ),
          child: Row(
            key: ValueKey(widget.selected.key),
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var i = 0; i < visible.length; i++) ...[
                if (i > 0) const SizedBox(width: _capsuleGap),
                _FeedTabCapsule(
                  key: ValueKey(
                    i == 0
                        ? 'feed-tab-current'
                        : (i == 1 ? 'feed-tab-next' : 'feed-tab-next-$i'),
                  ),
                  label: visible[i].label,
                  selected: i == 0,
                  onTap: i == 0
                      ? widget.onReselected
                      : () => widget.onSelect(visible[i]),
                ),
              ],
            ],
          ),
        );
        final pairBox = FittedBox(
          fit: BoxFit.scaleDown,
          alignment: widget.centered ? Alignment.center : Alignment.centerLeft,
          child: pair,
        );
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (widget.centered)
              const SizedBox(width: _expandWidth + _expandGap),
            if (widget.centered)
              Expanded(child: pairBox)
            else
              Flexible(child: pairBox),
            const SizedBox(width: _expandGap),
            Semantics(
              button: true,
              label: widget.expanded ? '收起全部栏目' : '展开全部栏目',
              child: PressSurface(
                key: const ValueKey('feed-tab-expand'),
                fill: const Color(0x00000000),
                shape: styleShape(context, AppCorner.full, isFull: true),
                foreground: context.colorScheme.onSurfaceVariant,
                minimum: const BoxConstraints(minWidth: 24, minHeight: 32),
                pressScale: 0.88,
                onPressed: () => widget.onExpandedChanged(!widget.expanded),
                child: AnimatedRotation(
                  turns: widget.expanded ? 0.5 : 0,
                  duration: motion,
                  curve: Curves.easeOutCubic,
                  child: const GlyphIcon(Glyphs.chevronDown, size: 18),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// 双胶囊切换时的横滑 + 淡入淡出：新窗口从前进方向滑入，旧窗口向反方向滑出。
class _CapsulePairTransition extends StatelessWidget {
  const _CapsulePairTransition({
    required this.animation,
    required this.forward,
    required this.child,
  });

  final Animation<double> animation;
  final bool forward;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: animation,
      child: child,
      builder: (context, child) {
        final value = animation.value;
        final leaving = animation.status == AnimationStatus.reverse;
        final direction = forward ? 1.0 : -1.0;
        final shift = leaving
            ? (value - 1) * 18 * direction
            : (1 - value) * 18 * direction;
        return Opacity(
          opacity: value.clamp(0.0, 1.0),
          child: Transform.translate(offset: Offset(shift, 0), child: child),
        );
      },
    );
  }
}

/// 单个栏目胶囊：选中态用主色容器高亮，未选中态只描边。
class _FeedTabCapsule extends StatelessWidget {
  const _FeedTabCapsule({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    return PressSurface(
      fill: selected ? scheme.primaryContainer : const Color(0x00000000),
      side: selected
          ? BorderSide.none
          : BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.85)),
      shape: styleShape(context, AppCorner.full, isFull: true),
      foreground: selected ? scheme.onPrimaryContainer : scheme.onSurfaceVariant,
      textStyle: AppTextStyle.subheadline.of(context).copyWith(
        fontSize: 13,
        height: 1.2,
        fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
      ),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      minimum: const BoxConstraints(minHeight: 32),
      pressScale: 0.95,
      onPressed: onTap,
      child: Text(
        label,
        maxLines: 1,
        softWrap: false,
        overflow: TextOverflow.ellipsis,
      ),
    );
  }
}

/// 折叠模式展开后的全部栏目胶囊行（横向滚动）。
class _FeedTabCapsuleList extends StatelessWidget {
  const _FeedTabCapsuleList({
    required this.tabs,
    required this.selected,
    required this.onSelect,
    required this.onReselected,
  });

  final List<FeedTabSelection> tabs;
  final FeedTabSelection selected;
  final ValueChanged<FeedTabSelection> onSelect;
  final VoidCallback onReselected;

  @override
  Widget build(BuildContext context) {
    return ListView.separated(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 8),
      itemCount: tabs.length,
      separatorBuilder: (_, _) => const SizedBox(width: 8),
      itemBuilder: (context, index) {
        final tab = tabs[index];
        final isSelected = tab.key == selected.key;
        return _FeedTabCapsule(
          key: ValueKey('feed-tab-option-${tab.key}'),
          label: tab.label,
          selected: isSelected,
          onTap: () {
            if (isSelected) {
              onReselected();
            } else {
              onSelect(tab);
            }
          },
        );
      },
    );
  }
}
