import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hobo/data/font_scale.dart';
import 'package:hobo/data/models.dart';
import 'package:hobo/data/settings.dart';
import 'package:hobo/ui/widgets/comment_tile.dart';
import 'package:hobo/ui/widgets/common.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 一条带楼中楼预览的评论：块里几行长短不一，最容易出现「按内容收紧再居中」。
Comment _comment() => const Comment(
  id: 'c1',
  user: User(id: 'u1', name: '大名螳螂'),
  textHtml: '这波啊，最招笑的是湾湾那帮跟着民主党狗哨围剿老黄的水军。',
  createdAt: '2026-11-23 22:10:00',
  region: '福建',
  replyCount: 7,
  replies: [
    Comment(
      id: 'r1',
      user: User(id: 'u2', name: '刹那之夜'),
      textHtml: '这波啊，是一根筋两头堵啦！',
    ),
    Comment(
      id: 'r2',
      user: User(id: 'u3', name: '瓜哒老付'),
      textHtml: '天才！',
    ),
  ],
);

Widget _host(Widget child, {Settings? settings}) {
  Widget body = MediaQuery(
    data: const MediaQueryData(size: Size(400, 800)),
    child: Directionality(
      textDirection: TextDirection.ltr,
      child: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(width: 400, child: child),
      ),
    ),
  );
  if (settings != null) {
    body = ChangeNotifierProvider<Settings>.value(value: settings, child: body);
  }
  return body;
}

void main() {
  testWidgets('楼中楼预览块铺满正文宽度，文字统一从左边起排', (tester) async {
    await tester.pumpWidget(_host(CommentTile(comment: _comment())));
    await tester.pump();

    final card = tester.getRect(find.byType(HoboCard));
    final line = find.textContaining('一根筋两头堵');
    expect(line, findsOneWidget);

    // 卡片内边距 14 + 预览块内边距 10：文字盒的左边界就落在那里，
    // 而不是被居中到块中间。
    final rect = tester.getRect(line);
    expect(rect.left, closeTo(card.left + 14 + 10, 0.5));
    expect(rect.right, closeTo(card.right - 14 - 10, 0.5));

    // 盒子铺满 + 显式左对齐，短的一行也不会跑到中间。
    expect(tester.widget<Text>(line).textAlign, TextAlign.start);

    final short = find.textContaining('天才');
    expect(tester.getRect(short).left, closeTo(rect.left, 0.5));
  });

  testWidgets('融合式：没有卡片底，字号与卡片式对齐不再偏大', (tester) async {
    await tester.pumpWidget(
      _host(
        CommentTile(
          comment: _comment(),
          style: CommentStyle.merged,
          onOpenReplies: () {},
        ),
      ),
    );
    await tester.pump();

    expect(find.byType(HoboCard), findsNothing);
    // 融合式靠条目间距分隔，不再画分隔线。
    expect(find.byKey(const ValueKey('comment-divider')), findsNothing);
    // 楼中楼收成一条横条，不再展开预览行。
    expect(find.textContaining('查看全部 7 条回复'), findsOneWidget);
    expect(find.textContaining('一根筋两头堵'), findsNothing);
    // 时间/来源与点赞落在正文下面那一行。
    expect(find.textContaining('福建'), findsOneWidget);

    // 融合样式昵称与正文统一落在 15pt（低于主微博 16pt），不再跳到 17pt。
    final mergedName = tester.widget<Text>(find.text('大名螳螂'));
    final mergedBody = tester.widget<RichText>(
      find.textContaining('最招笑的是湾湾', findRichText: true),
    );
    final mergedMeta = tester.widget<Text>(find.textContaining('福建'));
    final mergedReplies = tester.widget<Text>(find.text('查看全部 7 条回复'));
    expect(mergedName.style?.fontSize, closeTo(15.0, 0.01));
    expect(mergedBody.text.style?.fontSize, closeTo(15.0, 0.01));
    expect(mergedMeta.style?.fontSize, closeTo(12.0, 0.01));
    expect(mergedReplies.style?.fontSize, closeTo(13.0, 0.01));
  });

  testWidgets('卡片式与融合式遵循同一套基准字号并响应分类微调', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final settings = Settings(await SharedPreferences.getInstance());

    await tester.pumpWidget(
      _host(
        Column(
          children: [
            CommentTile(comment: _comment(), style: CommentStyle.card),
            CommentTile(
              comment: _comment(),
              style: CommentStyle.merged,
              onOpenReplies: () {},
            ),
          ],
        ),
        settings: settings,
      ),
    );
    await tester.pump();

    final names = tester
        .widgetList<Text>(find.text('大名螳螂'))
        .map((w) => w.style?.fontSize)
        .toList();
    final bodies = tester
        .widgetList<RichText>(find.textContaining('最招笑的是湾湾', findRichText: true))
        .map((w) => w.text.style?.fontSize)
        .toList();
    expect(names, [15.0, 15.0]);
    expect(bodies, [15.0, 15.0]);

    // 仅调节「评论」分类字号：两种样式的评论正文同步缩放，作者名保持原大小。
    settings.adjustFontTuning(FontCategory.comment, scaleSteps: -2);
    await tester.pump();

    final tunedNames = tester
        .widgetList<Text>(find.text('大名螳螂'))
        .map((w) => w.style?.fontSize)
        .toList();
    final tunedBodies = tester
        .widgetList<RichText>(find.textContaining('最招笑的是湾湾', findRichText: true))
        .map((w) => w.text.style?.fontSize)
        .toList();
    expect(tunedNames, [15.0, 15.0]);
    expect(tunedBodies[0], closeTo(15.0 * 0.9, 0.01));
    expect(tunedBodies[1], closeTo(15.0 * 0.9, 0.01));
  });

  testWidgets('卡片式默认不带分隔线', (tester) async {
    await tester.pumpWidget(_host(CommentTile(comment: _comment())));
    await tester.pump();

    expect(find.byType(HoboCard), findsOneWidget);
    expect(find.byKey(const ValueKey('comment-divider')), findsNothing);
  });
}
