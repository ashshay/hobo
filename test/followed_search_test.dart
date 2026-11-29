import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hobo/data/follow_tags.dart';
import 'package:hobo/data/followed_search.dart';
import 'package:hobo/data/models.dart';
import 'package:hobo/data/repo.dart';
import 'package:hobo/data/settings.dart';
import 'package:hobo/data/store.dart';
import 'package:hobo/ui/chrome.dart';
import 'package:hobo/ui/localizations.dart';
import 'package:hobo/ui/pages/profile_page.dart';
import 'package:hobo/ui/pages/search_page.dart';
import 'package:hobo/ui/theme.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeSearchRepo extends Repo {
  _FakeSearchRepo({
    required super.store,
    required super.settings,
    required super.followTags,
    this.fakeSuggestions = const {},
    this.fakeRemoteUsers = const {},
  });

  final Map<String, List<String>> fakeSuggestions;
  final Map<String, List<User>> fakeRemoteUsers;
  int warmCalls = 0;

  @override
  Future<List<HotItem>> hot({
    HotBoard board = HotBoard.realtime,
    bool force = false,
  }) async => const [];

  @override
  Future<List<User>> warmFollowedUsers({bool force = false}) async {
    warmCalls++;
    return const [];
  }

  @override
  Future<List<String>> suggest(String keyword) async =>
      fakeSuggestions[keyword] ?? const [];

  @override
  Future<List<User>> searchUsers(
    String query, {
    int page = 1,
    bool force = true,
  }) async => fakeRemoteUsers[query] ?? const [];

  @override
  Future<FeedPage> search(
    String query, {
    int page = 1,
    bool force = true,
    SearchSort sort = SearchSort.comprehensive,
  }) async => const FeedPage([], null);

  @override
  Future<User?> profile(String uid, {bool force = false}) async =>
      User(id: uid, name: '深思小助手', following: true);

  @override
  Future<FeedPage> userStatuses(
    String uid, {
    String? sinceId,
    bool force = false,
  }) async => const FeedPage([], null);
}

Future<({Directory dir, Store store, Settings settings, FollowTags tags})>
_env() async {
  final dir = await Directory.systemTemp.createTemp('hobo_followed_search_');
  final store = await Store.open(dir);
  SharedPreferences.setMockInitialValues({});
  final settings = Settings(await SharedPreferences.getInstance());
  final tags = FollowTags(store);
  return (dir: dir, store: store, settings: settings, tags: tags);
}

Widget _host({
  required Settings settings,
  required Repo repo,
  required Store store,
  required FollowTags tags,
  required Widget child,
}) {
  return MultiProvider(
    providers: [
      Provider<Store>.value(value: store),
      ChangeNotifierProvider<Settings>.value(value: settings),
      ChangeNotifierProvider<FollowTags>.value(value: tags),
      ChangeNotifierProvider<Repo>.value(value: repo),
      ChangeNotifierProvider<ChromeController>(create: (_) => ChromeController()),
    ],
    child: MediaQuery(
      data: const MediaQueryData(
        size: Size(412, 915),
        padding: EdgeInsets.only(top: 44, bottom: 24),
        viewPadding: EdgeInsets.only(top: 44, bottom: 24),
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
  );
}

void main() {
  group('已关注博主匹配与排序', () {
    test('按精确昵称 > 备注 > UID > 前缀 > 包含 > 远端命中排序，并支持 @ 前缀与特别关注置前', () {
      const users = [
        User(id: '10', name: '科技数码深思评测', following: true, followers: 50000),
        User(id: '11', name: '深思实验室', following: true, followers: 1000),
        User(
          id: '12',
          name: '深思观察',
          following: true,
          specialFollow: true,
          followers: 100,
        ),
        User(id: '13', name: '深思', following: true),
        User(id: '14', name: '路人甲', remark: '深思', following: true),
        User(id: '15', name: '不相关博主', following: true),
      ];
      const remote = [
        // 远端未关注用户应被过滤。
        User(id: '99', name: '深思陌生人', following: false),
        // 远端已关注用户（如拼音/认证命中）应排在名称命中之后。
        User(
          id: '16',
          name: 'DeepThought',
          verifiedReason: '深思官方号',
          following: true,
        ),
      ];

      final matched = matchFollowedCandidates(
        query: ' @深思 ',
        followed: users,
        remoteHits: remote,
        limit: 10,
      );

      expect(
        matched.map((u) => u.id).toList(),
        ['13', '14', '12', '11', '10', '16'],
      );
      expect(matched.any((u) => u.id == '99'), isFalse);
      expect(matched.any((u) => u.id == '15'), isFalse);
    });

    test('支持按 UID 精确匹配与高亮切片拆分', () {
      const users = [
        User(id: '123456', name: '某个博主', following: true),
      ];
      final byId = matchFollowedCandidates(query: '123456', followed: users);
      expect(byId.single.id, '123456');

      final slices = highlightMatchSlices('Hello深思World深思', '深思');
      expect(
        slices.map((s) => (s.text, s.hit)).toList(),
        [
          ('Hello', false),
          ('深思', true),
          ('World', false),
          ('深思', true),
        ],
      );
    });
  });

  group('Store 与 Repo 关注缓存同步', () {
    test('按账号隔离持久化已关注博主与本机标记博主', () async {
      final env = await _env();
      addTearDown(() => env.dir.delete(recursive: true));

      env.store.saveFollowedUsers('acc1', const [
        User(id: 'u1', name: '博主一号', remark: '老铁', following: true),
      ], updatedAt: 1000);
      env.store.saveFollowedUsers('acc2', const [
        User(id: 'u2', name: '博主二号', following: true),
      ], updatedAt: 2000);
      env.store.saveTaggedUser(const User(id: 'u3', name: '本地关注博主'));

      final acc1 = env.store.followedUsers('acc1');
      final acc2 = env.store.followedUsers('acc2');
      expect(acc1.users.single.id, 'u1');
      expect(acc1.users.single.remark, '老铁');
      expect(acc1.updatedAt, 1000);
      expect(acc2.users.single.id, 'u2');
      expect(env.store.taggedUsers()['u3']?.name, '本地关注博主');
    });

    test('matchFollowedUsers 合并远端已关注博主并自动清理远端已取关旧缓存', () async {
      final env = await _env();
      addTearDown(() => env.dir.delete(recursive: true));

      env.store.saveSession('SUB=abc;', uid: 'self1');
      env.store.saveFollowedUsers('self1', const [
        User(id: 'u_keep', name: '雷军官方', following: true),
        User(id: 'u_stale', name: '雷军旧号', following: true),
      ], updatedAt: DateTime.now().millisecondsSinceEpoch);

      final repo = _FakeSearchRepo(
        store: env.store,
        settings: env.settings,
        followTags: env.tags,
        fakeRemoteUsers: const {
          '雷军': [
            User(id: 'u_stale', name: '雷军旧号', following: false),
            User(id: 'u_remote', name: '雷军本人', following: true),
            User(id: 'u_stranger', name: '雷军粉丝团', following: false),
          ],
        },
      );

      // 本地匹配立即可命中缓存中的两条。
      expect(
        repo.matchFollowedUsersLocally('雷军').map((u) => u.id).toSet(),
        {'u_keep', 'u_stale'},
      );

      // 完整匹配合并远端已关注，并淘汰远端明确返回 following=false 的旧缓存。
      final merged = await repo.matchFollowedUsers('雷军');
      expect(merged.map((u) => u.id).toSet(), {'u_keep', 'u_remote'});
      expect(merged.any((u) => u.id == 'u_stale'), isFalse);
      expect(merged.any((u) => u.id == 'u_stranger'), isFalse);
    });
  });

  group('SearchPage 搜索候选项推荐已关注博主', () {
    testWidgets('输入关键词即时推荐已关注与本机关注博主，点击直达主页，二次编辑仍出候选项', (
      tester,
    ) async {
      final env = (await tester.runAsync(_env))!;
      addTearDown(() => env.dir.deleteSync(recursive: true));

      env.store.saveSession('SUB=abc;', uid: 'self1');
      env.store.saveFollowedUsers('self1', const [
        User(
          id: 'u_special',
          name: '深思官方',
          verified: true,
          specialFollow: true,
          verifiedReason: '超级计算机',
          following: true,
        ),
        User(
          id: 'u_normal',
          name: '深思小助手',
          remark: '小思',
          following: true,
        ),
      ], updatedAt: DateTime.now().millisecondsSinceEpoch);

      // 本机本地关注博主（未走微博在线关注列表也能被推荐）。
      env.tags.set('u_local', FollowTag.local);
      env.store.saveTaggedUser(const User(id: 'u_local', name: '深思本地号'));

      final repo = _FakeSearchRepo(
        store: env.store,
        settings: env.settings,
        followTags: env.tags,
        fakeSuggestions: const {
          '深思': ['深思42', '深思语录'],
          '小思': ['小思日记'],
        },
        fakeRemoteUsers: const {
          '深思': [
            User(id: 'u_stranger', name: '深思路人', following: false),
            User(id: 'u_remote_followed', name: '深思远端已关', following: true),
          ],
        },
      );

      await tester.pumpWidget(
        _host(
          settings: env.settings,
          repo: repo,
          store: env.store,
          tags: env.tags,
          child: const SearchPage(),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      // 输入「深思」后 0ms 即在候选项顶部看到本地缓存的已关注博主。
      await tester.enterText(find.byType(EditableText), '深思');
      await tester.pump();

      expect(find.text('已关注博主'), findsOneWidget);
      expect(find.textContaining('深思官方', findRichText: true), findsOneWidget);
      expect(find.text('特别关注'), findsOneWidget);
      expect(find.textContaining('深思本地号', findRichText: true), findsOneWidget);
      expect(find.text('本地关注'), findsOneWidget);
      expect(find.text('已关注'), findsOneWidget);

      // 经过防抖后，远端已关注博主与联想词一起补齐，未关注用户不混入已关注博主区。
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pump();

      expect(
        find.textContaining('深思远端已关', findRichText: true),
        findsOneWidget,
      );
      expect(find.textContaining('深思路人', findRichText: true), findsNothing);
      expect(find.text('联想'), findsOneWidget);
      expect(find.text('深思42'), findsOneWidget);

      // 先提交搜索进入结果页，再修改输入为备注「小思」，应切回候选项并推荐对应博主。
      await tester.tap(find.text('深思42'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('已关注博主'), findsNothing);

      await tester.enterText(find.byType(EditableText), '小思');
      await tester.pump();
      expect(find.text('已关注博主'), findsOneWidget);
      expect(find.textContaining('深思小助手', findRichText: true), findsOneWidget);
      expect(find.textContaining('备注：小思', findRichText: true), findsOneWidget);

      // 点击推荐博主，直接跳转到该博主主页。
      await tester.tap(find.textContaining('深思小助手', findRichText: true));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(ProfilePage), findsOneWidget);
    });
  });
}
