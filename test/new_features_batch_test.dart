import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hobo/data/block_rules.dart';
import 'package:hobo/data/models.dart';
import 'package:hobo/data/settings.dart';
import 'package:hobo/data/store.dart';
import 'package:hobo/ui/pages/long_image_page.dart';
import 'package:hobo/ui/theme.dart';
import 'package:hobo/ui/widgets/comment_tile.dart';
import 'package:hobo/ui/widgets/mention_topic_picker.dart';
import 'package:hobo/ui/widgets/qr_code_view.dart';
import 'package:hobo/ui/widgets/status_card.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late Directory tempDir;
  late Store store;
  late Settings settings;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('hobo_batch_test_');
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    settings = Settings(prefs);
    store = await Store.open(tempDir);
  });

  tearDown(() async {
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  });

  Widget wrap(Widget child, {Brightness brightness = Brightness.light}) {
    final theme = hoboTheme(
      brightness: brightness,
      accentArgb: 0xFFFF8200,
    );
    return MultiProvider(
      providers: [
        Provider<Store>.value(value: store),
        ChangeNotifierProvider<Settings>.value(value: settings),
        ChangeNotifierProvider<BlockList>(
          create: (_) => BlockList(store, settings),
        ),
      ],
      child: PrismApp(
        theme: theme,
        darkTheme: hoboTheme(
          brightness: Brightness.dark,
          accentArgb: 0xFFFF8200,
        ),
        themeMode:
            brightness == Brightness.dark ? ThemeMode.dark : ThemeMode.light,
        home: ViewScope(
          size: const Size(412, 915),
          isMobile: true,
          child: child,
        ),
      ),
    );
  }

  group('屏蔽与白名单规则体系', () {
    test('支持关键词 / 正则 / UID / 话题匹配与白名单优先放行', () {
      final list = BlockList(store, settings);
      list.addRule(type: BlockRuleType.keyword, value: '抽奖');
      list.addRule(
        type: BlockRuleType.keyword,
        value: r'红包\d+',
        isRegex: true,
      );
      list.addRule(type: BlockRuleType.user, value: '10086', label: '营销号');
      list.addRule(type: BlockRuleType.topic, value: '#带货#');
      list.addRule(
        type: BlockRuleType.keyword,
        value: '官方公告',
        isWhitelist: true,
      );

      final matcher = list.matcher;
      Status makeStatus({
        String id = '1',
        String text = '',
        String uid = '1',
        String name = '普通人',
        List<VideoInfo> videos = const [],
        Status? rt,
      }) => Status(
        id: id,
        mid: id,
        textHtml: text,
        createdAt: '',
        source: '',
        user: User(id: uid, name: name, avatar: ''),
        media: [for (final v in videos) StatusMedia.video(v)],
        retweeted: rt,
      );

      expect(matcher.shouldBlockStatus(makeStatus(text: '转发抽奖送手机')), isTrue);
      expect(matcher.shouldBlockStatus(makeStatus(text: '抢红包100')), isTrue);
      expect(
        matcher.shouldBlockStatus(makeStatus(uid: '10086', name: '改名了')),
        isTrue,
      );
      expect(matcher.shouldBlockStatus(makeStatus(text: '今日 #带货# 直播')), isTrue);
      // 白名单优先放行
      expect(
        matcher.shouldBlockStatus(makeStatus(text: '官方公告：抽奖活动取消')),
        isFalse,
      );
      expect(matcher.shouldBlockStatus(makeStatus(text: '今天天气不错')), isFalse);
      // 热搜过滤只按关键词/正则/话题生效
      expect(
        matcher.shouldBlockHotItem(
          const HotItem(rank: 1, title: '全民抽奖', scheme: ''),
        ),
        isTrue,
      );
      expect(
        matcher.shouldBlockHotItem(
          const HotItem(rank: 2, title: '正常新闻', scheme: ''),
        ),
        isFalse,
      );
      // 正则校验
      expect(validateBlockRegex('[unclosed'), isNotNull);
      expect(validateBlockRegex(r'抽奖|红包'), isNull);
    });

    test('屏蔽规则支持持久化与一键屏蔽用户切换', () {
      final list = BlockList(store, settings);
      const user = User(id: '999', name: '测试用户', avatar: '');
      expect(list.toggleBlockUser(user), isTrue);
      expect(list.isUserBlocked('999'), isTrue);
      expect(store.blocks().single.label, '测试用户');

      final reloaded = BlockList(store, settings);
      expect(reloaded.isUserBlocked('999'), isTrue);
      expect(reloaded.toggleBlockUser(user), isFalse);
      expect(reloaded.isUserBlocked('999'), isFalse);
    });
  });

  group('草稿箱与私信缓存增强', () {
    test('支持多类型草稿、按 draftKey 去重替换与删除', () {
      expect(
        store.addDraft('发博内容', kind: DraftKind.compose),
        isTrue,
      );
      expect(
        store.addDraft(
          '评论第一版',
          kind: DraftKind.comment,
          draftKey: 'comment:123',
          targetId: '123',
          targetMid: '123',
          targetName: '作者A',
          alsoForwardOrComment: true,
        ),
        isTrue,
      );
      expect(
        store.addDraft(
          '评论第二版',
          kind: DraftKind.comment,
          draftKey: 'comment:123',
          targetId: '123',
          targetMid: '123',
          targetName: '作者A',
          alsoForwardOrComment: true,
        ),
        isTrue,
      );
      expect(
        store.addDraft(
          '私信草稿',
          kind: DraftKind.chat,
          draftKey: 'chat:888',
          targetId: '888',
          targetName: '好友B',
        ),
        isTrue,
      );

      final all = store.drafts();
      expect(all.length, 3);
      final commentDraft = store.draftForKey('comment:123');
      expect(commentDraft, isNotNull);
      expect(commentDraft!.text, '评论第二版');
      expect(commentDraft.alsoForwardOrComment, isTrue);

      store.removeDraftByKey('chat:888');
      expect(store.draftForKey('chat:888'), isNull);
      expect(store.drafts().length, 2);
    });

    test('私信免打扰与本地聊天记录缓存可落盘读回', () {
      expect(store.isChatMuted('u1'), isFalse);
      store.setChatMuted('u1', true);
      expect(store.isChatMuted('u1'), isTrue);
      store.setChatMuted('u1', false);
      expect(store.isChatMuted('u1'), isFalse);

      store.saveChatMessages('u1', const [
        ChatMessage(id: 'm1', text: '你好世界', senderId: 'u1'),
        ChatMessage(id: 'm2', text: '本地发送中', pending: true),
      ]);
      final cached = store.cachedChatMessages('u1');
      expect(cached.length, 1);
      expect(cached.single.text, '你好世界');
    });

    test('浏览历史记录媒体类型标记', () {
      store.addStatusHistory(
        const Status(
          id: 'h1',
          mid: 'h1',
          textHtml: '带图微博',
          createdAt: '',
          source: '',
          media: [StatusMedia.pic(Pic(thumb: 't', large: 'l'))],
          user: User(id: '1', name: '甲', avatar: ''),
        ),
      );
      final item = store.history().single;
      expect(item.hasPics, isTrue);
      expect(item.hasVideo, isFalse);
      expect(item.isRetweet, isFalse);
    });
  });

  group('记忆视频清晰度偏好', () {
    const q1080 = VideoQuality(label: '1080P', url: 'u1080', width: 1920, height: 1080);
    const q720 = VideoQuality(label: '720P', url: 'u720', width: 1280, height: 720);
    const q480 = VideoQuality(label: '480P', url: 'u480', width: 854, height: 480);
    const info = VideoInfo(
      title: '测试视频',
      cover: '',
      url: 'u1080',
      qualities: [q1080, q720, q480],
    );

    test('按偏好精确匹配、向下就近回退与设置持久化', () {
      expect(videoQualityPrefKey(q720), '720');
      expect(videoQualityPrefLabel(''), '自动（默认最高）');
      expect(videoQualityPrefLabel('720'), '720P');
      expect(selectPreferredVideoQuality(info, '720')?.url, 'u720');
      expect(selectPreferredVideoQuality(info, '900')?.url, 'u720');
      expect(selectPreferredVideoQuality(info, '360')?.url, 'u480');
      expect(selectPreferredVideoQuality(info, '')?.url, 'u1080');

      settings.applyVideoQualityPref('720');
      expect(settings.videoQualityPref, '720');
    });
  });

  group('楼中楼 Monet 取色（磨砂样式）', () {
    /// 改版前的「重」算法：抬升一级容器阶作底、浅色 0.42 / 深色 0.36 叠色
    /// （M3 用 surfaceContainerHigh，浅色 0.28 / 深色 0.24）。
    Color oldMonetSubPostSurface(ColorScheme scheme, {bool isM3 = false}) {
      final dark = scheme.brightness == Brightness.dark;
      return Color.alphaBlend(
        scheme.secondaryContainer.withValues(
          alpha: isM3
              ? (dark ? 0.24 : 0.28)
              : (dark ? 0.36 : 0.42),
        ),
        isM3 ? scheme.surfaceContainerHigh : SurfaceLevel.block.colorOf(scheme),
      );
    }

    test('磨砂公式：亮底 + 淡叠色，浅色/深色、Prism/M3 都与旧算法对齐', () {
      for (final uiStyle in [UiStyle.prism, UiStyle.material3]) {
        for (final brightness in Brightness.values) {
          final dark = brightness == Brightness.dark;
          final m3 = uiStyle == UiStyle.material3;
          final theme = hoboTheme(
            brightness: brightness,
            accentArgb: 0xFF34C759,
            uiStyle: uiStyle,
          );
          final scheme = theme.colorScheme;
          final expected = Color.alphaBlend(
            scheme.secondaryContainer.withValues(
              alpha: dark ? (m3 ? 0.16 : 0.20) : (m3 ? 0.24 : 0.30),
            ),
            dark
                ? scheme.surfaceContainerHighest
                : scheme.surfaceBright,
          );
          expect(
            monetSubPostSurface(
              scheme,
              SurfaceLevel.block,
              isM3: m3,
            ),
            expected,
          );
          expect(
            subPostMonetFill(scheme, level: SurfaceLevel.card, isM3: m3),
            expected,
          );
        }
      }
    });

    test('浅色与深色都不再比旧算法更深，且仍跟随主题种子色', () {
      for (final uiStyle in [UiStyle.prism, UiStyle.material3]) {
        for (final brightness in Brightness.values) {
          final m3 = uiStyle == UiStyle.material3;
          final mint = hoboTheme(
            brightness: brightness,
            accentArgb: 0xFF34C759,
            uiStyle: uiStyle,
          ).colorScheme;
          final rose = hoboTheme(
            brightness: brightness,
            accentArgb: 0xFFE0607A,
            uiStyle: uiStyle,
          ).colorScheme;
          final fill = monetSubPostSurface(mint, SurfaceLevel.block, isM3: m3);
          final old = oldMonetSubPostSurface(mint, isM3: m3);
          // 新磨砂底色更亮、叠加更淡，所以浅色与深色下的亮度都应高于旧算法。
          final fillLum = fill.computeLuminance();
          final oldLum = old.computeLuminance();
          expect(
            fillLum,
            greaterThan(oldLum),
            reason: '$uiStyle $brightness fill=$fill old=$old',
          );
          // 调色仍来自 Monet：两种种子得到不同底色。
          expect(
            fill,
            isNot(
              equals(
                monetSubPostSurface(rose, SurfaceLevel.block, isM3: m3),
              ),
            ),
          );
          // 非背景图模式下必须是不透明色，不能透出底图/下层文字。
          expect(fill.a, 1.0);
        }
      }
    });
  });

  group('行内 @/# 触发识别与插入替换', () {
    test('识别未闭合 @提及 和 #话题，忽略空格及闭合话题', () {
      final at = detectInlineTrigger(
        const TextEditingValue(
          text: '你好 @ali',
          selection: TextSelection.collapsed(offset: 7),
        ),
      );
      expect(at?.kind, InlineTriggerKind.mention);
      expect(at?.query, 'ali');

      final hash = detectInlineTrigger(
        const TextEditingValue(
          text: '看 #Flutter',
          selection: TextSelection.collapsed(offset: 10),
        ),
      );
      expect(hash?.kind, InlineTriggerKind.topic);
      expect(hash?.query, 'Flutter');

      final closed = detectInlineTrigger(
        const TextEditingValue(
          text: '#Flutter# 很棒',
          selection: TextSelection.collapsed(offset: 12),
        ),
      );
      expect(closed, isNull);

      final controller = TextEditingController(text: '你好 @ali！');
      controller.selection = const TextSelection.collapsed(offset: 7);
      final trigger = detectInlineTrigger(controller.value)!;
      replaceTriggerRange(controller, trigger, '@alice ');
      expect(controller.text, '你好 @alice ！');
      controller.dispose();
    });
  });

  group('超长正文折叠与生成长图', () {
    test('安全导出倍率限制最大像素高 ≤ 12000', () {
      final normalRatio = LongImagePage.safePixelRatioFor(const Size(400, 900));
      expect(normalRatio, closeTo(2.7, 0.01));

      final tallRatio = LongImagePage.safePixelRatioFor(const Size(400, 15000));
      expect(15000 * tallRatio, lessThanOrEqualTo(12000.5));
    });

    testWidgets('列表超长正文出现「展开全文」并可切换为「收起」', (tester) async {
      final longText = List.generate(30, (i) => '这是一段非常长的微博正文内容第$i行。').join('');
      final status = Status(
        id: 'long1',
        mid: 'long1',
        textHtml: longText,
        createdAt: '',
        source: '测试',
        user: const User(id: 'u1', name: '博主', avatar: ''),
      );
      await tester.pumpWidget(
        wrap(
          SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: StatusCard(status: status),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('展开全文'), findsOneWidget);
      await tester.tap(find.text('展开全文'));
      await tester.pumpAndSettle();
      expect(find.text('收起'), findsOneWidget);
    });

    testWidgets('QrCodeView 与 LongImagePage 可正常渲染与切换样式', (tester) async {
      const status = Status(
        id: '5123456789',
        mid: '5123456789',
        textHtml: '测试生成官方样式长图 #Hobo#',
        createdAt: '',
        source: 'Hobo',
        reposts: 12,
        comments: 34,
        attitudes: 56,
        user: User(id: 'u1', name: '作者', avatar: ''),
      );
      await tester.pumpWidget(
        wrap(
          const Column(
            children: [
              QrCodeView(data: 'https://m.weibo.cn/detail/5123456789'),
              Expanded(child: LongImagePage(status: status)),
            ],
          ),
        ),
      );
      await tester.pump();
      expect(find.text('保存长图'), findsOneWidget);
      expect(find.text('纸白'), findsOneWidget);
      expect(find.text('扫描右侧二维码查看原微博'), findsOneWidget);
    });
  });
}
