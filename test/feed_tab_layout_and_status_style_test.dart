import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hobo/data/follow_tags.dart';
import 'package:hobo/data/models.dart' show Status, User;
import 'package:hobo/data/repo.dart';
import 'package:hobo/data/settings.dart';
import 'package:hobo/data/store.dart';
import 'package:hobo/ui/chrome.dart';
import 'package:hobo/ui/localizations.dart';
import 'package:hobo/ui/pages/feed_page.dart';
import 'package:hobo/ui/pages/settings_page.dart';
import 'package:hobo/ui/theme.dart';
import 'package:hobo/ui/widgets/common.dart';
import 'package:hobo/ui/widgets/pager.dart';
import 'package:hobo/ui/widgets/status_card.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

Status _status(String id, String text) => Status(
  id: id,
  mid: id,
  textHtml: text,
  createdAt: '2026-12-14 10:00:00',
  source: '',
);

Widget _host(
  Settings settings,
  Store store,
  FollowTags tags,
  Repo repo,
  Widget home,
) {
  return MultiProvider(
    providers: [
      ChangeNotifierProvider.value(value: settings),
      Provider.value(value: store),
      ChangeNotifierProvider.value(value: tags),
      ChangeNotifierProvider.value(value: repo),
      ChangeNotifierProvider.value(value: ChromeController()),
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
      home: home,
    ),
  );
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
    tmp = Directory.systemTemp.createTempSync('hobo_layout_style_test_');
    store = await Store.open(tmp);
    tags = FollowTags(store);
    repo = Repo(store: store, settings: settings, followTags: tags);
  });

  tearDown(() {
    repo.dispose();
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  test('栏目展示方式与微博展示风格默认与持久化', () async {
    expect(settings.feedTabLayout, FeedTabLayout.folded);
    expect(settings.statusDisplayStyle, StatusDisplayStyle.card);
    expect(settings.statusColorsMonet, isTrue);
    expect(FeedTabLayout.fromKey('folded'), FeedTabLayout.folded);
    expect(StatusDisplayStyle.fromKey('flat'), StatusDisplayStyle.flat);
    expect(FeedTabLayout.fromKey('unknown'), FeedTabLayout.flat);
    expect(StatusDisplayStyle.fromKey('unknown'), StatusDisplayStyle.card);

    settings
      ..applyFeedTabLayout(FeedTabLayout.folded)
      ..applyStatusDisplayStyle(StatusDisplayStyle.flat)
      ..applyStatusColorsMonet(false);
    final reloaded = Settings(await SharedPreferences.getInstance());
    expect(reloaded.feedTabLayout, FeedTabLayout.folded);
    expect(reloaded.statusDisplayStyle, StatusDisplayStyle.flat);
    expect(reloaded.statusColorsMonet, isFalse);
    expect(reloaded.foldedFeedTabs, isTrue);
    expect(reloaded.flatStatusStyle, isTrue);
  });

  test('顶栏固定按钮默认全部显示，可保存顺序与增删并去重', () async {
    expect(settings.feedTopBarButtons, FeedTopBarButton.values);
    expect(FeedTopBarButton.fromKey('search'), FeedTopBarButton.search);
    expect(FeedTopBarButton.fromKey('unknown'), isNull);

    settings.applyFeedTopBarButtons([
      FeedTopBarButton.search,
      FeedTopBarButton.settings,
      FeedTopBarButton.search,
    ]);
    final reloaded = Settings(await SharedPreferences.getInstance());
    expect(reloaded.feedTopBarButtons, [
      FeedTopBarButton.search,
      FeedTopBarButton.settings,
    ]);

    settings.applyFeedTopBarButtons([
      FeedTopBarButton.history,
      FeedTopBarButton.search,
      FeedTopBarButton.settings,
    ]);
    expect(Settings(await SharedPreferences.getInstance()).feedTopBarButtons, [
      FeedTopBarButton.history,
      FeedTopBarButton.search,
      FeedTopBarButton.settings,
    ]);

    // 空列表表示全部隐藏，且重启后保持隐藏（不再回退默认）。
    settings.applyFeedTopBarButtons(const []);
    expect(settings.feedTopBarButtons, isEmpty);
    expect(
      Settings(await SharedPreferences.getInstance()).feedTopBarButtons,
      isEmpty,
    );
  });

  test('顶栏按钮配置里的未知 key 回退默认，空配置保持全部隐藏', () async {
    SharedPreferences.setMockInitialValues({
      'feed_topbar_buttons': ['settings', 'unknown', 'settings', 'search'],
    });
    final prefs = await SharedPreferences.getInstance();
    expect(Settings(prefs).feedTopBarButtons, [
      FeedTopBarButton.settings,
      FeedTopBarButton.search,
    ]);

    SharedPreferences.setMockInitialValues({
      'feed_topbar_buttons': ['unknown'],
    });
    expect(
      Settings(await SharedPreferences.getInstance()).feedTopBarButtons,
      FeedTopBarButton.values,
    );

    SharedPreferences.setMockInitialValues({
      'feed_topbar_buttons': <String>[],
    });
    expect(
      Settings(await SharedPreferences.getInstance()).feedTopBarButtons,
      isEmpty,
    );
  });

  test('升级到 build 49 后首次启动强制折叠，之后仍可切回平铺', () async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('feed_tab_layout', 'flat');
    await prefs.remove('feed_tab_layout_forced_folded_v49');

    final migrated = Settings(prefs);
    expect(migrated.feedTabLayout, FeedTabLayout.folded);
    expect(prefs.getString('feed_tab_layout'), 'folded');

    migrated.applyFeedTabLayout(FeedTabLayout.flat);
    final reloaded = Settings(await SharedPreferences.getInstance());
    expect(reloaded.feedTabLayout, FeedTabLayout.flat);
  });

  testWidgets('设置-浏览与显示里两个新设置项可切换', (tester) async {
    await tester.pumpWidget(
      _host(settings, store, tags, repo, const SettingsPage()),
    );
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(find.text('浏览与显示'), 240);
    await tester.pumpAndSettle();
    final browseRow = tester.widget<HoboRow>(
      find.ancestor(
        of: find.text('浏览与显示'),
        matching: find.byType(HoboRow),
      ).first,
    );
    browseRow.onPressed!();
    await tester.pumpAndSettle();

    expect(find.text('微博页栏目'), findsOneWidget);
    expect(find.text('栏目展示方式'), findsOneWidget);
    expect(find.text('微博展示风格'), findsOneWidget);
    expect(find.text('顶栏固定按钮'), findsOneWidget);
    expect(find.text('微博底色跟随 Monet'), findsOneWidget);
    expect(find.text('逆序浏览'), findsOneWidget);

    HoboRow rowOf(String title) => tester.widget<HoboRow>(
      find.ancestor(
        of: find.text(title),
        matching: find.byType(HoboRow),
      ).first,
    );

    rowOf('栏目展示方式').onPressed!();
    await tester.pumpAndSettle();
    expect(find.text('平铺'), findsWidgets);
    expect(find.text('折叠'), findsWidgets);
    await tester.tap(find.text('折叠').last);
    await tester.pumpAndSettle();
    expect(settings.feedTabLayout, FeedTabLayout.folded);

    rowOf('微博展示风格').onPressed!();
    await tester.pumpAndSettle();
    expect(find.text('卡片'), findsWidgets);
    expect(find.text('扁平'), findsWidgets);
    await tester.tap(find.text('扁平').last);
    await tester.pumpAndSettle();
    expect(settings.statusDisplayStyle, StatusDisplayStyle.flat);

    rowOf('顶栏固定按钮').onPressed!();
    await tester.pumpAndSettle();
    expect(find.text('顶栏固定按钮（可拖动排序）'), findsOneWidget);
    // 取消勾选「设置」，保存后只剩其余 4 个按钮。
    await tester.tap(
      find.descendant(
        of: find
            .ancestor(
              of: find.text('设置'),
              matching: find.byType(HoboRow),
            )
            .last,
        matching: find.byType(Checkbox),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(settings.feedTopBarButtons, [
      FeedTopBarButton.superTopic,
      FeedTopBarButton.history,
      FeedTopBarButton.favorites,
      FeedTopBarButton.search,
    ]);

    // 全部取消也能保存：固定图标为空。
    rowOf('顶栏固定按钮').onPressed!();
    await tester.pumpAndSettle();
    for (final label in ['超话', '浏览历史', '收藏', '搜索']) {
      await tester.tap(
        find.descendant(
          of: find
              .ancestor(of: find.text(label), matching: find.byType(HoboRow))
              .last,
          matching: find.byType(Checkbox),
        ),
      );
      await tester.pumpAndSettle();
    }
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(settings.feedTopBarButtons, isEmpty);
    expect(find.textContaining('已全部隐藏'), findsOneWidget);

    final monetSwitch = tester.widget<Switch>(
      find.descendant(
        of: find
            .ancestor(
              of: find.text('微博底色跟随 Monet'),
              matching: find.byType(HoboRow),
            )
            .first,
        matching: find.byType(Switch),
      ),
    );
    expect(monetSwitch.value, isTrue);
    monetSwitch.onChanged!(false);
    await tester.pumpAndSettle();
    expect(settings.statusColorsMonet, isFalse);

    final reverseSwitch = tester.widget<Switch>(
      find.descendant(
        of: find
            .ancestor(
              of: find.text('逆序浏览'),
              matching: find.byType(HoboRow),
            )
            .first,
        matching: find.byType(Switch),
      ),
    );
    expect(reverseSwitch.value, isFalse);
    reverseSwitch.onChanged!(true);
    await tester.pumpAndSettle();
    expect(settings.reverseBrowse, isTrue);
  });

  testWidgets('扁平风格下微博卡片无底色无边框，卡片风格保持原样', (tester) async {
    final status = _status('s1', '这是一条测试微博');
    Widget card() => _host(settings, store, tags, repo, StatusCard(status: status));

    await tester.pumpWidget(card());
    await tester.pumpAndSettle();
    final normal = tester.widget<HoboCard>(find.byType(HoboCard).first);
    expect(normal.fill, isNull);
    expect(normal.border, isNull);
    expect(normal.padding, const EdgeInsets.all(16));

    settings.applyStatusDisplayStyle(StatusDisplayStyle.flat);
    await tester.pumpWidget(card());
    await tester.pumpAndSettle();
    final flat = tester.widget<HoboCard>(find.byType(HoboCard).first);
    expect(flat.fill, const Color(0x00000000));
    expect(flat.border, BorderSide.none);
    expect(flat.padding.horizontal, 0);
  });

  testWidgets('折叠模式顶栏双胶囊：当前高亮、下一个不高亮、点击前移并循环', (tester) async {
    settings
      ..applyVisibleFeedTabs(['follow', 'recommend', 'favorites', 'nearby'])
      ..applyFeedTab(const FeedTabSelection(FeedTabItem.recommend))
      ..applyFeedTabKey('recommend')
      ..applyFeedTabLayout(FeedTabLayout.folded);

    await tester.pumpWidget(_host(settings, store, tags, repo, const FeedPage()));
    await tester.pumpAndSettle();

    // 顶栏不再显示「微博」字样。
    expect(find.text('微博'), findsNothing);
    String capsuleText(Key key) => tester
        .widget<Text>(
          find.descendant(of: find.byKey(key), matching: find.byType(Text)),
        )
        .data!;
    PressSurface surfaceOf(Key key) => tester.widget<PressSurface>(
      find.descendant(of: find.byKey(key), matching: find.byType(PressSurface)),
    );
    const transparent = Color(0x00000000);

    expect(capsuleText(const ValueKey('feed-tab-current')), '推荐');
    expect(capsuleText(const ValueKey('feed-tab-next')), '收藏');
    expect(
      surfaceOf(const ValueKey('feed-tab-current')).fill,
      isNot(transparent),
    );
    expect(surfaceOf(const ValueKey('feed-tab-next')).fill, transparent);

    // 点下一个胶囊：它补到第一位并高亮，再显示下一个顺序胶囊（附近）。
    await tester.tap(find.byKey(const ValueKey('feed-tab-next')));
    await tester.pumpAndSettle();
    expect(settings.feedTabKey, 'favorites');
    expect(capsuleText(const ValueKey('feed-tab-current')), '收藏');
    expect(capsuleText(const ValueKey('feed-tab-next')), '附近');
    expect(
      surfaceOf(const ValueKey('feed-tab-current')).fill,
      isNot(transparent),
    );
    expect(surfaceOf(const ValueKey('feed-tab-next')).fill, transparent);

    // 到最后一个栏目时，第二个胶囊循环显示第一个栏目。
    await tester.tap(find.byKey(const ValueKey('feed-tab-next')));
    await tester.pumpAndSettle();
    expect(settings.feedTabKey, 'nearby');
    expect(capsuleText(const ValueKey('feed-tab-current')), '附近');
    expect(capsuleText(const ValueKey('feed-tab-next')), '关注');
  });

  testWidgets('折叠模式展开全部胶囊：指示箭头旋转，点选后收起', (tester) async {
    settings
      ..applyVisibleFeedTabs(['follow', 'recommend', 'favorites', 'nearby'])
      ..applyFeedTab(const FeedTabSelection(FeedTabItem.recommend))
      ..applyFeedTabKey('recommend')
      ..applyFeedTabLayout(FeedTabLayout.folded);

    await tester.pumpWidget(_host(settings, store, tags, repo, const FeedPage()));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('feed-tab-option-recommend')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('feed-tab-expand')));
    await tester.pumpAndSettle();
    for (final key in ['follow', 'recommend', 'favorites', 'nearby']) {
      expect(
        find.byKey(ValueKey('feed-tab-option-$key')),
        findsOneWidget,
        reason: '展开后缺少栏目胶囊「$key」',
      );
    }
    final rotation = tester.widget<AnimatedRotation>(
      find.descendant(
        of: find.byKey(const ValueKey('feed-tab-expand')),
        matching: find.byType(AnimatedRotation),
      ),
    );
    expect(rotation.turns, 0.5);

    await tester.tap(find.byKey(const ValueKey('feed-tab-option-favorites')));
    await tester.pumpAndSettle();
    expect(settings.feedTabKey, 'favorites');
    expect(find.byKey(const ValueKey('feed-tab-option-favorites')), findsNothing);
    expect(
      tester
          .widget<AnimatedRotation>(
            find.descendant(
              of: find.byKey(const ValueKey('feed-tab-expand')),
              matching: find.byType(AnimatedRotation),
            ),
          )
          .turns,
      0,
    );
  });

  testWidgets('折叠模式窄屏顶栏不溢出，右侧全部图标可见', (tester) async {
    settings
      ..applyVisibleFeedTabs(['follow', 'recommend', 'favorites', 'nearby'])
      ..applyFeedTab(const FeedTabSelection(FeedTabItem.recommend))
      ..applyFeedTabKey('recommend')
      ..applyFeedTabLayout(FeedTabLayout.folded);

    for (final width in [412.0, 360.0, 320.0]) {
      tester.view.physicalSize = Size(width, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      // 折叠与平铺两种模式下，右侧图标的尺寸与位置必须完全一致；
      // 且顶栏不产生 RenderFlex overflow（黄黑条纹）。
      final rightButtons = ['超话', '浏览历史', '收藏', '搜索', '设置'];
      Future<Map<String, Rect>> rectsOf(FeedTabLayout layout) async {
        settings.applyFeedTabLayout(layout);
        await tester.pumpWidget(
          _host(settings, store, tags, repo, const FeedPage()),
        );
        await tester.pumpAndSettle();
        return {
          for (final tooltip in rightButtons)
            tooltip: tester.getRect(find.byTooltip(tooltip)),
        };
      }

      final flatRects = await rectsOf(FeedTabLayout.flat);
      final foldedRects = await rectsOf(FeedTabLayout.folded);
      for (final tooltip in rightButtons) {
        final flat = flatRects[tooltip]!;
        final folded = foldedRects[tooltip]!;
        expect(folded.width, closeTo(flat.width, 0.01),
            reason: '「$tooltip」按钮尺寸与平铺模式不一致');
        expect(folded.left, closeTo(flat.left, 0.01),
            reason: '「$tooltip」按钮位置与平铺模式不一致');
        expect(folded.right, lessThanOrEqualTo(width));
      }

      expect(find.text('推荐'), findsWidgets);
      expect(find.text('微博'), findsNothing);
      // 320dp 放不下两个胶囊时只保留当前胶囊；360dp 起显示下一个。
      if (width >= 360) {
        expect(find.byKey(const ValueKey('feed-tab-next')), findsOneWidget);
      } else {
        expect(find.byKey(const ValueKey('feed-tab-next')), findsNothing);
      }
      expect(find.text('发微博'), findsNothing);
    }
  });

  testWidgets('折叠模式顶栏有空位时补位更多栏目，隐藏顶栏按钮后补位更多', (tester) async {
    settings
      ..applyVisibleFeedTabs(['follow', 'recommend', 'favorites', 'nearby'])
      ..applyFeedTab(const FeedTabSelection(FeedTabItem.recommend))
      ..applyFeedTabKey('recommend')
      ..applyFeedTabLayout(FeedTabLayout.folded);

    Future<int> visibleCount(double width) async {
      tester.view.physicalSize = Size(width, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        _host(settings, store, tags, repo, const FeedPage()),
      );
      await tester.pumpAndSettle();
      return find
          .byWidgetPredicate(
            (widget) =>
                widget.key is ValueKey<String> &&
                ((widget.key as ValueKey<String>).value == 'feed-tab-current' ||
                    (widget.key as ValueKey<String>).value.startsWith(
                      'feed-tab-next',
                    )),
          )
          .evaluate()
          .length;
    }

    // 窄屏仍保持原有行为：只保留当前 + 下一个。
    expect(await visibleCount(360), 2);
    // 宽屏有空位时自动补入更多后续栏目。
    expect(await visibleCount(800), greaterThan(2));

    // 隐藏掉大部分顶栏按钮后，同一宽度下能补入的栏目更多。
    settings.applyFeedTopBarButtons([FeedTopBarButton.settings]);
    expect(await visibleCount(360), greaterThan(2));

    // 点补位出来的第三个胶囊能切到对应栏目。
    await tester.tap(find.byKey(const ValueKey('feed-tab-next-2')));
    await tester.pumpAndSettle();
    expect(settings.feedTabKey, isNot('recommend'));
  });

  testWidgets('首页顶栏按设置顺序渲染按钮，隐藏的按钮不再出现', (tester) async {
    settings.applyFeedTopBarButtons([
      FeedTopBarButton.settings,
      FeedTopBarButton.search,
      FeedTopBarButton.superTopic,
    ]);
    await tester.pumpWidget(
      _host(settings, store, tags, repo, const FeedPage()),
    );
    await tester.pumpAndSettle();

    final settingsRect = tester.getRect(find.byTooltip('设置'));
    final searchRect = tester.getRect(find.byTooltip('搜索'));
    final superTopicRect = tester.getRect(find.byTooltip('超话'));
    expect(settingsRect.left, lessThan(searchRect.left));
    expect(searchRect.left, lessThan(superTopicRect.left));
    expect(find.byTooltip('浏览历史'), findsNothing);
    expect(find.byTooltip('收藏'), findsNothing);

    // 重新勾选全部按钮后按钮恢复完整。
    settings.applyFeedTopBarButtons(FeedTopBarButton.values);
    await tester.pumpWidget(
      _host(settings, store, tags, repo, const FeedPage()),
    );
    await tester.pumpAndSettle();
    expect(find.byTooltip('浏览历史'), findsOneWidget);
    expect(find.byTooltip('收藏'), findsOneWidget);
    expect(find.byTooltip('设置'), findsOneWidget);
  });

  testWidgets('折叠模式隐藏全部固定按钮后，栏目胶囊组居中且仍可展开', (tester) async {
    tester.view.physicalSize = const Size(412, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    settings
      ..applyVisibleFeedTabs(['follow', 'recommend', 'favorites', 'nearby'])
      ..applyFeedTab(const FeedTabSelection(FeedTabItem.recommend))
      ..applyFeedTabKey('recommend')
      ..applyFeedTabLayout(FeedTabLayout.folded)
      ..applyFeedTopBarButtons(const []);

    await tester.pumpWidget(_host(settings, store, tags, repo, const FeedPage()));
    await tester.pumpAndSettle();

    for (final tooltip in ['超话', '浏览历史', '收藏', '搜索', '设置']) {
      expect(find.byTooltip(tooltip), findsNothing);
    }
    expect(find.byKey(const ValueKey('feed-top-toolbar')), findsOneWidget);

    // 当前 + 后续栏目胶囊组成的胶囊组，其中心落在整条顶栏（屏幕）中线上。
    final capsuleFinder = find.byWidgetPredicate((widget) {
      final key = widget.key;
      return key is ValueKey<String> &&
          (key.value == 'feed-tab-current' ||
              key.value.startsWith('feed-tab-next'));
    });
    final rects = [
      for (var i = 0; i < capsuleFinder.evaluate().length; i++)
        tester.getRect(capsuleFinder.at(i)),
    ];
    expect(rects, isNotEmpty);
    final left = rects.map((r) => r.left).reduce((a, b) => a < b ? a : b);
    final right = rects.map((r) => r.right).reduce((a, b) => a > b ? a : b);
    expect((left + right) / 2, closeTo(412 / 2, 0.5));

    // 展开箭头仍在右缘，可继续展开全部栏目。
    final expand = tester.getRect(find.byKey(const ValueKey('feed-tab-expand')));
    expect(expand.right, lessThanOrEqualTo(412));
    expect(expand.right, greaterThan(412 - 40));
    await tester.tap(find.byKey(const ValueKey('feed-tab-expand')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('feed-tab-option-nearby')),
      findsOneWidget,
    );
  });

  testWidgets('平铺模式隐藏全部固定按钮后，一级顶栏整体消失', (tester) async {
    tester.view.physicalSize = const Size(412, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    settings
      ..applyVisibleFeedTabs(['follow', 'recommend', 'favorites', 'nearby'])
      ..applyFeedTab(const FeedTabSelection(FeedTabItem.recommend))
      ..applyFeedTabKey('recommend')
      ..applyFeedTabLayout(FeedTabLayout.flat);

    await tester.pumpWidget(_host(settings, store, tags, repo, const FeedPage()));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('feed-top-toolbar')), findsOneWidget);
    expect(
      tester.getRect(find.byType(HoboBlurBar)).height,
      greaterThan(56),
    );

    settings.applyFeedTopBarButtons(const []);
    await tester.pumpWidget(_host(settings, store, tags, repo, const FeedPage()));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('feed-top-toolbar')), findsNothing);
    for (final tooltip in ['超话', '浏览历史', '收藏', '搜索', '设置']) {
      expect(find.byTooltip(tooltip), findsNothing);
    }
    // 栏目行直接顶到状态栏下方：整块头部只剩 46dp 的栏目行。
    expect(tester.getRect(find.byType(HoboBlurBar)).height, closeTo(46, 0.5));
    expect(find.text('推荐'), findsWidgets);
  });

  testWidgets('信息流左右滑在栏目首尾之间循环切换', (tester) async {
    settings
      // 游客会从「关注」自动落到「推荐」；用推荐做首栏验证首尾循环。
      ..applyVisibleFeedTabs(['recommend', 'special', 'favorites', 'nearby'])
      ..applyFeedTab(const FeedTabSelection(FeedTabItem.recommend))
      ..applyFeedTabKey('recommend')
      ..applyFeedTabLayout(FeedTabLayout.folded);
    await tester.pumpWidget(
      _host(settings, store, tags, repo, const FeedPage()),
    );
    await tester.pumpAndSettle();

    // 第一栏往右滑：绕到最后一栏。
    await tester.drag(find.byType(HoboPager), const Offset(400, 0));
    await tester.pumpAndSettle();
    expect(settings.feedTabKey, 'nearby');

    // 最后一栏往左滑：绕回第一栏。
    await tester.drag(find.byType(HoboPager), const Offset(-400, 0));
    await tester.pumpAndSettle();
    expect(settings.feedTabKey, 'recommend');
  });

  testWidgets('列表页转发评论点赞操作栏行高小于详情页', (tester) async {
    final status = _status('s1', '这是一条测试微博');
    Widget row(bool compact) => _host(
      settings,
      store,
      tags,
      repo,
      ActionRow(status: status, compact: compact),
    );

    await tester.pumpWidget(row(true));
    await tester.pumpAndSettle();
    expect(
      find.byWidgetPredicate(
        (widget) => widget is SizedBox && widget.height == 28,
      ),
      findsNWidgets(3),
    );

    await tester.pumpWidget(row(false));
    await tester.pumpAndSettle();
    expect(
      find.byWidgetPredicate(
        (widget) => widget is SizedBox && widget.height == 40,
      ),
      findsNWidgets(3),
    );
  });

  testWidgets('扁平风格对齐国际版：头部精简、引用块浅底边框、操作栏右对齐', (tester) async {
    const quote = Status(
      id: 'q1',
      mid: 'q1',
      textHtml: '被转发的原微博正文',
      createdAt: '2026-12-14 09:00:00',
      source: '',
      user: User(id: 'u2', name: '原作者'),
      reposts: 12,
      comments: 34,
      attitudes: 56,
    );
    const status = Status(
      id: 's9',
      mid: 's9',
      textHtml: '主微博正文',
      createdAt: '2026-12-14 10:00:00',
      source: '微博网页版',
      user: User(id: 'u1', name: '作者'),
      retweeted: quote,
      reposts: 3,
      comments: 4,
      attitudes: 5,
      region: '重庆',
    );

    Widget card() =>
        _host(settings, store, tags, repo, const SizedBox(width: 400, child: StatusCard(status: status)));
    await tester.pumpWidget(card());
    await tester.pumpAndSettle();
    // 卡片风格保留 IP 属地。
    expect(find.textContaining('重庆'), findsOneWidget);

    settings.applyStatusDisplayStyle(StatusDisplayStyle.flat);
    await tester.pumpWidget(card());
    await tester.pumpAndSettle();
    // 扁平风格：不再显示 IP 属地与精确时间，只留时间 + 来源；
    // 引用块改为浅色底 + 细边框的圆角卡片，不再重复堆一行统计数字。
    expect(find.textContaining('重庆'), findsNothing);
    expect(find.textContaining('微博网页版'), findsOneWidget);
    expect(find.text('转发 12  评论 34  赞 56'), findsNothing);
    expect(find.text('@原作者'), findsOneWidget);
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is Container &&
            widget.decoration is ShapeDecoration &&
            (widget.decoration as ShapeDecoration).shape
                    is RoundedSuperellipseBorder &&
            ((widget.decoration as ShapeDecoration).shape
                        as RoundedSuperellipseBorder)
                    .side
                    .width ==
                0.8 &&
            (widget.decoration as ShapeDecoration).color != null,
      ),
      findsOneWidget,
      reason: '扁平风格下被转发的原微博应带浅色背景和细边框',
    );
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is DecoratedBox &&
            widget.decoration is BoxDecoration &&
            (widget.decoration as BoxDecoration).border?.top.width == 0.8,
      ),
      findsOneWidget,
      reason: '扁平列表操作栏下方应有一条细分隔线',
    );
    // 操作栏靠右排列，行高比卡片紧凑模式（28）略高以留出上下边距。
    final actionRow = tester.widget<Row>(
      find
          .descendant(
            of: find.byType(ActionRow),
            matching: find.byType(Row),
          )
          .first,
    );
    expect(actionRow.mainAxisAlignment, MainAxisAlignment.end);
    expect(
      find.byWidgetPredicate(
        (widget) => widget is SizedBox && widget.height == 34,
      ),
      findsNWidgets(3),
    );
  });

  testWidgets('卡片头部：点头像/昵称进主页，点昵称右侧空白打开原博', (tester) async {
    var opened = 0;
    var openedUser = 0;
    const status = Status(
      id: 'h1',
      mid: 'h1',
      textHtml: '微博正文',
      createdAt: '2026-12-14 10:00:00',
      source: '微博网页版',
      user: User(id: 'u1', name: '博主'),
      region: '重庆',
    );
    await tester.pumpWidget(
      _host(
        settings,
        store,
        tags,
        repo,
        Center(
          child: SizedBox(
            width: 360,
            child: StatusCard(
              status: status,
              onOpen: () => opened++,
              onUser: (_) => openedUser++,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 昵称文字：进博主主页。
    await tester.tap(find.text('博主'));
    await tester.pump();
    expect(openedUser, 1);
    expect(opened, 0);

    // 昵称同一行右侧的空白：打开原博，而不是主页。
    final card = tester.getRect(find.byType(HoboCard).first);
    final name = tester.getRect(find.text('博主'));
    await tester.tapAt(Offset(card.right - 12, name.center.dy));
    await tester.pump();
    expect(opened, 1, reason: '昵称右侧空白应打开原博');
    expect(openedUser, 1, reason: '空白区不应触发博主主页');

    // 时间/来源行同样属于空白，落到原博。
    await tester.tapAt(tester.getCenter(find.textContaining('微博网页版')));
    await tester.pump();
    expect(opened, 2);
    expect(openedUser, 1);
  });
}
