import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hobo/data/follow_tags.dart';
import 'package:hobo/data/models.dart';
import 'package:hobo/data/notice_center.dart';
import 'package:hobo/data/repo.dart';
import 'package:hobo/data/settings.dart';
import 'package:hobo/data/store.dart';
import 'package:hobo/ui/localizations.dart';
import 'package:hobo/ui/pages/notice_center_page.dart';
import 'package:hobo/ui/theme.dart';
import 'package:hobo/ui/widgets/notice_card.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

Status _status(String id) => Status(
  id: 's$id',
  mid: 'm$id',
  textHtml: '被通知的那条微博',
  createdAt: '1000',
  source: '',
);

void main() {
  late Directory tmp;
  late Settings settings;
  late Store store;
  late FollowTags tags;
  late Repo repo;
  late NoticeCenter center;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    tmp = Directory.systemTemp.createTempSync('hobo_notice_page_test_');
    settings = Settings(prefs);
    settings.applyNotifyInterval(NotifyInterval.off);
    store = await Store.open(tmp);
    tags = FollowTags(store);
    repo = Repo(store: store, settings: settings, followTags: tags);
    repo.session = Session(
      cookie: 'SUB=token',
      uid: '42',
      savedAt: DateTime.now().millisecondsSinceEpoch,
    );
    center = NoticeCenter(
      repo: repo,
      settings: settings,
      store: store,
      commentLoader: ({required force}) async => NoticeBatch<Comment>([
        Comment(
          id: '1',
          textHtml: '写得真好',
          createdAt: '2000',
          user: User(id: 'u1', name: '小明'),
          status: _status('1'),
        ),
      ]),
      likeLoader: ({required force}) async => NoticeBatch<LikeNotice>([
        LikeNotice(
          id: '2',
          createdAt: '3000',
          user: User(id: 'u2', name: '小红'),
          status: _status('2'),
        ),
      ]),
    );
  });

  tearDown(() {
    center.dispose();
    repo.dispose();
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  Future<void> pumpPage(WidgetTester tester) async {
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: settings),
          Provider.value(value: store),
          ChangeNotifierProvider.value(value: tags),
          ChangeNotifierProvider.value(value: repo),
          ChangeNotifierProvider.value(value: center),
        ],
        child: PrismApp(
          theme: hoboTheme(brightness: Brightness.dark, accentArgb: 0),
          localizationsDelegates: HoboUiLocalizations.delegates,
          supportedLocales: const [Locale('zh', 'CN')],
          locale: const Locale('zh', 'CN'),
          builder: (context, inner) => ViewScope(
            size: MediaQuery.sizeOf(context),
            isMobile: true,
            child: inner ?? const SizedBox.shrink(),
          ),
          home: const NoticeCenterPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('通知中心把评论与赞排成一条时间线，点全部已读清掉未读', (tester) async {
    await pumpPage(tester);

    expect(find.byType(NoticeCard), findsNWidgets(2));
    // 新的在前：赞(3000) 比 评论(2000) 新。
    final cards = tester
        .widgetList<NoticeCard>(find.byType(NoticeCard))
        .toList();
    expect(cards.first.action, '赞了你的微博');
    expect(cards.last.action, '评论了你的微博');
    expect(cards.every((card) => card.unread), isTrue);
    expect(center.unreadCount, 2);

    await tester.tap(find.text('全部已读'));
    await tester.pumpAndSettle();
    expect(center.unreadCount, 0);
    final seen = tester
        .widgetList<NoticeCard>(find.byType(NoticeCard))
        .toList();
    expect(seen.every((card) => !card.unread), isTrue);
    // 全部读完后入口按钮消失。
    expect(find.text('全部已读'), findsNothing);
  });

  testWidgets('胶囊按类型筛选', (tester) async {
    await pumpPage(tester);
    expect(find.byType(NoticeCard), findsNWidgets(2));

    await tester.tap(find.text('评论'));
    await tester.pumpAndSettle();
    expect(find.byType(NoticeCard), findsOneWidget);
    expect(
      tester.widget<NoticeCard>(find.byType(NoticeCard)).action,
      '评论了你的微博',
    );

    await tester.tap(find.text('赞'));
    await tester.pumpAndSettle();
    expect(find.byType(NoticeCard), findsOneWidget);
    expect(
      tester.widget<NoticeCard>(find.byType(NoticeCard)).action,
      '赞了你的微博',
    );
  });

  testWidgets('一条都没有时给空态', (tester) async {
    final empty = NoticeCenter(
      repo: repo,
      settings: settings,
      store: store,
      commentLoader: ({required force}) async => const NoticeBatch<Comment>([]),
      likeLoader: ({required force}) async => const NoticeBatch<LikeNotice>([]),
    );
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: settings),
          Provider.value(value: store),
          ChangeNotifierProvider.value(value: tags),
          ChangeNotifierProvider.value(value: repo),
          ChangeNotifierProvider.value(value: empty),
        ],
        child: PrismApp(
          theme: hoboTheme(brightness: Brightness.dark, accentArgb: 0),
          localizationsDelegates: HoboUiLocalizations.delegates,
          supportedLocales: const [Locale('zh', 'CN')],
          locale: const Locale('zh', 'CN'),
          builder: (context, inner) => ViewScope(
            size: MediaQuery.sizeOf(context),
            isMobile: true,
            child: inner ?? const SizedBox.shrink(),
          ),
          home: const NoticeCenterPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('还没有通知'), findsOneWidget);
  });
}
