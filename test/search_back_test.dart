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
import 'package:hobo/ui/pages/hot_search_page.dart';
import 'package:hobo/ui/pages/search_page.dart';
import 'package:hobo/ui/theme.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeRepo extends Repo {
  _FakeRepo({
    required super.store,
    required super.settings,
    required super.followTags,
  });

  @override
  Future<List<HotItem>> hot({
    HotBoard board = HotBoard.realtime,
    bool force = false,
  }) async => const [
    HotItem(title: '测试热搜一号', rank: 1),
    HotItem(title: '测试热搜二号', rank: 2),
  ];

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
  }) async => const FeedPage([], null);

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
  }) async => const [];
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
}
