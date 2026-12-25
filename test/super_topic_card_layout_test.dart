// 超话徽标解析、首尾剥离防误伤、方案 B 顶置眉标、超话页内去重与转发块徽标。
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hobo/data/html_text.dart';
import 'package:hobo/data/models.dart';
import 'package:hobo/ui/localizations.dart';
import 'package:hobo/ui/theme.dart';
import 'package:hobo/ui/widgets/glyphs.dart';
import 'package:hobo/ui/widgets/status_card.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

const _cidA = '1008080123456789abcdef0123456789abcdef';
const _cidB = '100808fedcba9876543210fedcba9876543210';
const _urlA = 'https://m.weibo.cn/p/index?containerid=$_cidA';
const _urlB = 'https://m.weibo.cn/p/index?containerid=$_cidB';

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
    home: SingleChildScrollView(child: child),
  );
}

void main() {
  test('splitEdgeSuperTopics 剥离首尾超话，保留正文中间超话和普通话题', () {
    const html =
        '<a href="$_urlA"><img src="https://h5.sinaimg.cn/upload/super.png" alt="[超话]">数码摄影超话</a>\n'
        ' 今天看了 <a href="$_urlB">航拍中国超话</a> 的投稿 '
        '<a href="https://s.weibo.com/weibo?q=%23镜头评测%23">#镜头评测#</a> '
        '<a href="$_urlA">数码摄影超话</a>';
    final split = splitEdgeSuperTopics(html);

    expect(split.superTopics.map((t) => t.containerId).toList(), [_cidA]);
    expect(split.superTopics.single.title, '数码摄影超话');

    final remainingLinks = split.segments.whereType<WeiboLinkSegment>().toList();
    expect(remainingLinks.length, 2);
    expect(remainingLinks[0].text, '航拍中国超话');
    expect(remainingLinks[0].isSuperTopic, isTrue);
    expect(remainingLinks[1].text, '#镜头评测#');
    expect(remainingLinks[1].isSuperTopic, isFalse);

    final firstText = (split.segments.first as WeiboTextSegment).text;
    expect(firstText.startsWith('今天看了'), isTrue);
  });

  test('Status.from 解析 tag_struct 与首尾超话，缓存往返不丢失', () {
    final status = Status.from({
      'id': '7001',
      'mid': '7001',
      'text': '<a href="$_urlA">数码摄影超话</a> 逆光样张测试',
      'tag_struct': [
        {
          'tag_type': 1,
          'oid': '100101B2094757D06EA6FE419C',
          'tag_name': '上海·安福路',
          'tag_scheme': 'https://m.weibo.cn/p/100101B2094757D06EA6FE419C',
        },
        {
          'oid': '1022:$_cidB',
          'tag_name': '#航拍中国超话#',
          'tag_scheme': _urlB,
        },
      ],
    })!;

    expect(status.poiName, '上海·安福路');
    expect(
      status.superTopics.map((t) => t.containerId).toList(),
      [_cidB, _cidA],
    );
    expect(status.superTopics.first.title, '航拍中国超话');
    // plainText 仍完整保留原始文本，便于复制和搜索。
    expect(status.plainText, contains('数码摄影超话'));

    final cached = Status.from(status.toJson())!;
    expect(
      cached.superTopics.map((t) => t.containerId).toList(),
      [_cidB, _cidA],
    );
  });

  testWidgets('方案 B：主卡超话胶囊位于正文上方且点击打开对应超话', (tester) async {
    String? openedUrl;
    const status = Status(
      id: '7002',
      mid: '7002',
      textHtml:
          '<a href="$_urlA">数码摄影超话</a> 今天试了一圈新镜头，'
          '参考 <a href="$_urlB">航拍中国超话</a>。',
      createdAt: '',
      source: 'iPhone',
      user: User(id: '10', name: '数码阿木'),
    );

    await tester.pumpWidget(
      _host(
        StatusCard(
          status: status,
          showActions: false,
          onLink: (url) => openedUrl = url,
        ),
      ),
    );
    await tester.pumpAndSettle();

    final chipRect = tester.getRect(find.text('数码摄影超话'));
    final bodyRect = tester.getRect(
      find.textContaining('今天试了一圈新镜头', findRichText: true),
    );
    expect(chipRect.bottom, lessThanOrEqualTo(bodyRect.top + 2));

    // 正文中间的语义超话保留了 HoboGlyphs.superTopic 图标（主卡眉标 1 个 + 内联 1 个）。
    final icons = tester
        .widgetList<GlyphIcon>(find.byType(GlyphIcon))
        .where((icon) => icon.glyph == HoboGlyphs.superTopic)
        .toList();
    expect(icons.length, 2);

    await tester.tap(find.text('数码摄影超话'));
    await tester.pumpAndSettle();
    expect(openedUrl, _urlA);
  });

  testWidgets('超话详情页内传入 hiddenSuperTopicId 时自动隐藏同名超话眉标', (tester) async {
    const status = Status(
      id: '7003',
      mid: '7003',
      textHtml: '<a href="$_urlA">数码摄影超话</a> 有人出 GR3x 吗？',
      createdAt: '',
      source: '',
      user: User(id: '11', name: '胶片玩家'),
      superTopics: [
        SuperTopicBadge(containerId: _cidA, title: '数码摄影超话', url: _urlA),
        SuperTopicBadge(containerId: _cidB, title: '胶片摄影超话', url: _urlB),
      ],
    );

    await tester.pumpWidget(
      _host(
        StatusCard(
          status: status,
          showActions: false,
          hiddenSuperTopicId: '${_cidA}_-_feed',
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('数码摄影超话'), findsNothing);
    expect(find.text('胶片摄影超话'), findsOneWidget);
    expect(
      find.textContaining('有人出 GR3x 吗？', findRichText: true),
      findsOneWidget,
    );
  });

  test('page_info 的【超话】网页摘要卡自动提升为 superTopics 并隐藏灰卡', () {
    final status = Status.from({
      'id': '7005',
      'mid': '7005',
      'text': '有没有代肝老师，养马，代价来',
      'page_info': {
        'type': 'webpage',
        'object_id': '1022:$_cidA',
        'page_title': '【超话】闪耀优俊少女',
        'page_url': 'https://m.weibo.cn/p/index?containerid=$_cidA',
        'page_pic': {'url': 'https://example.com/st.jpg'},
      },
    })!;

    expect(status.webCard, isNull);
    expect(status.superTopics.length, 1);
    expect(status.superTopics.single.containerId, _cidA);
    expect(status.superTopics.single.title, '闪耀优俊少女');
  });

  testWidgets('转发块把超话收进头部右侧轻量徽标并剥离句首粘连', (tester) async {
    String? openedUrl;
    const quoted = Status(
      id: '7004',
      mid: '7004',
      textHtml: '<a href="$_urlA">独立音乐超话</a> 今晚压轴这段吉他 solo 绝了',
      createdAt: '',
      source: '',
      user: User(id: '12', name: '音乐现场搬运君'),
    );

    await tester.pumpWidget(
      _host(
        SizedBox(
          width: 348,
          child: RetweetBlock(
            status: quoted,
            onLink: (url) => openedUrl = url,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final authorRect = tester.getRect(find.text('@音乐现场搬运君'));
    final badgeRect = tester.getRect(find.text('独立音乐超话'));
    expect(badgeRect.left, greaterThan(authorRect.right));
    expect((badgeRect.center.dy - authorRect.center.dy).abs(), lessThan(8));

    await tester.tap(find.text('独立音乐超话'));
    await tester.pumpAndSettle();
    expect(openedUrl, _urlA);
  });
}
