import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hobo/data/block_rules.dart';
import 'package:hobo/data/follow_tags.dart';
import 'package:hobo/data/models.dart';
import 'package:hobo/data/notice_center.dart';
import 'package:hobo/data/repo.dart';
import 'package:hobo/data/settings.dart';
import 'package:hobo/data/store.dart';
import 'package:hobo/data/super_topic.dart';
import 'package:hobo/ui/chrome.dart';
import 'package:hobo/ui/localizations.dart';
import 'package:hobo/ui/pages/hot_search_page.dart';
import 'package:hobo/ui/pages/library_pages.dart';
import 'package:hobo/ui/pages/notice_center_page.dart';
import 'package:hobo/ui/pages/relations_page.dart';
import 'package:hobo/ui/pages/search_page.dart';
import 'package:hobo/ui/pages/super_topic_hub_page.dart';
import 'package:hobo/ui/pages/super_topic_page.dart';
import 'package:hobo/ui/pages/user_search_page.dart';
import 'package:hobo/ui/pages/web_page.dart';
import 'package:hobo/ui/theme.dart';
import 'package:hobo/ui/widgets/common.dart';
import 'package:hobo/ui/widgets/notice_card.dart';
import 'package:hobo/ui/widgets/status_card.dart';
import 'package:hobo/ui/widgets/user_list.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

Status _status(String id, {String text = '测试微博正文'}) => Status(
  id: id,
  mid: id,
  textHtml: text,
  createdAt: '2026-12-01 12:00',
  source: 'Hobo',
  user: const User(id: 'u1', name: '测试作者', avatar: ''),
);

class _FakeRepo extends Repo {
  _FakeRepo({
    required super.store,
    required super.settings,
    required super.followTags,
  });

  @override
  bool hasSession() => true;

  @override
  Future<List<HotItem>> hot({
    HotBoard board = HotBoard.realtime,
    bool force = false,
  }) async => [
    for (var i = 1; i <= 10; i++)
      HotItem(
        rank: i,
        title: '热搜第 $i 条',
        label: i == 1 ? '爆' : '',
        scheme: '',
      ),
  ];

  @override
  Future<SuperTopicPage> superTopic(
    String containerId, {
    String? sinceId,
    bool force = false,
  }) async => SuperTopicPage(
    info: SuperTopicInfo(
      containerId: containerId,
      title: '测试超话',
      description: '超话简介内容',
      readCount: '1万',
      postCount: '100',
      fanCount: '50',
    ),
    items: [_status('st1', text: '超话第一条微博')],
    tabs: defaultSuperTopicTabs(containerId),
  );

  @override
  Future<SuperTopicPage> superTopicTab(
    String containerId,
    String tabContainerId, {
    String? cursor,
    bool force = false,
  }) async => SuperTopicPage(
    info: SuperTopicInfo(containerId: containerId, title: '测试超话'),
    items: [_status('st1', text: '超话第一条微博')],
    tabs: defaultSuperTopicTabs(containerId),
  );

  @override
  Future<SuperTopicListPage> followedSuperTopics({
    String? cursor,
    bool force = false,
  }) async => const SuperTopicListPage(
    items: [
      SuperTopicSummary(
        containerId: '10080800000000000000000000000001',
        title: '关注的超话一',
        desc1: '简介一',
      ),
    ],
    nextCursor: null,
  );

  @override
  Future<SuperTopicListPage> hotSuperTopics({
    String? cursor,
    bool force = false,
  }) async => const SuperTopicListPage(
    items: [
      SuperTopicSummary(
        containerId: '10080800000000000000000000000002',
        title: '广场超话一',
        desc1: '广场简介',
      ),
    ],
    nextCursor: null,
  );

  @override
  Future<List<TopicItem>> searchSuperTopics(String keyword) async => const [
    TopicItem(
      title: '匹配结果一',
      containerId: '10080800000000000000000000000003',
      desc1: '超话描述',
    ),
    TopicItem(
      title: '匹配结果二',
      containerId: '10080800000000000000000000000004',
      desc1: '超话描述二',
    ),
  ];

  @override
  Future<FeedPage> search(
    String query, {
    int page = 1,
    SearchSort sort = SearchSort.comprehensive,
    SearchFilter filter = SearchFilter.empty,
    bool force = false,
  }) async => FeedPage([_status('sr1', text: '搜索结果微博')], null, hasMore: false);

  @override
  Future<List<TopicItem>> searchTopics(
    String query, {
    int page = 1,
    bool force = false,
  }) async => const [
    TopicItem(title: '话题结果一', desc1: '100万阅读', desc2: '1000讨论'),
  ];

  @override
  Future<FeedPage> topicChannelFeed(
    String topic,
    TopicChannel channel, {
    String? cursor,
    bool force = false,
  }) async => FeedPage([_status('tp1', text: '话题第一条微博')], null, hasMore: false);

  @override
  Future<FeedPage> searchUserStatuses(
    String uid,
    String query, {
    int page = 1,
    bool force = false,
  }) async => FeedPage([_status('us1', text: '博主搜索结果')], null, hasMore: false);

  @override
  Future<List<User>> relations(
    String uid,
    RelationKind kind, {
    int page = 1,
    bool force = false,
  }) async => const [
    User(id: 'u1', name: '张三', avatar: '', description: '测试关注用户'),
  ];

  @override
  Future<List<User>> warmFollowedUsers({bool force = false}) async => const [];

  @override
  Future<List<String>> suggest(String keyword) async => const [];

  @override
  Future<NoticeBatch<Comment>> commentsToMe(
    int page, {
    bool force = false,
  }) async => NoticeBatch([
    Comment(
      id: 'c1',
      textHtml: '评论内容',
      createdAt: '2026-12-01 12:00',
      user: const User(id: 'u2', name: '评论者', avatar: ''),
      status: _status('s1'),
    ),
  ], hasMore: false);

  @override
  Future<NoticeBatch<LikeNotice>> likesToMe(
    int page, {
    String? cursor,
    bool force = false,
  }) async => const NoticeBatch([], hasMore: false);
}

void main() {
  const statusBarTop = 44.0;

  late Directory tmp;
  late Settings settings;
  late Store store;
  late FollowTags tags;
  late _FakeRepo repo;
  late NoticeCenter noticeCenter;
  late ChromeController chrome;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    tmp = Directory.systemTemp.createTempSync('hobo_topbar_clearance_');
    settings = Settings(prefs);
    store = await Store.open(tmp);
    tags = FollowTags(store);
    repo = _FakeRepo(store: store, settings: settings, followTags: tags);
    noticeCenter = NoticeCenter(repo: repo, store: store, settings: settings);
    chrome = ChromeController();
  });

  tearDown(() {
    chrome.dispose();
    noticeCenter.dispose();
    repo.dispose();
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  Future<void> pumpPage(
    WidgetTester tester,
    Widget home, {
    UiStyle uiStyle = UiStyle.prism,
  }) async {
    settings
      ..applyUiStyle(uiStyle)
      ..applyLiquidGlass(LiquidGlassLevel.standard)
      ..applyDockGlassStyle(DockGlassPreset.prism);
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    tester.view.padding = const FakeViewPadding(top: statusBarTop);
    tester.view.viewPadding = const FakeViewPadding(top: statusBarTop);
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: settings),
          Provider.value(value: store),
          ChangeNotifierProvider.value(value: tags),
          ChangeNotifierProvider<Repo>.value(value: repo),
          ChangeNotifierProvider.value(value: noticeCenter),
          ChangeNotifierProvider<ChromeController>.value(value: chrome),
          ChangeNotifierProvider(create: (_) => BlockList(store, settings)),
        ],
        child: PrismApp(
          theme: hoboTheme(
            brightness: Brightness.light,
            accentArgb: 0,
            uiStyle: uiStyle,
          ),
          liquidGlass: settings.liquidGlassQuality,
          localizationsDelegates: HoboUiLocalizations.delegates,
          supportedLocales: const [Locale('zh', 'CN')],
          locale: const Locale('zh', 'CN'),
          builder: (context, inner) => ViewScope(
            size: MediaQuery.sizeOf(context),
            isMobile: true,
            child: inner ?? const SizedBox.shrink(),
          ),
          home: home,
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pumpAndSettle();
  }

  void expectClearOfBlurBar(
    WidgetTester tester,
    Finder contentFinder, {
    double maxGap = 24,
  }) {
    final barBottom = tester.getRect(find.byType(HoboBlurBar)).bottom;
    final contentTop = tester.getRect(contentFinder).top;
    expect(
      contentTop,
      greaterThanOrEqualTo(barBottom),
      reason: 'contentTop=$contentTop should be >= barBottom=$barBottom',
    );
    expect(
      contentTop - barBottom,
      lessThanOrEqualTo(maxGap),
      reason: 'gap=${contentTop - barBottom} should stay compact',
    );
  }

  for (final style in [UiStyle.prism, UiStyle.material3]) {
    final tag = style == UiStyle.prism ? 'Prism' : 'M3';

    testWidgets('HotSearchPage 顶栏不遮挡榜单首行（$tag）', (tester) async {
      await pumpPage(tester, const HotSearchPage(), uiStyle: style);
      expectClearOfBlurBar(tester, find.byType(HotRankRow).first);
    });

    testWidgets('SuperTopicScreen 顶栏不遮挡超话资料头与标签（$tag）', (tester) async {
      await pumpPage(
        tester,
        const SuperTopicScreen(containerId: '100808abcdef'),
        uiStyle: style,
      );
      final headerCard = find
          .ancestor(of: find.text('#测试超话#'), matching: find.byType(HoboCard))
          .first;
      if (style == UiStyle.prism) {
        expectClearOfBlurBar(tester, headerCard);
      } else {
        final headerBottom = statusBarTop + m3MediumToolbarHeight;
        final chipTop = tester.getRect(find.byType(FilterChip).first).top;
        expect(chipTop, greaterThanOrEqualTo(headerBottom));
        final cardTop = tester.getRect(headerCard).top;
        final chipBottom = tester.getRect(find.byType(FilterChip).first).bottom;
        expect(cardTop, greaterThanOrEqualTo(chipBottom));
      }
    });

    testWidgets('SuperTopicHubPage 我的/广场/搜索三态顶栏不遮挡（$tag）', (tester) async {
      await pumpPage(tester, const SuperTopicHubPage(), uiStyle: style);
      expectClearOfBlurBar(tester, find.text('我关注的超话'));

      await tester.tap(find.text('超话广场'));
      await tester.pumpAndSettle();
      expectClearOfBlurBar(tester, find.text('广场超话一'));

      await tester.enterText(find.byType(SearchField), '匹配');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      expectClearOfBlurBar(tester, find.text('匹配结果一'));
    });

    testWidgets('SearchPage 搜索结果（综合/话题）与 TopicPage 顶栏不遮挡（$tag）', (
      tester,
    ) async {
      await pumpPage(
        tester,
        const SearchPage(initialQuery: 'Flutter'),
        uiStyle: style,
      );
      final filterLabel = find.text('筛选');
      expectClearOfBlurBar(tester, filterLabel);

      await tester.tap(find.text('话题'));
      await tester.pumpAndSettle();
      expectClearOfBlurBar(tester, find.text('#话题结果一#'));

      await pumpPage(tester, const TopicPage(query: 'Flutter'), uiStyle: style);
      expectClearOfBlurBar(tester, find.byType(StatusCard).first);
    });

    testWidgets('FavoritesPage / HistoryPage / DraftsPage 顶栏不遮挡（$tag）', (
      tester,
    ) async {
      store.addFavorite(_status('fav1', text: '收藏正文'));
      store.addHistory(
        const HistoryItem(
          id: 'h1',
          mid: 'h1',
          text: '历史正文',
          user: '作者',
          time: 1,
        ),
      );
      store.addDraft('草稿正文');

      await pumpPage(tester, const FavoritesPage(), uiStyle: style);
      expectClearOfBlurBar(tester, find.byType(StatusCard).first);

      await pumpPage(tester, const HistoryPage(), uiStyle: style);
      expectClearOfBlurBar(tester, find.byType(HoboCard).first);

      await pumpPage(tester, const DraftsPage(), uiStyle: style);
      expectClearOfBlurBar(tester, find.byType(HoboCard).first);
    });

    testWidgets('NoticeCenterPage 顶栏不遮挡首条通知（$tag）', (tester) async {
      await pumpPage(tester, const NoticeCenterPage(), uiStyle: style);
      expectClearOfBlurBar(tester, find.byType(NoticeCard).first);
    });

    testWidgets('RelationsPage 筛选态顶栏不遮挡首条用户（$tag）', (tester) async {
      await pumpPage(
        tester,
        const RelationsPage(
          uid: '100',
          name: '测试',
          kind: RelationKind.following,
        ),
        uiStyle: style,
      );
      await tester.enterText(find.byType(SearchField), '张');
      await tester.pumpAndSettle();
      expectClearOfBlurBar(tester, find.byType(UserTile).first);
    });

    testWidgets('UserSearchPage 顶栏下方留白与实际栏高一致（$tag）', (tester) async {
      await pumpPage(
        tester,
        const UserSearchPage(
          user: User(id: 'u1', name: '博主', avatar: ''),
        ),
        uiStyle: style,
      );
      await tester.enterText(find.byType(SearchField), '关键词');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      expectClearOfBlurBar(tester, find.byType(StatusCard).first);
    });

    testWidgets('WebPage 内容包裹在 AppBarClearance 内避开浮动顶栏（$tag）', (
      tester,
    ) async {
      await pumpPage(
        tester,
        const WebPage(url: 'https://example.com'),
        uiStyle: style,
      );
      final clearance = find.byType(AppBarClearance);
      expect(clearance, findsOneWidget);
      final innerColumn = find.descendant(
        of: clearance,
        matching: find.byType(Column),
      );
      final barBottom = tester.getRect(find.byType(HoboBlurBar)).bottom;
      expect(
        tester.getRect(innerColumn.first).top,
        greaterThanOrEqualTo(barBottom),
      );
    });
  }
}
