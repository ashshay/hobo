// 微博详情页顶部收藏按钮：未收藏是双层线轮廓，已收藏应是实心书签。
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hobo/data/block_rules.dart';
import 'package:hobo/data/follow_tags.dart';
import 'package:hobo/data/models.dart';
import 'package:hobo/data/repo.dart';
import 'package:hobo/data/settings.dart';
import 'package:hobo/data/store.dart';
import 'package:hobo/ui/chrome.dart';
import 'package:hobo/ui/localizations.dart';
import 'package:hobo/ui/pages/detail_page.dart';
import 'package:hobo/ui/theme.dart';
import 'package:hobo/ui/widgets/glyphs.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeDetailRepo extends Repo {
  _FakeDetailRepo({
    required super.store,
    required super.settings,
    required super.followTags,
    required this.status,
  });

  final Status status;

  @override
  Future<Status?> detail(String id, {bool force = false}) async => status;

  @override
  Future<CommentPage> comments(
    String id, {
    required String mid,
    String uid = '',
    CommentSort sort = CommentSort.hot,
    String? maxId,
    int maxIdType = 0,
    int page = 1,
    bool force = false,
  }) async => const CommentPage([], '', 0, 0);

  @override
  Future<CommentPage> commentReplies(
    String cid, {
    String uid = '',
    CommentSort sort = CommentSort.time,
    String? maxId,
    int maxIdType = 0,
    bool force = false,
  }) async => const CommentPage([], '', 0, 0);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmp;
  late Settings settings;
  late Store store;
  late FollowTags tags;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    settings = Settings(prefs);
    settings.applyNotifyInterval(NotifyInterval.off);
    tmp = Directory.systemTemp.createTempSync('hobo_favorite_icon_test_');
    store = await Store.open(tmp);
    tags = FollowTags(store);
  });

  tearDown(() {
    try {
      if (tmp.existsSync()) tmp.deleteSync(recursive: true);
    } on FileSystemException {
      // 忽略 Windows 上挂起写入短暂占用临时目录。
    }
  });

  testWidgets('详情页收藏按钮：已收藏为实心书签，未收藏保持线框', (tester) async {
    Future<void> open({required bool favorited}) async {
      final status = Status.from({
        'id': '9001',
        'mid': '9001',
        'text': '收藏按钮样式测试',
        'user': {'id': 'u1', 'screen_name': '博主'},
        'comments_count': 0,
        'favorited': favorited,
      })!;
      final repo = _FakeDetailRepo(
        store: store,
        settings: settings,
        followTags: tags,
        status: status,
      );
      addTearDown(repo.dispose);
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: settings),
            Provider.value(value: store),
            ChangeNotifierProvider.value(value: tags),
            ChangeNotifierProvider<Repo>.value(value: repo),
            ChangeNotifierProvider(create: (_) => BlockList(store, settings)),
            ChangeNotifierProvider(create: (_) => ChromeController()),
          ],
          child: PrismApp(
            theme: hoboTheme(brightness: Brightness.light, accentArgb: 0),
            uiStyle: UiStyle.prism,
            localizationsDelegates: HoboUiLocalizations.delegates,
            supportedLocales: const [Locale('zh', 'CN')],
            locale: const Locale('zh', 'CN'),
            builder: (context, inner) => ViewScope(
              size: MediaQuery.sizeOf(context),
              isMobile: true,
              child: inner ?? const SizedBox.shrink(),
            ),
            home: DetailPage(
              key: ValueKey(favorited),
              statusId: '9001',
              mid: '9001',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    await open(favorited: true);
    final filled = tester.widget<GlyphIcon>(
      find
          .byWidgetPredicate(
            (widget) => widget is GlyphIcon && widget.glyph == HoboGlyphs.bookmark,
          )
          .first,
    );
    expect(filled.fill, 1, reason: '已收藏应为实心书签');

    await open(favorited: false);
    final outline = tester.widget<GlyphIcon>(
      find
          .byWidgetPredicate(
            (widget) =>
                widget is GlyphIcon && widget.glyph == HoboGlyphs.bookmarkOutline,
          )
          .first,
    );
    expect(outline.fill, 0, reason: '未收藏保持线框');
  });
}
