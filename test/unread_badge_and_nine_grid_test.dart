// 未读角标、九图折叠与「点评论直达评论区」的针对性用例。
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
import 'package:hobo/data/unread_badges.dart';
import 'package:hobo/ui/chrome.dart';
import 'package:hobo/ui/localizations.dart';
import 'package:hobo/ui/pages/detail_page.dart';
import 'package:hobo/ui/pages/replies_page.dart';
import 'package:hobo/ui/theme.dart';
import 'package:hobo/ui/widgets/comment_tile.dart';
import 'package:hobo/ui/widgets/glyphs.dart';
import 'package:hobo/ui/widgets/status_card.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

Status _statusWithPics(int count) {
  return Status.from({
    'id': '7001',
    'mid': '7001',
    'text': '十四张图的微博',
    'user': {'id': 'u1', 'screen_name': '图片博主'},
    'pics': [
      for (var i = 0; i < count; i++)
        {
          'url': 'https://wx1.sinaimg.cn/orj360/p$i.jpg',
          'large': {
            'url': 'https://wx1.sinaimg.cn/large/p$i.jpg',
            'geo': {'width': 1080, 'height': 1080},
          },
        },
    ],
  })!;
}

class _FakeBadgeRepo extends Repo {
  _FakeBadgeRepo({
    required super.store,
    required super.settings,
    required super.followTags,
  });

  List<Status> atMeItems = const [];
  List<Comment> atCommentItems = const [];
  List<MessageItem> dmItems = const [];

  @override
  Future<NoticeBatch<Status>> atMe(int page, {bool force = false}) async =>
      NoticeBatch<Status>(atMeItems);

  @override
  Future<NoticeBatch<Comment>> atComments(int page, {bool force = false}) async =>
      NoticeBatch<Comment>(atCommentItems);

  @override
  Future<List<MessageItem>> messages(int page, {bool force = false}) async =>
      dmItems;
}

class _FakeDetailRepo extends Repo {
  _FakeDetailRepo({
    required super.store,
    required super.settings,
    required super.followTags,
    required this.status,
    required this.fakeComments,
    this.fakeReplies = const [],
  });

  final Status status;
  final List<Comment> fakeComments;
  final List<Comment> fakeReplies;

  @override
  Future<Status?> detail(String id, {bool force = false}) async => status;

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
  }) async {
    return CommentPage(fakeComments, '', 0, 0);
  }

  @override
  Future<CommentPage> commentReplies(
    String cid, {
    String uid = '',
    CommentSort sort = CommentSort.time,
    String? maxId,
    int maxIdType = 0,
    bool force = false,
  }) async {
    return CommentPage(fakeReplies, '', 0, 0);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmp;
  late Settings settings;
  late Store store;
  late FollowTags tags;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    tmp = Directory.systemTemp.createTempSync('hobo_unread_badge_test_');
    settings = Settings(prefs);
    settings.applyNotifyInterval(NotifyInterval.off);
    // 本文件定位用例按平铺 CommentTile 断言目标行；线程式定位由独立用例覆盖。
    settings.applyCommentThreaded(false);
    store = await Store.open(tmp);
    tags = FollowTags(store);
  });

  tearDown(() {
    try {
      if (tmp.existsSync()) tmp.deleteSync(recursive: true);
    } on FileSystemException {
      // Windows 上挂起的异步写入可能短暂占用临时文件，忽略即可（系统会清理临时目录）。
    }
  });

  Widget host(Widget home, {List<ChangeNotifierProvider<ChangeNotifier>> extra = const []}) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: settings),
        Provider.value(value: store),
        ChangeNotifierProvider.value(value: tags),
      ],
      child: PrismApp(
        theme: hoboTheme(brightness: Brightness.light, accentArgb: 0),
        uiStyle: UiStyle.prism,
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

  group('九图折叠', () {
    testWidgets('列表里超过 9 张只摆 9 格，第九格显示 +5 且点击进详情', (tester) async {
      final status = _statusWithPics(14);
      var openedDetail = 0;
      var openedImage = 0;
      await tester.pumpWidget(
        host(
          SingleChildScrollView(
            child: SizedBox(
              width: 380,
              child: StatusCard(
                status: status,
                showActions: false,
                onOpen: () => openedDetail++,
                onImage: (_, _) => openedImage++,
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('+5'), findsOneWidget);
      // 九宫格 3 行在测试视口里可能落在屏幕外，先滚到可见再点。
      await tester.ensureVisible(find.text('+5'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('+5'));
      await tester.pump();
      expect(openedDetail, 1, reason: '点 +N 应进微博详情看全部');
      expect(openedImage, 0, reason: '点 +N 不应进看图页');
    });

    testWidgets('详情页（detail: true）不折叠，也不显示 +N 遮罩', (tester) async {
      final status = _statusWithPics(14);
      await tester.pumpWidget(
        host(
          SingleChildScrollView(
            child: SizedBox(
              width: 380,
              child: StatusCard(
                status: status,
                detail: true,
                showActions: false,
                onImage: (_, _) {},
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('+5'), findsNothing);
    });
  });

  group('未读角标', () {
    test('底栏 / 胶囊文案格式', () {
      expect(UnreadBadges.badgeText(0), '');
      expect(UnreadBadges.badgeText(7), '7');
      expect(UnreadBadges.badgeText(120), '99+');
      expect(UnreadBadges.tabLabel('评论', 0), '评论');
      expect(UnreadBadges.tabLabel('评论', 3), '评论 3');
    });

    test('总未读 = @我 + 评论 + 赞 + 私信，#我 进页后清零并落盘', () async {
      final repo = _FakeBadgeRepo(
        store: store,
        settings: settings,
        followTags: tags,
      );
      repo.session = Session(
        cookie: 'SUB=token',
        uid: '42',
        savedAt: 1000,
      );
      final comment = Comment(
        id: 'c1',
        textHtml: '评论一下',
        createdAt: '3000',
        user: const User(id: 'u1', name: '甲'),
        status: _statusWithPics(1),
      );
      final like = LikeNotice(
        id: 'l1',
        createdAt: '2000',
        user: const User(id: 'u2', name: '乙'),
        status: _statusWithPics(1),
      );
      repo.atMeItems = [_statusWithPics(1)];
      repo.atCommentItems = [comment];
      repo.dmItems = [
        const MessageItem(
          id: 'm1',
          text: '在吗',
          createdAt: '1000',
          unread: 2,
          user: User(id: 'u3', name: '丙'),
        ),
        const MessageItem(
          id: 'm2',
          text: '已读会话',
          createdAt: '900',
          unread: 0,
          user: User(id: 'u4', name: '丁'),
        ),
      ];

      final center = NoticeCenter(
        repo: repo,
        settings: settings,
        store: store,
        commentLoader: ({required force}) async =>
            NoticeBatch<Comment>([comment]),
        likeLoader: ({required force}) async => NoticeBatch<LikeNotice>([like]),
      );
      await center.refresh();
      final badges = UnreadBadges(
        repo: repo,
        settings: settings,
        store: store,
        notices: center,
      );
      await pumpEventQueue();

      expect(badges.atMe, 2, reason: '一条 @微博 + 一条 @评论');
      expect(badges.comment, 1);
      expect(badges.like, 1);
      expect(badges.dm, 1, reason: '只数有未读的会话');
      expect(badges.messageTotal, 5);

      // 读完通知（全部已读）后，顶栏胶囊 / 底栏角标依赖的计数必须立刻通知界面重建，
      // 不能被 refresh() 的 25 秒节流吞掉。
      var badgeNotified = 0;
      void onBadgeChanged() => badgeNotified++;
      badges.addListener(onBadgeChanged);
      expect(center.markKindSeen(NoticeKind.like), isTrue);
      expect(badges.like, 0);
      expect(badges.comment, 1, reason: '只看赞分栏时不应清掉评论未读');
      center.markAllSeen();
      expect(badges.comment, 0);
      expect(badges.like, 0);
      expect(badgeNotified, greaterThan(0), reason: '通知已读后必须通知监听者');
      expect(badges.messageTotal, 3, reason: '@我 2 + 私信 1，评论与赞清零');
      badges.removeListener(onBadgeChanged);

      badges.markAtMeSeen();
      await pumpEventQueue();
      expect(badges.atMe, 0);
      expect(store.badgeState('42')['seen'], isNotEmpty);

      // 重新构造（模拟重启）：@我 已读要从本地恢复，不会又亮回来。
      final restored = UnreadBadges(
        repo: repo,
        settings: settings,
        store: store,
        notices: center,
      );
      await pumpEventQueue();
      expect(restored.atMe, 0);

      restored.dispose();
      badges.dispose();
      center.dispose();
      repo.dispose();
      // 等落盘队列写完再结束，避免临时目录被占用（普通 test 里可以真实等待 IO）。
      await store.flushWrites();
    });
  });

  group('点评论直达评论区', () {
    testWidgets('focusComments 打开详情会滚到评论区顶部', (tester) async {
      final longText = List.filled(40, '这是一段很长很长的正文，用来把评论区推到屏幕外面去。').join('\n');
      final status = Status.from({
        'id': '5001',
        'mid': '5001',
        'text': longText,
        'user': {'id': 'u1', 'screen_name': '长文博主'},
        'comments_count': 3,
      })!;
      final comments = [
        for (var i = 0; i < 3; i++)
          Comment(
            id: 'c$i',
            textHtml: '第 $i 条评论',
            createdAt: '1000',
            user: User(id: 'cu$i', name: '评论者$i'),
            status: status,
          ),
      ];
      final repo = _FakeDetailRepo(
        store: store,
        settings: settings,
        followTags: tags,
        status: status,
        fakeComments: comments,
      );

      Future<double> scrollAfterOpen({required bool focusComments}) async {
        await tester.pumpWidget(
          MultiProvider(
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
              uiStyle: UiStyle.prism,
              localizationsDelegates: HoboUiLocalizations.delegates,
              supportedLocales: const [Locale('zh', 'CN')],
              locale: const Locale('zh', 'CN'),
              builder: (context, inner) => ViewScope(
                size: MediaQuery.sizeOf(context),
                isMobile: true,
                child: inner ?? const SizedBox.shrink(),
              ),
              home: DetailPage(
                key: ValueKey(focusComments),
                statusId: '5001',
                mid: '5001',
                focusComments: focusComments,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        // 首屏评论晚一拍返回，再走一轮让滚动动画（240ms）跑完。
        await tester.pumpAndSettle();
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pumpAndSettle();
        final scrollable = tester.state<ScrollableState>(
          find.byType(Scrollable).first,
        );
        return scrollable.position.pixels;
      }

      final plain = await scrollAfterOpen(focusComments: false);
      expect(plain, 0, reason: '普通进入详情停在正文顶部');

      final focused = await scrollAfterOpen(focusComments: true);
      expect(focused, greaterThan(0), reason: '点评论进来应滚到评论区');
      expect(find.text('共 3 条评论'), findsOneWidget);

      // 期望：评论 / 转发 / 赞 胶囊贴在顶栏下沿（不被顶栏盖住），第一条评论完整露出。
      final barBottom = tester.element(find.byType(DetailPage)).appBarInset;
      final capsuleTop = tester.getTopLeft(find.text('评论 3')).dy;
      expect(capsuleTop, greaterThanOrEqualTo(barBottom - 0.5),
          reason: '胶囊不能被顶栏遮住');
      expect(capsuleTop, lessThan(barBottom + 40), reason: '胶囊就在顶栏正下方');
      final firstCommentTop = tester
          .getTopLeft(find.textContaining('第 0 条评论', findRichText: true))
          .dy;
      expect(firstCommentTop, greaterThanOrEqualTo(barBottom),
          reason: '第一条评论不能被顶栏遮挡');

      repo.dispose();
    });
  });

  testWidgets('focusCommentId 打开详情会滚到对应评论位置', (tester) async {
    final longText = List.filled(40, '这是一段很长很长的正文，用来把评论区推到屏幕外面去。').join('\n');
    final status = Status.from({
      'id': '5002',
      'mid': '5002',
      'text': longText,
      'user': {'id': 'u1', 'screen_name': '长文博主'},
      'comments_count': 20,
    })!;
    final comments = [
      for (var i = 0; i < 20; i++)
        Comment(
          id: 'c$i',
          textHtml: '第 $i 条评论',
          createdAt: '1000',
          user: User(id: 'cu$i', name: '评论者$i'),
          status: status,
        ),
    ];
    final repo = _FakeDetailRepo(
      store: store,
      settings: settings,
      followTags: tags,
      status: status,
      fakeComments: comments,
    );

    await tester.pumpWidget(
      MultiProvider(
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
          uiStyle: UiStyle.prism,
          localizationsDelegates: HoboUiLocalizations.delegates,
          supportedLocales: const [Locale('zh', 'CN')],
          locale: const Locale('zh', 'CN'),
          builder: (context, inner) => ViewScope(
            size: MediaQuery.sizeOf(context),
            isMobile: true,
            child: inner ?? const SizedBox.shrink(),
          ),
          home: const DetailPage(
            key: ValueKey('focus-comment'),
            statusId: '5002',
            mid: '5002',
            focusCommentId: 'c12',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();

    final pixels = tester
        .state<ScrollableState>(find.byType(Scrollable).first)
        .position
        .pixels;
    expect(pixels, greaterThan(0), reason: '应滚到目标评论');
    final barBottom = tester.element(find.byType(DetailPage)).appBarInset;
    final targetTile = find.ancestor(
      of: find.textContaining('第 12 条评论', findRichText: true),
      matching: find.byType(CommentTile),
    );
    final tileTop = tester.getTopLeft(targetTile.first).dy;
    expect(tileTop, greaterThanOrEqualTo(barBottom - 0.5),
        reason: '目标评论不能被顶栏遮挡');
    expect(tileTop, lessThan(barBottom + 12), reason: '目标评论楼块就贴在顶栏下方');
    final earlierTop = tester
        .getTopLeft(find.textContaining('第 0 条评论', findRichText: true))
        .dy;
    expect(earlierTop, lessThan(barBottom), reason: '排在前面的评论已经滚到顶栏上方');

    repo.dispose();
  });

  testWidgets('楼中楼页面「全部回复」行显示查看原微博并可跳转原微博详情', (tester) async {
    final status = Status.from({
      'id': '5004',
      'mid': '5004',
      'text': '原微博正文',
      'user': {'id': 'u1', 'screen_name': '博主'},
      'comments_count': 2,
    })!;
    final root = Comment(
      id: 'c0',
      textHtml: '第一层评论',
      createdAt: '1000',
      user: User(id: 'u2', name: '层主'),
      status: status,
    );
    final repo = _FakeDetailRepo(
      store: store,
      settings: settings,
      followTags: tags,
      status: status,
      fakeComments: [root],
      fakeReplies: [
        Comment(
          id: 'r0',
          rootId: 'c0',
          textHtml: '楼中楼回复',
          createdAt: '1000',
          user: User(id: 'u3', name: '回复者'),
        ),
      ],
    );

    await tester.pumpWidget(
      MultiProvider(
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
          uiStyle: UiStyle.prism,
          localizationsDelegates: HoboUiLocalizations.delegates,
          supportedLocales: const [Locale('zh', 'CN')],
          locale: const Locale('zh', 'CN'),
          builder: (context, inner) => ViewScope(
            size: MediaQuery.sizeOf(context),
            isMobile: true,
            child: inner ?? const SizedBox.shrink(),
          ),
          home: RepliesPage(
            key: const ValueKey('replies-view-original'),
            statusId: '5004',
            mid: '5004',
            comment: root,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final link = find.text('查看原微博');
    expect(link, findsOneWidget);
    // 与「全部回复」在同一行。
    final headerRow = find.ancestor(
      of: find.text('全部回复'),
      matching: find.byType(Row),
    );
    expect(
      find.descendant(of: headerRow.first, matching: link),
      findsOneWidget,
      reason: '查看原微博应和「全部回复」在同一行',
    );

    await tester.tap(link);
    await tester.pumpAndSettle();
    expect(find.byType(DetailPage), findsOneWidget, reason: '点击应打开原微博详情');
    expect(find.text('原微博正文', findRichText: true), findsWidgets);

    repo.dispose();
  });

  testWidgets('从通知直达楼中楼：回源补全楼层并定位目标回复', (tester) async {
    final status = Status.from({
      'id': '5005',
      'mid': '5005',
      'text': '直达楼中楼测试',
      'user': {'id': 'u1', 'screen_name': '博主'},
      'comments_count': 1,
    })!;
    final root = Comment(
      id: 'c0',
      textHtml: '楼层正文内容',
      createdAt: '1000',
      user: User(id: 'u2', name: '层主'),
      status: status,
      replyCount: 30,
    );
    final replies = [
      for (var i = 0; i < 30; i++)
        Comment(
          id: 'r$i',
          rootId: 'c0',
          textHtml: '第 $i 条回复',
          createdAt: '1000',
          user: User(id: 'ru$i', name: '回复者$i'),
        ),
    ];
    final repo = _FakeDetailRepo(
      store: store,
      settings: settings,
      followTags: tags,
      status: status,
      fakeComments: [root],
      fakeReplies: replies,
    );

    await tester.pumpWidget(
      MultiProvider(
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
          uiStyle: UiStyle.prism,
          localizationsDelegates: HoboUiLocalizations.delegates,
          supportedLocales: const [Locale('zh', 'CN')],
          locale: const Locale('zh', 'CN'),
          builder: (context, inner) => ViewScope(
            size: MediaQuery.sizeOf(context),
            isMobile: true,
            child: inner ?? const SizedBox.shrink(),
          ),
          // 通知点楼中楼回复：直接打开楼中楼，楼层评论只是带 id 的占位。
          home: const RepliesPage(
            key: ValueKey('replies-direct'),
            statusId: '5005',
            mid: '5005',
            comment: Comment(id: 'c0'),
            focusReplyId: 'r12',
            resolveRoot: true,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();

    final scrollable = tester.state<ScrollableState>(
      find.byType(Scrollable).first,
    );
    expect(scrollable.position.pixels, greaterThan(0), reason: '应滚到目标回复');
    final barBottom = tester.element(find.byType(RepliesPage)).appBarInset;
    final targetTile = find.ancestor(
      of: find.textContaining('第 12 条回复', findRichText: true),
      matching: find.byType(CommentTile),
    );
    final tileTop = tester.getTopLeft(targetTile.first).dy;
    expect(tileTop, greaterThanOrEqualTo(barBottom - 0.5),
        reason: '目标回复不能被顶栏遮挡');
    expect(tileTop, lessThan(barBottom + 12), reason: '目标回复就贴在顶栏下方');

    // 滚回顶部：楼层评论已从接口回源补全（滚动时它被 Sliver 回收了）。
    scrollable.position.jumpTo(0);
    await tester.pumpAndSettle();
    expect(
      find.textContaining('楼层正文内容', findRichText: true),
      findsOneWidget,
      reason: '楼层评论应从接口回源补全',
    );

    repo.dispose();
  });

  testWidgets('楼中楼回复通知：打开楼层并滚到对应回复位置', (tester) async {
    final status = Status.from({
      'id': '5003',
      'mid': '5003',
      'text': '楼中楼定位测试',
      'user': {'id': 'u1', 'screen_name': '博主'},
      'comments_count': 5,
    })!;
    final root = Comment(
      id: 'c0',
      textHtml: '第一层评论',
      createdAt: '1000',
      user: User(id: 'u2', name: '层主'),
      status: status,
      replyCount: 30,
    );
    final comments = [root];
    final replies = [
      for (var i = 0; i < 30; i++)
        Comment(
          id: 'r$i',
          rootId: 'c0',
          textHtml: '第 $i 条回复',
          createdAt: '1000',
          user: User(id: 'ru$i', name: '回复者$i'),
        ),
    ];
    final repo = _FakeDetailRepo(
      store: store,
      settings: settings,
      followTags: tags,
      status: status,
      fakeComments: comments,
      fakeReplies: replies,
    );

    await tester.pumpWidget(
      MultiProvider(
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
          uiStyle: UiStyle.prism,
          localizationsDelegates: HoboUiLocalizations.delegates,
          supportedLocales: const [Locale('zh', 'CN')],
          locale: const Locale('zh', 'CN'),
          builder: (context, inner) => ViewScope(
            size: MediaQuery.sizeOf(context),
            isMobile: true,
            child: inner ?? const SizedBox.shrink(),
          ),
          home: const DetailPage(
            key: ValueKey('focus-reply'),
            statusId: '5003',
            mid: '5003',
            focusCommentId: 'r12',
            focusRootCommentId: 'c0',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();

    expect(find.byType(RepliesPage), findsOneWidget,
        reason: '回复通知应打开所属楼层的楼中楼');
    final scrollable = tester.state<ScrollableState>(
      find
          .descendant(
            of: find.byType(RepliesPage),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    expect(scrollable.position.pixels, greaterThan(0), reason: '应滚到目标回复');
    final barBottom = tester.element(find.byType(RepliesPage)).appBarInset;
    final targetTile = find.ancestor(
      of: find.textContaining('第 12 条回复', findRichText: true),
      matching: find.byType(CommentTile),
    );
    final tileTop = tester.getTopLeft(targetTile.first).dy;
    expect(tileTop, greaterThanOrEqualTo(barBottom - 0.5),
        reason: '目标回复不能被顶栏遮挡');
    expect(tileTop, lessThan(barBottom + 12), reason: '目标回复就贴在顶栏下方');

    repo.dispose();
  });

  testWidgets('底栏消息按钮显示未读角标', (tester) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(412, 915);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      PrismApp(
        theme: hoboTheme(brightness: Brightness.light, accentArgb: 0),
        home: AdaptiveLayoutScope(
          layout: AdaptiveLayout.phone,
          child: ViewScope(
            size: const Size(412, 915),
            isMobile: true,
            child: AdaptiveShellScaffold(
              body: const SizedBox.expand(),
              destinations: const [
                NavigationDockDestination(glyph: HoboGlyphs.home, label: '微博'),
                NavigationDockDestination(glyph: HoboGlyphs.explore, label: '发现'),
                NavigationDockDestination(
                  glyph: HoboGlyphs.messages,
                  label: '消息',
                  badge: '7',
                ),
                NavigationDockDestination(glyph: HoboGlyphs.person, label: '我'),
              ],
              selectedIndex: 0,
              onSelected: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('7'), findsOneWidget);
  });
}
