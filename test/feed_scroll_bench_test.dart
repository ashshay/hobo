import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hobo/data/follow_tags.dart';
import 'package:hobo/data/font_scale.dart';
import 'package:hobo/data/models.dart';
import 'package:hobo/data/repo.dart';
import 'package:hobo/data/settings.dart';
import 'package:hobo/data/store.dart';
import 'package:hobo/ui/localizations.dart';
import 'package:hobo/ui/theme.dart';
import 'package:hobo/ui/widgets/feed_list.dart';
import 'package:hobo/ui/widgets/status_card.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

List<Status> _buildRealisticFeed(int count) {
  final now = DateTime.now().millisecondsSinceEpoch;
  return List.generate(count, (i) {
    final longBody =
        '这是一条长度超过六十个字的测试微博 #$i，用来模拟首页信息流里常见的中等偏长正文内容，'
        '包含<a href="https://weibo.com/n/测试用户$i">@测试用户$i</a>以及一些日常分享和感受，'
        '${i % 4 == 0 ? "今天天气非常不错，顺便补充几行更长的文字内容以触发多行排版与折叠判断：第一段测试文本，第二段测试文本，第三段测试文本，第四段测试文本，第五段测试文本，第六段测试文本，第七段测试文本，第八段测试文本，第九段测试文本，第十段测试文本，第十一段测试文本。" : "简单记录一下今天的见闻。"}';
    final retweet = i % 3 == 0
        ? Status(
            id: 'rt_$i',
            mid: 'rt_$i',
            textHtml:
                '被转发的原微博正文 #$i，同样超过六十个字符以便触发转发块内的折叠测量和样式查找，看看排版性能如何。',
            createdAt: '${now - (i + 2) * 300000}',
            source: '微博客户端',
            user: User(id: 'rtu_$i', name: '原作者$i'),
            reposts: 10 + i,
            comments: 20 + i,
            attitudes: 30 + i,
          )
        : null;
    final pics = i % 2 == 0
        ? [
            for (var p = 0; p < (i % 4) + 1; p++)
              StatusMedia.pic(
                Pic(
                  thumb: 'https://wx1.sinaimg.cn/orj360/pic_${i}_$p.jpg',
                  large: 'https://wx1.sinaimg.cn/large/pic_${i}_$p.jpg',
                  width: 800,
                  height: 600,
                ),
              ),
          ]
        : const <StatusMedia>[];
    return Status(
      id: 's_$i',
      mid: 's_$i',
      textHtml: longBody,
      createdAt: '${now - i * 180000}',
      source: 'iPhone 16 Pro',
      region: '广东',
      user: User(
        id: 'u_${i % 40}',
        name: '博主_${i % 40}',
        avatar: 'https://tvax1.sinaimg.cn/crop.0.0.100.100/u_${i % 40}.jpg',
      ),
      media: pics,
      retweeted: retweet,
      reposts: i * 2,
      comments: i * 3,
      attitudes: i * 5,
    );
  });
}

void main() {
  late Directory tmp;
  late Settings settings;
  late Store store;
  late FollowTags tags;
  late Repo repo;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    settings = Settings(prefs);
    tmp = Directory.systemTemp.createTempSync('hobo_scroll_bench_');
    store = await Store.open(tmp);
    tags = FollowTags(store);
    repo = Repo(store: store, settings: settings, followTags: tags);
  });

  tearDown(() {
    repo.dispose();
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  Widget buildHost(
    FeedController controller,
    ScrollController scrollController,
  ) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: settings),
        Provider.value(value: store),
        ChangeNotifierProvider.value(value: tags),
        ChangeNotifierProvider.value(value: repo),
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
        home: StatusList(
          controller: controller,
          scrollController: scrollController,
          padding: const EdgeInsets.all(12),
          onLongPressStatus: (_) {},
        ),
      ),
    );
  }

  test('formatWeiboTimePair matches legacy formatWeiboTime helpers', () {
    final now = DateTime.now().millisecondsSinceEpoch;
    final samples = <String?>[
      null,
      '',
      '${now - 10 * 1000}',
      '${now - 15 * 60 * 1000}',
      '${now - 5 * 3600 * 1000}',
      '${now - 3 * 86400 * 1000}',
      '2025-11-19 10:23:45',
      'Mon Nov 17 10:23:45 +0800 2025',
      '无法解析的时间',
    ];
    for (final raw in samples) {
      final pair = formatWeiboTimePair(raw);
      expect(pair.display, formatWeiboTime(raw));
      final expectedExact = isRelativeWeiboTime(raw)
          ? formatWeiboTimeExact(raw)
          : null;
      expect(pair.exact, expectedExact);
    }
  });

  testWidgets('高速甩滑期间新进入视口的图片先占位，减速停止后自动恢复加载', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final items = _buildRealisticFeed(120);
    final controller = FeedController(
      (cursor, {required force}) async => const FeedPage([], null),
    )..restore(items, atEnd: true);
    final scrollController = ScrollController();
    addTearDown(() {
      scrollController.dispose();
      controller.dispose();
    });

    await tester.pumpWidget(buildHost(controller, scrollController));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    // 高速 fling 滑过数千像素，让旧卡片滑出、新卡片在高速期间进入视口。
    await tester.fling(find.byType(ListView), const Offset(0, -600), 8000);
    var minImagesMidFling = 999;
    for (var f = 0; f < 30; f++) {
      await tester.pump(const Duration(milliseconds: 16));
      if (scrollController.offset > 2200) {
        final count = find.byType(Image).evaluate().length;
        if (count < minImagesMidFling) minImagesMidFling = count;
      }
    }
    expect(
      minImagesMidFling,
      0,
      reason: '高速甩滑进入的新卡片应暂缓构建 Image，避免解码风暴',
    );

    await tester.pumpAndSettle();
    expect(
      find.byType(Image).evaluate().length,
      greaterThan(0),
      reason: '滚动减速停止后，当前视口内的图片应自动恢复加载',
    );
  });

  testWidgets('StatusStyleScope 响应设置变更（风格、排版、备注）', (tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final controller = FeedController(
      (cursor, {required force}) async => const FeedPage([], null),
    )..restore([
        const Status(
          id: 's1',
          mid: 's1',
          textHtml: '测试作用域联动',
          createdAt: '2026-12-14 10:00:00',
          source: 'iPhone',
          region: '广东',
          user: User(id: 'u1', name: '原昵称'),
        ),
      ], atEnd: true);
    final scrollController = ScrollController();
    addTearDown(() {
      scrollController.dispose();
      controller.dispose();
    });

    await tester.pumpWidget(buildHost(controller, scrollController));
    await tester.pumpAndSettle();

    expect(find.text('原昵称'), findsOneWidget);
    expect(find.textContaining('广东'), findsOneWidget);

    settings.applyUserRemark('u1', '自定义备注');
    await tester.pumpAndSettle();
    expect(find.text('自定义备注'), findsOneWidget);

    settings.applyStatusDisplayStyle(StatusDisplayStyle.flat);
    await tester.pumpAndSettle();
    expect(find.textContaining('广东'), findsNothing);

    settings.applyFontTuning(
      FontCategory.body,
      const FontTuning(scale: 1.2, weight: FontWeightChoice.medium),
    );
    await tester.pumpAndSettle();
    expect(find.byType(StatusCard), findsOneWidget);
  });

  testWidgets('Feed scroll & fling performance benchmark', (tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final items = _buildRealisticFeed(200);
    final controller = FeedController(
      (cursor, {required force}) async => const FeedPage([], null),
    )..restore(items, atEnd: true);
    final scrollController = ScrollController();
    addTearDown(() {
      scrollController.dispose();
      controller.dispose();
    });

    await tester.pumpWidget(buildHost(controller, scrollController));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    // Benchmark 1: 40 stepped scroll frames (~16000 px) in card mode
    final cardFrameTimes = <double>[];
    for (var step = 1; step <= 40; step++) {
      final sw = Stopwatch()..start();
      scrollController.jumpTo(step * 400.0);
      await tester.pump();
      sw.stop();
      cardFrameTimes.add(sw.elapsedMicroseconds / 1000.0);
    }

    // Benchmark 2: Re-scroll back over previously seen items (cache hit test)
    final revisitFrameTimes = <double>[];
    for (var step = 39; step >= 0; step--) {
      final sw = Stopwatch()..start();
      scrollController.jumpTo(step * 400.0);
      await tester.pump();
      sw.stop();
      revisitFrameTimes.add(sw.elapsedMicroseconds / 1000.0);
    }

    // Benchmark 3: Fast fling (velocity = 8000 px/s) measuring frames + active Image count
    await tester.fling(find.byType(ListView), const Offset(0, -500), 8000);
    final flingFrameTimes = <double>[];
    var totalImageWidgetsDuringFling = 0;
    for (var f = 0; f < 25; f++) {
      final sw = Stopwatch()..start();
      await tester.pump(const Duration(milliseconds: 16));
      sw.stop();
      flingFrameTimes.add(sw.elapsedMicroseconds / 1000.0);
      totalImageWidgetsDuringFling += find.byType(Image).evaluate().length;
    }
    await tester.pumpAndSettle();

    // Benchmark 4: Flat mode long-press highlight toggle cost (StatusList rebuilds)
    settings.applyStatusDisplayStyle(StatusDisplayStyle.flat);
    await tester.pumpAndSettle();
    scrollController.jumpTo(0);
    await tester.pump();

    final cardRect = tester.getRect(find.byType(StatusCard).first);
    final pressTimes = <double>[];
    for (var i = 0; i < 5; i++) {
      final gesture = await tester.startGesture(
        Offset(cardRect.center.dx, cardRect.top + 40),
      );
      final sw = Stopwatch()..start();
      await tester.pump(const Duration(milliseconds: 130));
      sw.stop();
      pressTimes.add(sw.elapsedMicroseconds / 1000.0);
      await gesture.up();
      await tester.pump(const Duration(milliseconds: 160));
    }

    double avg(List<double> xs) => xs.reduce((a, b) => a + b) / xs.length;
    double p95(List<double> xs) {
      final s = [...xs]..sort();
      return s[(s.length * 0.95).floor().clamp(0, s.length - 1)];
    }

    // ignore: avoid_print
    print('=== FEED SCROLL BENCHMARK ===');
    // ignore: avoid_print
    print(
      'card_scroll_forward : total=${cardFrameTimes.reduce((a, b) => a + b).toStringAsFixed(1)}ms '
      'avg=${avg(cardFrameTimes).toStringAsFixed(2)}ms p95=${p95(cardFrameTimes).toStringAsFixed(2)}ms',
    );
    // ignore: avoid_print
    print(
      'card_scroll_revisit : total=${revisitFrameTimes.reduce((a, b) => a + b).toStringAsFixed(1)}ms '
      'avg=${avg(revisitFrameTimes).toStringAsFixed(2)}ms p95=${p95(revisitFrameTimes).toStringAsFixed(2)}ms',
    );
    // ignore: avoid_print
    print(
      'fling_25frames      : total=${flingFrameTimes.reduce((a, b) => a + b).toStringAsFixed(1)}ms '
      'avg=${avg(flingFrameTimes).toStringAsFixed(2)}ms p95=${p95(flingFrameTimes).toStringAsFixed(2)}ms '
      'avgImageWidgets=${(totalImageWidgetsDuringFling / 25).toStringAsFixed(1)}',
    );
    // ignore: avoid_print
    print(
      'flat_press_highlight: avg=${avg(pressTimes).toStringAsFixed(2)}ms '
      'p95=${p95(pressTimes).toStringAsFixed(2)}ms',
    );
  });
}
