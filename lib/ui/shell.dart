import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../data/notice_center.dart';
import '../data/repo.dart';
import '../data/settings.dart';
import '../data/update.dart';
import 'chrome.dart';
import 'pages/feed_page.dart';
import 'pages/messages_page.dart';
import 'pages/profile_page.dart';
import 'pages/search_page.dart';
import 'routes.dart';
import 'widgets/common.dart';
import 'widgets/glyphs.dart';
import 'widgets/remote_image.dart';
import 'widgets/update_dialog.dart';

/// 应用外壳：四栏页面 + 居中的四格底栏。
class HoboShell extends StatefulWidget {
  const HoboShell({super.key});

  @override
  State<HoboShell> createState() => _HoboShellState();
}

class _HoboShellState extends State<HoboShell> with WidgetsBindingObserver {
  int _index = 0;
  final GlobalKey _dockKey = GlobalKey();
  DateTime? _lastHomeTapAt;
  Timer? _longPressTimer;
  Offset? _pressStart;
  bool _autoUpdateTriggered = false;

  /// 退出确认对话框开着的时候，连续按返回不再叠第二个。
  bool _exitPrompting = false;
  NoticeCenter? _notices;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_checkAutoUpdate());
      if (!mounted) return;
      // 通知中心起来以后自己排定时拉取，新通知回到这里弹横幅。
      final center = context.read<NoticeCenter>();
      _notices = center..onHeadsUp = _onHeadsUp;
      center.bootstrap();
    });
  }

  /// 切到后台别继续按分钟拉通知，回来再补一次。
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _notices?.setForeground(state == AppLifecycleState.resumed);
  }

  /// 新通知：顶上弹一条 prism 横幅，点开进通知中心。
  void _onHeadsUp(List<NoticeItem> fresh) {
    if (!mounted || fresh.isEmpty) return;
    // 只在主界面（没有盖着别的页面）弹，别在图看页、登录页上面挡一层。
    if (ModalRoute.of(context)?.isCurrent != true) return;
    final first = fresh.first;
    final name = first.user?.name ?? '有人';
    final text = fresh.length == 1
        ? '$name ${first.action}'
        : '$name ${first.action}，还有 ${fresh.length - 1} 条新通知';
    BannerHost.maybeOf(context)?.show(
      text,
      onTap: () {
        if (mounted) openNoticeCenter(context);
      },
    );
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
      await openReleasePage(context, info);
    }
  }

  void _onDockSelected(int index) {
    // 换页时顶栏底栏都回来，不然藏在底部就没法再切回去。
    context.read<ChromeController>().setHidden(false);
    setState(() => _index = index);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _longPressTimer?.cancel();
    if (_notices?.onHeadsUp == _onHeadsUp) _notices?.onHeadsUp = null;
    super.dispose();
  }

  /// 按住底栏「我」约半秒：弹出账号切换。移动超过 12px 就当滚动取消。
  void _handleDockPointerDown(PointerDownEvent event) {
    _cancelLongPress();
    final box = _dockKey.currentContext?.findRenderObject();
    if (box is! RenderBox) return;
    _pressStart = event.position;
    if (_dockIndexAt(box.globalToLocal(event.position), box.size) != 3) return;
    if (!context.read<Settings>().quickSwitchAccount) return;
    if (!context.read<Repo>().hasSession()) return;
    _longPressTimer = Timer(const Duration(milliseconds: 480), () {
      _longPressTimer = null;
      _pressStart = null;
      if (mounted) unawaited(_quickSwitchAccount());
    });
  }

  void _handleDockPointerMove(PointerMoveEvent event) {
    final start = _pressStart;
    if (start == null) return;
    if ((event.position - start).distance > 12) _cancelLongPress();
  }

  void _cancelLongPress() {
    _longPressTimer?.cancel();
    _longPressTimer = null;
    _pressStart = null;
  }

  void _handleDockPointerUp(PointerUpEvent event) {
    _cancelLongPress();
    final box = _dockKey.currentContext?.findRenderObject();
    if (box is! RenderBox) return;
    if (_dockIndexAt(box.globalToLocal(event.position), box.size) != 0) {
      _lastHomeTapAt = null;
      return;
    }
    final now = DateTime.now();
    final last = _lastHomeTapAt;
    if (last != null &&
        now.difference(last) <= const Duration(milliseconds: 320)) {
      _lastHomeTapAt = null;
      _refreshHome();
    } else {
      _lastHomeTapAt = now;
    }
  }

  void _refreshHome() {
    final chrome = context.read<ChromeController>();
    chrome.setHidden(false);
    if (_index != 0) setState(() => _index = 0);
    chrome.requestHomeRefresh();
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
            label: accounts[i].name.isEmpty ? accounts[i].uid : accounts[i].name,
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
    context.read<ChromeController>().setHidden(false);
    showHoboToast(
      context,
      '已切换到 ${account.name.isEmpty ? account.uid : account.name}',
    );
  }

  /// 落点属于底栏哪一格。四格等分，常量照抄 prism 的 `_dockLayout`。
  int _dockIndexAt(Offset local, Size size) {
    const count = 4;
    const edge = 21.0;
    const barPadding = 4.0;
    const maxBar = 360.0;
    const minLens = 84.0;
    final barWidth = math.min(size.width - edge * 2, maxBar);
    final barLeft = (size.width - barWidth) / 2;
    final span = barWidth - barPadding * 2;
    final pitch = (span - barPadding * 2) / count;
    final double itemWidth;
    final double inset;
    if (pitch + barPadding * 2 >= minLens) {
      itemWidth = pitch;
      inset = barPadding;
    } else {
      final lens = math.min(minLens, span);
      itemWidth = (span - lens) / (count - 1);
      inset = (lens - itemWidth) / 2;
    }
    final x = local.dx - barLeft - barPadding - inset;
    if (x < 0) return -1;
    return (x / itemWidth).floor().clamp(0, count - 1);
  }

  /// 返回键在壳层没有可退的页面了：问一句再退，还是直接退，看设置。
  Future<void> _requestExit() async {
    if (_exitPrompting) return;
    if (!context.read<Settings>().confirmExit) {
      await SystemNavigator.pop();
      return;
    }
    _exitPrompting = true;
    try {
      final ok = await showHoboConfirm(
        context,
        title: '退出 Hobo?',
        confirmText: '是',
        cancelText: '否',
        destructive: true,
      );
      if (ok == true && mounted) await SystemNavigator.pop();
    } finally {
      _exitPrompting = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    // 只订阅壳层真正关心的字段：避免滚动显隐底栏或无关设置/Cookie 更新重建整棵四栏页面树。
    final (:hasSession, :uid, :ownAvatar) = context
        .select<Repo, ({bool hasSession, String uid, String ownAvatar})>(
          (repo) => (
            hasSession: repo.hasSession(),
            uid: repo.session?.uid ?? '',
            ownAvatar: repo.hasSession() ? repo.ownAvatar() : '',
          ),
        );
    final (:profileTabAvatar, :blurEffects, :dockGlassStyle, :glassStyle) =
        context.select<
          Settings,
          ({
            bool profileTabAvatar,
            bool blurEffects,
            DockGlassPreset dockGlassStyle,
            NavigationDockGlassStyle glassStyle,
          })
        >(
          (s) => (
            profileTabAvatar: s.profileTabAvatar,
            blurEffects: s.blurEffects,
            dockGlassStyle: s.dockGlassStyle,
            glassStyle: s.navigationDockGlassStyle,
          ),
        );
    final dockAvatar = profileTabAvatar && hasSession ? ownAvatar : '';
    final pages = <Widget>[
      FeedPage(key: ValueKey('feed-$uid')),
      const SearchPage(showBack: false),
      const MessagesPage(),
      hasSession
          ? ProfilePage(key: ValueKey('me-$uid'), showBack: false)
          : const _GuestMePage(),
    ];
    final dock = Listener(
      onPointerDown: _handleDockPointerDown,
      onPointerMove: _handleDockPointerMove,
      onPointerUp: _handleDockPointerUp,
      onPointerCancel: (_) => _cancelLongPress(),
      child: NavigationDock(
        key: _dockKey,
        destinations: [
          const NavigationDockDestination(glyph: HoboGlyphs.home, label: '微博'),
          const NavigationDockDestination(
            glyph: HoboGlyphs.explore,
            label: '发现',
          ),
          const NavigationDockDestination(
            glyph: HoboGlyphs.messages,
            label: '消息',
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
        tintSelection:
            blurEffects && dockGlassStyle == DockGlassPreset.crystal,
        glassStyle: glassStyle,
      ),
    );
    return PopScope(
      // 壳层是栈底：返回键落到这里就是要退出 App，先问一句再走。
      // 设置里关掉「退出前二次确认」时直接交给系统。
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        unawaited(_requestExit());
      },
      child: Surface(
        color: SurfaceLevel.page.colorOf(context.colorScheme),
        child: Stack(
        children: [
          Positioned.fill(
            child: BottomInsetScope(
              inset: NavigationDock.insetOf(context),
              child: IndexedStack(index: _index, children: pages),
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: Selector<ChromeController, bool>(
              selector: (_, chrome) => chrome.hidden,
              child: dock,
              builder: (_, hidden, child) => AnimatedSlide(
                offset: hidden ? const Offset(0, 1) : Offset.zero,
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOutCubic,
                child: AnimatedLiquidGlassFade(
                  opacity: hidden ? 0 : 1,
                  duration: const Duration(milliseconds: 160),
                  child: child,
                ),
              ),
            ),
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
