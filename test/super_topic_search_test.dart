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

class _FakeSuperTopicSearchRepo extends Repo {
  _FakeSuperTopicSearchRepo({
    required super.store,
    required super.settings,
    required super.followTags,
  });

  final calls = <({String query, int page, SearchSort sort})>[];

  @override
  bool hasSession() => true;

  @override
  Future<SuperTopicPage> superTopic(
    String containerId, {
    String? sinceId,
  }) async => SuperTopicPage(
    info: SuperTopicInfo(containerId: containerId, title: '数码'),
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
  }) async => SuperTopicPage(
    info: SuperTopicInfo(containerId: baseContainerId, title: '数码'),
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
    tabs: defaultSuperTopicTabs(baseContainerId),
  );

  @override
  Future<FeedPage> search(
    String query, {
    int page = 1,
    SearchSort sort = SearchSort.comprehensive,
    SearchFilter filter = SearchFilter.empty,
    bool force = true,
  }) async {
    calls.add((query: query, page: page, sort: sort));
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
_env() async {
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
  test('超话内搜索关键词使用 #超话名超话# 限定范围', () {
    expect(superTopicPostSearchQuery('数码', '相机'), '#数码超话# 相机');
    expect(superTopicPostSearchQuery('#摄影超话#', '  夜景  '), '#摄影超话# 夜景');
    expect(superTopicPostSearchQuery('数码', '   '), '');
    expect(superTopicPostSearchQuery('', '相机'), '相机');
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
    expect(env.repo.calls.single.query, '#数码超话# 相机');
    expect(env.repo.calls.single.page, 1);
    expect(env.repo.calls.single.sort, SearchSort.comprehensive);
    expect(find.textContaining('超话内搜索结果', findRichText: true), findsOneWidget);

    await tester.tap(find.text('最新'));
    await tester.pumpAndSettle();
    expect(env.repo.calls, hasLength(2));
    expect(env.repo.calls.last.sort, SearchSort.latest);
    expect(env.repo.calls.last.query, '#数码超话# 相机');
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
}
