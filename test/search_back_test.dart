/// 发现页点热搜要能退回来。
///
/// 发现页是底栏的一级页面，自己没有路由可退。以前点热搜是**原地**把发现页切成
/// 搜索结果，于是系统返回键没有路由可弹，直接把 App 退掉；现在点热搜另起一页，
/// 返回先回发现页。
library;

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hobo/data/follow_tags.dart';
import 'package:hobo/data/models.dart';
import 'package:hobo/data/repo.dart';
import 'package:hobo/data/settings.dart';
import 'package:hobo/data/store.dart';
import 'package:hobo/ui/chrome.dart';
import 'package:hobo/ui/localizations.dart';
import 'package:hobo/ui/pages/detail_page.dart';
import 'package:hobo/ui/pages/hot_search_page.dart';
import 'package:hobo/ui/pages/search_page.dart';
import 'package:hobo/ui/theme.dart';
import 'package:hobo/ui/widgets/capsule.dart';
import 'package:hobo/ui/widgets/common.dart';
import 'package:hobo/ui/widgets/status_card.dart';
import 'package:hobo/ui/widgets/user_list.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeRepo extends Repo {
  _FakeRepo({
    required super.store,
    required super.settings,
    required super.followTags,
  });

  List<Status> searchItems = const [];
  List<User> userItems = const [];
  List<TopicItem> topicItems = const [];
  List<HotItem> hotItems = const [
    HotItem(title: '测试热搜一号', rank: 1),
    HotItem(title: '测试热搜二号', rank: 2),
  ];
  int hotCalls = 0;

  @override
  Future<List<HotItem>> hot({
    HotBoard board = HotBoard.realtime,
    bool force = false,
  }) async {
    hotCalls++;
    return hotItems;
  }

  @override
  Future<List<String>> suggest(String keyword) async => const [];

  @override
  Future<List<User>> warmFollowedUsers({bool force = false}) async => const [];

  @override
  Future<FeedPage> search(
    String query, {
    int page = 1,
    bool force = true,
    SearchSort sort = SearchSort.comprehensive,
    SearchFilter filter = SearchFilter.empty,
  }) async => FeedPage(page == 1 ? searchItems : const [], null, hasMore: false);

  @override
  Future<List<User>> searchUsers(
    String query, {
    int page = 1,
    bool force = false,
  }) async => page == 1 ? userItems : const [];

  @override
  Future<FeedPage> discoverFeed(
    DiscoverChannel channel, {
    String? sinceId,
    bool force = false,
  }) async => const FeedPage([], null);

  @override
  Future<List<TopicItem>> searchTopics(
    String query, {
    int page = 1,
    bool force = false,
  }) async => topicItems;

  @override
  Future<FeedPage> topicChannelFeed(
    String query,
    TopicChannel channel, {
    String? cursor,
    bool force = false,
  }) async => FeedPage(cursor == null ? searchItems : const [], null, hasMore: false);
}

void main() {
  late Directory dir;
  late Store store;
  late Settings settings;
  late FollowTags tags;
  late _FakeRepo repo;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('hobo_search_back_');
    store = await Store.open(dir);
    SharedPreferences.setMockInitialValues({});
    settings = Settings(await SharedPreferences.getInstance());
    tags = FollowTags(store);
    repo = _FakeRepo(store: store, settings: settings, followTags: tags);
  });

  tearDown(() {
    repo.dispose();
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  Widget host(Widget child) => Builder(
    builder: (context) => MediaQuery.fromView(
      view: View.of(context),
      child: Builder(
        builder: (context) => MultiProvider(
          providers: [
            Provider<Store>.value(value: store),
            ChangeNotifierProvider<Settings>.value(value: settings),
            ChangeNotifierProvider<FollowTags>.value(value: tags),
            ChangeNotifierProvider<Repo>.value(value: repo),
            ChangeNotifierProvider<ChromeController>(
              create: (_) => ChromeController(),
            ),
          ],
          child: MediaQuery(
            data: MediaQueryData(
              size: const Size(412, 915),
              padding: const EdgeInsets.only(top: 44, bottom: 24),
              viewPadding: const EdgeInsets.only(top: 44, bottom: 24),
              viewInsets: MediaQuery.viewInsetsOf(context),
            ),
            child: PrismApp(
              theme: hoboTheme(brightness: Brightness.light, accentArgb: 0),
              localizationsDelegates: HoboUiLocalizations.delegates,
              supportedLocales: const [Locale('zh', 'CN')],
              locale: const Locale('zh', 'CN'),
              builder: (context, inner) => ViewScope(
                size: const Size(412, 915),
                isMobile: true,
                child: inner ?? const SizedBox.shrink(),
              ),
              home: child,
            ),
          ),
        ),
      ),
    ),
  );

  testWidgets('点热搜另起一页，系统返回回得掉发现页', (tester) async {
    await tester.pumpWidget(host(const SearchPage(showBack: false)));
    await tester.pumpAndSettle();

    await tester.tap(find.textContaining('测试热搜一号'));
    await tester.pumpAndSettle();

    // 发现页还在栈里（被搜索页盖住，默认 finder 会跳过 offstage），搜索页压在它上面。
    expect(find.byType(SearchPage, skipOffstage: false), findsNWidgets(2));

    final handled = await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    expect(handled, isTrue, reason: '系统返回应该被搜索页吃掉，而不是交给系统退出 App');
    expect(
      find.byType(SearchPage, skipOffstage: false),
      findsOneWidget,
      reason: '返回后应真正弹回原发现页，而不是在顶上再叠一层新的热搜页',
    );
    expect(find.byType(SearchPage), findsOneWidget);
    // 发现页热搜直接复用榜单行：名次单独成格，标题不再拼 "1. " 前缀。
    // 同一标题还会出现在返回后新增的搜索历史胶囊里，这里只看榜单行。
    expect(
      find.descendant(
        of: find.byType(HotRankRow),
        matching: find.text('测试热搜一号'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('发现页搜索框开着时点热搜，上一页键盘收起不会把结果页自动退回', (
    tester,
  ) async {
    await tester.pumpWidget(host(const SearchPage(showBack: false)));
    await tester.pumpAndSettle();
    addTearDown(tester.view.reset);

    await tester.tap(find.byKey(const ValueKey('discover-search-button')));
    await tester.pumpAndSettle();
    final discoverField = tester.widget<EditableText>(
      find.byType(EditableText),
    );
    expect(discoverField.focusNode.hasFocus, isTrue);

    // 发现页搜索框唤起键盘；随后键盘还开着就点热搜，推入结果页。
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await tester.pump();
    await tester.pump();
    await tester.tap(
      find.descendant(
        of: find.byType(HotRankRow),
        matching: find.text('测试热搜一号'),
      ),
    );
    await tester.pump();
    await tester.pumpAndSettle();
    expect(find.byType(SearchPage), findsOneWidget);
    expect(find.byType(SearchPage, skipOffstage: false), findsNWidgets(2));

    // 真机上键盘是逐帧落下的：新结果页会先看到仍为正的 inset，再看到 0。
    tester.view.viewInsets = const FakeViewPadding(bottom: 180);
    await tester.pump();
    tester.view.viewInsets = const FakeViewPadding();
    await tester.pumpAndSettle();

    expect(
      find.byType(SearchPage),
      findsOneWidget,
      reason: '结果页不能被上一页收起的键盘误判后自动退回热搜列表',
    );
    expect(find.byKey(const ValueKey('discover-tab-capsule')), findsNothing);
    expect(find.text('没有找到「测试热搜一号」'), findsOneWidget);
  });

  testWidgets('键盘提交搜索后主动收键盘，不会把搜索结果一并清空', (tester) async {
    await tester.pumpWidget(host(const SearchPage()));
    await tester.pumpAndSettle();
    addTearDown(tester.view.reset);

    await tester.tap(find.byKey(const ValueKey('discover-search-button')));
    await tester.pumpAndSettle();
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await tester.pump();
    await tester.pump();

    await tester.enterText(find.byType(EditableText), '测试关键词');
    await tester.pump();
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pump();
    tester.view.viewInsets = const FakeViewPadding();
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('discover-tab-capsule')), findsNothing);
    expect(find.text('没有找到「测试关键词」'), findsOneWidget);
  });

  testWidgets('系统返回只收起键盘时，仍按原逻辑收起搜索框', (tester) async {
    await tester.pumpWidget(host(const SearchPage()));
    await tester.pumpAndSettle();
    addTearDown(tester.view.reset);

    await tester.tap(find.byKey(const ValueKey('discover-search-button')));
    await tester.pumpAndSettle();
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await tester.pump();
    await tester.pump();
    tester.view.viewInsets = const FakeViewPadding();
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('discover-search-field')), findsNothing);
    expect(find.byKey(const ValueKey('discover-tab-capsule')), findsOneWidget);
  });

  testWidgets('搜索输入框有字符占位时，关闭输入法不会清空搜索框或收起搜索栏', (tester) async {
    await tester.pumpWidget(host(const SearchPage(showBack: false)));
    await tester.pumpAndSettle();
    addTearDown(tester.view.reset);

    await tester.tap(find.byKey(const ValueKey('discover-search-button')));
    await tester.pumpAndSettle();
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await tester.pump();
    await tester.pump();

    await tester.enterText(find.byType(EditableText), '央视新闻');
    await tester.pump();

    // 用户仅关闭输入法（不提交、不清空），搜索框必须保留原字符且不折叠。
    tester.view.viewInsets = const FakeViewPadding();
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('discover-search-field')), findsOneWidget);
    expect(find.byKey(const ValueKey('discover-tab-capsule')), findsNothing);
    final editable = tester.widget<EditableText>(find.byType(EditableText));
    expect(editable.controller.text, '央视新闻');
    expect(find.text('搜索「央视新闻」'), findsOneWidget);
  });

  testWidgets('从热搜/搜索历史进入结果页后删去第一个字，SearchField 不重建、不失焦、不关输入法', (
    tester,
  ) async {
    await tester.pumpWidget(
      host(const SearchPage(initialQuery: '测试热搜一号')),
    );
    await tester.pumpAndSettle();

    // 结果页展示「综合/用户/话题」顶栏 bottom 胶囊。
    expect(find.text('综合'), findsOneWidget);

    // 聚焦搜索框，记录当前 EditableTextState 实例（若被卸载重建实例会变且会关 IME）。
    final editableFinder = find.byType(EditableText);
    await tester.tap(editableFinder);
    await tester.pumpAndSettle();
    final stateBefore = tester.state<EditableTextState>(editableFinder);
    expect(stateBefore.widget.focusNode.hasFocus, isTrue);

    // 删除第一个字（或任意编辑导致 _query 清空、HoboAppBar.bottom 变为 null）。
    await tester.enterText(editableFinder, '试热搜一号');
    await tester.pumpAndSettle();

    expect(find.text('综合'), findsNothing);
    final stateAfter = tester.state<EditableTextState>(editableFinder);
    expect(
      identical(stateAfter, stateBefore),
      isTrue,
      reason: 'HoboAppBar.bottom 显隐切换不能卸载重建 SearchField，否则系统会关闭输入法',
    );
    expect(stateAfter.widget.focusNode.hasFocus, isTrue);
    expect(stateAfter.widget.controller.text, '试热搜一号');
  });

  testWidgets('顶栏搜索直达：打开即展开并聚焦搜索框，不显示热搜 / 推荐博文胶囊', (
    tester,
  ) async {
    await tester.pumpWidget(host(const SearchPage(expandSearch: true)));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('discover-search-field')), findsOneWidget);
    expect(find.byKey(const ValueKey('discover-tab-capsule')), findsNothing);
    final field = tester.widget<EditableText>(find.byType(EditableText));
    expect(field.focusNode.hasFocus, isTrue);
  });

  testWidgets('提交热搜后系统返回先回到搜索浏览页，不直接退出搜索页（#54）', (
    tester,
  ) async {
    await tester.pumpWidget(
      host(const SearchPage(initialQuery: '测试热搜一号')),
    );
    await tester.pumpAndSettle();

    final handled = await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(handled, isTrue);
    expect(find.byType(SearchPage), findsOneWidget, reason: '搜索页不能被直接弹掉');
    expect(find.byKey(const ValueKey('discover-tab-capsule')), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(HotRankRow),
        matching: find.text('测试热搜一号'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('热搜结果页的综合/用户/话题三个 tab 都不遮挡顶部筛选条与首条内容', (
    tester,
  ) async {
    repo
      ..searchItems = const [
        Status(
          id: 's1',
          mid: 's1',
          textHtml: '测试热搜微博正文',
          createdAt: '2026-12-31 12:00:00',
          source: 'iPhone',
          user: User(id: 'u1', name: '测试博主'),
        ),
      ]
      ..userItems = const [
        User(id: 'u2', name: '相关用户甲', description: '简介文字'),
      ]
      ..topicItems = const [
        TopicItem(title: '测试话题甲', desc1: '10万讨论', desc2: '1亿阅读'),
      ];

    await tester.pumpWidget(
      host(const SearchPage(initialQuery: '测试热搜一号')),
    );
    await tester.pumpAndSettle();

    final barBottom = tester.getRect(find.byType(HoboAppBar)).bottom;
    final filterTop = tester.getRect(find.text('筛选')).top;
    final cardTop = tester.getRect(find.byType(StatusCard).first).top;
    expect(
      filterTop,
      greaterThanOrEqualTo(barBottom),
      reason: '综合 tab 下的排序/筛选条不能被「综合/用户/话题」顶栏遮挡',
    );
    expect(cardTop, greaterThan(filterTop));

    await tester.tap(find.text('用户'));
    await tester.pumpAndSettle();
    final userTop = tester.getRect(find.byType(UserTile).first).top;
    expect(
      userTop,
      greaterThanOrEqualTo(barBottom),
      reason: '用户 tab 首条卡片不能被顶栏遮挡',
    );

    await tester.tap(find.text('话题'));
    await tester.pumpAndSettle();
    final topicTop = tester.getRect(find.text('#测试话题甲#')).top;
    expect(
      topicTop,
      greaterThanOrEqualTo(barBottom),
      reason: '话题 tab 首条卡片不能被顶栏遮挡',
    );
  });

  testWidgets('话题详情页顶栏胶囊不遮挡首条微博', (tester) async {
    repo.searchItems = const [
      Status(
        id: 'ts1',
        mid: 'ts1',
        textHtml: '话题内首条微博',
        createdAt: '2026-12-31 12:00:00',
        source: 'iPhone',
        user: User(id: 'u1', name: '话题博主'),
      ),
    ];

    await tester.pumpWidget(host(const TopicPage(query: '测试热搜一号')));
    await tester.pumpAndSettle();

    final barBottom = tester.getRect(find.byType(HoboAppBar)).bottom;
    final cardTop = tester.getRect(find.byType(StatusCard).first).top;
    expect(
      cardTop,
      greaterThanOrEqualTo(barBottom),
      reason: 'TopicPage 首条微博不能被顶栏频道胶囊遮挡',
    );
  });

  testWidgets('发现页下滑看热搜后点词条再返回，保持原滚动位置不回顶', (tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    for (var i = 1; i <= 10; i++) {
      settings.pushSearchHistory('较长的搜索历史记录词条$i');
    }
    repo.hotItems = [
      for (var i = 1; i <= 40; i++) HotItem(title: '热门词条第$i号', rank: i),
    ];

    await tester.pumpWidget(host(const SearchPage(showBack: false)));
    await tester.pumpAndSettle();

    Finder hotScrollable() => find
        .descendant(
          of: find.byKey(const ValueKey('discover-hot-list')),
          matching: find.byType(Scrollable),
        )
        .first;

    double hotListOffset() =>
        tester.state<ScrollableState>(hotScrollable()).position.pixels;

    final item20 = find.descendant(
      of: find.byType(HotRankRow),
      matching: find.text('热门词条第20号'),
    );
    final item19 = find.descendant(
      of: find.byType(HotRankRow),
      matching: find.text('热门词条第19号'),
    );

    // 手动往下滑，将第 20 条热搜滚到视口中部可见位置。
    for (var step = 0; step < 8; step++) {
      final center = tester.getCenter(item20);
      if (center.dy > 200 && center.dy < 700) break;
      await tester.drag(
        find.byKey(const ValueKey('discover-hot-list')),
        const Offset(0, -250),
      );
      await tester.pumpAndSettle();
    }
    final offsetBeforeTap = hotListOffset();
    expect(offsetBeforeTap, greaterThan(300));
    final hotCallsBeforeTap = repo.hotCalls;

    // 点热搜词条进入搜索结果页。
    await tester.tap(item20);
    await tester.pumpAndSettle();
    expect(find.byType(SearchPage, skipOffstage: false), findsNWidgets(2));

    // 系统返回：应直接弹回原发现页，不重新拉热搜，且保持原来的滚动位置。
    final handled = await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(handled, isTrue);
    expect(find.byType(SearchPage, skipOffstage: false), findsOneWidget);
    expect(repo.hotCalls, hotCallsBeforeTap);
    expect(
      hotListOffset(),
      closeTo(offsetBeforeTap, 1.0),
      reason: '从热搜结果页返回发现页后不应回到页面顶部',
    );
    expect(item20, findsOneWidget);

    // 再点一条热搜并用顶栏返回键返回，同样保留原位置。
    await tester.tap(item19);
    await tester.pumpAndSettle();
    expect(find.byType(SearchPage, skipOffstage: false), findsNWidgets(2));

    await tester.tap(find.byType(HoboBackButton));
    await tester.pumpAndSettle();
    expect(find.byType(SearchPage, skipOffstage: false), findsOneWidget);
    expect(
      hotListOffset(),
      closeTo(offsetBeforeTap, 1.0),
      reason: '点顶栏返回键回到发现页后同样不应回到页面顶部',
    );
  });

  testWidgets('独立搜索页下滑看热搜后点词条再返回，恢复滚动位置且不误触发下拉刷新', (tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    for (var i = 1; i <= 10; i++) {
      settings.pushSearchHistory('较长的搜索历史记录词条$i');
    }
    repo.hotItems = [
      for (var i = 1; i <= 40; i++) HotItem(title: '热门词条第$i号', rank: i),
    ];

    await tester.pumpWidget(host(const SearchPage(showBack: true)));
    await tester.pumpAndSettle();

    Finder hotScrollable() => find
        .descendant(
          of: find.byKey(const ValueKey('discover-hot-list')),
          matching: find.byType(Scrollable),
        )
        .first;

    double hotListOffset() =>
        tester.state<ScrollableState>(hotScrollable()).position.pixels;

    final item20 = find.descendant(
      of: find.byType(HotRankRow),
      matching: find.text('热门词条第20号'),
    );

    for (var step = 0; step < 8; step++) {
      final center = tester.getCenter(item20);
      if (center.dy > 200 && center.dy < 700) break;
      await tester.drag(
        find.byKey(const ValueKey('discover-hot-list')),
        const Offset(0, -250),
      );
      await tester.pumpAndSettle();
    }
    final offsetBeforeTap = hotListOffset();
    expect(offsetBeforeTap, greaterThan(300));
    final hotCallsBeforeTap = repo.hotCalls;

    // 独立搜索页就地切到搜索结果，热搜列表会短暂卸载。
    await tester.tap(item20);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('discover-hot-list')), findsNothing);

    // 系统返回回到热搜列表：必须恢复之前的滚动偏移，不回到顶部。
    final handled = await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(handled, isTrue);
    expect(find.byKey(const ValueKey('discover-hot-list')), findsOneWidget);
    expect(
      hotListOffset(),
      closeTo(offsetBeforeTap, 1.0),
      reason: '独立搜索页从结果页退回热搜列表后应恢复原先的滚动位置',
    );
    expect(item20, findsOneWidget);

    // 在非顶部位置向下拖拽（往回翻看上面的热搜）时，不能误触发 HoboRefresh 刷新。
    await tester.drag(
      find.byKey(const ValueKey('discover-hot-list')),
      const Offset(0, 180),
    );
    await tester.pumpAndSettle();
    expect(repo.hotCalls, hotCallsBeforeTap, reason: '非顶部向下拖拽不应误触发下拉刷新');
  });

  for (final isM3 in [false, true]) {
    testWidgets(
      '热搜结果页点击「综合/用户/话题」标签两侧空白，不退回热搜也不穿透点中下方微博（${isM3 ? 'M3' : 'Prism 液态玻璃'}）',
      (tester) async {
        tester.view.physicalSize = const Size(412, 915);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        repo.searchItems = [
          for (var i = 1; i <= 15; i++)
            Status(
              id: 'sr-$i',
              mid: 'sr-$i',
              textHtml: '热搜结果微博第$i条，内容占两行方便滚动到顶栏下方',
              createdAt: '2026-12-31 12:00:00',
              source: 'iPhone',
              user: User(id: 'u$i', name: '热搜博主$i'),
            ),
        ];

        Widget app = MultiProvider(
          providers: [
            Provider<Store>.value(value: store),
            ChangeNotifierProvider<Settings>.value(value: settings),
            ChangeNotifierProvider<FollowTags>.value(value: tags),
            ChangeNotifierProvider<Repo>.value(value: repo),
            ChangeNotifierProvider<ChromeController>(
              create: (_) => ChromeController(),
            ),
          ],
          child: MediaQuery(
            data: const MediaQueryData(
              size: Size(412, 915),
              padding: EdgeInsets.only(top: 44, bottom: 24),
              viewPadding: EdgeInsets.only(top: 44, bottom: 24),
            ),
            child: UiStyleScope(
              style: isM3 ? UiStyle.material3 : UiStyle.prism,
              child: PrismApp(
                theme: hoboTheme(brightness: Brightness.light, accentArgb: 0),
                localizationsDelegates: HoboUiLocalizations.delegates,
                supportedLocales: const [Locale('zh', 'CN')],
                locale: const Locale('zh', 'CN'),
                builder: (context, inner) => ViewScope(
                  size: const Size(412, 915),
                  isMobile: true,
                  child: inner ?? const SizedBox.shrink(),
                ),
                home: const SearchPage(initialQuery: '测试热搜一号'),
              ),
            ),
          ),
        );
        if (!isM3) {
          app = LiquidGlassHost(enabled: true, child: app);
        }

        await tester.pumpWidget(app);
        await tester.pumpAndSettle();

        final capsuleFinder = find.descendant(
          of: find.byType(HoboAppBar),
          matching: find.byWidgetPredicate((w) => w is HoboCapsule),
        );
        final capsuleRect = tester.getRect(capsuleFinder);
        final leftBlank = Offset(24, capsuleRect.center.dy);
        final rightBlank = Offset(412 - 24, capsuleRect.center.dy);
        expect(leftBlank.dx, lessThan(capsuleRect.left));
        expect(rightBlank.dx, greaterThan(capsuleRect.right));

        // 1. 停在页面顶端不滚动：点标签两侧空白以及正文边缘空白，均不能退回热搜列表。
        await tester.tapAt(leftBlank);
        await tester.pumpAndSettle();
        await tester.tapAt(rightBlank);
        await tester.pumpAndSettle();
        await tester.tapAt(const Offset(4, 500));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('discover-hot-list')),
          findsNothing,
          reason: '搜索结果页点标签或正文空白处不能退回热搜列表',
        );
        expect(find.byType(DetailPage), findsNothing);
        expect(capsuleFinder, findsOneWidget);

        // 2. 下滑让微博卡片滚到「综合/用户/话题」顶栏下方：再点两侧空白，不能穿透打开被遮挡的微博。
        await tester.drag(find.byType(StatusCard).first, const Offset(0, -180));
        await tester.pumpAndSettle();

        final hasObscuredCard = tester
            .elementList(find.byType(StatusCard))
            .any((el) {
              final box = el.renderObject as RenderBox?;
              if (box == null || !box.attached) return false;
              final topLeft = box.localToGlobal(Offset.zero);
              final rect = topLeft & box.size;
              return rect.contains(leftBlank) || rect.contains(rightBlank);
            });
        expect(hasObscuredCard, isTrue, reason: '测试前提：应有微博卡片位于标签栏空白区域正下方');

        await tester.tapAt(leftBlank);
        await tester.pumpAndSettle();
        await tester.tapAt(rightBlank);
        await tester.pumpAndSettle();
        expect(
          find.byType(DetailPage),
          findsNothing,
          reason: '点击顶栏标签两侧空白绝不能穿透触发被遮挡的微博点击',
        );
        expect(
          find.byKey(const ValueKey('discover-hot-list')),
          findsNothing,
          reason: '点击顶栏标签两侧空白也不应退回热搜列表',
        );

        // 3. 点击胶囊标签本身仍正常切换 tab。
        await tester.tap(find.text('用户'));
        await tester.pumpAndSettle();
        expect(find.text('没有找到相关用户'), findsOneWidget);
      },
    );
  }
}
