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
import 'package:hobo/ui/pages/profile_page.dart';
import 'package:hobo/ui/pages/search_page.dart';
import 'package:hobo/ui/pages/user_search_page.dart';
import 'package:hobo/ui/theme.dart';
import 'package:hobo/ui/widgets/date_range_picker.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

Status _status(
  String id, {
  required String text,
  String uid = 'u1',
  String name = '测试博主',
  DateTime? at,
  bool isTop = false,
  Status? retweeted,
}) => Status(
  id: id,
  mid: id,
  textHtml: text,
  createdAt: (at ?? DateTime(2026, 6, 15, 12)).millisecondsSinceEpoch
      .toString(),
  source: '微博',
  user: User(id: uid, name: name),
  isTop: isTop,
  retweeted: retweeted,
);

class _FakeTimeSearchRepo extends Repo {
  _FakeTimeSearchRepo({
    required super.store,
    required super.settings,
    required super.followTags,
    this.userTimelinePages = const [],
  });

  final List<FeedPage> userTimelinePages;
  final List<({String uid, String query, SearchFilter filter})>
  profileSearchCalls = [];
  final List<({String query, SearchSort sort, SearchFilter filter})>
  globalSearchCalls = [];
  int timelineFetches = 0;

  @override
  bool hasSession() => true;

  @override
  Future<User?> profile(String uid, {bool force = false}) async => User(
    id: uid,
    name: '测试博主',
    statuses: 120,
    followers: 500,
    friends: 50,
  );

  @override
  Future<FeedPage> userStatuses(
    String uid, {
    String? sinceId,
    bool force = false,
  }) async {
    final index = timelineFetches++;
    if (userTimelinePages.isNotEmpty) {
      return index < userTimelinePages.length
          ? userTimelinePages[index]
          : const FeedPage([], null, hasMore: false);
    }
    return FeedPage(
      [_status('normal_1', text: '普通时间线微博', uid: uid)],
      null,
      hasMore: false,
    );
  }

  @override
  Future<FeedPage> searchUserStatusesByFilter(
    String uid, {
    String query = '',
    String? cursor,
    SearchFilter filter = SearchFilter.empty,
    bool force = false,
  }) async {
    profileSearchCalls.add((uid: uid, query: query, filter: filter));
    if (userTimelinePages.isNotEmpty) {
      return super.searchUserStatusesByFilter(
        uid,
        query: query,
        cursor: cursor,
        filter: filter,
        force: force,
      );
    }
    return FeedPage(
      [
        _status(
          'time_hit_1',
          text: '命中时间查找：${filter.timeLabel()} ${query.isEmpty ? '' : query}'
              .trim(),
          uid: uid,
          at: filter.startDate ?? DateTime(2025, 3, 15, 10),
        ),
      ],
      null,
      hasMore: false,
    );
  }

  @override
  Future<FeedPage> search(
    String query, {
    int page = 1,
    bool force = true,
    SearchSort sort = SearchSort.comprehensive,
    SearchFilter filter = SearchFilter.empty,
  }) async {
    globalSearchCalls.add((query: query, sort: sort, filter: filter));
    return FeedPage(
      [
        _status(
          'global_1',
          text: '全站结果：$query（${filter.timeLabel()}）',
          at: DateTime(2026, 12, 20, 12),
        ),
      ],
      null,
      hasMore: false,
    );
  }

  @override
  Future<List<HotItem>> hot({
    HotBoard board = HotBoard.realtime,
    bool force = false,
  }) async => const [];

  @override
  Future<List<User>> warmFollowedUsers({bool force = false}) async => const [];
}

Widget _host(
  Settings settings,
  Store store,
  FollowTags tags,
  Repo repo,
  Widget home, {
  UiStyle uiStyle = UiStyle.prism,
}) {
  return MultiProvider(
    providers: [
      ChangeNotifierProvider.value(value: settings),
      Provider.value(value: store),
      ChangeNotifierProvider.value(value: tags),
      ChangeNotifierProvider.value(value: BlockList(store, settings)),
      ChangeNotifierProvider.value(value: repo),
      ChangeNotifierProvider.value(value: ChromeController()),
    ],
    child: PrismApp(
      theme: hoboTheme(
        brightness: Brightness.light,
        accentArgb: 0xFF007AFF,
        uiStyle: uiStyle,
      ),
      localizationsDelegates: HoboUiLocalizations.delegates,
      supportedLocales: const [Locale('zh', 'CN')],
      locale: const Locale('zh', 'CN'),
      builder: (context, inner) => AdaptiveLayoutScope(
        layout: AdaptiveLayout.phone,
        child: ViewScope(
          size: MediaQuery.sizeOf(context),
          isMobile: true,
          child: inner ?? const SizedBox.shrink(),
        ),
      ),
      home: home,
    ),
  );
}

void main() {
  group('WeiboTimeSelection 与接口参数编码', () {
    final now = DateTime(2026, 12, 15, 14, 30);

    test('按月、按年、单日与自定义区间的标签与边界计算正确', () {
      final march = WeiboTimeSelection.month(2025, 3, now: now);
      expect(march.startDate, DateTime(2025, 3, 1));
      expect(march.endDate, DateTime(2025, 3, 31));
      expect(march.shortLabel(now: now), '2025年3月');
      expect(march.detailLabel(now: now), contains('2025-03-01 至 2025-03-31'));

      // 当月截断至今天。
      final curMonth = WeiboTimeSelection.month(2026, 12, now: now);
      expect(curMonth.endDate, DateTime(2026, 12, 15));
      expect(curMonth.shortLabel(now: now), '2026年12月');

      // 整年识别。
      final y2024 = WeiboTimeSelection.year(2024, now: now);
      expect(y2024.shortLabel(now: now), '2024年');

      // 逆序传入日期自动纠正顺序。
      final swapped = WeiboTimeSelection.customRange(
        DateTime(2025, 5, 20),
        DateTime(2025, 5, 10),
      );
      expect(swapped.startDate, DateTime(2025, 5, 10));
      expect(swapped.endDate, DateTime(2025, 5, 20));
      expect(swapped.shortLabel(now: now), '2025.5.10-5.20');

      // 单日。
      final single = WeiboTimeSelection.day(DateTime(2026, 11, 11));
      expect(single.shortLabel(now: now), '11月11日');
      expect(single.detailLabel(now: now), '2026-11-11（单日）');
    });

    test('buildProfileSearchParams 生成秒级 starttime/endtime 且支持空关键词', () {
      final sel = WeiboTimeSelection.customRange(
        DateTime(2025, 3, 1),
        DateTime(2025, 3, 31),
      );
      final filter = sel.applyTo(SearchFilter.empty);
      final params = buildProfileSearchParams(
        '1669879400',
        page: 2,
        sinceId: 'cursor_abc',
        filter: filter,
        now: now,
      );
      expect(params['uid'], '1669879400');
      expect(params['page'], '2');
      expect(params['since_id'], 'cursor_abc');
      expect(params.containsKey('q'), isFalse);
      expect(
        params['starttime'],
        '${DateTime(2025, 3, 1).millisecondsSinceEpoch ~/ 1000}',
      );
      // endtime 是止日次日 00:00:00（对齐 weibo.com pc_index.js）。
      expect(
        params['endtime'],
        '${DateTime(2025, 4, 1).millisecondsSinceEpoch ~/ 1000}',
      );
      expect(params['hasori'], '1');
      expect(params['haspic'], '1');

      final oriParams = buildProfileSearchParams(
        '1669879400',
        query: '测试',
        filter: sel.applyTo(
          const SearchFilter(mediaType: SearchMediaType.original),
        ),
        now: now,
      );
      expect(oriParams['q'], '测试');
      expect(oriParams['hasori'], '1');
      expect(oriParams.containsKey('hasret'), isFalse);
    });

    test('buildSWeiboSearchParams 与 parseSWeiboSearchHtml 正确工作', () {
      final sel = WeiboTimeSelection.day(DateTime(2025, 2, 10));
      final params = buildSWeiboSearchParams(
        '春晚',
        page: 2,
        sort: SearchSort.latest,
        filter: sel.applyTo(
          const SearchFilter(
            mediaType: SearchMediaType.original,
            userScope: SearchUserScope.verified,
          ),
        ),
        now: now,
      );
      expect(params['q'], '春晚');
      expect(params['page'], '2');
      expect(params['xsort'], 'time');
      expect(params['scope'], 'ori');
      expect(params['vip'], '1');
      expect(params['timescope'], 'custom:2025-02-10-0:2025-02-10-23');

      const sampleHtml = '''
        <html><head><title>微博搜索</title></head><body>
          <div class="card-wrap" action-type="feed_list_item" mid="5001001"></div>
          <div class="card-wrap" mid="5001002" action-type="feed_list_item"></div>
          <div class="card-wrap" action-type="feed_list_item" mid="5001001"></div>
          <a class="next" href="/weibo?q=春晚&page=3">下一页</a>
        </body></html>
      ''';
      final parsed = parseSWeiboSearchHtml(sampleHtml);
      expect(parsed.requiresLogin, isFalse);
      expect(parsed.mids, ['5001001', '5001002']);
      expect(parsed.hasMore, isTrue);

      final loginPage = parseSWeiboSearchHtml(
        '<html><head><title>登录 - 微博</title></head></html>',
      );
      expect(loginPage.requiresLogin, isTrue);
      expect(loginPage.mids, isEmpty);
    });
  });

  group('Repo 按时间查找接口链路', () {
    late Directory tmp;
    late Settings settings;
    late Store store;
    late FollowTags tags;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      settings = Settings(await SharedPreferences.getInstance());
      tmp = Directory.systemTemp.createTempSync('hobo_time_search_repo_test_');
      store = await Store.open(tmp);
      tags = FollowTags(store);
      store.saveSession(
        'SUB=login_sub; SUBP=login_subp',
        uid: '10001',
        cookies: {
          '.weibo.cn': 'SUB=login_sub\nSUBP=login_subp',
          '.weibo.com': 'XSRF-TOKEN=pc_tok\nWBPSESS=pc_sess',
        },
      );
    });

    tearDown(() async {
      await store.flushWrites();
      if (tmp.existsSync()) tmp.deleteSync(recursive: true);
    });

    test('searchUserStatusesByFilter 纯按时间调用 searchProfile 并支持 since_id 翻页', () async {
      final requestedUrls = <String>[];
      final repo = Repo(
        store: store,
        settings: settings,
        followTags: tags,
        desktopSearchFetcher: (url, cookie, {xsrfToken, required referer}) async {
          requestedUrls.add(url);
          final uri = Uri.parse(url);
          final page = uri.queryParameters['page'];
          if (page == '1') {
            return {
              'ok': 1,
              'data': {
                'since_id': 'next_cursor_2',
                'list': [
                  {
                    'idstr': '9001',
                    'mid': '9001',
                    'text_raw': '2025年3月的微博',
                    'created_at': 'Sat Mar 15 10:00:00 +0800 2025',
                    'user': {'idstr': '1669879400', 'screen_name': '测试博主'},
                  },
                ],
              },
            };
          }
          return {
            'ok': 1,
            'data': {
              'since_id': -1,
              'list': [
                {
                  'idstr': '9002',
                  'mid': '9002',
                  'text_raw': '2025年3月第二页',
                  'created_at': 'Mon Mar 03 09:00:00 +0800 2025',
                  'user': {'idstr': '1669879400', 'screen_name': '测试博主'},
                },
              ],
            },
          };
        },
      );
      addTearDown(repo.dispose);

      final filter = WeiboTimeSelection.month(
        2025,
        3,
        now: DateTime(2026, 12, 1),
      ).applyTo(SearchFilter.empty);

      final page1 = await repo.searchUserStatusesByFilter(
        '1669879400',
        filter: filter,
      );
      expect(page1.items.map((e) => e.id), ['9001']);
      expect(page1.hasMore, isTrue);
      expect(page1.sinceId, isNotNull);

      final firstUri = Uri.parse(requestedUrls.first);
      expect(firstUri.path, '/ajax/statuses/searchProfile');
      expect(firstUri.queryParameters.containsKey('q'), isFalse);
      expect(firstUri.queryParameters['starttime'], isNotEmpty);
      expect(firstUri.queryParameters['endtime'], isNotEmpty);

      final page2 = await repo.searchUserStatusesByFilter(
        '1669879400',
        cursor: page1.sinceId,
        filter: filter,
      );
      expect(page2.items.map((e) => e.id), ['9002']);
      expect(page2.hasMore, isFalse);
      expect(page2.sinceId, isNull);
      expect(
        Uri.parse(requestedUrls.last).queryParameters['since_id'],
        'next_cursor_2',
      );
    });

    test('searchUserStatusesByFilter 在未登录时降级扫描时间线并忽略顶部旧置顶提前截断', () async {
      store.clearSession();
      final repo = _FakeTimeSearchRepo(
        store: store,
        settings: settings,
        followTags: tags,
        userTimelinePages: [
          FeedPage(
            [
              // 顶部很早的置顶帖不能触发提前截断。
              _status('pinned_old', text: '旧置顶', at: DateTime(2022, 1, 1), isTop: true),
              _status('newer', text: '较新', at: DateTime(2026, 5, 10)),
            ],
            'p2',
            hasMore: true,
          ),
          FeedPage(
            [
              _status('hit_1', text: '命中3月', at: DateTime(2026, 3, 20)),
              _status('too_old', text: '2月太早', at: DateTime(2026, 2, 1)),
            ],
            'p3',
            hasMore: true,
          ),
        ],
      );
      // 强制模拟未登录，走时间线扫描降级。
      repo.session = null;
      addTearDown(repo.dispose);

      // 使用子类未登录时的纯时间扫描，直接调用父类路径。
      final guestRepo = _GuestScanRepo(
        store: store,
        settings: settings,
        followTags: tags,
        pages: [
          FeedPage(
            [
              _status('pinned_old', text: '旧置顶', at: DateTime(2022, 1, 1), isTop: true),
              _status('newer', text: '较新', at: DateTime(2026, 5, 10)),
            ],
            'p2',
            hasMore: true,
          ),
          FeedPage(
            [
              _status('hit_1', text: '命中3月', at: DateTime(2026, 3, 20)),
              _status('too_old', text: '2月太早', at: DateTime(2026, 2, 1)),
            ],
            'p3',
            hasMore: true,
          ),
        ],
      );
      addTearDown(guestRepo.dispose);

      final filter = WeiboTimeSelection.month(
        2026,
        3,
        now: DateTime(2026, 12, 1),
      ).applyTo(SearchFilter.empty);

      final result = await guestRepo.searchUserStatusesByFilter(
        'u1',
        filter: filter,
      );
      expect(result.items.map((e) => e.id), ['hit_1']);
      // 遇到 2 月非置顶帖后提前截断，不再请求第 3 页。
      expect(result.hasMore, isFalse);
      expect(guestRepo.fetchedPages, 2);
    });

    test('Repo.search 在开启时间筛选且已登录时走 s.weibo.com 并水合详情', () async {
      String? fetchedSWeiboUrl;
      final repo = Repo(
        store: store,
        settings: settings,
        followTags: tags,
        sWeiboHtmlFetcher: (url, cookie) async {
          fetchedSWeiboUrl = url;
          return '''
            <html><head><title>微博搜索</title></head><body>
              <div class="card-wrap" action-type="feed_list_item" mid="7001"></div>
              <div class="card-wrap" action-type="feed_list_item" mid="7002"></div>
              <a class="next" href="/weibo?page=2">下一页</a>
            </body></html>
          ''';
        },
        statusDetailFetcher: (mid) async {
          if (mid == '7001') {
            return _status(
              '7001',
              text: '2025年2月春晚微博',
              at: DateTime(2025, 2, 10, 20),
            );
          }
          return _status(
            '7002',
            text: '时间外的条目',
            at: DateTime(2026, 12, 1, 12),
          );
        },
      );
      addTearDown(repo.dispose);

      final filter = WeiboTimeSelection.customRange(
        DateTime(2025, 2, 1),
        DateTime(2025, 2, 15),
      ).applyTo(SearchFilter.empty);

      final res = await repo.search('春晚', filter: filter);
      expect(fetchedSWeiboUrl, contains('s.weibo.com/weibo'));
      expect(fetchedSWeiboUrl, contains('timescope='));
      expect(res.items.map((e) => e.id), ['7001']);
      expect(res.hasMore, isTrue);
    });
  });

  group('按时间查找 UI 交互测试', () {
    late Directory tmp;
    late Settings settings;
    late Store store;
    late FollowTags tags;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      settings = Settings(await SharedPreferences.getInstance());
      tmp = Directory.systemTemp.createTempSync('hobo_time_search_ui_test_');
      store = await Store.open(tmp);
      tags = FollowTags(store);
    });

    tearDown(() async {
      await store.flushWrites();
      if (tmp.existsSync()) tmp.deleteSync(recursive: true);
    });

    testWidgets('showWeiboTimeRangeSheet 支持按年月快选与日历起止日期选择', (tester) async {
      final repo = _FakeTimeSearchRepo(
        store: store,
        settings: settings,
        followTags: tags,
      );
      addTearDown(repo.dispose);
      final fixedNow = DateTime(2026, 12, 15);
      WeiboTimeSelection? result;

      await tester.pumpWidget(
        _host(
          settings,
          store,
          tags,
          repo,
          Builder(
            builder: (context) => Center(
              child: TextButton(
                onPressed: () async {
                  result = await showWeiboTimeRangeSheet(
                    context,
                    now: fixedNow,
                  );
                },
                child: const Text('打开时间选择器'),
              ),
            ),
          ),
        ),
      );

      // 1. 按年月快选：上一年 2025 → 选 3 月 → 确定查找
      await tester.pumpAndSettle();
      await tester.tap(find.text('打开时间选择器'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('time-picker-prev-year')));
      await tester.pumpAndSettle();
      expect(find.text('2025年'), findsOneWidget);
      final marchCell = find.byKey(const ValueKey('time-picker-month-2025-3'));
      await tester.ensureVisible(marchCell);
      await tester.pumpAndSettle();
      await tester.tap(marchCell);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('time-range-confirm')));
      await tester.pumpAndSettle();

      expect(result, isNotNull);
      expect(result!.startDate, DateTime(2025, 3, 1));
      expect(result!.endDate, DateTime(2025, 3, 31));
      expect(result!.shortLabel(now: fixedNow), '2025年3月');

      // 2. 切换日历模式：点选 2026-12-03 与 2026-12-10 形成 8 天区间
      await tester.tap(find.text('打开时间选择器'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('按日历自选'));
      await tester.pumpAndSettle();
      final day3 = find.byKey(const ValueKey('time-picker-day-2026-12-03'));
      await tester.ensureVisible(day3);
      await tester.pumpAndSettle();
      await tester.tap(day3);
      await tester.pumpAndSettle();
      final day10 = find.byKey(const ValueKey('time-picker-day-2026-12-10'));
      await tester.ensureVisible(day10);
      await tester.pumpAndSettle();
      await tester.tap(day10);
      await tester.pumpAndSettle();
      expect(find.textContaining('共 8 天'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('time-range-confirm')));
      await tester.pumpAndSettle();

      expect(result!.startDate, DateTime(2026, 12, 3));
      expect(result!.endDate, DateTime(2026, 12, 10));
    });

    testWidgets('ProfilePage 微博栏展示按时间按钮，选定时间后触发按时间查找并可一键清除', (tester) async {
      final repo = _FakeTimeSearchRepo(
        store: store,
        settings: settings,
        followTags: tags,
      );
      addTearDown(repo.dispose);

      await tester.pumpWidget(
        _host(
          settings,
          store,
          tags,
          repo,
          const ProfilePage(uid: 'u1'),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('profile-time-filter-pill')), findsOneWidget);
      expect(find.text('普通时间线微博'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('profile-time-filter-pill')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('近7天'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('time-range-confirm')));
      await tester.pumpAndSettle();

      expect(repo.profileSearchCalls, hasLength(1));
      expect(repo.profileSearchCalls.first.query, isEmpty);
      expect(repo.profileSearchCalls.first.filter.timeRange, SearchTimeRange.week);
      expect(find.textContaining('命中时间查找：近7天'), findsOneWidget);

      // 点 ✕ 清除时间后立即切回普通时间线。
      await tester.tap(find.text('✕'));
      await tester.pumpAndSettle();
      expect(find.text('普通时间线微博'), findsOneWidget);
    });

    testWidgets('UserSearchPage 支持不输入关键词直接按时间查找并切换内容类型', (tester) async {
      final repo = _FakeTimeSearchRepo(
        store: store,
        settings: settings,
        followTags: tags,
      );
      addTearDown(repo.dispose);

      await tester.pumpWidget(
        _host(
          settings,
          store,
          tags,
          repo,
          const UserSearchPage(user: User(id: 'u1', name: '测试博主')),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('user-search-empty-time-button')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('近30天'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('time-range-confirm')));
      await tester.pumpAndSettle();

      expect(repo.profileSearchCalls, hasLength(1));
      expect(repo.profileSearchCalls.first.query, isEmpty);
      expect(repo.profileSearchCalls.first.filter.timeRange, SearchTimeRange.month);
      expect(find.textContaining('命中时间查找：近30天'), findsOneWidget);

      await tester.tap(find.text('仅原创'));
      await tester.pumpAndSettle();
      expect(repo.profileSearchCalls, hasLength(2));
      expect(
        repo.profileSearchCalls.last.filter.mediaType,
        SearchMediaType.original,
      );
    });

    testWidgets('SearchPage 结果栏提供快捷按时间筛选胶囊并透传时间参数', (tester) async {
      final repo = _FakeTimeSearchRepo(
        store: store,
        settings: settings,
        followTags: tags,
      );
      addTearDown(repo.dispose);

      await tester.pumpWidget(
        _host(
          settings,
          store,
          tags,
          repo,
          const SearchPage(initialQuery: '春晚'),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('search-time-filter-pill')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('search-time-filter-pill')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('近7天'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('time-range-confirm')));
      await tester.pumpAndSettle();

      expect(repo.globalSearchCalls.last.filter.timeRange, SearchTimeRange.week);
      expect(find.textContaining('全站结果：春晚（近7天）'), findsOneWidget);
    });
  });
}

class _GuestScanRepo extends Repo {
  _GuestScanRepo({
    required super.store,
    required super.settings,
    required super.followTags,
    required this.pages,
  });

  final List<FeedPage> pages;
  int fetchedPages = 0;

  @override
  bool hasSession() => false;

  @override
  Future<FeedPage> userStatuses(
    String uid, {
    String? sinceId,
    bool force = false,
  }) async {
    final i = fetchedPages++;
    return i < pages.length ? pages[i] : const FeedPage([], null, hasMore: false);
  }
}
