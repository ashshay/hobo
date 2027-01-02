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
import 'package:hobo/ui/theme.dart';
import 'package:hobo/ui/widgets/comment_tile.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeRepliesRepo extends Repo {
  _FakeRepliesRepo({
    required super.store,
    required super.settings,
    required super.followTags,
  });

  final calls = <({String id, bool liked})>[];
  bool fail = false;

  @override
  Future<CommentPage> commentReplies(
    String cid, {
    String uid = '',
    CommentSort sort = CommentSort.time,
    String? maxId,
    int maxIdType = 0,
    bool force = false,
  }) async {
    return const CommentPage(
      [
        Comment(
          id: 'r1',
          textHtml: '第一条楼中楼',
          user: User(id: 'u2', name: '回复甲'),
          likes: 1,
        ),
        Comment(
          id: 'r2',
          textHtml: '第二条楼中楼',
          user: User(id: 'u3', name: '回复乙'),
        ),
      ],
      '',
      0,
      2,
    );
  }

  @override
  Future<bool> likeComment(String id, {required bool liked}) async {
    calls.add((id: id, liked: liked));
    if (fail) throw Exception('服务器开小差');
    return true;
  }
}

void main() {
  late Directory tmp;
  late Settings settings;
  late Store store;
  late FollowTags tags;
  late _FakeRepliesRepo repo;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    tmp = Directory.systemTemp.createTempSync('hobo_replies_like_test_');
    settings = Settings(prefs);
    // 这组用例覆盖平铺回复行的 CommentTile；线程模式由独立用例覆盖。
    settings.applyCommentThreaded(false);
    store = await Store.open(tmp);
    tags = FollowTags(store);
    repo = _FakeRepliesRepo(store: store, settings: settings, followTags: tags);
  });

  tearDown(() {
    repo.dispose();
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  const root = Comment(
    id: 'root',
    textHtml: '顶层评论',
    user: User(id: 'u1', name: '楼主'),
    likes: 5,
    replyCount: 2,
  );

  Future<void> pumpPage(WidgetTester tester) async {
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
          localizationsDelegates: HoboUiLocalizations.delegates,
          supportedLocales: const [Locale('zh', 'CN')],
          locale: const Locale('zh', 'CN'),
          builder: (context, inner) => ViewScope(
            size: MediaQuery.sizeOf(context),
            isMobile: true,
            child: inner ?? const SizedBox.shrink(),
          ),
          home: const RepliesPage(
            statusId: 's1',
            mid: 'm1',
            comment: root,
            authorId: 'author',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  CommentTile tileAt(WidgetTester tester, int index) =>
      tester.widget<CommentTile>(find.byType(CommentTile).at(index));

  testWidgets('楼中楼与顶层评论的点赞按钮都接通，点击会乐观更新并调用接口', (tester) async {
    await pumpPage(tester);
    expect(find.byType(CommentTile), findsNWidgets(3));
    for (var i = 0; i < 3; i++) {
      expect(tileAt(tester, i).onLike, isNotNull, reason: '第 $i 个评论的赞按钮不能是空回调');
    }

    // 点第一条楼中楼（root 是第 0 个，r1 是第 1 个）的「赞」。
    await tester.tap(find.text('赞').at(1));
    await tester.pump();
    expect(repo.calls.single, (id: 'r1', liked: false));
    expect(tileAt(tester, 1).comment.liked, isTrue);
    expect(tileAt(tester, 1).comment.likes, 2);

    // 再点一次取消赞：传的是「取消前」的 liked=true。
    await tester.tap(find.text('赞').at(1));
    await tester.pump();
    expect(repo.calls.last, (id: 'r1', liked: true));
    expect(tileAt(tester, 1).comment.liked, isFalse);
    expect(tileAt(tester, 1).comment.likes, 1);

    // 顶层评论也能赞。
    await tester.tap(find.text('赞').at(0));
    await tester.pump();
    expect(repo.calls.last, (id: 'root', liked: false));
    expect(tileAt(tester, 0).comment.liked, isTrue);
    expect(tileAt(tester, 0).comment.likes, 6);
  });

  testWidgets('点赞接口失败时把楼中楼的计数和状态回滚', (tester) async {
    await pumpPage(tester);
    repo.fail = true;
    await tester.tap(find.text('赞').at(2));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(tileAt(tester, 2).comment.liked, isFalse);
    expect(tileAt(tester, 2).comment.likes, 0);
  });
}
