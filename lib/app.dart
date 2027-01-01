import 'dart:async';

import 'package:dynamic_color/dynamic_color.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import 'data/block_rules.dart';
import 'data/follow_tags.dart';
import 'data/custom_images.dart';
import 'data/monet_color.dart';
import 'data/notice_center.dart';
import 'data/repo.dart';
import 'data/settings.dart';
import 'data/store.dart';
import 'data/unread_badges.dart';
import 'ui/chrome.dart';
import 'ui/hue_cycle.dart';
import 'ui/localizations.dart';
import 'ui/predictive_back.dart';
import 'ui/scroll_activity.dart';
import 'ui/shell.dart';
import 'ui/system_ui.dart';
import 'ui/theme.dart';
import 'ui/widgets/app_background.dart';
import 'platform_support.dart';

/// 不画拉伸回弹的滚动行为：夹边滚动 + 原生滚动条，省掉每帧的全屏滤镜。
class _HoboScrollBehavior extends ScrollBehavior {
  const _HoboScrollBehavior();

  @override
  Widget buildOverscrollIndicator(
    BuildContext context,
    Widget child,
    ScrollableDetails details,
  ) => child;

  @override
  ScrollPhysics getScrollPhysics(BuildContext context) =>
      const ClampingScrollPhysics();
}

/// 应用根：注入依赖、跟设置换主题、起 prism 的 PrismApp。
class HoboApp extends StatefulWidget {
  const HoboApp({
    super.key,
    required this.settings,
    required this.repo,
    required this.store,
    required this.followTags,
  });

  final Settings settings;
  final Repo repo;
  final Store store;
  final FollowTags followTags;

  @override
  State<HoboApp> createState() => _HoboAppState();
}

class _HoboAppState extends State<HoboApp> {
  final Map<String, ThemeData> _themes = {};
  final Map<String, ({int step, ThemeData theme})> _cycleThemes = {};

  /// 根级滚动开关：色相循环在滚动期间不跳拍。
  final ScrollActivityGate _scrollGate = ScrollActivityGate();
  late final HueCycleDriver _hue;
  Color? _monetLight;
  Color? _monetDark;
  bool _monetLoading = false;
  bool _monetTried = false;

  /// 从自定义背景图取到的浅 / 深两档 Monet 种子；种子色变过就重算一次。
  ({int light, int dark})? _imageMonetSeeds;
  int _imageMonetBase = 0;
  String _seedTriedPath = '';

  @override
  void initState() {
    super.initState();
    _hue = HueCycleDriver(paused: _huePaused, recover: _scrollGate.reset);
    _hue.addListener(_onHueTick);
    widget.settings.addListener(_onSettingsChanged);
    PredictiveBack.enabled = _effectivePredictiveBack;
    _refreshImageMonet();
    _syncHueCycle();
    _ensureBackgroundSeed();
    unawaited(_loadMonet());
  }

  /// Android 12+ 从壁纸取色（Monet）。取不到就继续用 prism 的默认蓝。
  Future<void> _loadMonet() async {
    // dynamic_color 只有 Android 实现；iOS 没有系统壁纸取色，直接保持默认强调色。
    if (!hoboRuntimeIsAndroid ||
        !widget.settings.monetColorEnabled ||
        _monetLoading ||
        _monetTried) {
      return;
    }
    _monetLoading = true;
    _monetTried = true;
    try {
      final seeds = await DynamicColorPlugin.getSystemSeeds();
      if (!mounted || seeds == null) return;
      systemMonetLightSeed = seeds.light;
      systemMonetDarkSeed = seeds.dark;
      setState(() {
        _monetLight = seeds.light;
        _monetDark = seeds.dark;
        _themes.clear();
        _cycleThemes.clear();
      });
    } on Object {
      // 旧系统或非 Android：没有壁纸取色，保持默认强调色。
    } finally {
      _monetLoading = false;
    }
  }

  @override
  void dispose() {
    PredictiveBack.enabled = true;
    widget.settings.removeListener(_onSettingsChanged);
    _hue
      ..removeListener(_onHueTick)
      ..dispose();
    super.dispose();
  }

  void _onHueTick() {
    if (mounted) setState(() {});
  }

  /// 色相跳步前要确认的两件事：应用在前台，且用户没有在滚动。
  bool _huePaused() {
    final state = WidgetsBinding.instance.lifecycleState;
    if (state != null && state != AppLifecycleState.resumed) return true;
    return _scrollGate.isScrolling;
  }

  /// 强调色选了「Jeb_」才需要按拍刷新色相，其余情况完全不重建。
  ///
  /// 从背景图取色开启时以图里的颜色为准，色相循环跟着停下。
  void _syncHueCycle() {
    if (widget.settings.accentColor == accentHueCycle &&
        !_imageMonetActive(widget.settings)) {
      _hue.start();
    } else {
      _hue.stop();
    }
  }

  /// 最近一次由路由通知上报的「框架能否自行响应返回」，供国产 ROM 边缘避让同步。
  bool _canHandlePop = false;
  bool _systemDisableAnimations = false;

  bool get _effectivePredictiveBack =>
      widget.settings.predictiveBack &&
      !widget.settings.reduceMotion &&
      !_systemDisableAnimations;

  void _syncPredictiveBackState() {
    final effective = _effectivePredictiveBack;
    PredictiveBack.enabled = effective;
    PredictiveBackCompat.sync(
      enabled: effective,
      canPop: _canHandlePop,
    );
  }

  void _onSettingsChanged() {
    _refreshImageMonet();
    _syncHueCycle();
    if (!widget.settings.monetColorEnabled ||
        !widget.settings.backgroundMonet) {
      _seedTriedPath = '';
    }
    _ensureBackgroundSeed();
    if (widget.settings.monetColorEnabled &&
        !_monetTried &&
        _monetLight == null &&
        _monetDark == null) {
      unawaited(_loadMonet());
    }
    _syncPredictiveBackState();
  }

  bool _onNavigationNotification(NavigationNotification notification) {
    _canHandlePop = notification.canHandlePop;
    final state = WidgetsBinding.instance.lifecycleState;
    if (state != null && state != AppLifecycleState.detached) {
      unawaited(
        SystemNavigator.setFrameworkHandlesBack(notification.canHandlePop),
      );
    }
    _syncPredictiveBackState();
    return true;
  }

  /// 种子色存档变了才重新生成浅 / 深两档，避免每次设置通知都跑一遍 HCT。
  void _refreshImageMonet() {
    final settings = widget.settings;
    final base = settings.backgroundImagePath.isEmpty
        ? 0
        : settings.backgroundSeed;
    if (base == _imageMonetBase) return;
    _imageMonetBase = base;
    _imageMonetSeeds = base == 0 ? null : monetSeedsFromArgb(base);
  }

  /// 只选好背景图 / 刚打开开关时种子可能还是 0：异步从图片里取一次。
  void _ensureBackgroundSeed() {
    final settings = widget.settings;
    final path = settings.backgroundImagePath;
    if (!settings.monetColorEnabled ||
        !settings.backgroundMonet ||
        settings.backgroundSeed != 0 ||
        !storedImageExists(path) ||
        _seedTriedPath == path) {
      return;
    }
    _seedTriedPath = path;
    unawaited(() async {
      final seed = await extractMonetSeedFromFile(path);
      if (!mounted || widget.settings.backgroundImagePath != path) return;
      if (seed != 0 && widget.settings.backgroundSeed == 0) {
        widget.settings.applyBackgroundSeed(seed);
      } else if (seed == 0 && widget.settings.backgroundMonet) {
        widget.settings.markBackgroundSeedFailed();
      }
    }());
  }

  /// 背景图取色是否在生效：开关开着、图片还在本地、种子也取到了。
  bool _imageMonetActive(Settings settings) =>
      settings.monetColorEnabled &&
      settings.backgroundMonet &&
      storedImageExists(settings.backgroundImagePath) &&
      _imageMonetSeeds != null;

  ThemeData _themeFor(Brightness brightness) {
    final dark = brightness == Brightness.dark;
    final settings = widget.settings;
    final uiStyle = settings.uiStyle;
    final pureBlack = settings.pureBlack;
    final contrastLevel = settings.contrastLevel;
    final m3Glass = settings.m3GlassConfig;
    final configured = settings.accentColor;
    final monetEnabled = settings.monetColorEnabled;
    final style = settings.activeColorStyle;
    final backdrop = storedImageExists(settings.backgroundImagePath);
    final imageMonetActive = _imageMonetActive(settings);
    if (!imageMonetActive && configured == accentHueCycle) {
      return _cycleTheme(
        brightness,
        _hue.ticks % hueCycleSteps,
        style,
        uiStyle: uiStyle,
        contrastLevel: contrastLevel.value,
        pureBlack: pureBlack,
        m3Glass: m3Glass,
        backdrop: backdrop,
      );
    }
    Color? exactAccent;
    int argb;
    if (imageMonetActive) {
      // 背景图 Monet 取色：直接拿图里取出的浅 / 深种子当整套配色的种子与主色。
      final seeds = _imageMonetSeeds!;
      argb = dark ? seeds.dark : seeds.light;
      exactAccent = Color(argb);
    } else {
      final monet = monetEnabled ? (dark ? _monetDark : _monetLight) : null;
      // 默认（0）时优先跟随系统壁纸取色，并且直接拿 Monet 那一档当强调色。
      argb = configured == 0 && monet != null
          ? monet.toARGB32()
          : accentArgbAt(
              configured,
              dark: dark,
              monetEnabled: monetEnabled,
            );
      exactAccent = configured == 0 ? monet : null;
    }
    // 字号与字重由 PrismApp 的独立作用域驱动，不放进 ThemeData 缓存键，
    // 避免调节滑块时触发全屏 ThemeCrossFade 截屏过渡。
    final glassKey = uiStyle == UiStyle.material3 && backdrop
        ? '-${m3Glass.mode.indexValue}-${(m3Glass.opacity * 100).round()}'
        : '';
    final key =
        '${brightness.name}-${uiStyle.index}-$argb-${style.index}-${contrastLevel.index}-${pureBlack ? 1 : 0}-${backdrop ? 1 : 0}-${exactAccent?.toARGB32() ?? 0}$glassKey';
    if (_themes.length > 16) _themes.clear();
    return _themes.putIfAbsent(
      key,
      () => hoboTheme(
        brightness: brightness,
        accentArgb: argb,
        style: style,
        uiStyle: uiStyle,
        contrastLevel: contrastLevel.value,
        pureBlack: pureBlack,
        m3Glass: m3Glass,
        exactAccent: exactAccent,
        backdrop: backdrop,
      ),
    );
  }

  /// 色相循环的 ThemeData：同一格内永远返回同一个对象。
  ThemeData _cycleTheme(
    Brightness brightness,
    int step,
    ColorStyle style, {
    UiStyle uiStyle = UiStyle.prism,
    double contrastLevel = 0.0,
    bool pureBlack = false,
    M3GlassConfig m3Glass = M3GlassConfig.subtle,
    bool backdrop = false,
  }) {
    final glassKey = uiStyle == UiStyle.material3 && backdrop
        ? '-${m3Glass.mode.indexValue}-${(m3Glass.opacity * 100).round()}'
        : '';
    final key =
        '${brightness.name}-${uiStyle.index}-${style.index}-${contrastLevel.toStringAsFixed(1)}-${pureBlack ? 1 : 0}-${backdrop ? 1 : 0}$glassKey';
    final cached = _cycleThemes[key];
    if (cached != null && cached.step == step) return cached.theme;
    final theme = hoboTheme(
      brightness: brightness,
      accentArgb: hueCycleArgb(step, dark: brightness == Brightness.dark),
      style: style,
      uiStyle: uiStyle,
      contrastLevel: contrastLevel,
      pureBlack: pureBlack,
      m3Glass: m3Glass,
      backdrop: backdrop,
    );
    if (_cycleThemes.length > 8) _cycleThemes.clear();
    _cycleThemes[key] = (step: step, theme: theme);
    return theme;
  }

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        Provider<Store>.value(value: widget.store),
        ChangeNotifierProvider<Settings>.value(value: widget.settings),
        ChangeNotifierProvider<FollowTags>.value(value: widget.followTags),
        ChangeNotifierProvider<BlockList>(
          create: (_) => BlockList(widget.store, widget.settings),
        ),
        ChangeNotifierProvider<Repo>.value(value: widget.repo),
        // 通知中心：评论 / 赞的未读、定时拉取与横幅都归它管；懒创建，第一次读它时才起。
        ChangeNotifierProvider<NoticeCenter>(
          create: (context) => NoticeCenter(
            repo: widget.repo,
            settings: widget.settings,
            store: widget.store,
          ),
        ),
        // 消息未读角标：底栏「消息」与消息页顶栏四栏共用，@我 / 私信未读在这里取。
        ChangeNotifierProvider<UnreadBadges>(
          create: (context) => UnreadBadges(
            repo: widget.repo,
            settings: widget.settings,
            store: widget.store,
            notices: context.read<NoticeCenter>(),
          ),
        ),
        ChangeNotifierProvider<ChromeController>(
          create: (_) => ChromeController(),
        ),
      ],
      child: Consumer<Settings>(
        builder: (context, settings, _) {
          final themeMode = switch (settings.darkMode) {
            1 => ThemeMode.light,
            2 => ThemeMode.dark,
            _ => ThemeMode.system,
          };
          return AppCorners(
            scale: settings.cornerScale,
            child: PrismApp(
              title: 'Hobo',
              onNavigationNotification: _onNavigationNotification,
              debugShowCheckedModeBanner: false,
              theme: _themeFor(Brightness.light),
              darkTheme: _themeFor(Brightness.dark),
              themeMode: themeMode,
              uiStyle: settings.uiStyle,
              pureBlack: settings.pureBlack,
              contrastLevel: settings.contrastLevel,
              m3Glass: settings.m3GlassConfig,
              m3DockLayout: settings.m3DockLayout,
              hasBackdrop: storedImageExists(settings.backgroundImagePath),
              // 色相循环每 600ms 换一次主题：这时不能让主题过渡把上一帧截图
              // 叠在新主题上淡出——那层全屏快照正好压在滚动内容上，就是拖影。
              themeCrossFade:
                  settings.accentColor != accentHueCycle ||
                  _imageMonetActive(settings),
              textScale: settings.fontScale,
              minTextScale: fontScaleMin,
              maxTextScale: fontScaleMax,
              liquidGlass: settings.isM3 ? null : settings.liquidGlassQuality,
              localizationsDelegates: HoboUiLocalizations.delegates,
              supportedLocales: const [Locale('zh', 'CN')],
              locale: const Locale('zh', 'CN'),
              // prism_ui 的顶栏与底栏都从 ViewScope 判断是不是手机布局，少了它会直接断言。
              builder: (context, child) {
                final size = MediaQuery.sizeOf(context);
                final sysDisable =
                    MediaQuery.maybeDisableAnimationsOf(context) ?? false;
                if (sysDisable != _systemDisableAnimations) {
                  _systemDisableAnimations = sysDisable;
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (mounted) _syncPredictiveBackState();
                  });
                }
                final reduceMotion = sysDisable || settings.reduceMotion;
                final effectivePredictive =
                    settings.predictiveBack && !reduceMotion;
                final overlayStyle = hoboSystemUiOverlayStyle(
                  Theme.of(context).brightness,
                );
                // prism_ui 的主题构建里会下发 SystemUiOverlayStyle.light/dark，
                // 它们的导航条底色是黑色；这里在同一帧用透明样式覆盖回去。
                if (hoboIsAndroid || hoboIsIOS) {
                  SystemChrome.setSystemUIOverlayStyle(overlayStyle);
                }
                return AnnotatedRegion<SystemUiOverlayStyle>(
                  value: overlayStyle,
                  child: ScrollActivityListener(
                    gate: _scrollGate,
                    child: MediaQuery(
                      data: MediaQuery.of(context)
                          .copyWith(disableAnimations: reduceMotion),
                      child: ScrollConfiguration(
                        // Android 的拉伸回弹会在每帧做 ImageFiltered 采样，模拟器的软件 GPU
                        // 顶不住（画面冻结）。这里统一用夹边滚动，去掉这层逐帧滤镜。
                        behavior: const _HoboScrollBehavior(),
                        // 「平板模式」决定这一棵树的形态：auto 交给屏幕尺寸，tablet / phone
                        // 直接钉死。触屏的弹窗口径不变，所以手机上强制平板也不会变桌面式弹窗。
                        child: AdaptiveLayoutScope(
                          layout: switch (settings.tabletLayout) {
                            TabletLayout.auto => AdaptiveLayout.auto,
                            TabletLayout.tablet => AdaptiveLayout.tablet,
                            TabletLayout.phone => AdaptiveLayout.phone,
                          },
                          child: ViewScope(
                            size: size,
                            isMobile: true,
                            child: ValueListenableBuilder<bool>(
                              valueListenable:
                                  PredictiveBackCompat.armedListenable,
                              builder: (context, armed, _) => Stack(
                                fit: StackFit.expand,
                                alignment: Alignment.topLeft,
                                children: [
                                  const HoboAppBackground(),
                                  // 原生让出边缘时由这里接管；原生可用、开关关闭或减少动效时完全不碰指针。
                                  PredictiveBackEdgeDetector(
                                    armed:
                                        armed &&
                                        effectivePredictive &&
                                        hoboIsAndroid,
                                    canFallbackPop: _canHandlePop,
                                    child: child ?? const SizedBox.shrink(),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              },
              home: const HoboShell(),
            ),
          );
        },
      ),
    );
  }
}
