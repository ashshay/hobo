import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hobo/data/block_rules.dart';
import 'package:hobo/data/follow_tags.dart';
import 'package:hobo/data/html_text.dart';
import 'package:hobo/data/links.dart';
import 'package:hobo/data/models.dart';
import 'package:hobo/data/repo.dart';
import 'package:hobo/data/settings.dart';
import 'package:hobo/data/store.dart';
import 'package:hobo/ui/chrome.dart';
import 'package:hobo/ui/localizations.dart';
import 'package:hobo/ui/pages/detail_page.dart';
import 'package:hobo/ui/pages/profile_page.dart';
import 'package:hobo/ui/pages/web_page.dart';
import 'package:hobo/ui/routes.dart';
import 'package:hobo/ui/theme.dart';
import 'package:hobo/ui/widgets/status_card.dart';
import 'package:hobo/ui/widgets/weibo_text.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeRouteRepo extends Repo {
  _FakeRouteRepo({
    required super.store,
    required super.settings,
    required super.followTags,
    this.shortMap = const {},
  });

  final Map<String, String> shortMap;

  @override
  Future<String> resolveShortUrl(String url) async => shortMap[url] ?? url;

  @override
  Future<Status?> detail(String id, {bool force = false}) async => Status(
    id: id,
    mid: id,
    textHtml: '这是跳转过来的原微博（$id）',
    createdAt: '2026-12-31 10:05',
    source: '微博',
    reads: 1200,
    user: const User(id: '1669879400', name: '测试博主'),
  );

  @override
  Future<Status?> detailDesktop(String id) async => detail(id);

  @override
  Future<CommentPage> comments(
    String id, {
    required String mid,
    String uid = '',
    CommentSort sort = CommentSort.hot,
    String? maxId,
    int maxIdType = 0,
    int page = 1,
    bool force = false,
  }) async => const CommentPage([], '', 0, 0);

  @override
  Future<User?> profile(String uid, {bool force = false}) async => User(
    id: uid,
    name: 'Xavier_Vail',
    statuses: 186,
    followers: 35,
    friends: 507,
  );

  @override
  Future<FeedPage> userStatuses(
    String uid, {
    String? sinceId,
    bool force = false,
  }) async => FeedPage(
    [
      Status(
        id: '1001',
        mid: '1001',
        textHtml: '想起来了，我一直是赛洛迪尔冠军啊',
        createdAt: '2025-04-22',
        source: 'Android',
        user: User(id: uid, name: 'Xavier_Vail'),
      ),
    ],
    null,
    hasMore: false,
  );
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
      ChangeNotifierProvider.value(value: BlockList(store, settings)),
      ChangeNotifierProvider.value(value: repo),
      ChangeNotifierProvider.value(value: ChromeController()),
    ],
    child: PrismApp(
      theme: hoboTheme(brightness: Brightness.light, accentArgb: 0xFF007AFF),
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
  group('微博链接自动解析与跳转', () {
    test('weiboBidToMid 与 weiboStatusId 识别桌面/移动/短码/分享等所有微博直链', () {
      expect(weiboBidToMid('RyGQMfunM'), '5382678723691714');
      expect(weiboBidToMid('RyFCbEKUn'), '5382631239713439');

      // 桌面端 uid + base62 / uid + 数字 mid
      expect(
        weiboStatusId('https://weibo.com/1669879400/RyGQMfunM'),
        '5382678723691714',
      );
      expect(
        weiboStatusId('https://www.weibo.com/2727362643/5170523345521994'),
        '5170523345521994',
      );
      // 移动端 base62 / 数字
      expect(
        weiboStatusId('https://m.weibo.cn/status/RyGQMfunM'),
        '5382678723691714',
      );
      expect(
        weiboStatusId('https://m.weibo.cn/detail/RyGQMfunM?foo=1'),
        '5382678723691714',
      );
      expect(
        weiboStatusId('https://weibo.cn/comment/RyGQMfunM'),
        '5382678723691714',
      );
      // 分享页、接口地址、私有协议与 sinaurl 包装
      expect(
        weiboStatusId(
          'https://share.api.weibo.cn/share/123456,5170523345521994.html',
        ),
        '5170523345521994',
      );
      expect(
        weiboStatusId('https://m.weibo.cn/statuses/show?id=RyGQMfunM'),
        '5382678723691714',
      );
      expect(
        weiboStatusId('sinaweibo://detail?mblogid=RyGQMfunM'),
        '5382678723691714',
      );
      expect(
        weiboStatusId(
          'https://weibo.cn/sinaurl?u=https%3A%2F%2Fweibo.com%2F1669879400%2FRyGQMfunM',
        ),
        '5382678723691714',
      );

      // 非微博帖子链接不能误判
      expect(weiboStatusId('https://weibo.com/1669879400/following'), isNull);
      expect(weiboStatusId('https://weibo.com/u/1669879400'), isNull);
      expect(weiboStatusId('https://example.com/1669879400/RyGQMfunM'), isNull);
    });

    test('parseWeiboHtml 自动识别正文里的裸微博链接为可点击片段', () {
      final segments = parseWeiboHtml(
        '看这条 https://weibo.com/1669879400/RyGQMfunM 很精彩',
      );
      final link = segments.whereType<WeiboLinkSegment>().single;
      expect(link.url, 'https://weibo.com/1669879400/RyGQMfunM');
      expect(weiboStatusId(link.url), '5382678723691714');
    });
  });

  group('跳转、正文两端对齐与主页按钮位置 UI 测试', () {
    late Directory tmp;
    late Settings settings;
    late Store store;
    late FollowTags tags;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      settings = Settings(await SharedPreferences.getInstance());
      tmp = Directory.systemTemp.createTempSync('hobo_links_layout_test_');
      store = await Store.open(tmp);
      tags = FollowTags(store);
    });

    tearDown(() {
      if (tmp.existsSync()) tmp.deleteSync(recursive: true);
    });

    testWidgets('handleLink 遇到桌面微博链接与 t.cn 短链自动进原生详情页而非内置浏览器', (
      tester,
    ) async {
      final repo = _FakeRouteRepo(
        store: store,
        settings: settings,
        followTags: tags,
        shortMap: const {
          'https://t.cn/A6testWeibo': 'https://weibo.com/1669879400/RyGQMfunM',
        },
      );
      addTearDown(repo.dispose);

      await tester.pumpWidget(
        _host(
          settings,
          store,
          tags,
          repo,
          Builder(
            builder: (context) => Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                TextButton(
                  onPressed: () => handleLink(
                    context,
                    'https://weibo.com/1669879400/RyGQMfunM',
                  ),
                  child: const Text('点桌面微博链接'),
                ),
                TextButton(
                  onPressed: () => handleLink(context, 'https://t.cn/A6testWeibo'),
                  child: const Text('点短链'),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('点桌面微博链接'));
      await tester.pumpAndSettle();
      expect(find.byType(DetailPage), findsOneWidget);
      expect(find.byType(WebPage), findsNothing);
      expect(find.textContaining('5382678723691714'), findsOneWidget);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      await tester.tap(find.text('点短链'));
      await tester.pumpAndSettle();
      expect(find.byType(DetailPage), findsOneWidget);
      expect(find.byType(WebPage), findsNothing);
    });

    testWidgets('帖子正文与转发块正文均采用两端对齐（TextAlign.justify）', (tester) async {
      final repo = _FakeRouteRepo(
        store: store,
        settings: settings,
        followTags: tags,
      );
      addTearDown(repo.dispose);
      const quoted = Status(
        id: '2',
        mid: '2',
        textHtml: '这是一段用于测试左右列排版对齐的转发原博正文内容，包含中文与数字 2026 年 12 月 31 日。',
        createdAt: '2026-12-31 10:00',
        source: '微博',
        user: User(id: 'u2', name: '原博主'),
      );
      const mainStatus = Status(
        id: '1',
        mid: '1',
        textHtml: '这是一段用于测试左右列排版对齐的主微博正文内容，确保多行文字左右边缘整齐对齐。',
        createdAt: '2026-12-31 10:05',
        source: '微博',
        user: User(id: 'u1', name: '央视新闻'),
        retweeted: quoted,
      );

      await tester.pumpWidget(
        _host(
          settings,
          store,
          tags,
          repo,
          SingleChildScrollView(
            child: StatusCard(status: mainStatus, detail: true),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final weiboTexts = tester.widgetList<WeiboText>(find.byType(WeiboText));
      expect(weiboTexts.length, greaterThanOrEqualTo(2));
      for (final wt in weiboTexts) {
        expect(wt.textAlign, TextAlign.justify);
      }
    });

    testWidgets('个人主页筛选行右侧按钮紧贴微博卡片右边缘对齐，不留空档', (tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final repo = _FakeRouteRepo(
        store: store,
        settings: settings,
        followTags: tags,
      );
      addTearDown(repo.dispose);

      await tester.pumpWidget(
        _host(settings, store, tags, repo, const ProfilePage(uid: 'u1')),
      );
      await tester.pumpAndSettle();

      final cardRect = tester.getRect(find.byType(StatusCard).first);
      final timePillRect = tester.getRect(
        find.byKey(const ValueKey('profile-time-filter-pill')),
      );
      final gridBtnRect = tester.getRect(find.bySemanticsLabel('切换为网格'));

      // 左侧「按时间」与卡片左缘对齐；右侧网格切换键（含 6dp 内边距）紧贴卡片右缘对齐。
      expect((timePillRect.left - cardRect.left).abs(), lessThanOrEqualTo(1.0));
      expect((cardRect.right - (gridBtnRect.right - 6)).abs(), lessThanOrEqualTo(2.0));
    });
  });
}
