import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hobo/data/follow_tags.dart';
import 'package:hobo/data/models.dart' as models show FeedPage;
import 'package:hobo/data/models.dart' show Account, FollowGroup, Status;
import 'package:hobo/data/repo.dart';
import 'package:hobo/data/settings.dart';
import 'package:hobo/data/store.dart';
import 'package:hobo/ui/chrome.dart';
import 'package:hobo/ui/localizations.dart';
import 'package:hobo/ui/pages/feed_page.dart';
import 'package:hobo/ui/theme.dart';
import 'package:hobo/ui/widgets/pager.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeGroupRepo extends Repo {
  _FakeGroupRepo({
    required super.store,
    required super.settings,
    required super.followTags,
    required this.groupsCompleter,
  });

  final Completer<List<FollowGroup>> groupsCompleter;
  int friendsCalls = 0;
  final List<String> groupFeedCalls = [];
  final List<models.FeedPage> friendsPages = [];

  @override
  Future<List<FollowGroup>> followGroups({bool force = false}) async {
    final groups = await groupsCompleter.future;
    store.saveFollowGroups(session?.uid ?? '', groups);
    return groups;
  }

  @override
  Future<models.FeedPage> friends({
    String? maxId,
    bool force = false,
    int count = 25,
  }) async {
    friendsCalls++;
    if (friendsPages.isNotEmpty) return friendsPages.removeAt(0);
    return const models.FeedPage([], null);
  }

  @override
  Future<models.FeedPage> groupFeed(
    String gid, {
    String? maxId,
    int? count,
  }) async {
    groupFeedCalls.add(gid);
    return models.FeedPage([
      Status(
        id: 'g-$gid-1',
        mid: 'g-$gid-1',
        textHtml: '分组 $gid 内容',
        createdAt: '2026-12-31 12:00:00',
        source: '',
      ),
    ], null);
  }
}

Widget _host(
  Settings settings,
  Store store,
  FollowTags tags,
  Repo repo,
  Widget home,
) {
  return MultiProvider(
    providers: [
      ChangeNotifierProvider.value(value: settings),
      Provider.value(value: store),
      ChangeNotifierProvider.value(value: tags),
      ChangeNotifierProvider<Repo>.value(value: repo),
      ChangeNotifierProvider.value(value: ChromeController()),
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
  late Directory tmp;
  late Settings settings;
  late Store store;
  late FollowTags tags;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    settings = Settings(prefs);
    tmp = Directory.systemTemp.createTempSync('hobo_group_startup_test_');
    store = await Store.open(tmp);
    tags = FollowTags(store);
  });

  tearDown(() {
    if (tmp.existsSync()) {
      try {
        tmp.deleteSync(recursive: true);
      } on FileSystemException {
        // 异步落盘尚未结束时忽略临时目录清理竞争。
      }
    }
  });

  test('Store 按账号持久化关注分组并区分未缓存与已缓存空表', () async {
    expect(store.hasFollowGroups('42'), isFalse);

    store.saveFollowGroups('42', const [
      FollowGroup('g1', '日常'),
      FollowGroup('g2', '数码'),
    ]);
    store.saveFollowGroups('99', const [FollowGroup('g9', '摄影')]);
    store.saveFollowGroups('100', const []);
    await store.flushWrites();

    final reopened = await Store.open(tmp);
    expect(reopened.hasFollowGroups('42'), isTrue);
    expect(reopened.followGroups('42').map((g) => '${g.gid}:${g.title}'), [
      'g1:日常',
      'g2:数码',
    ]);
    expect(reopened.hasFollowGroups('99'), isTrue);
    expect(reopened.followGroups('99').map((g) => '${g.gid}:${g.title}'), [
      'g9:摄影',
    ]);
    expect(reopened.hasFollowGroups('100'), isTrue);
    expect(reopened.followGroups('100'), isEmpty);
    expect(reopened.hasFollowGroups('unknown'), isFalse);
    expect(reopened.followGroups('unknown'), isEmpty);

    reopened.clearFollowGroups();
    await reopened.flushWrites();
    expect(reopened.hasFollowGroups('42'), isFalse);
    expect(reopened.hasFollowGroups('100'), isFalse);
    expect(reopened.followGroups('42'), isEmpty);
  });

  test('Repo.followGroups 真实落盘，切号或登出在途竞态不串写，enterLocalMode 清理缓存', () async {
    Map<String, dynamic> groupsPayload(List<FollowGroup> groups) => {
      'ok': 1,
      'groups': [
        {
          'title': '我的分组',
          'group': [
            for (final g in groups) {'gid': g.gid, 'title': g.title},
          ],
        },
      ],
    };

    var pending = Completer<Map<String, dynamic>>();
    store.saveVisitorCookie('SUB=visitor_mock; SUBP=visitor_mock_p');
    store.saveSession('SUB=sub42', uid: '42');
    final repo = Repo(
      store: store,
      settings: settings,
      followTags: tags,
      followGroupsFetcher: (_, _) => pending.future,
    );
    addTearDown(repo.dispose);

    // 1. 正常拉取并落盘。
    final first = repo.followGroups();
    pending.complete(
      groupsPayload(const [
        FollowGroup('g1', '日常'),
        FollowGroup('g2', '数码'),
      ]),
    );
    final loaded = await first;
    expect(loaded.map((g) => g.gid), ['g1', 'g2']);
    expect(repo.hasCachedFollowGroups(), isTrue);
    await store.flushWrites();
    expect(store.followGroups('42').map((g) => g.gid), ['g1', 'g2']);

    // 2. 请求在途切号：账号 42 的迟到响应不能写进账号 99。
    pending = Completer<Map<String, dynamic>>();
    final staleSwitch = repo.followGroups(force: true);
    await repo.switchAccount(
      const Account(uid: '99', name: 'B', avatar: '', cookie: 'SUB=sub99'),
    );
    pending.complete(groupsPayload(const [FollowGroup('g-stale', '旧号分组')]));
    expect(await staleSwitch, isEmpty);
    await store.flushWrites();
    expect(store.hasFollowGroups('99'), isFalse);
    expect(store.followGroups('99'), isEmpty);
    expect(repo.cachedFollowGroups(), isEmpty);

    // 3. 请求在途登出：迟到响应不能复活 follow_groups.json。
    pending = Completer<Map<String, dynamic>>();
    final staleLogout = repo.followGroups(force: true);
    await repo.logout();
    pending.complete(groupsPayload(const [FollowGroup('g-ghost', '幽灵分组')]));
    expect(await staleLogout, isEmpty);
    await store.flushWrites();
    expect(store.hasFollowGroups('99'), isFalse);
    expect(store.hasFollowGroups(''), isFalse);
    expect(File('${tmp.path}/follow_groups.json').existsSync(), isFalse);

    // 4. 进入纯本地模式同样清掉本地关注分组缓存。
    await repo.switchAccount(
      const Account(uid: '42', name: 'A', avatar: '', cookie: 'SUB=sub42'),
    );
    store.saveFollowGroups('42', const [FollowGroup('g1', '日常')]);
    await store.flushWrites();
    expect(store.hasFollowGroups('42'), isTrue);
    await repo.enterLocalMode();
    await store.flushWrites();
    expect(store.hasFollowGroups('42'), isFalse);
    expect(File('${tmp.path}/follow_groups.json').existsSync(), isFalse);
  });

  testWidgets('冷启动有分组缓存时首帧直达上次分组，不经过关注页', (tester) async {
    store.saveSession('SUB=test-sub', uid: '42');
    store.saveFollowGroups('42', const [
      FollowGroup('g1', '日常'),
      FollowGroup('g2', '数码'),
    ]);
    settings
      ..applyFeedTab(
        const FeedTabSelection(FeedTabItem.group, FollowGroup('g2', '数码')),
      )
      ..applyFeedTabKey('group_g2')
      ..applyFeedTabLayout(FeedTabLayout.folded);

    final completer = Completer<List<FollowGroup>>();
    final repo = _FakeGroupRepo(
      store: store,
      settings: settings,
      followTags: tags,
      groupsCompleter: completer,
    );
    addTearDown(repo.dispose);

    await tester.pumpWidget(_host(settings, store, tags, repo, const FeedPage()));
    await tester.pump();

    String currentLabel() => tester
        .widget<Text>(
          find.descendant(
            of: find.byKey(const ValueKey('feed-tab-current')),
            matching: find.byType(Text),
          ),
        )
        .data!;

    // 网络分组还没返回时，首帧就必须是「数码」，且绝不拉「关注」流。
    expect(currentLabel(), '数码');
    expect(repo.friendsCalls, 0);
    expect(repo.groupFeedCalls, ['g2']);

    completer.complete(const [
      FollowGroup('g1', '日常'),
      FollowGroup('g2', '数码'),
    ]);
    await tester.pumpAndSettle();

    expect(currentLabel(), '数码');
    expect(repo.friendsCalls, 0);
  });

  testWidgets('冷启动恢复关注流快照后自动增量刷新，只把快照头之后的新微博插到上方', (
    tester,
  ) async {
    store.saveSession('SUB=test-sub', uid: '42');
    settings
      ..applyFeedTab(const FeedTabSelection(FeedTabItem.follow))
      ..applyFeedTabKey(FeedTabItem.follow.key);
    const oldStatus = Status(
      id: 'old',
      mid: 'old',
      textHtml: '上次看到的微博',
      createdAt: '2026-12-30 12:00:00',
      source: '',
    );
    const newStatus = Status(
      id: 'new',
      mid: 'new',
      textHtml: '冷启动后补拉的新微博',
      createdAt: '2026-12-31 12:00:00',
      source: '',
    );
    store.saveFeedSnapshot(
      '42',
      FeedTabItem.follow.key,
      const FeedSnapshot(
        items: [oldStatus],
        anchorId: 'old',
        index: 0,
        offset: 0,
        cursor: 'c1',
        headId: 'old',
      ),
    );

    final groups = Completer<List<FollowGroup>>()..complete(const []);
    final repo = _FakeGroupRepo(
      store: store,
      settings: settings,
      followTags: tags,
      groupsCompleter: groups,
    )..friendsPages.add(
        const models.FeedPage([newStatus, oldStatus], null),
      );
    addTearDown(repo.dispose);

    await tester.pumpWidget(_host(settings, store, tags, repo, const FeedPage()));
    await tester.pump();
    expect(find.text('上次看到的微博'), findsOneWidget);

    await tester.pumpAndSettle();
    expect(repo.friendsCalls, 1);
    expect(find.text('冷启动后补拉的新微博'), findsOneWidget);
    expect(find.text('上次看到的微博'), findsOneWidget);
  });

  testWidgets('冷启动尚无分组列表缓存时也用上次分组占位，网络返回后无跳转动画', (
    tester,
  ) async {
    store.saveSession('SUB=test-sub', uid: '42');
    settings
      ..applyFeedTab(
        const FeedTabSelection(FeedTabItem.group, FollowGroup('g2', '数码')),
      )
      ..applyFeedTabKey('group_g2')
      ..applyFeedTabLayout(FeedTabLayout.folded);

    final completer = Completer<List<FollowGroup>>();
    final repo = _FakeGroupRepo(
      store: store,
      settings: settings,
      followTags: tags,
      groupsCompleter: completer,
    );
    addTearDown(repo.dispose);

    await tester.pumpWidget(_host(settings, store, tags, repo, const FeedPage()));
    await tester.pump();

    String currentLabel() => tester
        .widget<Text>(
          find.descendant(
            of: find.byKey(const ValueKey('feed-tab-current')),
            matching: find.byType(Text),
          ),
        )
        .data!;

    expect(currentLabel(), '数码');
    expect(repo.friendsCalls, 0);

    completer.complete(const [
      FollowGroup('g1', '日常'),
      FollowGroup('g2', '数码'),
      FollowGroup('g3', '游戏'),
    ]);
    await tester.pump();
    await tester.pump();

    final pager = tester.widget<HoboPager>(find.byType(HoboPager));
    expect(pager.controller.isAnimating, isFalse);
    expect(currentLabel(), '数码');
    expect(repo.friendsCalls, 0);
  });

  testWidgets('冷启动已有分组缓存且不含上次分组（含空表）时不再占位，直接落到关注页', (
    tester,
  ) async {
    for (final cached in <List<FollowGroup>>[
      const [FollowGroup('g1', '日常'), FollowGroup('g3', '游戏')],
      const [],
    ]) {
      store.saveSession('SUB=test-sub', uid: '42');
      store.saveFollowGroups('42', cached);
      settings
        ..applyFeedTab(
          const FeedTabSelection(FeedTabItem.group, FollowGroup('g2', '数码')),
        )
        ..applyFeedTabKey('group_g2')
        ..applyFeedTabLayout(FeedTabLayout.folded);

      final completer = Completer<List<FollowGroup>>();
      final repo = _FakeGroupRepo(
        store: store,
        settings: settings,
        followTags: tags,
        groupsCompleter: completer,
      );
      addTearDown(repo.dispose);

      await tester.pumpWidget(
        _host(settings, store, tags, repo, const FeedPage()),
      );
      await tester.pump();

      String currentLabel() => tester
          .widget<Text>(
            find.descendant(
              of: find.byKey(const ValueKey('feed-tab-current')),
              matching: find.byType(Text),
            ),
          )
          .data!;

      expect(currentLabel(), '关注');
      expect(repo.groupFeedCalls, isEmpty);
      expect(repo.friendsCalls, 1);

      completer.complete(cached);
      await tester.pumpAndSettle();
      expect(currentLabel(), '关注');
      expect(settings.feedTab.isGroup, isFalse);
      expect(settings.feedTabKey, 'follow');
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('冷启动占位分组被服务端删除后回退默认栏目并清理设置', (tester) async {
    store.saveSession('SUB=test-sub', uid: '42');
    settings
      ..applyFeedTab(
        const FeedTabSelection(FeedTabItem.group, FollowGroup('g2', '数码')),
      )
      ..applyFeedTabKey('group_g2')
      ..applyFeedTabLayout(FeedTabLayout.folded);

    final completer = Completer<List<FollowGroup>>();
    final repo = _FakeGroupRepo(
      store: store,
      settings: settings,
      followTags: tags,
      groupsCompleter: completer,
    );
    addTearDown(repo.dispose);

    await tester.pumpWidget(_host(settings, store, tags, repo, const FeedPage()));
    await tester.pump();

    String currentLabel() => tester
        .widget<Text>(
          find.descendant(
            of: find.byKey(const ValueKey('feed-tab-current')),
            matching: find.byType(Text),
          ),
        )
        .data!;

    expect(currentLabel(), '数码');

    completer.complete(const [
      FollowGroup('g1', '日常'),
      FollowGroup('g3', '游戏'),
    ]);
    await tester.pumpAndSettle();

    expect(currentLabel(), '关注');
    expect(settings.feedTab.isGroup, isFalse);
    expect(settings.feedTabKey, 'follow');
    expect(store.followGroups('42').map((g) => g.gid), ['g1', 'g3']);
  });

  testWidgets('冷启动松手翻页动画进行中，后台分组返回不打断翻页动画', (tester) async {
    store.saveSession('SUB=test-sub', uid: '42');
    settings
      ..applyFeedTab(
        const FeedTabSelection(FeedTabItem.group, FollowGroup('g2', '数码')),
      )
      ..applyFeedTabKey('group_g2')
      ..applyFeedTabLayout(FeedTabLayout.folded);

    final completer = Completer<List<FollowGroup>>();
    final repo = _FakeGroupRepo(
      store: store,
      settings: settings,
      followTags: tags,
      groupsCompleter: completer,
    );
    addTearDown(repo.dispose);

    await tester.pumpWidget(_host(settings, store, tags, repo, const FeedPage()));
    await tester.pump();

    final pager = tester.widget<HoboPager>(find.byType(HoboPager));
    pager.controller.goToPage(0, animate: true);
    await tester.pump(const Duration(milliseconds: 50));
    expect(pager.controller.isAnimating, isTrue);
    final midPage = pager.controller.page;

    completer.complete(const [
      FollowGroup('g1', '日常'),
      FollowGroup('g2', '数码'),
      FollowGroup('g3', '游戏'),
    ]);
    await tester.pump();

    expect(pager.controller.isAnimating, isTrue);
    expect(pager.controller.page, closeTo(midPage, 0.05));
    await tester.pumpAndSettle();
  });
}
