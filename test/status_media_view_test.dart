// 多视频 / 混排微博在卡片上的渲染与点击。
//
// 关注三件事：
//   1. 一条微博里的 N 个视频全都要画出来（不是只画第一个），并且标着「第几个/共几个」；
//   2. 图 + 视频混排时，按接口顺序分段渲染（图归九宫格、视频归视频墙），段数正确；
//   3. 点任意一格进播放页时，回调要拿到「整条微博的视频 + 当前序号」。
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hobo/data/follow_tags.dart';
import 'package:hobo/data/models.dart';
import 'package:hobo/data/repo.dart';
import 'package:hobo/data/settings.dart';
import 'package:hobo/data/store.dart';
import 'package:hobo/ui/localizations.dart';
import 'package:hobo/ui/theme.dart';
import 'package:hobo/ui/widgets/status_card.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

VideoInfo _video(int index, {Duration duration = const Duration(seconds: 21)}) {
  return VideoInfo(
    title: '第 ${index + 1} 段',
    cover: 'https://wx1.sinaimg.cn/orj480/v$index.jpg',
    url: 'https://f.video.weibocdn.com/o0/v$index.mp4?label=mp4_720p',
    statusId: '4900000000000099',
    duration: duration,
    index: index,
  );
}

Pic _pic(int index) => Pic(
  thumb: 'https://wx1.sinaimg.cn/orj360/p$index.jpg',
  large: 'https://wx1.sinaimg.cn/large/p$index.jpg',
);

void main() {
  late Directory tmp;
  late Settings settings;
  late Store store;
  late FollowTags tags;
  late Repo repo;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    tmp = Directory.systemTemp.createTempSync('hobo_multi_video_test_');
    settings = Settings(prefs);
    store = await Store.open(tmp);
    tags = FollowTags(store);
    repo = Repo(store: store, settings: settings, followTags: tags);
  });

  tearDown(() {
    repo.dispose();
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  Widget wrapHost(Widget home) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: settings),
        Provider.value(value: store),
        ChangeNotifierProvider.value(value: tags),
        ChangeNotifierProvider.value(value: repo),
      ],
      child: PrismApp(
        theme: hoboTheme(brightness: Brightness.dark, accentArgb: 0),
        localizationsDelegates: HoboUiLocalizations.delegates,
        supportedLocales: const [Locale('zh', 'CN')],
        locale: const Locale('zh', 'CN'),
        builder: (context, inner) => ViewScope(
          size: MediaQuery.sizeOf(context),
          isMobile: true,
          child: inner ?? const SizedBox.shrink(),
        ),
        home: SingleChildScrollView(child: home),
      ),
    );
  }

  testWidgets('9 个视频全部铺出来，角标是 n/9', (tester) async {
    final media = [for (var i = 0; i < 9; i++) StatusMedia.video(_video(i))];
    await tester.pumpWidget(
      wrapHost(
        Center(
          child: SizedBox(
            width: 360,
            child: StatusMediaView(media: media, heroScope: 's:4900000000000099'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 每一格都有自己的「第几个/共几个」角标，一格都不许丢。
    for (var i = 1; i <= 9; i++) {
      expect(
        find.text('$i/9'),
        findsOneWidget,
        reason: '第 $i 个视频没有渲染出来',
      );
      expect(find.byKey(ValueKey('video-tile-$i')), findsOneWidget);
    }
    // 时长角标也在。
    expect(find.text('00:21'), findsNWidgets(9));
  });

  testWidgets('点第 3 格拿到整条微博的视频与序号 2', (tester) async {
    final media = [for (var i = 0; i < 5; i++) StatusMedia.video(_video(i))];
    List<VideoInfo>? tapped;
    int? tappedIndex;
    await tester.pumpWidget(
      wrapHost(
        Center(
          child: SizedBox(
            width: 360,
            child: StatusMediaView(
              media: media,
              onVideo: (videos, index) {
                tapped = videos;
                tappedIndex = index;
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('video-tile-3')));
    await tester.pumpAndSettle();

    expect(tapped, isNotNull);
    expect(tapped!.length, 5);
    expect(tappedIndex, 2);
    expect(tapped![2].index, 2);
  });

  testWidgets('图 + 视频 + 图 分成三段渲染，图片各归各的九宫格', (tester) async {
    final media = [
      StatusMedia.pic(_pic(0)),
      StatusMedia.pic(_pic(1)),
      StatusMedia.video(_video(0)),
      StatusMedia.video(_video(1)),
      StatusMedia.pic(_pic(2)),
    ];
    await tester.pumpWidget(
      wrapHost(
        Center(
          child: SizedBox(
            width: 360,
            child: StatusMediaView(media: media, heroScope: 's:9'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final grids = tester.widgetList<PicGrid>(find.byType(PicGrid)).toList();
    expect(grids.length, 2, reason: '图片被视频劈成两段，应该是两个九宫格');
    expect(grids[0].pics.length, 2);
    expect(grids[1].pics.length, 1);
    // 两段图的作用域必须不同，否则 Hero tag 会撞。
    expect(grids[0].heroScope, isNot(grids[1].heroScope));
    expect(find.byKey(const ValueKey('video-tile-1')), findsOneWidget);
    expect(find.byKey(const ValueKey('video-tile-2')), findsOneWidget);
  });

  testWidgets('单个视频不画序号角标，标题照旧显示', (tester) async {
    await tester.pumpWidget(
      wrapHost(
        Center(
          child: SizedBox(
            width: 360,
            child: StatusMediaView(media: [StatusMedia.video(_video(0))]),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('第 1 段'), findsOneWidget);
    expect(find.text('1/1'), findsNothing);
    expect(find.byType(PicGrid), findsNothing);
  });

  testWidgets('整张卡片：多视频微博给出视频墙，不再是九宫格封面', (tester) async {
    final status = Status(
      id: '4900000000000099',
      mid: '4900000000000099',
      textHtml: '九段小视频',
      createdAt: '',
      source: '',
      media: [for (var i = 0; i < 9; i++) StatusMedia.video(_video(i))],
    );
    await tester.pumpWidget(
      wrapHost(StatusCard(status: status, showActions: false)),
    );
    await tester.pumpAndSettle();

    expect(find.byType(PicGrid), findsNothing);
    expect(find.text('9/9'), findsOneWidget);
    expect(find.byKey(const ValueKey('video-tile-1')), findsOneWidget);
  });
}
