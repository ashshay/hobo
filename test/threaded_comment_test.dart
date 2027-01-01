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
import 'package:hobo/ui/pages/replies_page.dart';
import 'package:hobo/ui/pages/settings_comment_page.dart';
import 'package:hobo/ui/theme.dart';
import 'package:hobo/ui/widgets/comment_tile.dart';
import 'package:hobo/ui/widgets/threaded_comment.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeThreadRepo extends Repo {
  _FakeThreadRepo({
    required super.store,
    required super.settings,
    required super.followTags,
    required this.pages,
  });

  final List<CommentPage> pages;
  final List<String> replyCalls = [];

  @override
  bool hasSession() => true;

  @override
  Future<CommentPage> commentReplies(
    String cid, {
    String uid = '',
    String? maxId,
    int maxIdType = 0,
    bool force = false,
  }) async {
    if (maxId == null || maxId.isEmpty) {
      return pages.isEmpty ? const CommentPage([], '', 0) : pages.first;
    }
    return const CommentPage([], '', 0);
  }

  @override
  Future<Comment> replyComment(
    String id,
    String mid,
    String cid,
    String text, {
    bool alsoRepost = false,
    String picId = '',
  }) async {
    replyCalls.add(cid);
    return Comment(
      id: 'new-reply',
      textHtml: text,
      user: const User(id: 'me', name: '我'),
      createdAt: '50',
    );
  }
}

const _rootAuthor = User(id: 'lz', name: '楼主');
const _u1 = User(id: 'u1', name: '甲');
const _u2 = User(id: 'u2', name: '乙');

Future<
  ({
    Settings settings,
    Store store,
    FollowTags tags,
    _FakeThreadRepo repo,
    Directory dir,
  })
>
_env({List<CommentPage> pages = const []}) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final settings = Settings(prefs);
  final dir = Directory.systemTemp.createTempSync('hobo_threaded_test_');
  final store = await Store.open(dir);
  final tags = FollowTags(store);
  final repo = _FakeThreadRepo(
    store: store,
    settings: settings,
    followTags: tags,
    pages: pages,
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

const _root = Comment(
  id: 'root',
  textHtml: '主评',
  user: _rootAuthor,
  replyCount: 3,
);

const _threadPage = CommentPage(
  [
    Comment(id: 'r1', textHtml: '第一条分支', user: _u1, createdAt: '10'),
    Comment(
      id: 'r1-1',
      textHtml: '第二层回复',
      user: _u2,
      createdAt: '20',
      reply: Comment(id: 'r1', user: _u1),
    ),
    Comment(
      id: 'r1-1-1',
      textHtml: '第三层回复',
      user: _rootAuthor,
      createdAt: '30',
      reply: Comment(id: 'r1-1', user: _u2),
    ),
  ],
  '',
  0,
  3,
);

void main() {
  testWidgets('多轨竖线折叠上层分支、点击本体折叠自身与展开恢复', (tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final env = (await tester.runAsync(
      () => _env(pages: const [_threadPage]),
    ))!;
    await tester.pumpWidget(
      _wrap(
        settings: env.settings,
        store: env.store,
        tags: env.tags,
        repo: env.repo,
        home: const RepliesPage(
          statusId: 's1',
          mid: 'm1',
          comment: _root,
          authorId: 'author',
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(ThreadedCommentTile), findsNWidgets(3));
    expect(find.text('第一条分支'), findsOneWidget);
    expect(find.text('第二层回复'), findsOneWidget);
    expect(find.text('第三层回复'), findsOneWidget);

    // 点击第三层左侧属于 r1 的第 0 列祖先竖线 → 整棵 r1 分支折叠并显示 +2 徽标。
    await tester.tap(find.byKey(const ValueKey('thread-rail-r1-col-0')).last);
    await tester.pumpAndSettle();
    expect(find.text('第二层回复'), findsNothing);
    expect(find.text('第三层回复'), findsNothing);
    expect(find.text('+2'), findsOneWidget);

    await tester.tap(find.text('+2'));
    await tester.pumpAndSettle();
    expect(find.text('第二层回复'), findsOneWidget);
    expect(find.text('第三层回复'), findsOneWidget);

    // 点击第二层本体折叠自身。
    await tester.tap(find.text('第二层回复'));
    await tester.pumpAndSettle();
    expect(find.text('第三层回复'), findsNothing);
    expect(find.text('+1'), findsOneWidget);
  });

  testWidgets('线程/平铺可一键切换并落盘设置', (tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final env = (await tester.runAsync(
      () => _env(pages: const [_threadPage]),
    ))!;
    await tester.pumpWidget(
      _wrap(
        settings: env.settings,
        store: env.store,
        tags: env.tags,
        repo: env.repo,
        home: const RepliesPage(statusId: 's1', mid: 'm1', comment: _root),
      ),
    );
    await tester.pumpAndSettle();
    expect(env.settings.commentThreaded, isTrue);
    expect(find.byType(ThreadedCommentTile), findsNWidgets(3));

    await tester.tap(find.byKey(const ValueKey('toggle-threaded-comments')));
    await tester.pumpAndSettle();
    expect(env.settings.commentThreaded, isFalse);
    expect(find.byType(ThreadedCommentTile), findsNothing);
    expect(find.byType(CommentTile), findsNWidgets(4));

    await tester.tap(find.byKey(const ValueKey('toggle-threaded-comments')));
    await tester.pumpAndSettle();
    expect(env.settings.commentThreaded, isTrue);
    expect(find.byType(ThreadedCommentTile), findsNWidgets(3));
  });

  testWidgets('设置页支持切换线程式/平铺并实时预览', (tester) async {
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
        home: const SettingsCommentPage(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('楼中楼排布'), findsOneWidget);
    expect(find.text('线程式'), findsOneWidget);
    expect(find.text('平铺'), findsOneWidget);
    expect(find.text('卡片 · 线程楼中楼'), findsOneWidget);
    expect(find.byType(ThreadedPreviewList), findsOneWidget);

    await tester.tap(find.text('平铺'));
    await tester.pumpAndSettle();
    expect(env.settings.commentThreaded, isFalse);
    expect(find.text('卡片 · 平铺楼中楼'), findsOneWidget);
    expect(find.byType(ThreadedPreviewList), findsNothing);

    await tester.tap(find.text('融合'));
    await tester.pumpAndSettle();
    expect(env.settings.commentStyle, CommentStyle.merged);
    expect(find.text('融合 · 平铺楼中楼'), findsOneWidget);
  });

  testWidgets('回复某条子回复时发送给该节点，并原地插回父节点下方', (tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final env = (await tester.runAsync(
      () => _env(pages: const [_threadPage]),
    ))!;
    await tester.pumpWidget(
      _wrap(
        settings: env.settings,
        store: env.store,
        tags: env.tags,
        repo: env.repo,
        home: const RepliesPage(statusId: 's1', mid: 'm1', comment: _root),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('threaded-comment-r1')),
        matching: find.text('回复'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsOneWidget);

    await tester.enterText(find.byType(TextField), '插到第一分支下面');
    await tester.pump();
    await tester.tap(find.widgetWithText(PressSurface, '回复').last);
    await tester.pumpAndSettle();

    expect(env.repo.replyCalls.last, 'r1');
    final newTile = tester.widget<ThreadedCommentTile>(
      find.byKey(const ValueKey('threaded-comment-new-reply')),
    );
    expect(newTile.item.depth, 1);
    expect(newTile.item.ancestorIds, ['r1']);
  });

  testWidgets('通知定位在深层线程列表中仍会滚到目标回复', (tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final page = CommentPage(
      [
        for (var i = 0; i < 30; i++)
          Comment(
            id: 'r$i',
            textHtml: '第 $i 条回复',
            user: User(id: 'ru$i', name: '回复者 $i'),
            createdAt: '${1000 + i}',
          ),
      ],
      '',
      0,
      30,
    );
    final env = (await tester.runAsync(() => _env(pages: [page])))!;
    await tester.pumpWidget(
      _wrap(
        settings: env.settings,
        store: env.store,
        tags: env.tags,
        repo: env.repo,
        home: const RepliesPage(
          statusId: 's1',
          mid: 'm1',
          comment: Comment(
            id: 'root',
            textHtml: '主评',
            user: _rootAuthor,
            replyCount: 30,
          ),
          focusReplyId: 'r12',
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();

    final scrollable = tester.state<ScrollableState>(
      find
          .descendant(
            of: find.byType(RepliesPage),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    expect(scrollable.position.pixels, greaterThan(0));
    expect(find.byKey(const ValueKey('threaded-comment-r12')), findsOneWidget);
  });
}
