import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hobo/data/follow_tags.dart';
import 'package:hobo/data/models.dart' show FeedPage, Session, User;
import 'package:hobo/data/repo.dart';
import 'package:hobo/data/settings.dart';
import 'package:hobo/data/store.dart';
import 'package:hobo/ui/chrome.dart';
import 'package:hobo/ui/localizations.dart';
import 'package:hobo/ui/pages/profile_page.dart';
import 'package:hobo/ui/theme.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeRepo extends Repo {
  _FakeRepo({
    required super.store,
    required super.settings,
    required super.followTags,
    this.ownUidValue = 'me',
    this.validLogin = true,
  });

  final String ownUidValue;
  final bool validLogin;
  int verifyCalls = 0;

  @override
  bool hasSession() => true;

  @override
  Future<String> ownUid() async => ownUidValue;

  @override
  Future<User?> profile(String uid, {bool force = false}) async => null;

  @override
  Future<bool> verifyLogin() async {
    verifyCalls++;
    return validLogin;
  }

  @override
  Future<FeedPage> userStatuses(
    String uid, {
    String? sinceId,
    bool force = false,
  }) async => const FeedPage([], null, hasMore: false);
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
      ChangeNotifierProvider.value(value: repo),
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
    settings = Settings(await SharedPreferences.getInstance());
    tmp = Directory.systemTemp.createTempSync('hobo_profile_login_test_');
    store = await Store.open(tmp);
    tags = FollowTags(store);
  });

  tearDown(() async {
    await store.flushWrites();
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  test('只有 SUB 没有 uid 的会话不算登录', () async {
    store.saveSession('SUB=guest-sub; SUBP=guest-subp', uid: '');
    expect(store.session(), isNull);

    store.saveSession('SUB=real-sub', uid: '42');
    expect(store.session()?.uid, '42');

    expect(const Session(cookie: 'SUB=x', uid: '', savedAt: 0).loggedIn, isFalse);
    expect(const Session(cookie: 'SUB=x', uid: '42', savedAt: 0).loggedIn, isTrue);
    expect(const Session(cookie: '', uid: '42', savedAt: 0).loggedIn, isFalse);
  });

  testWidgets('自己的个人页拿不到 uid 时显示登录失效与重新登录入口', (tester) async {
    final repo = _FakeRepo(
      store: store,
      settings: settings,
      followTags: tags,
      ownUidValue: '',
      validLogin: false,
    );
    addTearDown(repo.dispose);

    await tester.pumpWidget(
      _host(settings, store, tags, repo, const ProfilePage(showBack: false)),
    );
    await tester.pumpAndSettle();

    expect(repo.verifyCalls, 1);
    expect(find.text('登录已失效'), findsOneWidget);
    expect(find.text('重新登录'), findsOneWidget);
    expect(find.text('找不到这个人'), findsNothing);
  });

  testWidgets('自己的主页资料为空但登录有效时不显示找不到这个人', (tester) async {
    final repo = _FakeRepo(
      store: store,
      settings: settings,
      followTags: tags,
      ownUidValue: 'me',
      validLogin: true,
    );
    addTearDown(repo.dispose);

    await tester.pumpWidget(
      _host(settings, store, tags, repo, const ProfilePage(showBack: false)),
    );
    await tester.pumpAndSettle();

    expect(repo.verifyCalls, 1);
    expect(find.text('主页暂时打不开'), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);
    expect(find.text('找不到这个人'), findsNothing);
  });

  testWidgets('他人主页资料为空仍显示找不到这个人，不做登录复核', (tester) async {
    final repo = _FakeRepo(
      store: store,
      settings: settings,
      followTags: tags,
      validLogin: true,
    );
    addTearDown(repo.dispose);

    await tester.pumpWidget(
      _host(settings, store, tags, repo, const ProfilePage(uid: 'other')),
    );
    await tester.pumpAndSettle();

    expect(repo.verifyCalls, 0);
    expect(find.text('找不到这个人'), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);
  });
}
