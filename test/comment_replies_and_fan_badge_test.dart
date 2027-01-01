// 评论区按时间排序楼中楼 + 铁粉头衔标识回归测试。
import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hobo/data/models.dart';
import 'package:hobo/data/settings.dart';
import 'package:hobo/ui/theme.dart';
import 'package:hobo/ui/widgets/comment_tile.dart';
import 'package:hobo/ui/widgets/remote_image.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, dynamic> _json(String raw) {
  final decoded = jsonDecode(raw);
  return {for (final e in (decoded as Map).entries) e.key.toString(): e.value};
}

Widget _wrap(Widget child, Settings settings, {Brightness brightness = Brightness.light}) {
  return ChangeNotifierProvider<Settings>.value(
    value: settings,
    child: PrismApp(
      theme: hoboTheme(brightness: brightness, accentArgb: 0xFF007AFF),
      home: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(width: 400, child: child),
      ),
    ),
  );
}

void main() {
  group('按时间排序评论（buildComments flow=1）与楼中楼解析', () {
    test('保留一级评论楼中楼预览、total_number、游标以及正确的子评论回复目标', () {
      final root = _json('''
      {
        "ok": 1,
        "max_id": 5376503424484988,
        "max_id_type": 0,
        "data": [
          {
            "idstr": "5376504214586427",
            "rootidstr": "5376504214586427",
            "created_at": "Tue Dec 15 21:39:17 +0800 2026",
            "text": "平安",
            "source": "广东",
            "like_counts": 12,
            "total_number": 10,
            "user": {
              "idstr": "8418979552",
              "screen_name": "小鱼",
              "fansIcon": {
                "lighting": true,
                "name": "loyal_fans",
                "icon_url": "https://h5.sinaimg.cn/upload/114/962/2022/07/08/member_1_bigfan2_3.png"
              }
            },
            "comments": [
              {
                "idstr": "5376504290000001",
                "rootidstr": "5376504214586427",
                "created_at": "Tue Dec 15 21:39:30 +0800 2026",
                "text": "直接回复顶层",
                "user": {
                  "idstr": "111",
                  "screen_name": "粉丝甲",
                  "fansIcon": {
                    "lighting": true,
                    "name": "loyal_fans",
                    "icon_url": "https://h5.sinaimg.cn/upload/114/962/2022/07/08/member_0_bigfan1_3.png"
                  }
                },
                "reply_comment": {
                  "idstr": "5376504214586427",
                  "text": "平安",
                  "user": {"idstr": "8418979552", "screen_name": "小鱼"}
                }
              },
              {
                "idstr": "5376504290000002",
                "rootidstr": "5376504214586427",
                "created_at": "Tue Dec 15 21:39:50 +0800 2026",
                "text": "同意你的看法",
                "user": {
                  "idstr": "222",
                  "screen_name": "粉丝乙",
                  "fansIcon": {
                    "lighting": false,
                    "name": "",
                    "icon_url": "https://h5.sinaimg.cn/upload/114/962/2022/07/08/member_3_bigfan1_1.png"
                  }
                },
                "reply_comment": {
                  "idstr": "5376504290000001",
                  "text": "直接回复顶层",
                  "user": {"idstr": "111", "screen_name": "粉丝甲"}
                }
              }
            ]
          }
        ]
      }
      ''');

      final page = parseBuildCommentsPage(root);
      expect(page.maxId, '5376503424484988');
      expect(page.items.length, 1);

      final parent = page.items.single;
      expect(parent.replyCount, 10);
      expect(parent.replies.length, 2);
      expect(parent.fanBadge?.tier, FanTier.gold);
      expect(parent.fanBadge?.level, 3);
      expect(parent.fanBadge?.label, '金粉3');

      // 直接回复 rootid 的子评论不重复套一层 reply。
      final sub1 = parent.replies[0];
      expect(sub1.reply, isNull);
      expect(sub1.fanBadge?.tier, FanTier.iron);
      expect(sub1.fanBadge?.label, '铁粉3');

      // 回复另一条子评论的回复正确保留 reply.user。
      final sub2 = parent.replies[1];
      expect(sub2.reply?.user?.name, '粉丝甲');
      // lighting == false 的未点亮粉丝牌不显示铁粉标识。
      expect(sub2.fanBadge, isNull);
    });

    test('hotflow 的 comment_badge 正确解析铁粉/金粉/钻粉及等级', () {
      final diamond = Comment.from(_json('''
      {
        "id": "c1",
        "text": "来打卡",
        "user": {"id": "1", "screen_name": "铁粉A"},
        "comment_badge": [
          {
            "pic_url": "https://h5.sinaimg.cn/upload/114/962/2022/07/08/member_vvip2_bigfan3_4.png",
            "name": "loyal_fans",
            "type_and_level": "3_4"
          }
        ]
      }
      '''))!;
      expect(diamond.fanBadge?.tier, FanTier.diamond);
      expect(diamond.fanBadge?.level, 4);
      expect(diamond.fanBadge?.label, '钻粉4');

      final iron = Comment.from(_json('''
      {
        "id": "c2",
        "text": "支持",
        "user": {"id": "2", "screen_name": "铁粉B"},
        "comment_badge": [
          {
            "pic_url": "https://h5.sinaimg.cn/upload/114/962/2022/07/08/member_0_bigfan1_2.png",
            "name": "loyal_fans"
          }
        ]
      }
      '''))!;
      expect(iron.fanBadge?.tier, FanTier.iron);
      expect(iron.fanBadge?.level, 2);
      expect(iron.fanBadge?.label, '铁粉2');
    });

    test('兜底旧接口 api/comments/show 的 reply_text 也能解析出被回复内容', () {
      final legacy = Comment.from(_json('''
      {
        "id": "c3",
        "text": "回复@小明:确实",
        "reply_id": "c0",
        "reply_text": "原评论内容",
        "user": {"id": "3", "screen_name": "小红"}
      }
      '''))!;
      expect(legacy.reply, isNotNull);
      expect(legacy.reply!.id, 'c0');
      expect(legacy.reply!.plainText, '原评论内容');
    });
  });

  group('铁粉头衔标识 UI 渲染', () {
    testWidgets('CommentTile 在卡片、融合与楼中楼内联中正确展示铁粉/金粉/钻粉头衔且不溢出', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      final settings = Settings(await SharedPreferences.getInstance());
      // 本用例校验平铺楼中楼内联里的铁粉头衔；线程式由独立用例覆盖。
      settings.applyCommentThreaded(false);
      const comment = Comment(
        id: 'p1',
        user: User(id: 'u1', name: '忠实粉丝昵称', verified: true),
        textHtml: '好喜欢这条微博',
        fanBadge: FanBadge(tier: FanTier.diamond, level: 4),
        replyCount: 5,
        replies: [
          Comment(
            id: 'r1',
            user: User(id: 'u2', name: '子评铁粉'),
            textHtml: '加一',
            fanBadge: FanBadge(tier: FanTier.iron, level: 3),
          ),
        ],
      );

      for (final style in CommentStyle.values) {
        for (final brightness in Brightness.values) {
          await tester.pumpWidget(
            _wrap(
              CommentTile(
                comment: comment,
                style: style,
                onOpenReplies: () {},
              ),
              settings,
              brightness: brightness,
            ),
          );
          await tester.pump();
          expect(find.byType(FanBadgeChip), findsNWidgets(2));
          expect(find.text('钻粉4'), findsOneWidget);
          expect(find.text('铁粉3'), findsOneWidget);
          expect(find.textContaining('查看全部 5 条回复'), findsOneWidget);
          expect(tester.takeException(), isNull);
        }
      }
    });
  });
}
