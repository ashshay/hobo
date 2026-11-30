import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hobo/data/html_text.dart';
import 'package:hobo/data/models.dart';
import 'package:hobo/ui/localizations.dart';
import 'package:hobo/ui/theme.dart';
import 'package:hobo/ui/widgets/weibo_text.dart';
import 'package:prism_ui/prism_ui.dart';

/// 真机上截到的两条私信原文（表情与链接都是微博那一套富文本）。
const _emojiHtml =
    '<span class="url-icon"><img alt="[害羞]" '
    'src="https://face.t.sinajs.cn/t4/appstyle/expression/ext/normal/'
    'c1/201810_haixiu_mobile.png" style="width:1em;height:1em;" /></span>'
    '<span class="url-icon"><img alt="[害羞]" '
    'src="https://face.t.sinajs.cn/t4/appstyle/expression/ext/normal/'
    'c1/201810_haixiu_mobile.png" style="width:1em;height:1em;" /></span>';

const _linkHtml =
    '琉璃川的嫌弃脸...喜欢 <a href="https://weibo.com/2727362643/5170523345521994" '
    'data-hide=""><span class="url-icon"><img '
    'src="https://h5.sinaimg.cn/upload/2015/09/25/3/'
    'timeline_card_small_web_default.png"></span>'
    '<span class="surl-text">网页链接</span></a>';

Widget _host(Widget child) => PrismApp(
  theme: hoboTheme(brightness: Brightness.dark, accentArgb: 0),
  localizationsDelegates: HoboUiLocalizations.delegates,
  supportedLocales: const [Locale('zh', 'CN')],
  locale: const Locale('zh', 'CN'),
  builder: (context, inner) => ViewScope(
    size: MediaQuery.sizeOf(context),
    isMobile: true,
    child: inner ?? const SizedBox.shrink(),
  ),
  home: Center(
    child: SizedBox(width: 320, child: child),
  ),
);

void main() {
  group('私信富文本', () {
    test('表情按 alt 变回 [害羞]，链接只留文字', () {
      expect(chatPlainText(_emojiHtml), '[害羞][害羞]');
      expect(chatPlainText(_linkHtml), '琉璃川的嫌弃脸...喜欢 网页链接');
      expect(chatPlainText('普通文字就是普通文字'), '普通文字就是普通文字');
      expect(chatPlainText(''), '');
    });

    test('解析出的片段：两个表情 + 一个可点链接', () {
      final emojis = parseWeiboHtml(_emojiHtml).whereType<WeiboEmojiSegment>();
      expect(emojis.length, 2);
      expect(emojis.first.alt, '[害羞]');
      expect(
        emojis.first.url,
        'https://face.t.sinajs.cn/t4/appstyle/expression/ext/normal/'
        'c1/201810_haixiu_mobile.png',
      );

      final links = parseWeiboHtml(_linkHtml).whereType<WeiboLinkSegment>();
      expect(links.length, 1);
      expect(links.single.text, '网页链接');
      expect(links.single.url, 'https://weibo.com/2727362643/5170523345521994');
    });

    test('ChatMessage 原样保留接口给的富文本，由界面去解析', () {
      final message = ChatMessage.from({
        'id': '5001',
        'text': _emojiHtml,
        'sender_id': '42',
        'created_at': '1分钟前',
        'media_type': 0,
      });
      expect(message?.text, _emojiHtml);
      expect(chatPlainText(message?.text), '[害羞][害羞]');
    });
  });

  group('聊天气泡渲染', () {
    testWidgets('表情内联成图片，屏幕上不再出现 <span>/href 这些源码', (tester) async {
      await tester.pumpWidget(
        _host(
          WeiboText(
            html: _emojiHtml,
            maxLines: 200,
            style: const TextStyle(fontSize: 14.5),
          ),
        ),
      );
      await tester.pump();

      expect(find.byType(Image), findsNWidgets(2));
      expect(find.textContaining('<span'), findsNothing);
      expect(find.textContaining('href'), findsNothing);
    });

    testWidgets('私信里的链接文字可点，点开走 handleLink 同一条解析', (tester) async {
      String? linked;
      await tester.pumpWidget(
        _host(
          WeiboText(
            html: _linkHtml,
            maxLines: 200,
            onLink: (url) => linked = url,
            style: const TextStyle(fontSize: 14.5),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('href'), findsNothing);
      await tester.tapOnText(find.textRange.ofSubstring('网页链接'));
      await tester.pumpAndSettle();
      expect(linked, 'https://weibo.com/2727362643/5170523345521994');
    });
  });
}
