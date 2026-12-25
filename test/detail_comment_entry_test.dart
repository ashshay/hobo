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
  }) async {
    return const CommentPage([], '', 0, 0);
  }
}

void main() {
  late Directory tmp;
  late Settings settings;
  late Store store;
  late FollowTags tags;
  late Status status;
  late _FakeDetailRepo repo;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    tmp = Directory.systemTemp.createTempSync(
      'hobo_detail_comment_entry_test_',
    );
    settings = Settings(prefs);
    store = await Store.open(tmp);
    tags = FollowTags(store);
    status = Status.from({
      'id': '5001',
      'mid': '5001',
      'text': '详情页评论入口测试',
      'user': {'id': 'u1', 'screen_name': '测试博主'},
      'comments_count': 0,
      'reposts_count': 0,
      'attitudes_count': 0,
    })!;
    repo = _FakeDetailRepo(
      store: store,
      settings: settings,
      followTags: tags,
      status: status,
    );
  });

  tearDown(() {
    repo.dispose();
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  Future<void> pumpDetail(WidgetTester tester, UiStyle style) async {
    settings.applyUiStyle(style);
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
          theme: hoboTheme(
            brightness: Brightness.light,
            accentArgb: 0,
            uiStyle: style,
          ),
          uiStyle: style,
          localizationsDelegates: HoboUiLocalizations.delegates,
          supportedLocales: const [Locale('zh', 'CN')],
          locale: const Locale('zh', 'CN'),
          builder: (context, inner) => ViewScope(
            size: MediaQuery.sizeOf(context),
            isMobile: true,
            child: inner ?? const SizedBox.shrink(),
          ),
          home: const DetailPage(statusId: '5001', mid: '5001'),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  for (final style in UiStyle.values) {
    testWidgets('${style.name} 风格的详情页都有可点的评论按钮', (tester) async {
      await pumpDetail(tester, style);
      expect(find.text('详情页评论入口测试'), findsWidgets);
      final fab = find.byType(FloatingActionButton);
      expect(fab, findsOneWidget);
      expect(find.text('评论'), findsOneWidget);
      expect(tester.widget<FloatingActionButton>(fab).tooltip, '评论');
    });
  }
}
