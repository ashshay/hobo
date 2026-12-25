// 方案 B 多视频 / 混排微博在卡片上的渲染、展开与点击。
//
// 关注：
//   1. 9 个视频默认焦点收束（主视频 16:9 + 4 格缩略条 + `+5`），展开后 9 格全显且带时长；
//   2. 4 个视频为 1 主视频 + 3 格缩略条（无多余空位）；3 个视频为 1 大 + 2 小；
//   3. 2 个视频为 2 列并排；1 视频 + 1 图为左视频右图片 1.35:1 横排；
//   4. 多项混排统一走方案 B 焦点视图，不再按类型拆成两个 PicGrid；
//   5. 点任意视频/图片均传回完整列表与真实序号；单视频补齐时长角标。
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

VideoInfo _video(
  int index, {
  Duration duration = const Duration(seconds: 21),
  int width = 0,
  int height = 0,
}) {
  return VideoInfo(
    title: '第 ${index + 1} 段',
    cover: 'https://wx1.sinaimg.cn/orj480/v$index.jpg',
    url: 'https://f.video.weibocdn.com/o0/v$index.mp4?label=mp4_720p',
    statusId: '4900000000000099',
    duration: duration,
    index: index,
    qualities: width > 0 && height > 0
        ? [
            VideoQuality(
              label: '720p',
              url: 'https://f.video.weibocdn.com/o0/v$index.mp4?label=mp4_720p',
              width: width,
              height: height,
            ),
          ]
        : const [],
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

  testWidgets('9 个视频默认焦点收束（主视频 + 4 格 + +5），展开后全部可见', (tester) async {
    final media = [for (var i = 0; i < 9; i++) StatusMedia.video(_video(i))];
    await tester.pumpWidget(
      wrapHost(
        Center(
          child: SizedBox(
            width: 348,
            child: StatusMediaView(media: media, heroScope: 's:4900000000000099'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('第 1 段'), findsOneWidget);
    expect(find.text('+5'), findsOneWidget);
    expect(find.text('共 9 段视频 · 焦点收束'), findsOneWidget);
    expect(find.text('展开全部 ›'), findsOneWidget);
    for (var i = 1; i <= 5; i++) {
      expect(find.byKey(ValueKey('video-tile-$i')), findsOneWidget);
    }
    expect(find.byKey(const ValueKey('video-tile-6')), findsNothing);

    await tester.tap(find.text('展开全部 ›'));
    await tester.pumpAndSettle();

    for (var i = 1; i <= 9; i++) {
      expect(
        find.byKey(ValueKey('video-tile-$i')),
        findsOneWidget,
        reason: '展开后第 $i 个视频没有渲染出来',
      );
    }
    expect(find.text('00:21'), findsNWidgets(9));
    expect(find.text('收起 ∧'), findsOneWidget);

    await tester.tap(find.text('收起 ∧'));
    await tester.pumpAndSettle();
    expect(find.text('+5'), findsOneWidget);
    expect(find.byKey(const ValueKey('video-tile-6')), findsNothing);
  });

  testWidgets('4 个视频为 1 主视频 + 3 格缩略条，无 +N 遮罩', (tester) async {
    final media = [for (var i = 0; i < 4; i++) StatusMedia.video(_video(i))];
    await tester.pumpWidget(
      wrapHost(
        Center(
          child: SizedBox(
            width: 348,
            child: StatusMediaView(media: media),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    for (var i = 1; i <= 4; i++) {
      expect(find.byKey(ValueKey('video-tile-$i')), findsOneWidget);
    }
    expect(find.byKey(const ValueKey('video-tile-5')), findsNothing);
    expect(find.text('展开全部 ›'), findsNothing);
    expect(find.text('点缩略格切换 ›'), findsOneWidget);
  });

  testWidgets('点第 3 格拿到整条微博的视频与序号 2（3 视频 1+2 焦点栅格）', (tester) async {
    final media = [for (var i = 0; i < 3; i++) StatusMedia.video(_video(i))];
    List<VideoInfo>? tapped;
    int? tappedIndex;
    await tester.pumpWidget(
      wrapHost(
        Center(
          child: SizedBox(
            width: 348,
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
    expect(tapped!.length, 3);
    expect(tappedIndex, 2);
    expect(tapped![2].index, 2);
  });

  testWidgets('图 + 视频 + 图 走统一焦点布局，不拆成两个 PicGrid 且索引正确', (tester) async {
    final media = [
      StatusMedia.pic(_pic(0)),
      StatusMedia.pic(_pic(1)),
      StatusMedia.video(_video(0)),
      StatusMedia.video(_video(1)),
      StatusMedia.pic(_pic(2)),
    ];
    List<Pic>? tappedPics;
    int? tappedPicIdx;
    List<VideoInfo>? tappedVideos;
    int? tappedVideoIdx;
    await tester.pumpWidget(
      wrapHost(
        Center(
          child: SizedBox(
            width: 348,
            child: StatusMediaView(
              media: media,
              heroScope: 's:9',
              onImage: (pics, idx) {
                tappedPics = pics;
                tappedPicIdx = idx;
              },
              onVideo: (videos, idx) {
                tappedVideos = videos;
                tappedVideoIdx = idx;
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(PicGrid), findsNothing);
    expect(find.text('共 5 项媒体 · 2 视频 3 图'), findsOneWidget);
    expect(find.byKey(const ValueKey('video-tile-1')), findsOneWidget);
    expect(find.byKey(const ValueKey('video-tile-2')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('video-tile-2')));
    await tester.pumpAndSettle();
    expect(tappedVideos?.length, 2);
    expect(tappedVideoIdx, 1);

    final heroes = tester.widgetList<Hero>(find.byType(Hero)).toList();
    expect(heroes.length, 3, reason: '三张配图应各自保有唯一 Hero');
    expect(heroes.map((h) => h.tag).toSet().length, 3);

    await tester.tap(find.byType(Hero).last);
    await tester.pumpAndSettle();
    expect(tappedPics?.length, 3);
    expect(tappedPicIdx, 2);
  });

  testWidgets('1 视频 + 1 图片为左视频右图片横排', (tester) async {
    final media = [
      StatusMedia.pic(_pic(0)),
      StatusMedia.video(_video(0)),
    ];
    await tester.pumpWidget(
      wrapHost(
        Center(
          child: SizedBox(
            width: 348,
            child: StatusMediaView(media: media, heroScope: 's:2'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final videoRect = tester.getRect(find.byKey(const ValueKey('video-tile-1')));
    final picRect = tester.getRect(find.byType(Hero));
    expect(videoRect.left, lessThan(picRect.left));
    expect(videoRect.width, greaterThan(picRect.width));
    expect(videoRect.height, closeTo(picRect.height, 0.5));
  });

  testWidgets('2 个视频按比例选择 4:3（均横屏）或 4:5（默认/竖屏）', (tester) async {
    await tester.pumpWidget(
      wrapHost(
        Center(
          child: SizedBox(
            width: 348,
            child: StatusMediaView(
              media: [
                StatusMedia.video(_video(0, width: 1280, height: 720)),
                StatusMedia.video(_video(1, width: 1280, height: 720)),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final landRect = tester.getRect(find.byKey(const ValueKey('video-tile-1')));
    expect(landRect.width, greaterThan(landRect.height));

    await tester.pumpWidget(
      wrapHost(
        Center(
          child: SizedBox(
            width: 348,
            child: StatusMediaView(
              media: [
                StatusMedia.video(_video(0, width: 720, height: 1280)),
                StatusMedia.video(_video(1, width: 720, height: 1280)),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final portRect = tester.getRect(find.byKey(const ValueKey('video-tile-1')));
    expect(portRect.height, greaterThan(portRect.width));
  });

  testWidgets('单个视频不画序号角标，标题和时长角标均显示', (tester) async {
    await tester.pumpWidget(
      wrapHost(
        Center(
          child: SizedBox(
            width: 348,
            child: StatusMediaView(media: [StatusMedia.video(_video(0))]),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('第 1 段'), findsOneWidget);
    expect(find.text('00:21'), findsOneWidget);
    expect(find.text('1/1'), findsNothing);
    expect(find.byType(PicGrid), findsNothing);
  });

  testWidgets('整张卡片：多视频微博给出方案 B 焦点视图，无九宫格', (tester) async {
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
    expect(find.text('+5'), findsOneWidget);
    expect(find.byKey(const ValueKey('video-tile-1')), findsOneWidget);
  });

  testWidgets('卡片缩略图的 Hero 自带圆角穿梭层，飞进正文不会变成方角', (tester) async {
    final status = Status(
      id: '4900000000000100',
      mid: '4900000000000100',
      textHtml: '一张图',
      createdAt: '',
      source: '',
      media: [StatusMedia.pic(_pic(0))],
    );
    await tester.pumpWidget(wrapHost(StatusCard(status: status, showActions: false)));
    await tester.pumpAndSettle();

    final heroes = tester.widgetList<Hero>(find.byType(Hero)).toList();
    expect(heroes, isNotEmpty);
    expect(
      heroes.every((hero) => hero.flightShuttleBuilder != null),
      isTrue,
      reason: '没有穿梭层的 Hero 会直接画未裁角的 RemoteImage',
    );

    final heroContext = tester.element(find.byType(Hero).first);
    final shuttle = heroes.first.flightShuttleBuilder!(
      heroContext,
      const AlwaysStoppedAnimation<double>(0.5),
      HeroFlightDirection.push,
      heroContext,
      heroContext,
    );
    expect(shuttle, isA<ClipRRect>());
    expect(
      (shuttle as ClipRRect).borderRadius,
      BorderRadius.circular(AppCorner.md),
    );
  });
}
