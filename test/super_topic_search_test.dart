import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hobo/data/block_rules.dart';
import 'package:hobo/data/follow_tags.dart';
import 'package:hobo/data/models.dart';
import 'package:hobo/data/repo.dart';
import 'package:hobo/data/settings.dart';
import 'package:hobo/data/store.dart';
import 'package:hobo/data/super_topic.dart';
import 'package:hobo/ui/chrome.dart';
import 'package:hobo/ui/localizations.dart';
import 'package:hobo/ui/pages/super_topic_page.dart';
import 'package:hobo/ui/pages/super_topic_search_page.dart';
import 'package:hobo/ui/theme.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _cid = '1008080123456789abcdef0123456789abcdef';
const _otherCid = '100808fedcba9876543210fedcba9876543210';

class _FakeSuperTopicSearchRepo extends Repo {
  _FakeSuperTopicSearchRepo({
    required super.store,
    required super.settings,
    required super.followTags,
    this.tabItems = const [
      Status(
        id: 'st1',
        mid: 'st1',
        textHtml: '超话第一条微博',
        createdAt: '2026-01-01',
        source: '微博',
        user: User(id: 'u1', name: '测试博主'),
      ),
    ],
    this.searchHandler,
  });

  final List<Status> tabItems;
  final FeedPage Function(String query, int page, SearchSort sort)?
  searchHandler;
  final calls = <({String query, int page, SearchSort sort})>[];
  final tabCalls = <({String baseId, String tabId, String? cursor})>[];
  bool following = false;
  final followCalls = <({String containerId, bool follow})>[];

  @override
  Future<bool> setSuperTopicFollow(
    String containerId, {
    required bool follow,
  }) async {
    followCalls.add((containerId: containerId, follow: follow));
    following = follow;
    return follow;
  }

  @override
  bool hasSession() => true;

  @override
  Future<SuperTopicPage> superTopic(
    String containerId, {
    String? sinceId,
  }) async => SuperTopicPage(
    info: SuperTopicInfo(
      containerId: containerId,
      title: '数码',
      following: following,
    ),
    items: const [
      Status(
        id: 'st1',
        mid: 'st1',
        textHtml: '超话第一条微博',
        createdAt: '2026-01-01',
        source: '微博',
        user: User(id: 'u1', name: '测试博主'),
      ),
    ],
    tabs: defaultSuperTopicTabs(containerId),
  );

  @override
  Future<SuperTopicPage> superTopicTab(
    String baseContainerId,
    String tabContainerId, {
    String? cursor,
  }) async {
    tabCalls.add((
      baseId: baseContainerId,
      tabId: tabContainerId,
      cursor: cursor,
    ));
    return SuperTopicPage(
      info: SuperTopicInfo(containerId: baseContainerId, title: '数码'),
      items: tabItems,
      tabs: defaultSuperTopicTabs(baseContainerId),
    );
  }

  @override
  Future<FeedPage> search(
    String query, {
    int page = 1,
    SearchSort sort = SearchSort.comprehensive,
    SearchFilter filter = SearchFilter.empty,
    bool force = true,
  }) async {
    calls.add((query: query, page: page, sort: sort));
    final handler = searchHandler;
    if (handler != null) return handler(query, page, sort);
    return FeedPage(
      [
        const Status(
          id: 's1',
          mid: 's1',
          textHtml: '超话内搜索结果',
          createdAt: '2026-01-01',
          source: '微博',
          user: User(id: 'u1', name: '测试博主'),
        ),
      ],
      null,
      hasMore: false,
    );
  }
}

Future<
  ({
    Settings settings,
    Store store,
    FollowTags tags,
    _FakeSuperTopicSearchRepo repo,
    Directory dir,
  })
>
_env({
  List<Status> tabItems = const [
    Status(
      id: 'st1',
      mid: 'st1',
      textHtml: '超话第一条微博',
      createdAt: '2026-01-01',
      source: '微博',
      user: User(id: 'u1', name: '测试博主'),
    ),
  ],
  FeedPage Function(String query, int page, SearchSort sort)? searchHandler,
}) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final settings = Settings(prefs);
  final dir = Directory.systemTemp.createTempSync(
    'hobo_supertopic_search_test_',
  );
  final store = await Store.open(dir);
  final tags = FollowTags(store);
  final repo = _FakeSuperTopicSearchRepo(
    store: store,
    settings: settings,
    followTags: tags,
    tabItems: tabItems,
    searchHandler: searchHandler,
  );
  addTearDown(() {
    repo.dispose();
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });
  return (settings: settings, store: store, tags: tags, repo: repo, dir: dir);
}

Widget _wrap({
  required Settings settings,
  required Store store,
  required FollowTags tags,
  required Repo repo,
  required Widget home,
}) {
  return MultiProvider(
    providers: [
      ChangeNotifierProvider.value(value: settings),
      Provider.value(value: store),
      ChangeNotifierProvider.value(value: tags),
      ChangeNotifierProvider<Repo>.value(value: repo),
      ChangeNotifierProvider(create: (_) => BlockList(store, settings)),
      ChangeNotifierProvider(create: (_) => ChromeController()),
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
      home: home,
    ),
  );
}

void main() {
  test('超话内搜索关键词使用「超话名超话 关键词」且不包裹 #...#', () {
    expect(superTopicPostSearchQuery('数码', '相机'), '数码超话 相机');
    expect(superTopicPostSearchQuery('#摄影超话#', '  夜景  '), '摄影超话 夜景');
    expect(superTopicPostSearchQuery('【超话】原神', '抽卡'), '原神超话 抽卡');
    expect(superTopicPostSearchQuery('数码', '   '), '');
    expect(superTopicPostSearchQuery('', '相机'), '相机');
  });

  test('按目标超话归类结果：保留本超话与中性帖、剔除其他超话串台帖', () {
    const exactByTag = Status(
      id: '1',
      mid: '1',
      textHtml: '本超话测试',
      createdAt: '2026-01-01',
      source: '微博',
      superTopics: [SuperTopicBadge(containerId: _cid, title: '数码')],
    );
    const exactByLink = Status(
      id: '2',
      mid: '2',
      textHtml: '<a href="https://m.weibo.cn/p/index?containerid=$_cid">数码</a> 相机',
      createdAt: '2026-01-01',
      source: '微博',
    );
    const otherTopic = Status(
      id: '3',
      mid: '3',
      textHtml: '<a href="https://m.weibo.cn/p/index?containerid=$_otherCid">其他超话</a> 相机',
      createdAt: '2026-01-01',
      source: '微博',
    );
    const neutral = Status(
      id: '4',
      mid: '4',
      textHtml: '普通相关微博',
      createdAt: '2026-01-01',
      source: '微博',
    );

    final res = partitionSuperTopicPosts(
      const [otherTopic, neutral, exactByTag, exactByLink],
      _cid,
    );
    expect(res.exact.map((e) => e.id), ['1', '2']);
    expect(res.neutral.map((e) => e.id), ['4']);
  });

  test('远程搜索无目标超话命中时自动扫描本超话帖子流兜底，并剔除跨超话噪声', () async {
    final env = await _env(
      tabItems: const [
        Status(
          id: 'feed-hit',
          mid: 'feed-hit',
          textHtml: '本超话里新发的相机评测',
          createdAt: 'Thu Jan 01 12:00:00 +0800 2026',
          source: '微博',
          user: User(id: 'u2', name: '摄影师'),
        ),
        Status(
          id: 'feed-miss',
          mid: 'feed-miss',
          textHtml: '本超话里无关的帖子',
          createdAt: 'Thu Jan 01 11:00:00 +0800 2026',
          source: '微博',
          user: User(id: 'u3', name: '路人'),
        ),
      ],
      searchHandler: (query, page, sort) => const FeedPage(
        [
          Status(
            id: 'other-1',
            mid: 'other-1',
            textHtml:
                '<a href="https://m.weibo.cn/p/index?containerid=$_otherCid">无关超话</a> 相机',
            createdAt: '2026-01-01',
            source: '微博',
          ),
        ],
        null,
        hasMore: false,
      ),
    );

    final page = await env.repo.searchSuperTopicPosts(
      _cid,
      '数码',
      '相机',
      sort: SearchSort.latest,
    );
    expect(env.repo.calls.single.query, '数码超话 相机');
    expect(env.repo.tabCalls, isNotEmpty);
    expect(env.repo.tabCalls.first.tabId, '${_cid}_-_sort_time');
    expect(page.items.map((e) => e.id), ['feed-hit']);
  });

  test('远程搜索与超话流均无命中时自动回退去掉「超话」后缀的宽泛检索', () async {
    final env = await _env(
      tabItems: const [],
      searchHandler: (query, page, sort) {
        if (query == '数码超话 相机') {
          return const FeedPage([], null, hasMore: false);
        }
        return const FeedPage(
          [
            Status(
              id: 'broad-exact',
              mid: 'broad-exact',
              textHtml:
                  '<a href="https://m.weibo.cn/p/index?containerid=$_cid">数码</a> 相机评测',
              createdAt: '2026-01-01',
              source: '微博',
            ),
            Status(
              id: 'broad-other',
              mid: 'broad-other',
              textHtml:
                  '<a href="https://m.weibo.cn/p/index?containerid=$_otherCid">别家</a> 相机',
              createdAt: '2026-01-01',
              source: '微博',
            ),
          ],
          null,
          hasMore: false,
        );
      },
    );

    final page = await env.repo.searchSuperTopicPosts(_cid, '数码', '相机');
    expect(env.repo.calls.map((c) => c.query), ['数码超话 相机', '数码 相机']);
    expect(page.items.map((e) => e.id), ['broad-exact']);
  });

  testWidgets('从超话进入后可按关键词搜索、切换排序并展示帖子', (tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final env = (await tester.runAsync(_env))!;
    await tester.pumpWidget(
      _wrap(
        settings: env.settings,
        store: env.store,
        tags: env.tags,
        repo: env.repo,
        home: const SuperTopicSearchPage(containerId: _cid, title: '数码'),
      ),
    );
    await tester.pumpAndSettle();

    final field = find.byKey(const ValueKey('super-topic-search-field'));
    expect(field, findsOneWidget);
    expect(find.textContaining('在 #数码# 内搜索帖子'), findsOneWidget);

    await tester.enterText(find.byType(TextField), '相机');
    tester.widget<SearchField>(field).onSubmitted?.call();
    await tester.pumpAndSettle();

    expect(env.repo.calls, hasLength(1));
    expect(env.repo.calls.single.query, '数码超话 相机');
    expect(env.repo.calls.single.page, 1);
    expect(env.repo.calls.single.sort, SearchSort.comprehensive);
    expect(find.textContaining('超话内搜索结果', findRichText: true), findsOneWidget);

    await tester.tap(find.text('最新'));
    await tester.pumpAndSettle();
    expect(env.repo.calls, hasLength(2));
    expect(env.repo.calls.last.sort, SearchSort.latest);
    expect(env.repo.calls.last.query, '数码超话 相机');
  });

  testWidgets('超话页顶栏提供超话内搜索入口并打开搜索页', (tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final env = (await tester.runAsync(_env))!;
    await tester.pumpWidget(
      _wrap(
        settings: env.settings,
        store: env.store,
        tags: env.tags,
        repo: env.repo,
        home: const SuperTopicScreen(containerId: _cid),
      ),
    );
    await tester.pumpAndSettle();

    final entry = find.byTooltip('超话内搜索');
    expect(entry, findsOneWidget);
    await tester.tap(entry);
    await tester.pumpAndSettle();
    expect(find.byType(SuperTopicSearchPage), findsOneWidget);
    expect(find.textContaining('在 #数码# 内搜索帖子'), findsOneWidget);
  });

  testWidgets('超话详情页可取消关注已关注的超话', (tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final env = (await tester.runAsync(_env))!;
    env.repo.following = true;
    await tester.pumpWidget(
      _wrap(
        settings: env.settings,
        store: env.store,
        tags: env.tags,
        repo: env.repo,
        home: const SuperTopicScreen(containerId: _cid),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('已关注'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('super-topic-follow')));
    await tester.pumpAndSettle();
    expect(find.text('取消关注超话'), findsOneWidget);
    await tester.tap(find.text('取消关注'));
    await tester.pumpAndSettle();

    expect(env.repo.followCalls, hasLength(1));
    expect(env.repo.followCalls.single.containerId, _cid);
    expect(env.repo.followCalls.single.follow, isFalse);
    expect(find.text('关注'), findsOneWidget);
  });
}
