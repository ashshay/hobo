import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hobo/data/block_rules.dart';
import 'package:hobo/data/follow_tags.dart';
import 'package:hobo/data/models.dart';
import 'package:hobo/data/repo.dart';
import 'package:hobo/data/settings.dart';
import 'package:hobo/data/store.dart';
import 'package:hobo/ui/chrome.dart';
import 'package:hobo/ui/localizations.dart';
import 'package:hobo/ui/pages/search_page.dart';
import 'package:hobo/ui/theme.dart';
import 'package:hobo/ui/widgets/glyphs.dart';
import 'package:hobo/ui/widgets/home_nav_indicator.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

Status _status(String id, {String? text}) => Status(
  id: id,
  mid: id,
  textHtml: text ?? '推荐内容 $id',
  createdAt: '2027-01-02 10:00:00',
  source: '微博',
  user: User(id: 'u_$id', name: '博主$id'),
);

class _FakeDiscoverRepo extends Repo {
  _FakeDiscoverRepo({
    required super.store,
    required super.settings,
    required super.followTags,
  });

  /// 首次加载（generation 0）返回 old_*；刷新后（generation 1）返回 new_*。
  int generation = 0;
  int discoverCalls = 0;
  Completer<void>? refreshGate;

  @override
  Future<List<HotItem>> hot({
    HotBoard board = HotBoard.realtime,
    bool force = false,
  }) async => [
    for (var i = 0; i < 20; i++)
      HotItem(title: '热搜条目${i + 1}', rank: i + 1),
  ];

  @override
  Future<FeedPage> discoverFeed(
    DiscoverChannel channel, {
    String? sinceId,
    bool force = false,
  }) async {
    discoverCalls++;
    if (generation == 0) {
      return FeedPage([
        for (var i = 0; i < 20; i++)
          _status('old_$i', text: '旧推荐 $i'),
      ], 'page:2');
    }
    final gate = refreshGate;
    if (gate != null) await gate.future;
    final page = sinceId == null ? 1 : int.parse(sinceId.split(':').last);
    return FeedPage([
      for (var i = 0; i < 20; i++)
        _status('new_${page}_$i', text: '新推荐 $page-$i'),
    ], page < 6 ? 'page:${page + 1}' : null);
  }

  @override
  Future<List<String>> suggest(String keyword) async => const [];

  @override
  Future<List<User>> warmFollowedUsers({bool force = false}) async => const [];
}

/// 精简外壳：与 HoboShell 共用同一份 ChromeController + AdaptiveShellScaffold
/// + HomeNavIndicatorIcon 装配，验证发现页的底栏刷新指示器。
class _DiscoverShellHost extends StatefulWidget {
  const _DiscoverShellHost({required this.body, required this.isM3});

  final Widget body;
  final bool isM3;

  @override
  State<_DiscoverShellHost> createState() => _DiscoverShellHostState();
}

class _DiscoverShellHostState extends State<_DiscoverShellHost> {
  @override
  Widget build(BuildContext context) {
    final (mode: mode, count: count) = context
        .select<ChromeController, ({HomeIndicatorMode mode, int count})>(
          (c) => (mode: c.discoverIndicator, count: c.discoverRefreshedCount),
        );
    final label = switch (mode) {
      HomeIndicatorMode.home => '发现',
      HomeIndicatorMode.refresh || HomeIndicatorMode.refreshing => '刷新',
      HomeIndicatorMode.count => count > 0 ? '新增' : '最新',
    };
    return AdaptiveShellScaffold(
      body: widget.body,
      destinations: [
        const NavigationDockDestination(glyph: HoboGlyphs.home, label: '微博'),
        NavigationDockDestination(
          glyph: mode == HomeIndicatorMode.home
              ? HoboGlyphs.explore
              : HoboGlyphs.refresh,
          label: label,
          icon: mode == HomeIndicatorMode.home
              ? null
              : HomeNavIndicatorIcon(
                  key: const ValueKey('discover-nav-indicator'),
                  mode: mode,
                  count: count,
                  isM3: widget.isM3,
                  homeGlyph: HoboGlyphs.explore,
                  homeSemantics: '发现',
                  noun: '推荐',
                ),
        ),
        const NavigationDockDestination(
          glyph: HoboGlyphs.messages,
          label: '消息',
        ),
        const NavigationDockDestination(glyph: HoboGlyphs.person, label: '我'),
      ],
      selectedIndex: 1,
      onSelected: (_) {},
      onReselected: (i) {
        if (i != 1) return;
        final chrome = context.read<ChromeController>();
        chrome
          ..setHidden(false)
          ..requestDiscoverTop();
      },
      onDoubleTap: (i) {
        if (i != 1) return;
        final chrome = context.read<ChromeController>();
        chrome
          ..setHidden(false)
          ..requestDiscoverRefresh();
      },
    );
  }
}

void main() {
  group('ChromeController 发现页指示器状态机', () {
    test('discover home -> refresh -> refreshing -> count -> 自动回到 home，且不影响首页指示器', () async {
      final chrome = ChromeController(
        countDisplayDuration: const Duration(milliseconds: 80),
      );
      addTearDown(chrome.dispose);

      expect(chrome.discoverIndicator, HomeIndicatorMode.home);
      expect(chrome.homeIndicator, HomeIndicatorMode.home);

      chrome.setDiscoverRefreshPrompt(true);
      expect(chrome.discoverIndicator, HomeIndicatorMode.refresh);
      expect(chrome.homeIndicator, HomeIndicatorMode.home);

      chrome.beginDiscoverRefresh();
      expect(chrome.discoverIndicator, HomeIndicatorMode.refreshing);
      chrome.setDiscoverRefreshPrompt(false);
      expect(chrome.discoverIndicator, HomeIndicatorMode.refreshing);

      chrome.completeDiscoverRefresh(128);
      expect(chrome.discoverIndicator, HomeIndicatorMode.count);
      expect(chrome.discoverRefreshedCount, 128);
      chrome.setDiscoverRefreshPrompt(true);
      expect(chrome.discoverIndicator, HomeIndicatorMode.count);

      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect(chrome.discoverIndicator, HomeIndicatorMode.home);
    });

    test('发现页命令计数与首页命令互不干扰', () {
      final chrome = ChromeController();
      addTearDown(chrome.dispose);
      chrome.requestDiscoverTop();
      chrome.requestDiscoverRefresh();
      expect(chrome.discoverTopRequests, 1);
      expect(chrome.discoverRefreshRequests, 1);
      expect(chrome.homeTopRequests, 0);
      expect(chrome.homeRequests, 0);
    });
  });

  group('发现页底栏指示器端到端', () {
    late Directory tmp;
    late Settings settings;
    late Store store;
    late FollowTags tags;
    late _FakeDiscoverRepo repo;
    late ChromeController chrome;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      tmp = Directory.systemTemp.createTempSync('hobo_discover_indicator_');
      settings = Settings(prefs);
      store = await Store.open(tmp);
      tags = FollowTags(store);
      repo = _FakeDiscoverRepo(
        store: store,
        settings: settings,
        followTags: tags,
      );
      chrome = ChromeController();
    });

    tearDown(() {
      repo.dispose();
      chrome.dispose();
      if (tmp.existsSync()) tmp.deleteSync(recursive: true);
    });

    Future<void> pumpPage(WidgetTester tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: settings),
            Provider.value(value: store),
            ChangeNotifierProvider.value(value: tags),
            ChangeNotifierProvider<Repo>.value(value: repo),
            ChangeNotifierProvider(create: (_) => BlockList(store, settings)),
            ChangeNotifierProvider<ChromeController>.value(value: chrome),
          ],
          child: PrismApp(
            theme: hoboTheme(brightness: Brightness.light, accentArgb: 0),
            localizationsDelegates: HoboUiLocalizations.delegates,
            supportedLocales: const [Locale('zh', 'CN')],
            locale: const Locale('zh', 'CN'),
            builder: (context, inner) => ViewScope(
              size: MediaQuery.sizeOf(context),
              isMobile: true,
              child: inner ?? const SizedBox.shrink(),
            ),
            home: const _DiscoverShellHost(body: SearchPage(showBack: false), isM3: false),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('推荐博文刷新改为整页替换：一次刷新只请求一页，不会沿游标补到末尾', (tester) async {
      await pumpPage(tester);
      await tester.tap(find.text('推荐博文'));
      await tester.pumpAndSettle();
      expect(repo.discoverCalls, 1);
      expect(find.text('旧推荐 0'), findsOneWidget);

      repo.generation = 1;
      await tester.tap(find.byTooltip('刷新推荐'));
      await tester.pumpAndSettle();

      // 旧实现（keepPreviousOnRefresh）在这里会补拉 page:2..6，共 6 次请求。
      expect(repo.discoverCalls, 2);
      expect(find.text('新推荐 1-0'), findsOneWidget);
      expect(find.text('旧推荐 0'), findsNothing);
      expect(chrome.discoverIndicator, HomeIndicatorMode.count);
      expect(chrome.discoverRefreshedCount, 20);
      await tester.pump(ChromeController.defaultCountDisplayDuration);
      await tester.pumpAndSettle();
      expect(chrome.discoverIndicator, HomeIndicatorMode.home);
    });

    testWidgets('滚动推荐博文后「发现」变刷新按钮，点击进入旋转态并显示新增数量', (tester) async {
      await pumpPage(tester);
      await tester.tap(find.text('推荐博文'));
      await tester.pumpAndSettle();
      expect(chrome.discoverIndicator, HomeIndicatorMode.home);

      await tester.drag(find.byType(Scrollable).last, const Offset(0, -360));
      await tester.pumpAndSettle();
      expect(chrome.discoverIndicator, HomeIndicatorMode.refresh);
      expect(find.byKey(const ValueKey('home-indicator-refresh')), findsOneWidget);
      expect(find.text('刷新'), findsOneWidget);

      final gate = Completer<void>();
      repo.refreshGate = gate;
      repo.generation = 1;
      await tester.tap(find.text('刷新'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(chrome.discoverIndicator, HomeIndicatorMode.refreshing);
      expect(
        find.byKey(const ValueKey('home-indicator-refreshing')),
        findsOneWidget,
      );

      repo.refreshGate = null;
      gate.complete();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 260));
      expect(chrome.discoverIndicator, HomeIndicatorMode.count);
      expect(chrome.discoverRefreshedCount, 20);
      expect(find.byKey(const ValueKey('home-indicator-count-value')), findsOneWidget);
      expect(find.text('新增'), findsOneWidget);

      await tester.pump(ChromeController.defaultCountDisplayDuration);
      await tester.pumpAndSettle();
      expect(chrome.discoverIndicator, HomeIndicatorMode.home);
      expect(find.byKey(const ValueKey('discover-nav-indicator')), findsNothing);
    });

    testWidgets('热搜页同样支持：滚动后变刷新按钮，点击刷新后显示最新', (tester) async {
      await pumpPage(tester);
      expect(chrome.discoverIndicator, HomeIndicatorMode.home);

      await tester.drag(find.byType(Scrollable).last, const Offset(0, -360));
      await tester.pumpAndSettle();
      expect(chrome.discoverIndicator, HomeIndicatorMode.refresh);

      await tester.tap(find.text('刷新'));
      await tester.pumpAndSettle();
      expect(chrome.discoverIndicator, HomeIndicatorMode.count);
      expect(chrome.discoverRefreshedCount, 0);
      expect(find.text('最新'), findsOneWidget);

      await tester.pump(ChromeController.defaultCountDisplayDuration);
      await tester.pumpAndSettle();
      expect(chrome.discoverIndicator, HomeIndicatorMode.home);
    });

    testWidgets('回到顶部恢复「发现」按钮；打开搜索框时也不显示刷新按钮', (tester) async {
      await pumpPage(tester);
      await tester.tap(find.text('推荐博文'));
      await tester.pumpAndSettle();

      await tester.drag(find.byType(Scrollable).last, const Offset(0, -360));
      await tester.pumpAndSettle();
      expect(chrome.discoverIndicator, HomeIndicatorMode.refresh);

      // 手动滚回顶部：恢复「发现」。
      await tester.drag(find.byType(Scrollable).last, const Offset(0, 360));
      await tester.pumpAndSettle();
      expect(chrome.discoverIndicator, HomeIndicatorMode.home);

      await tester.drag(find.byType(Scrollable).last, const Offset(0, -360));
      await tester.pumpAndSettle();
      expect(chrome.discoverIndicator, HomeIndicatorMode.refresh);

      // 向上轻滑露出顶栏（还没回到顶部），刷新按钮保持不变。
      await tester.drag(find.byType(Scrollable).last, const Offset(0, 120));
      await tester.pumpAndSettle();
      expect(chrome.discoverIndicator, HomeIndicatorMode.refresh);

      // 展开搜索框：指示器回到默认态。
      await tester.tap(find.byKey(const ValueKey('discover-search-button')));
      await tester.pumpAndSettle();
      expect(chrome.discoverIndicator, HomeIndicatorMode.home);
    });
  });
}
