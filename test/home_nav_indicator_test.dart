import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hobo/data/block_rules.dart';
import 'package:hobo/data/follow_tags.dart';
import 'package:hobo/data/models.dart' hide FeedPage;
import 'package:hobo/data/models.dart' as models show FeedPage;
import 'package:hobo/data/repo.dart';
import 'package:hobo/data/settings.dart';
import 'package:hobo/data/store.dart';
import 'package:hobo/ui/chrome.dart';
import 'package:hobo/ui/localizations.dart';
import 'package:hobo/ui/pages/feed_page.dart';
import 'package:hobo/ui/theme.dart';
import 'package:hobo/ui/widgets/glyphs.dart';
import 'package:hobo/ui/widgets/home_nav_indicator.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

Status _status(String id, {String text = ''}) => Status(
  id: id,
  mid: id,
  textHtml: text.isEmpty ? '测试微博 $id 内容，撑开卡片高度方便测试列表滚动与刷新反馈。' : text,
  createdAt: '2027-01-02 10:00:00',
  source: '微博',
  user: User(id: 'u_$id', name: '博主$id'),
);

class _FakeFeedRepo extends Repo {
  _FakeFeedRepo({
    required super.store,
    required super.settings,
    required super.followTags,
    required this.onFriends,
  });

  final Future<models.FeedPage> Function(String? maxId, bool force) onFriends;
  int friendsCalls = 0;

  @override
  bool hasSession() => true;

  @override
  Future<List<FollowGroup>> followGroups({bool force = false}) async =>
      const [];

  @override
  Future<models.FeedPage> friends({
    String? maxId,
    bool force = false,
    int count = 25,
  }) {
    friendsCalls++;
    return onFriends(maxId, force);
  }
}

/// 精简外壳：与 [HoboShell] 共用同一份 [ChromeController] + [AdaptiveShellScaffold]
/// + [HomeNavIndicatorIcon] 装配，用于端到端验证 [FeedPage] 滚动、点击刷新与计数恢复。
class _IndicatorShellHost extends StatefulWidget {
  const _IndicatorShellHost({
    required this.body,
    required this.isM3,
    this.dockStyle = NavigationDockStyle.floating,
  });

  final Widget body;
  final bool isM3;
  final NavigationDockStyle dockStyle;

  @override
  State<_IndicatorShellHost> createState() => _IndicatorShellHostState();
}

class _IndicatorShellHostState extends State<_IndicatorShellHost> {
  int _index = 0;

  @override
  Widget build(BuildContext context) {
    final (:mode, :count) = context
        .select<ChromeController, ({HomeIndicatorMode mode, int count})>(
          (c) => (mode: c.homeIndicator, count: c.refreshedCount),
        );
    final effective = _index == 0 ? mode : HomeIndicatorMode.home;
    final homeLabel = switch (effective) {
      HomeIndicatorMode.home => '微博',
      HomeIndicatorMode.refresh || HomeIndicatorMode.refreshing => '刷新',
      HomeIndicatorMode.count => count > 0 ? '新增' : '最新',
    };
    return AdaptiveShellScaffold(
      body: widget.body,
      destinations: [
        NavigationDockDestination(
          glyph: effective == HomeIndicatorMode.home
              ? HoboGlyphs.home
              : HoboGlyphs.refresh,
          label: homeLabel,
          icon: effective == HomeIndicatorMode.home
              ? null
              : HomeNavIndicatorIcon(
                  key: const ValueKey('home-nav-indicator'),
                  mode: effective,
                  count: count,
                  isM3: widget.isM3,
                ),
        ),
        const NavigationDockDestination(glyph: HoboGlyphs.explore, label: '发现'),
        const NavigationDockDestination(
          glyph: HoboGlyphs.messages,
          label: '消息',
        ),
        const NavigationDockDestination(glyph: HoboGlyphs.person, label: '我'),
      ],
      selectedIndex: _index,
      onSelected: (i) => setState(() => _index = i),
      onReselected: (i) {
        if (i != 0) return;
        final chrome = context.read<ChromeController>();
        chrome
          ..setHidden(false)
          ..requestHomeTop();
      },
      onDoubleTap: (i) {
        if (i != 0) return;
        final chrome = context.read<ChromeController>();
        chrome
          ..setHidden(false)
          ..requestHomeRefresh();
      },
      dockStyle: widget.dockStyle,
    );
  }
}

Future<
  ({
    Settings settings,
    Store store,
    FollowTags tags,
    _FakeFeedRepo repo,
    ChromeController chrome,
    Directory dir,
  })
>
_env({
  required Future<models.FeedPage> Function(String? maxId, bool force)
  onFriends,
  bool reverseBrowse = false,
}) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final settings = Settings(prefs);
  settings.applyReverseBrowse(reverseBrowse);
  final dir = Directory.systemTemp.createTempSync('hobo_home_indicator_test_');
  final store = await Store.open(dir);
  final tags = FollowTags(store);
  final repo = _FakeFeedRepo(
    store: store,
    settings: settings,
    followTags: tags,
    onFriends: onFriends,
  );
  final chrome = ChromeController();
  addTearDown(() {
    chrome.dispose();
    repo.dispose();
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });
  return (
    settings: settings,
    store: store,
    tags: tags,
    repo: repo,
    chrome: chrome,
    dir: dir,
  );
}

Widget _wrap({
  required Settings settings,
  required Store store,
  required FollowTags tags,
  required Repo repo,
  required ChromeController chrome,
  required Widget home,
  Size size = const Size(412, 915),
  UiStyle uiStyle = UiStyle.prism,
  AdaptiveLayout layout = AdaptiveLayout.phone,
}) {
  return MultiProvider(
    providers: [
      ChangeNotifierProvider.value(value: settings),
      Provider.value(value: store),
      ChangeNotifierProvider.value(value: tags),
      ChangeNotifierProvider<Repo>.value(value: repo),
      ChangeNotifierProvider(create: (_) => BlockList(store, settings)),
      ChangeNotifierProvider.value(value: chrome),
    ],
    child: MediaQuery(
      data: MediaQueryData(size: size),
      child: PrismApp(
        theme: hoboTheme(brightness: Brightness.light, accentArgb: 0xFF007AFF),
        uiStyle: uiStyle,
        liquidGlass: null,
        localizationsDelegates: HoboUiLocalizations.delegates,
        supportedLocales: const [Locale('zh', 'CN')],
        locale: const Locale('zh', 'CN'),
        builder: (context, inner) => AdaptiveLayoutScope(
          layout: layout,
          child: ViewScope(
            size: size,
            isMobile: true,
            child: inner ?? const SizedBox.shrink(),
          ),
        ),
        home: home,
      ),
    ),
  );
}

void main() {
  group('ChromeController 首页按钮指示器状态机', () {
    test('数量格式化：0..99 原样显示，99 条以上显示 99+', () {
      expect(ChromeController.formatRefreshedCount(0), '0');
      expect(ChromeController.formatRefreshedCount(1), '1');
      expect(ChromeController.formatRefreshedCount(99), '99');
      expect(ChromeController.formatRefreshedCount(100), '99+');
      expect(ChromeController.formatRefreshedCount(320), '99+');
    });

    test('home -> refresh -> refreshing -> count -> 自动回到 home', () async {
      final chrome = ChromeController(
        countDisplayDuration: const Duration(milliseconds: 80),
      );
      addTearDown(chrome.dispose);

      expect(chrome.homeIndicator, HomeIndicatorMode.home);

      chrome.setHomeRefreshPrompt(true);
      expect(chrome.homeIndicator, HomeIndicatorMode.refresh);

      chrome.beginHomeRefresh();
      expect(chrome.homeIndicator, HomeIndicatorMode.refreshing);
      // 刷新进行中滚动回调不能把状态打回 home。
      chrome.setHomeRefreshPrompt(false);
      expect(chrome.homeIndicator, HomeIndicatorMode.refreshing);

      chrome.completeHomeRefresh(128);
      expect(chrome.homeIndicator, HomeIndicatorMode.count);
      expect(chrome.refreshedCount, 128);
      expect(chrome.refreshedCountLabel, '99+');
      // 展示计数期间不被轻微滚动覆盖。
      chrome.setHomeRefreshPrompt(true);
      expect(chrome.homeIndicator, HomeIndicatorMode.count);

      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect(chrome.homeIndicator, HomeIndicatorMode.home);
    });
  });

  group('首页信息流滚动与点击刷新端到端交互', () {
    testWidgets('普通模式：向下浏览后变刷新按钮，点击刷新显示新微博数量，超时后恢复首页按钮', (tester) async {
      const size = Size(412, 915);
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final initialItems = [for (var i = 0; i < 20; i++) _status('old_$i')];
      Completer<models.FeedPage>? refreshGate;
      var callIndex = 0;

      final env = (await tester.runAsync(
        () => _env(
          onFriends: (maxId, force) async {
            callIndex++;
            if (callIndex == 1) {
              return models.FeedPage(initialItems, 'cursor_2');
            }
            refreshGate = Completer<models.FeedPage>();
            return refreshGate!.future;
          },
        ),
      ))!;

      await tester.pumpWidget(
        _wrap(
          settings: env.settings,
          store: env.store,
          tags: env.tags,
          repo: env.repo,
          chrome: env.chrome,
          size: size,
          home: const _IndicatorShellHost(body: FeedPage(), isM3: false),
        ),
      );
      await tester.pumpAndSettle();

      // 初始为首页按钮「微博」。
      expect(env.chrome.homeIndicator, HomeIndicatorMode.home);
      expect(find.byKey(const ValueKey('home-nav-indicator')), findsNothing);
      expect(find.text('微博'), findsWidgets);

      // 向下浏览信息流（手指向下翻看旧微博 = 向上拖拽列表）。
      await tester.drag(find.byType(Scrollable).first, const Offset(0, -360));
      await tester.pumpAndSettle();

      expect(env.chrome.homeIndicator, HomeIndicatorMode.refresh);
      expect(find.byKey(const ValueKey('home-indicator-refresh')), findsOneWidget);
      expect(find.text('刷新'), findsOneWidget);

      // 向上轻滑露出底栏（未回顶）时保持刷新按钮，不会误恢复首页按钮。
      await tester.drag(find.byType(Scrollable).first, const Offset(0, 80));
      await tester.pumpAndSettle();
      expect(env.chrome.homeIndicator, HomeIndicatorMode.refresh);

      // 点击底栏「刷新」按钮 → 进入刷新中旋转态。
      await tester.tap(find.text('刷新'));
      await tester.pump(const Duration(milliseconds: 50));
      expect(env.chrome.homeIndicator, HomeIndicatorMode.refreshing);
      expect(
        find.byKey(const ValueKey('home-indicator-refreshing')),
        findsOneWidget,
      );

      // 等待平滑回顶完成并触发刷新接口。
      await tester.pump(const Duration(milliseconds: 450));
      expect(refreshGate, isNotNull);

      // 返回 3 条新微博。
      refreshGate!.complete(
        models.FeedPage([
          _status('new_3'),
          _status('new_2'),
          _status('new_1'),
          initialItems.first,
        ], 'cursor_new'),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 260));

      expect(env.chrome.homeIndicator, HomeIndicatorMode.count);
      expect(env.chrome.refreshedCount, 3);
      final countNode = find.byKey(const ValueKey('home-indicator-count-value'));
      expect(countNode, findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('home-indicator-count-3')),
          matching: find.byType(DecoratedBox),
        ),
        findsNothing,
      );
      expect(find.text('3'), findsOneWidget);
      expect(find.text('新增'), findsOneWidget);

      // 超过展示时间后自动恢复为首页按钮。
      await tester.pump(ChromeController.defaultCountDisplayDuration);
      await tester.pumpAndSettle();
      expect(env.chrome.homeIndicator, HomeIndicatorMode.home);
      expect(find.byKey(const ValueKey('home-nav-indicator')), findsNothing);
    });

    testWidgets('逆序浏览模式：向上划浏览后变刷新按钮，点击原地刷新并显示 99+ 数量指示器', (tester) async {
      const size = Size(412, 915);
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final initialItems = [for (var i = 0; i < 20; i++) _status('old_$i')];
      var callIndex = 0;

      final env = (await tester.runAsync(
        () => _env(
          reverseBrowse: true,
          onFriends: (maxId, force) async {
            callIndex++;
            if (callIndex == 1) {
              return models.FeedPage(initialItems, 'cursor_2');
            }
            // 返回 105 条新微博（超过 99 → 显示 99+）。
            return models.FeedPage([
              for (var i = 0; i < 105; i++) _status('fresh_$i'),
              initialItems.first,
            ], 'cursor_fresh');
          },
        ),
      ))!;

      await tester.pumpWidget(
        _wrap(
          settings: env.settings,
          store: env.store,
          tags: env.tags,
          repo: env.repo,
          chrome: env.chrome,
          size: size,
          home: const _IndicatorShellHost(body: FeedPage(), isM3: false),
        ),
      );
      await tester.pumpAndSettle();

      // 先滚到列表下方，在逆序模式下向下滚不会触发刷新按钮。
      await tester.drag(find.byType(Scrollable).first, const Offset(0, -420));
      await tester.pumpAndSettle();
      expect(env.chrome.homeIndicator, HomeIndicatorMode.home);

      // 逆序模式向上划（手指往下拖，视口向上移动浏览较新微博）→ 变为刷新按钮。
      await tester.drag(find.byType(Scrollable).first, const Offset(0, 220));
      await tester.pumpAndSettle();
      expect(env.chrome.homeIndicator, HomeIndicatorMode.refresh);
      expect(find.text('刷新'), findsOneWidget);

      // 点击刷新按钮：原地刷新并展示 99+（逆序前插 105 条的锚点定位会跨越数帧）。
      await tester.tap(find.text('刷新'));
      for (
        var i = 0;
        i < 40 && env.chrome.homeIndicator != HomeIndicatorMode.count;
        i++
      ) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      await tester.pump(const Duration(milliseconds: 260));

      expect(env.chrome.homeIndicator, HomeIndicatorMode.count);
      expect(env.chrome.refreshedCount, 105);
      expect(find.text('99+'), findsOneWidget);
      expect(find.text('新增'), findsOneWidget);

      // 到期自动恢复为首页按钮。
      await tester.pump(ChromeController.defaultCountDisplayDuration);
      await tester.pumpAndSettle();
      expect(env.chrome.homeIndicator, HomeIndicatorMode.home);
      expect(find.byKey(const ValueKey('home-nav-indicator')), findsNothing);
    });

    testWidgets('普通模式手动滚回最顶恢复首页按钮；刷新 0 条时显示 0 并定时恢复', (tester) async {
      const size = Size(412, 915);
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final initialItems = [for (var i = 0; i < 20; i++) _status('same_$i')];
      final env = (await tester.runAsync(
        () => _env(
          onFriends: (maxId, force) async =>
              models.FeedPage(initialItems, 'cursor_2'),
        ),
      ))!;

      await tester.pumpWidget(
        _wrap(
          settings: env.settings,
          store: env.store,
          tags: env.tags,
          repo: env.repo,
          chrome: env.chrome,
          size: size,
          home: const _IndicatorShellHost(body: FeedPage(), isM3: false),
        ),
      );
      await tester.pumpAndSettle();

      // 向下浏览切为刷新按钮，再手动滚回最顶恢复为首页按钮。
      await tester.drag(find.byType(Scrollable).first, const Offset(0, -320));
      await tester.pumpAndSettle();
      expect(env.chrome.homeIndicator, HomeIndicatorMode.refresh);

      await tester.drag(find.byType(Scrollable).first, const Offset(0, 500));
      await tester.pumpAndSettle();
      expect(env.chrome.homeIndicator, HomeIndicatorMode.home);

      // 已在顶部点击首页按钮触发刷新，0 条新微博时展示 0 / 最新并定时恢复。
      await tester.tap(find.text('微博').last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(env.chrome.homeIndicator, HomeIndicatorMode.count);
      expect(env.chrome.refreshedCount, 0);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('home-indicator-count-value')),
          matching: find.text('0'),
        ),
        findsOneWidget,
      );
      expect(find.text('最新'), findsOneWidget);

      await tester.pump(ChromeController.defaultCountDisplayDuration);
      await tester.pumpAndSettle();
      expect(env.chrome.homeIndicator, HomeIndicatorMode.home);
    });
  });

  group('Prism / M3 / 平板侧栏多形态渲染无溢出', () {
    for (final entry in <(String, UiStyle, AdaptiveLayout, Size, NavigationDockStyle)>[
      (
        'Prism 悬浮底栏',
        UiStyle.prism,
        AdaptiveLayout.phone,
        const Size(360, 640),
        NavigationDockStyle.floating,
      ),
      (
        'Prism 固定底栏',
        UiStyle.prism,
        AdaptiveLayout.phone,
        const Size(360, 640),
        NavigationDockStyle.fixed,
      ),
      (
        'M3 导航栏',
        UiStyle.material3,
        AdaptiveLayout.phone,
        const Size(360, 640),
        NavigationDockStyle.floating,
      ),
      (
        '平板侧栏',
        UiStyle.prism,
        AdaptiveLayout.tablet,
        const Size(1280, 800),
        NavigationDockStyle.floating,
      ),
    ]) {
      testWidgets('${entry.$1} 展示 99+ 指示器无溢出且可切回首页态', (tester) async {
        final size = entry.$4;
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final env = (await tester.runAsync(
          () =>
              _env(onFriends: (_, _) async => const models.FeedPage([], null)),
        ))!;
        await tester.pumpWidget(
          _wrap(
            settings: env.settings,
            store: env.store,
            tags: env.tags,
            repo: env.repo,
            chrome: env.chrome,
            size: size,
            uiStyle: entry.$2,
            layout: entry.$3,
            home: _IndicatorShellHost(
              body: const SizedBox.expand(),
              isM3: entry.$2 == UiStyle.material3,
              dockStyle: entry.$5,
            ),
          ),
        );
        await tester.pumpAndSettle();

        env.chrome.setHomeRefreshPrompt(true);
        await tester.pumpAndSettle();
        expect(find.text('刷新'), findsOneWidget);
        expect(tester.takeException(), isNull);

        env.chrome.completeHomeRefresh(150);
        await tester.pumpAndSettle();
        expect(find.text('99+'), findsOneWidget);
        expect(find.text('新增'), findsOneWidget);
        expect(tester.takeException(), isNull);

        await tester.pump(ChromeController.defaultCountDisplayDuration);
        await tester.pumpAndSettle();
        expect(find.text('微博'), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }
  });
}
