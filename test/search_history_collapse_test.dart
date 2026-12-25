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
import 'package:hobo/ui/pages/search_page.dart';
import 'package:hobo/ui/theme.dart';
import 'package:hobo/ui/widgets/common.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeSearchRepo extends Repo {
  _FakeSearchRepo({
    required super.store,
    required super.settings,
    required super.followTags,
  });

  @override
  Future<List<HotItem>> hot({
    HotBoard board = HotBoard.realtime,
    bool force = false,
  }) async => const [];

  @override
  Future<List<User>> warmFollowedUsers({bool force = false}) async => const [];
}

void main() {
  late Directory tmp;
  late Settings settings;
  late Store store;
  late FollowTags tags;
  late _FakeSearchRepo repo;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    tmp = Directory.systemTemp.createTempSync('hobo_search_history_test_');
    settings = Settings(prefs);
    store = await Store.open(tmp);
    tags = FollowTags(store);
    repo = _FakeSearchRepo(store: store, settings: settings, followTags: tags);
    for (var i = 0; i < 8; i++) {
      settings.pushSearchHistory('搜索词$i');
    }
  });

  tearDown(() {
    repo.dispose();
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  Future<void> pumpPage(WidgetTester tester) async {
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
          localizationsDelegates: HoboUiLocalizations.delegates,
          supportedLocales: const [Locale('zh', 'CN')],
          locale: const Locale('zh', 'CN'),
          builder: (context, inner) => ViewScope(
            size: MediaQuery.sizeOf(context),
            isMobile: true,
            child: inner ?? const SizedBox.shrink(),
          ),
          home: const SearchPage(showBack: false),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('搜索历史默认只露前 5 条，可展开/收起，清空后收起状态复位', (tester) async {
    await pumpPage(tester);
    expect(find.byType(HoboRemovableChip), findsNWidgets(5));
    expect(find.text('展开'), findsOneWidget);
    expect(find.text('收起'), findsNothing);

    await tester.tap(find.text('展开'));
    await tester.pump();
    expect(find.byType(HoboRemovableChip), findsNWidgets(8));
    expect(find.text('收起'), findsOneWidget);
    expect(find.text('展开'), findsNothing);

    await tester.tap(find.text('收起'));
    await tester.pump();
    expect(find.byType(HoboRemovableChip), findsNWidgets(5));
    expect(find.text('展开'), findsOneWidget);

    await tester.tap(find.text('展开'));
    await tester.pump();
    await tester.tap(find.text('清空'));
    await tester.pump();
    expect(find.byType(HoboRemovableChip), findsNothing);
    expect(find.text('展开'), findsNothing);
    expect(find.text('收起'), findsNothing);
  });

  testWidgets('不足 6 条历史时不出现展开按钮', (tester) async {
    for (var i = 0; i < 3; i++) {
      settings.removeSearchHistory('搜索词$i');
    }
    await pumpPage(tester);
    expect(find.byType(HoboRemovableChip), findsNWidgets(5));
    expect(find.text('展开'), findsNothing);
  });
}
