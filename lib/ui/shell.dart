import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../data/notice_center.dart';
import '../data/custom_images.dart';
import '../data/launch_action.dart';
import '../data/network_type.dart';
import '../data/notifications.dart';
import '../data/repo.dart';
import '../data/settings.dart';
import '../data/unread_badges.dart';
import '../data/update.dart';
import '../platform_support.dart';
import 'chrome.dart';
import 'pages/community_group_page.dart';
import 'pages/feed_page.dart';
import 'pages/messages_page.dart';
import 'pages/onboarding_page.dart';
import 'pages/profile_page.dart';
import 'pages/search_page.dart';
import 'routes.dart';
import 'widgets/common.dart';
import 'widgets/glyphs.dart';
import 'widgets/home_nav_indicator.dart';
import 'widgets/mini_video_player.dart';
import 'widgets/remote_image.dart';
import 'widgets/tab_transition.dart';
import 'widgets/update_dialog.dart';

/// 计算主壳根路由是否放行系统返回（返回 `true` 时 Android 才播放原生「返回桌面」预测动画）。
bool shouldShellCanPop({
  required bool isIOS,
  required bool twoPaneHasDetail,
  required bool confirmExit,
  required bool exitArmed,
}) {
  if (isIOS) return true;
  if (twoPaneHasDetail) return false;
  return !confirmExit || exitArmed;
}

/// 应用外壳：四栏页面 + 居中的四格底栏。
class HoboShell extends StatefulWidget {
  const HoboShell({super.key});

  @override
  State<HoboShell> createState() => _HoboShellState();
}

class _HoboShellState extends State<HoboShell> with WidgetsBindingObserver {
  int _index = 0;

  /// 平板双栏右侧那半边的状态：跨栏切换不丢，返回键也先落到它身上。
  final DetailPaneController _detailPane = DetailPaneController();
  bool _autoUpdateTriggered = false;
  bool _promptsScheduled = false;

  /// 开启「退出前二次确认」时，首次返回置位 2.5 秒：期间放行系统返回，
  /// 第二次返回可直接触发系统原生「返回桌面」预测动画。
  bool _exitArmed = false;
  Timer? _exitTimer;
  static const _exitArmDuration = Duration(milliseconds: 2500);
  NoticeCenter? _notices;
  final ClipboardLinkTracker _clipboardTracker = ClipboardLinkTracker();

  /// 前台每 60 分钟检查一次网页心跳是否到期；真正是否发请求由 Repo 按 6 小时节流。
  Timer? _heartbeatTimer;
  static const _heartbeatPollInterval = Duration(hours: 1);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _startHeartbeatTimer();
    LaunchBridge.attach(_handleLaunchAction);
    SystemNotifications.attach();
    SystemNotifications.onTap = _onNotificationTap;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(NetworkType.refresh());
      unawaited(_consumeInitialLaunchAction());
      if (!mounted) return;
      // 通知中心起来以后自己排定时拉取，新通知回到这里弹横幅。
      final center = context.read<NoticeCenter>();
      _notices = center..onHeadsUp = _onHeadsUp;
      unawaited(_bootNoticeCenter(center));
    });
  }

  /// 先把后台补拉任务已通知过的条目记为「已提醒」，再启动通知中心：
  /// 否则用户点通知进应用时，通知中心会把同一批互动再弹一遍。
  Future<void> _bootNoticeCenter(NoticeCenter center) async {
    final notified = await SystemNotifications.consumeBackgroundNotified();
    if (notified.isNotEmpty) center.seedAnnounced(notified);
    if (!mounted) return;
    center.bootstrap();
    unawaited(maybeReadUnreadBadges(context)?.refresh(force: true));
  }

  void _startHeartbeatTimer() {
    _heartbeatTimer?.cancel();
    _heartbeatTimer = Timer.periodic(_heartbeatPollInterval, (_) {
      if (!mounted) return;
      if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
        return;
      }
      unawaited(context.read<Repo>().refreshSessionIfStale(syncWebView: false));
    });
  }

  /// 切到后台别继续按分钟拉通知，回来再补一次；同时补一次网页会话心跳。
  ///
  /// 只在冷启动（`main`）跑心跳不够：iOS 应用退后台只是挂起，不会重新执行 `main`，
  /// Android 后台常驻时同样如此，挂个两三天登录态就可能被服务端过期掉。
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _notices?.setForeground(state == AppLifecycleState.resumed);
    if (state == AppLifecycleState.resumed) {
      if (!mounted) return;
      unawaited(NetworkType.refresh());
      unawaited(context.read<Repo>().refreshSessionIfStale(syncWebView: false));
      unawaited(maybeReadUnreadBadges(context)?.refresh(force: true));
      unawaited(_checkClipboardLink());
      _startHeartbeatTimer();
    } else if (state == AppLifecycleState.paused) {
      _heartbeatTimer?.cancel();
      _heartbeatTimer = null;
      _exitTimer?.cancel();
      _exitTimer = null;
      if (_exitArmed && mounted) setState(() => _exitArmed = false);
    }
  }

  /// 点击系统通知栏消息：回到通知中心。
  void _onNotificationTap(String payload) {
    if (!mounted) return;
    if (payload.isEmpty || payload == 'notice_center') {
      openNoticeCenter(context);
    }
  }

  /// 新通知：发系统通知栏消息，并在主界面额外弹一条 prism 横幅。
  void _onHeadsUp(List<NoticeItem> fresh) {
    if (!mounted || fresh.isEmpty) return;
    final first = fresh.first;
    final name = first.user?.name ?? '有人';
    final text = fresh.length == 1
        ? '$name ${first.action}'
        : '$name ${first.action}，还有 ${fresh.length - 1} 条新通知';
    unawaited(
      SystemNotifications.show(
        title: 'Hobo 新通知',
        body: text,
        payload: 'notice_center',
      ),
    );
    // 只在主界面（没有盖着别的页面）弹，别在图看页、登录页上面挡一层。
    if (ModalRoute.of(context)?.isCurrent != true) return;
    BannerHost.maybeOf(context)?.show(
      text,
      onTap: () {
        if (mounted) openNoticeCenter(context);
      },
    );
  }

  /// 更新后首次启动先显示一次软件交流群提示，关闭后再检查更新，避免两个
  /// 弹窗叠在一起。新装用户会等欢迎页结束后再走到这里。
  void _scheduleStartupPrompts() {
    if (_promptsScheduled) return;
    _promptsScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_runStartupPrompts());
    });
  }

  Future<void> _runStartupPrompts() async {
    final settings = context.read<Settings>();
    if (!settings.communityGroupPromptSeen) {
      settings.applyCommunityGroupPromptSeen(true);
      await showCommunityGroupDialog(context);
    }
    if (!mounted) return;
    await _checkAutoUpdate();
  }

  /// 冷启动后在首页静默检测一次更新；有新版本且未勾选「不再提醒」时弹出更新窗口。
  Future<void> _checkAutoUpdate() async {
    if (_autoUpdateTriggered || !mounted) return;
    _autoUpdateTriggered = true;
    final settings = context.read<Settings>();
    if (!settings.autoCheckUpdate) return;
    await Future<void>.delayed(const Duration(milliseconds: 600));
    if (!mounted) return;
    final result = await Updater.checkForUpdate(settings: settings);
    if (!mounted || !result.shouldPrompt) return;
    // 只在首页本身处于前台顶层时弹窗，避免盖住登录页、看图页或视频页。
    if (_index != 0) return;
    if (ModalRoute.of(context)?.isCurrent != true) return;
    final info = result.update!;
    final action = await showUpdateDialog(
      context,
      info,
      currentVersion: result.currentVersion,
      showDontRemind: true,
    );
    if (!mounted) return;
    if (action.dontRemind) {
      settings.applySkippedUpdate(info.version);
    }
    if (action.update) {
      await startAppUpdate(context, info);
    }
  }

  void _onDockSelected(int index) {
    // 换页时顶栏底栏都回来，不然藏在底部就没法再切回去。
    context.read<ChromeController>().setHidden(false);
    setState(() => _index = index);
  }

  Future<void> _consumeInitialLaunchAction() async {
    final action = await LaunchBridge.consumeInitialAction();
    if (action == null || !mounted) return;
    _handleLaunchAction(action);
  }

  void _handleLaunchAction(LaunchAction action) {
    if (!mounted) return;
    switch (action.kind) {
      case LaunchActionKind.link:
        unawaited(handleLink(context, action.value));
      case LaunchActionKind.compose:
        unawaited(openCompose(context));
      case LaunchActionKind.hotSearch:
        unawaited(() async {
          final query = await openHotBoard(context);
          if (query != null && query.isNotEmpty && mounted) {
            openSearch(context, query: query);
          }
        }());
      case LaunchActionKind.search:
        openSearch(context);
    }
  }

  Future<void> _checkClipboardLink() async {
    if (!mounted) return;
    final settings = context.read<Settings>();
    if (!settings.clipboardDetect) return;
    await Future<void>.delayed(const Duration(milliseconds: 250));
    if (!mounted) return;
    if (ModalRoute.of(context)?.isCurrent != true) return;
    String? raw;
    try {
      raw = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
    } on Object {
      return;
    }
    if (!mounted) return;
    final link = extractWeiboLinkFromClipboard(raw);
    if (!_clipboardTracker.shouldPrompt(link) || link == null) return;
    BannerHost.maybeOf(context)?.show(
      '检测到微博链接，点击打开',
      onTap: () {
        if (mounted) unawaited(handleLink(context, link));
      },
    );
  }

  @override
  void dispose() {
    LaunchBridge.detach();
    SystemNotifications.onTap = null;
    _heartbeatTimer?.cancel();
    _exitTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _detailPane.dispose();
    if (_notices?.onHeadsUp == _onHeadsUp) _notices?.onHeadsUp = null;
    super.dispose();
  }

  /// 单击已选中的当前格：首页立即可响应平滑回顶（已在顶时触发刷新）。
  void _onNavReselected(int index) {
    if (index == 1) {
      final chrome = context.read<ChromeController>();
      chrome.setHidden(false);
      chrome.requestDiscoverTop();
      return;
    }
    if (index != 0) return;
    final chrome = context.read<ChromeController>();
    chrome.setHidden(false);
    chrome.requestHomeTop();
  }

  /// 再点一次当前格：首页回顶并刷新。底栏与侧栏共用（探针按各自的几何判落点）。
  void _onNavDoubleTap(int index) {
    if (index == 1) {
      _refreshDiscover();
      return;
    }
    if (index != 0) return;
    _refreshHome();
  }

  /// 按住「我」约半秒：弹出账号切换。
  void _onNavLongPress(int index) {
    if (index != 3) return;
    if (!context.read<Settings>().quickSwitchAccount) return;
    if (!context.read<Repo>().hasSession()) return;
    unawaited(_quickSwitchAccount());
  }

  void _refreshHome() {
    final chrome = context.read<ChromeController>();
    chrome.setHidden(false);
    if (_index != 0) setState(() => _index = 0);
    chrome.requestHomeRefresh();
  }

  void _refreshDiscover() {
    final chrome = context.read<ChromeController>();
    chrome.setHidden(false);
    if (_index != 1) setState(() => _index = 1);
    chrome.requestDiscoverRefresh();
  }

  Future<void> _quickSwitchAccount() async {
    final repo = context.read<Repo>();
    final accounts = repo.store.accounts();
    if (accounts.length < 2) {
      showHoboToast(context, '只有一个账号，可在 设置 → 账号 里添加');
      return;
    }
    HapticFeedback.mediumImpact();
    final current = repo.session?.uid ?? '';
    final picked = await showHoboChoices<int>(
      context,
      title: '切换账号',
      choices: [
        for (var i = 0; i < accounts.length; i++)
          HoboChoice(
            value: i,
            label: accounts[i].name.isEmpty
                ? accounts[i].uid
                : accounts[i].name,
            subtitle: accounts[i].uid == current ? '当前账号' : accounts[i].uid,
            leading: Avatar(url: accounts[i].avatar, size: 30),
            selected: accounts[i].uid == current,
          ),
      ],
    );
    if (picked == null || !mounted) return;
    final account = accounts[picked];
    if (account.uid == current) return;
    await repo.switchAccount(account);
    if (!mounted) return;
    context.read<ChromeController>()
      ..setHidden(false)
      ..resetHomeIndicator()
      ..resetDiscoverIndicator();
    showHoboToast(
      context,
      '已切换到 ${account.name.isEmpty ? account.uid : account.name}',
    );
  }

  void _disarmExit() {
    _exitTimer?.cancel();
    _exitTimer = null;
    if (_exitArmed && mounted) setState(() => _exitArmed = false);
  }

  /// 首次返回提示「再次返回以回到桌面」，并在 2.5 秒内临时放行系统返回，
  /// 让第二次返回能直接播放 Android 原生返回桌面预测动画。
  void _armExitPrompt() {
    if (hoboIsIOS || !mounted) return;
    _exitTimer?.cancel();
    setState(() => _exitArmed = true);
    showHoboToast(context, '再次返回以回到桌面');
    _exitTimer = Timer(_exitArmDuration, () {
      _exitTimer = null;
      if (mounted && _exitArmed) setState(() => _exitArmed = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    // 底栏「消息」的未读角标；未挂载时（单测）为 null，不显示角标。
    final unread = maybeWatchUnreadBadges(context);
    // 只订阅壳层真正关心的字段：避免滚动显隐底栏或无关设置/Cookie 更新重建整棵四栏页面树。
    final (:hasSession, :uid, :ownAvatar) = context
        .select<Repo, ({bool hasSession, String uid, String ownAvatar})>(
          (repo) => (
            hasSession: repo.hasSession(),
            uid: repo.session?.uid ?? '',
            ownAvatar: repo.hasSession() ? repo.ownAvatar() : '',
          ),
        );
    final (
      :uiStyle,
      :v2WelcomeShown,
      :profileTabAvatar,
      :showComposeFab,
      :blurEffects,
      :dockGlassStyle,
      :glassStyle,
      :dockStyle,
      :autoHideBottomBar,
      :confirmExit,
      :backdrop,
    ) = context
        .select<
          Settings,
          ({
            UiStyle uiStyle,
            bool v2WelcomeShown,
            bool profileTabAvatar,
            bool showComposeFab,
            bool blurEffects,
            DockGlassPreset dockGlassStyle,
            NavigationDockGlassStyle glassStyle,
            NavigationDockStyle dockStyle,
            bool autoHideBottomBar,
            bool confirmExit,
            bool backdrop,
          })
        >(
          (s) => (
            uiStyle: s.uiStyle,
            v2WelcomeShown: s.v2WelcomeShown,
            profileTabAvatar: s.profileTabAvatar,
            showComposeFab: s.showComposeFab,
            blurEffects: s.blurEffects,
            dockGlassStyle: s.dockGlassStyle,
            glassStyle: s.navigationDockGlassStyle,
            dockStyle: s.navigationDockStyle,
            autoHideBottomBar: s.autoHideBottomBar,
            confirmExit: s.confirmExit,
            backdrop: storedImageExists(s.backgroundImagePath),
          ),
        );
    if (!v2WelcomeShown) {
      return const OnboardingPage();
    }
    _scheduleStartupPrompts();
    final isM3 = uiStyle == UiStyle.material3;
    final disabled = context.disableAnimations;
    final dockAvatar = profileTabAvatar && hasSession ? ownAvatar : '';
    final (mode: homeIndicatorMode, count: homeRefreshedCount) = context.select<
      ChromeController,
      ({HomeIndicatorMode mode, int count})
    >(
      (chrome) => (mode: chrome.homeIndicator, count: chrome.refreshedCount),
    );
    final effectiveHomeMode = _index == 0
        ? homeIndicatorMode
        : HomeIndicatorMode.home;
    final (mode: discoverIndicatorMode, count: discoverRefreshedCount) =
        context.select<ChromeController, ({HomeIndicatorMode mode, int count})>(
          (chrome) => (
            mode: chrome.discoverIndicator,
            count: chrome.discoverRefreshedCount,
          ),
        );
    final effectiveDiscoverMode = _index == 1
        ? discoverIndicatorMode
        : HomeIndicatorMode.home;
    final homeLabel = switch (effectiveHomeMode) {
      HomeIndicatorMode.home => '微博',
      HomeIndicatorMode.refresh || HomeIndicatorMode.refreshing => '刷新',
      HomeIndicatorMode.count => homeRefreshedCount > 0 ? '新增' : '最新',
    };
    final discoverLabel = switch (effectiveDiscoverMode) {
      HomeIndicatorMode.home => '发现',
      HomeIndicatorMode.refresh || HomeIndicatorMode.refreshing => '刷新',
      HomeIndicatorMode.count => discoverRefreshedCount > 0 ? '新增' : '最新',
    };
    final pages = <Widget>[
      FeedPage(key: ValueKey('feed-$uid')),
      const SearchPage(showBack: false),
      const MessagesPage(),
      hasSession
          ? ProfilePage(key: ValueKey('me-$uid'), showBack: false)
          : const _GuestMePage(),
    ];
    final tabs = TabCrossFadeHost(index: _index, children: pages);
    // 10 寸以上的平板（短边 ≥ 600dp 且够宽）把详情放右栏：左列表点一条，
    // 右栏就地展开，来回比较不用退页面。手机形态这个分支不存在。
    final twoPane = context.canShowTwoPane;
    final noticeUnread = context.select<NoticeCenter, int>(
      (c) => c.unreadCount,
    );
    final railLeadingActions = <SidebarAction>[
      SidebarAction(
        tooltip: hasSession ? '我的主页' : '登录微博',
        label: hasSession ? '我的主页' : '登录微博',
        glyph: HoboGlyphs.person,
        icon: hasSession && ownAvatar.isNotEmpty
            ? Avatar(url: ownAvatar, size: 30)
            : null,
        onTap: () {
          if (hasSession) {
            _onDockSelected(3);
          } else {
            openLogin(context);
          }
        },
        onLongPress: hasSession
            ? () {
                if (!context.read<Settings>().quickSwitchAccount) return;
                if (mounted) unawaited(_quickSwitchAccount());
              }
            : null,
      ),
      SidebarAction(
        tooltip: '通知中心',
        glyph: ActionGlyphs.bell,
        badge: UnreadBadges.badgeText(noticeUnread),
        onTap: () => openNoticeCenter(context),
      ),
      SidebarAction(
        tooltip: '搜索',
        glyph: Glyphs.search,
        onTap: () => openSearch(context),
      ),
    ];
    final rawFeedFab = _index == 0 && showComposeFab
        ? HoboGlassFab(
            tooltip: '发微博（长按打开草稿箱）',
            onPressed: () async {
              final chrome = context.read<ChromeController>();
              final published = await openCompose(context);
              if (published == true && mounted) {
                chrome
                  ..setHidden(false)
                  ..requestHomeRefresh();
              }
            },
            onLongPress: () => openDrafts(context),
            icon: const GlyphIcon(HoboGlyphs.edit, size: 24),
          )
        : null;
    final feedFab = rawFeedFab != null && twoPane
        ? _DetailAwareFab(pane: _detailPane, child: rawFeedFab)
        : rawFeedFab;
    return ListenableBuilder(
      listenable: _detailPane,
      // 与 TiebaFrosted 一致：平时不抢占根返回，让 Android 播放原生返回桌面预测动画；
      // 仅在平板右栏有内容或开启二次确认且尚未触发首次提示时才拦截。
      builder: (context, child) {
        final hasRightDetail = twoPane && _detailPane.hasContent;
        return PopScope(
          canPop: shouldShellCanPop(
            isIOS: hoboIsIOS,
            twoPaneHasDetail: hasRightDetail,
            confirmExit: confirmExit,
            exitArmed: _exitArmed,
          ),
          onPopInvokedWithResult: (didPop, _) {
            if (didPop) return;
            if (hasRightDetail) {
              _disarmExit();
              _detailPane.handleBack();
              return;
            }
            if (confirmExit && !_exitArmed) {
              _armExitPrompt();
            }
          },
          child: child!,
        );
      },
      child: Surface(
        // 背景图模式下壳层本身不再铺一层页面底色：页面只叠一层半透明表面，
        // 否则壳层 + 页面两层叠起来背景图几乎透不出来。
        color: backdrop
            ? const Color(0x00000000)
            : SurfaceLevel.page.colorOf(context.colorScheme, m3: isM3),
        child: Stack(
          children: [
            AdaptiveShellScaffold(
              body: buildShellContent(
                twoPane: twoPane,
                pane: _detailPane,
                master: tabs,
              ),
          destinations: [
            NavigationDockDestination(
              glyph: effectiveHomeMode == HomeIndicatorMode.home
                  ? HoboGlyphs.home
                  : HoboGlyphs.refresh,
              label: homeLabel,
              icon: effectiveHomeMode == HomeIndicatorMode.home
                  ? null
                  : HomeNavIndicatorIcon(
                      key: const ValueKey('home-nav-indicator'),
                      mode: effectiveHomeMode,
                      count: homeRefreshedCount,
                      isM3: isM3,
                    ),
            ),
            NavigationDockDestination(
              glyph: effectiveDiscoverMode == HomeIndicatorMode.home
                  ? HoboGlyphs.explore
                  : HoboGlyphs.refresh,
              label: discoverLabel,
              icon: effectiveDiscoverMode == HomeIndicatorMode.home
                  ? null
                  : HomeNavIndicatorIcon(
                      key: const ValueKey('discover-nav-indicator'),
                      mode: effectiveDiscoverMode,
                      count: discoverRefreshedCount,
                      isM3: isM3,
                      homeGlyph: HoboGlyphs.explore,
                      homeSemantics: '发现',
                      noun: '推荐',
                    ),
            ),
            NavigationDockDestination(
              glyph: HoboGlyphs.messages,
              label: '消息',
              badge: UnreadBadges.badgeText(unread?.messageTotal ?? 0),
            ),
            NavigationDockDestination(
              glyph: HoboGlyphs.person,
              label: '我',
              icon: dockAvatar.isEmpty
                  ? null
                  : Avatar(url: dockAvatar, size: 28),
            ),
          ],
          selectedIndex: _index,
          onSelected: _onDockSelected,
          // 单击当前「微博」平滑回顶、双击回顶刷新、长按切账号：底栏与侧栏共用同一套探针。
          onReselected: _onNavReselected,
          onDoubleTap: _onNavDoubleTap,
          onLongPress: _onNavLongPress,
          railLeadingActions: railLeadingActions,
          // 双栏时两栏各自够窄，再把整对框进 840 的内容列只会浪费平板给的空间。
          capped: !twoPane,
          floatingActionButton: feedFab,
          reserveFloatingFabSlot: isM3,
          tintSelection:
              blurEffects && dockGlassStyle == DockGlassPreset.crystal,
          glassStyle: glassStyle,
          dockStyle: dockStyle,
          // 滚动隐藏只对底栏有意义：侧栏收起来等于把导航收没了。
          dockWrapper: (context, dock) => Selector<ChromeController, bool>(
            selector: (_, chrome) => chrome.hidden,
            child: dock,
            builder: (_, hidden, child) {
              final hide = hidden && autoHideBottomBar;
              return IgnorePointer(
                ignoring: hide,
                child: HoboSlideHidden(
                  hidden: hide,
                  offset: const Offset(0, 1),
                  duration: disabled
                      ? Duration.zero
                      : const Duration(milliseconds: 220),
                  curve: Curves.easeOutCubic,
                  child: isM3
                      ? child!
                      : AnimatedLiquidGlassFade(
                          opacity: hide ? 0 : 1,
                          duration: disabled
                              ? Duration.zero
                              : const Duration(milliseconds: 160),
                          child: child,
                        ),
                ),
              );
            },
          ),
            ),
            const MiniVideoOverlay(),
          ],
        ),
      ),
    );
  }
}

/// 壳层内容的组合：手机只有主格；平板把主格与右栏拼成两栏。
///
/// 单独抽出来是为了平板回归测试能直接复用同一份装配 —— 测试里再抄一遍双栏
/// 结构，抄出来的东西和真机跑的不是一回事，断言也就没意义了。
Widget buildShellContent({
  required bool twoPane,
  required DetailPaneController pane,
  required Widget master,
}) {
  if (!twoPane) return master;
  return DetailPaneScope(
    controller: pane,
    child: TwoPaneScaffold(
      master: master,
      detail: DetailPane(
        controller: pane,
        placeholder: const _DetailPlaceholder(),
      ),
    ),
  );
}

/// 平板双栏右栏打开详情页时隐藏右下角主壳 FAB，避免遮挡详情页底部互动按钮。
class _DetailAwareFab extends StatelessWidget {
  const _DetailAwareFab({required this.pane, required this.child});

  final DetailPaneController pane;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final duration = context.disableAnimations
        ? Duration.zero
        : const Duration(milliseconds: 180);
    return ListenableBuilder(
      listenable: pane,
      child: child,
      builder: (context, fab) {
        final hidden = pane.hasContent;
        return IgnorePointer(
          ignoring: hidden,
          child: AnimatedOpacity(
            opacity: hidden ? 0 : 1,
            duration: duration,
            curve: Curves.easeOutCubic,
            child: AnimatedScale(
              scale: hidden ? 0.85 : 1,
              duration: duration,
              curve: Curves.easeOutCubic,
              child: fab,
            ),
          ),
        );
      },
    );
  }
}

/// 双栏右栏还空着时的占位：告诉人点左边就行，不用找「返回」。
class _DetailPlaceholder extends StatelessWidget {
  const _DetailPlaceholder();

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    return Surface(
      color: SurfaceLevel.page.colorOf(scheme),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            GlyphIcon(
              HoboGlyphs.home,
              size: 40,
              color: scheme.onSurfaceVariant.withValues(alpha: 0.45),
            ),
            const SizedBox(height: 12),
            Text(
              '点左边任意一条看详情',
              style: AppTextStyle.subheadline
                  .of(context)
                  .copyWith(fontSize: 14, color: scheme.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }
}

/// 未登录时的「我」：提示登录或进入本地模式。
class _GuestMePage extends StatelessWidget {
  const _GuestMePage();

  @override
  Widget build(BuildContext context) {
    return PrismScaffold(
      bar: HoboAppBar(
        title: Text(
          '我',
          style: AppTextStyle.title1
              .of(context)
              .copyWith(
                color: context.colorScheme.onSurface,
                fontWeight: FontWeight.w700,
              ),
        ),
      ),
      body: Stack(
        children: [
          Positioned.fill(
            child: HoboEmpty(
              title: '还没有登录',
              message: '登录后可以关注、评论、发微博和看私信',
              icon: HoboGlyphs.person,
              action: Column(
                children: [
                  SizedBox(
                    width: 180,
                    child: FilledButton(
                      onPressed: () => openLogin(context),
                      child: const Text('登录微博'),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextButton(
                    onPressed: () async {
                      await context.read<Repo>().enterLocalMode();
                      if (context.mounted) {
                        showHoboToast(context, '已进入纯本地浏览');
                      }
                    },
                    child: const Text('不登录，纯本地浏览'),
                  ),
                  const SizedBox(height: 8),
                  TextButton(
                    onPressed: () => openSettings(context),
                    child: const Text('设置'),
                  ),
                ],
              ),
            ),
          ),
          Positioned(
            right: 12,
            top: MediaQuery.paddingOf(context).top + 6,
            child: IconButton(
              onPressed: () => openSettings(context),
              tooltip: '设置',
              icon: const GlyphIcon(HoboGlyphs.wrench, size: 22),
            ),
          ),
        ],
      ),
    );
  }
}
