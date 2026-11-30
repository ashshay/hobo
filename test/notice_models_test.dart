// 消息中心四类通知的解析，用真实接口返回的样本钉住字段。
//
// 样本取自 `GET https://m.weibo.cn/message/{mentionsAt,mentionsCmt,cmt,attitude}?page=N`
// （每条各留一项），放在 test/fixtures/，跑测试不联网。
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hobo/data/json.dart';
import 'package:hobo/data/models.dart';
import 'package:hobo/ui/localizations.dart';
import 'package:hobo/ui/theme.dart';
import 'package:hobo/ui/widgets/notice_card.dart';
import 'package:hobo/ui/widgets/notice_list.dart';
import 'package:prism_ui/prism_ui.dart';

Widget _host(Widget child) {
  return PrismApp(
    theme: hoboTheme(brightness: Brightness.light, accentArgb: 0),
    localizationsDelegates: HoboUiLocalizations.delegates,
    supportedLocales: const [Locale('zh', 'CN')],
    locale: const Locale('zh', 'CN'),
    builder: (context, inner) => ViewScope(
      size: MediaQuery.sizeOf(context),
      isMobile: true,
      child: inner ?? const SizedBox.shrink(),
    ),
    home: child,
  );
}

Map<String, dynamic> _json(String raw) {
  final decoded = jsonDecode(raw) as Map;
  return {for (final e in decoded.entries) e.key.toString(): e.value};
}

Map<String, dynamic> _fixture(String name) {
  final raw = File('test/fixtures/$name').readAsStringSync();
  final decoded = jsonDecode(raw) as Map;
  return {for (final e in decoded.entries) e.key.toString(): e.value};
}

Map<String, dynamic> _firstItem(String name) {
  final arr = _fixture(name).arr('data');
  expect(arr, isNotNull, reason: '$name 的 data 应该是数组');
  final item = jObj(arr!.first);
  expect(item, isNotNull);
  return item!;
}

void main() {
  test('@我的微博：每条就是一条完整微博', () {
    final status = Status.from(_firstItem('notice_at_me.json'));
    expect(status, isNotNull);
    expect(status!.id, isNotEmpty);
    expect(status.textHtml, isNotEmpty);
    expect(status.plainText, isNot(contains('<a ')), reason: '纯文本里不该留标签');
    expect(status.user?.name, isNotEmpty);
    expect(status.user?.id, isNotEmpty);
  });

  test('收到的评论：带出评论正文和被评论的那条微博', () {
    final comment = Comment.from(
      _firstItem('notice_comment.json'),
      withStatus: true,
    );
    expect(comment, isNotNull);
    expect(comment!.id, isNotEmpty);
    expect(comment.user?.name, isNotEmpty);
    expect(comment.plainText, isNotEmpty);
    expect(comment.status, isNotNull, reason: '通知卡片要显示被评论的微博');
    expect(comment.status!.plainText, isNotEmpty);
    expect(comment.status!.id, isNotEmpty);
  });

  test('收到的赞：带出点赞人和被赞的微博', () {
    final notice = LikeNotice.from(_firstItem('notice_like.json'));
    expect(notice, isNotNull);
    expect(notice!.id, isNotEmpty);
    expect(notice.user?.name, isNotEmpty);
    expect(notice.status, isNotNull);
    expect(notice.status!.plainText, isNotEmpty);
    expect(notice.createdAt, isNotEmpty);
  });

  test('翻到底：data 是 false，不当作空数组', () {
    final root = _fixture('notice_end.json');
    expect(root.intOf('ok'), 1);
    // Repo 就是按「不是数组」判定到底的，别改成判长度。
    expect(root.arr('data'), isNull);
    expect(root.opt('data'), isFalse);
  });

  group('桌面端收到的赞（含评论被赞）', () {
    test('parseDesktopLikesPage 同时解析评论被赞与微博被赞，并带出 next_cursor', () {
      final batch = parseDesktopLikesPage(
        _json('''
      {
        "ok": 1,
        "data": {
          "next_cursor": 5003052006246355,
          "attitudes": [
            {
              "id": 5370001000000001,
              "idStr": "5370001000000001",
              "created_at": "Mon Nov 30 20:10:00 +0800 2026",
              "source": "<a href=\\"http://weibo.com/\\">iPhone</a>",
              "user": {"id": 1001, "screen_name": "点赞路人"},
              "comment": {
                "id": 5370000999000001,
                "idstr": "5370000999000001",
                "text": "这条说得太对了",
                "user": {"id": 2001, "screen_name": "我自己"},
                "status": {
                  "id": "5370000888000001",
                  "mid": "5370000888000001",
                  "text": "原微博正文内容",
                  "user": {"id": 3001, "screen_name": "原博主"}
                }
              }
            },
            {
              "id": 5370001000000002,
              "idStr": "5370001000000002",
              "created_at": "Mon Nov 30 19:00:00 +0800 2026",
              "user": {"id": 1002, "screen_name": "好友甲"},
              "status": {
                "id": "5370000777000002",
                "mid": "5370000777000002",
                "text": "我自己发的微博",
                "user": {"id": 2001, "screen_name": "我自己"}
              }
            }
          ]
        }
      }
      '''),
      );

      expect(batch.hasMore, isTrue);
      expect(batch.nextCursor, '5003052006246355');
      expect(batch.items.length, 2);

      final commentLike = batch.items[0];
      expect(commentLike.id, '5370001000000001');
      expect(commentLike.isCommentLike, isTrue);
      expect(commentLike.user?.name, '点赞路人');
      expect(commentLike.comment?.id, '5370000999000001');
      expect(commentLike.comment?.plainText, '这条说得太对了');
      expect(commentLike.targetStatus?.id, '5370000888000001');
      expect(commentLike.targetStatus?.user?.name, '原博主');

      final statusLike = batch.items[1];
      expect(statusLike.isCommentLike, isFalse);
      expect(statusLike.comment, isNull);
      expect(statusLike.targetStatus?.id, '5370000777000002');
      expect(statusLike.targetStatus?.plainText, '我自己发的微博');
    });

    test('被赞的评论已删除（无 id）时仍识别为评论被赞', () {
      final notice = LikeNotice.from(
        _json('''
      {
        "id": "5370001000000003",
        "created_at": "Mon Nov 30 18:00:00 +0800 2026",
        "user": {"id": 1003, "screen_name": "点赞人"},
        "comment": {
          "deleted": 1,
          "text": "抱歉，此评论已被删除"
        }
      }
      '''),
      );

      expect(notice, isNotNull);
      expect(notice!.isCommentLike, isTrue);
      expect(notice.comment?.plainText, '抱歉，此评论已被删除');
      expect(notice.targetStatus, isNull);
    });

    test('next_cursor 为 0 或与当前游标相同时收尾，不死循环', () {
      final endByZero = parseDesktopLikesPage(
        _json('''
      {
        "ok": 1,
        "data": {
          "next_cursor": 0,
          "attitudes": [
            {
              "id": "1",
              "user": {"id": 1, "screen_name": "a"},
              "status": {"id": "10", "text": "t"}
            }
          ]
        }
      }
      '''),
      );
      expect(endByZero.items.length, 1);
      expect(endByZero.hasMore, isFalse);
      expect(endByZero.nextCursor, isNull);

      final endByRepeat = parseDesktopLikesPage(
        _json('''
      {
        "ok": 1,
        "data": {
          "next_cursor": "999",
          "attitudes": [
            {
              "id": "2",
              "user": {"id": 1, "screen_name": "a"},
              "status": {"id": "10", "text": "t"}
            }
          ]
        }
      }
      '''),
        currentCursor: '999',
      );
      expect(endByRepeat.hasMore, isFalse);
      expect(endByRepeat.nextCursor, isNull);
    });

    testWidgets('NoticeList 游标翻页渲染评论被赞与微博被赞，滚到底按 nextCursor 续页', (
      tester,
    ) async {
      final seenCursors = <String?>[];
      const parentStatus = Status(
        id: '7001',
        mid: '7001',
        textHtml: '原微博正文',
        createdAt: '',
        source: '',
        user: User(id: '3001', name: '原博主'),
      );
      final page1 = [
        for (var i = 0; i < 8; i++)
          LikeNotice(
            id: 'c_$i',
            user: User(id: 'u_$i', name: '点赞人$i'),
            comment: Comment(
              id: 'cm_$i',
              textHtml: '我的评论内容 $i',
              status: parentStatus,
            ),
            status: parentStatus,
          ),
      ];
      final page2 = [
        const LikeNotice(
          id: 's_end',
          user: User(id: 'u_end', name: '第二页点赞人'),
          status: Status(
            id: '7002',
            mid: '7002',
            textHtml: '第二页被赞微博',
            createdAt: '',
            source: '',
            user: User(id: '2001', name: '我自己'),
          ),
        ),
      ];

      await tester.pumpWidget(
        _host(
          NoticeList<LikeNotice>(
            cursorLoader: (page, {cursor, required force}) async {
              seenCursors.add(cursor);
              if (page == 1) {
                return NoticeBatch<LikeNotice>(
                  page1,
                  hasMore: true,
                  nextCursor: 'cursor_page_2',
                );
              }
              return NoticeBatch<LikeNotice>(page2, hasMore: false);
            },
            keyOf: (n) => n.id,
            emptyTitle: '空',
            itemBuilder: (context, notice) => NoticeCard(
              user: notice.user,
              action: notice.isCommentLike ? '赞了你的评论' : '赞了你的微博',
              createdAt: notice.createdAt,
              html: notice.comment?.textHtml ?? '',
              status: notice.targetStatus,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(seenCursors, [null]);
      expect(find.text('赞了你的评论'), findsWidgets);
      expect(find.text('我的评论内容 0'), findsOneWidget);
      expect(find.text('原微博正文'), findsWidgets);

      // 滚到底触发续页，验证带上上一页返回的 cursor_page_2。
      await tester.drag(find.byType(ListView), const Offset(0, -2400));
      await tester.pumpAndSettle();

      expect(seenCursors, [null, 'cursor_page_2']);
      expect(find.text('赞了你的微博'), findsOneWidget);
      expect(find.text('第二页被赞微博'), findsOneWidget);
    });
  });
}
