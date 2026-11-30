import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hobo/data/follow_tags.dart';
import 'package:hobo/data/models.dart';
import 'package:hobo/data/notice_center.dart';
import 'package:hobo/data/repo.dart';
import 'package:hobo/data/settings.dart';
import 'package:hobo/data/store.dart';
import 'package:shared_preferences/shared_preferences.dart';

Comment _comment(String id, {String createdAt = '', String text = '说点什么'}) {
  return Comment(
    id: id,
    textHtml: text,
    createdAt: createdAt,
    user: User(id: 'u$id', name: '用户$id'),
    status: _status(id, '被评论的微博'),
  );
}

LikeNotice _like(String id, {String createdAt = '', Comment? comment}) {
  return LikeNotice(
    id: id,
    createdAt: createdAt,
    user: User(id: 'l$id', name: '赞我的人$id'),
    status: _status(id, '被赞的微博'),
    comment: comment,
  );
}

Status _status(String id, String text) => Status(
  id: 's$id',
  mid: 'm$id',
  textHtml: text,
  createdAt: '1000',
  source: '',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmp;
  late Settings settings;
  late Store store;
  late FollowTags tags;
  late Repo repo;
  late NoticeCenter center;

  final commentCalls = <bool>[];
  final likeCalls = <bool>[];
  var commentItems = <Comment>[];
  var likeItems = <LikeNotice>[];

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    tmp = Directory.systemTemp.createTempSync('hobo_notice_test_');
    settings = Settings(prefs);
    // 关掉自动检查：测试里不要留下待触发的定时器。
    settings.applyNotifyInterval(NotifyInterval.off);
    store = await Store.open(tmp);
    tags = FollowTags(store);
    repo = Repo(store: store, settings: settings, followTags: tags);
    repo.session = Session(
      cookie: 'SUB=token',
      uid: '42',
      savedAt: DateTime.now().millisecondsSinceEpoch,
    );
    commentCalls.clear();
    likeCalls.clear();
    commentItems = [];
    likeItems = [];
    center = NoticeCenter(
      repo: repo,
      settings: settings,
      store: store,
      commentLoader: ({required force}) async {
        commentCalls.add(force);
        return NoticeBatch<Comment>(commentItems);
      },
      likeLoader: ({required force}) async {
        likeCalls.add(force);
        return NoticeBatch<LikeNotice>(likeItems);
      },
    );
  });

  tearDown(() {
    center.dispose();
    repo.dispose();
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  test('评论与赞合成一条时间线，未读按 id 记', () async {
    commentItems = [
      _comment('1', createdAt: '1000'),
      _comment('2', createdAt: '3000'),
    ];
    likeItems = [_like('9', createdAt: '2000')];

    await center.refresh();

    expect(commentCalls, [true]);
    expect(likeCalls, [true]);
    expect(center.items.map((item) => item.id), ['c:2', 'l:9', 'c:1']);
    expect(center.unreadCount, 3);
    expect(center.unreadOf(NoticeKind.comment), 2);
    expect(center.unreadOf(NoticeKind.like), 1);
    expect(center.items.first.action, '评论了你的微博');
    expect(center.error, isNull);
  });

  test('评论被赞的那条带评论正文，点了去原微博', () async {
    likeItems = [
      _like(
        '7',
        createdAt: '5000',
        comment: _comment('3', createdAt: '4000', text: '<a>好看</a>'),
      ),
    ];
    await center.refresh();

    final item = center.items.single;
    expect(item.kind, NoticeKind.like);
    expect(item.action, '赞了你的评论');
    expect(item.html, '<a>好看</a>');
    expect(item.status?.id, 's7');
  });

  test('全部已读落盘：新建一个通知中心仍是已读', () async {
    commentItems = [_comment('1', createdAt: '1000')];
    likeItems = [_like('2', createdAt: '2000')];
    await center.refresh();
    expect(center.unreadCount, 2);

    center.markAllSeen();
    expect(center.unreadCount, 0);
    expect(center.items.map((item) => item.id), ['l:2', 'c:1']);

    final restored = NoticeCenter(
      repo: repo,
      settings: settings,
      store: store,
      commentLoader: ({required force}) async => const NoticeBatch<Comment>([]),
      likeLoader: ({required force}) async => const NoticeBatch<LikeNotice>([]),
    );
    expect(restored.items.length, 2);
    expect(restored.unreadCount, 0);
    restored.dispose();

    // 再看一遍列表：已读状态不变，也不会因为重新拉取而重复计数。
    await center.refresh();
    expect(center.unreadCount, 0);
  });

  test('新到的通知才弹横幅，已经见过的不重复提醒', () async {
    commentItems = [_comment('1', createdAt: '1000')];
    final batches = <List<NoticeItem>>[];
    center.onHeadsUp = batches.add;

    await center.refresh();
    expect(batches.length, 1);
    expect(batches.single.single.id, 'c:1');

    // 同一条再拉一次：不算新通知。
    await center.refresh();
    expect(batches.length, 1);

    commentItems = [
      _comment('1', createdAt: '1000'),
      _comment('2', createdAt: '3000'),
    ];
    await center.refresh();
    expect(batches.length, 2);
    expect(batches.last.single.id, 'c:2');
  });

  test('关掉某一类通知就不再拉它', () async {
    settings.applyNotifyComments(false);
    // 设置一改，通知中心会自己补拉一次；等它跑完再手动拉。
    await Future<void>.delayed(Duration.zero);
    likeItems = [_like('2', createdAt: '2000')];
    await center.refresh();

    expect(commentCalls, isEmpty);
    expect(likeCalls, [true, true]);
    expect(center.items.single.kind, NoticeKind.like);
  });

  test('单条已读只影响那一条', () async {
    commentItems = [
      _comment('1', createdAt: '1000'),
      _comment('2', createdAt: '2000'),
    ];
    await center.refresh();
    expect(center.isUnread('c:1'), isTrue);

    expect(center.markSeen('c:1'), isTrue);
    expect(center.isUnread('c:1'), isFalse);
    expect(center.unreadCount, 1);
    expect(center.markSeen('c:1'), isFalse);
  });

  test('退出登录后清空窗口，不再请求', () async {
    commentItems = [_comment('1', createdAt: '1000')];
    await center.refresh();
    expect(center.items, isNotEmpty);

    repo.session = null;
    await center.refresh();
    expect(center.items, isEmpty);
    expect(center.unreadCount, 0);
  });
}
