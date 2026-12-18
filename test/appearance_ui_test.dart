import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hobo/data/follow_tags.dart';
import 'package:hobo/data/notice_center.dart';
import 'package:hobo/data/repo.dart';
import 'package:hobo/data/settings.dart';
import 'package:hobo/data/store.dart';
import 'package:hobo/ui/chrome.dart';
import 'package:hobo/ui/localizations.dart';
import 'package:hobo/ui/pages/settings_page.dart';
import 'package:hobo/ui/pages/settings_palette_page.dart';
import 'package:hobo/ui/theme.dart';
import 'package:hobo/ui/widgets/common.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late Directory tmp;
  late Settings settings;
  late Store store;
  late FollowTags tags;
  late Repo repo;
  late NoticeCenter center;
  late ChromeController chrome;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    tmp = Directory.systemTemp.createTempSync('hobo_appearance_ui_test_');
    settings = Settings(prefs);
    settings.applyNotifyInterval(NotifyInterval.off);
    store = await Store.open(tmp);
    tags = FollowTags(store);
    repo = Repo(store: store, settings: settings, followTags: tags);
    center = NoticeCenter(repo: repo, settings: settings, store: store);
    chrome = ChromeController();
  });

  tearDown(() {
    center.dispose();
    chrome.dispose();
    repo.dispose();
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  testWidgets('外观设置页出现新同步项，开关与调色盘入口可用', (tester) async {
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: settings),
          Provider.value(value: store),
          ChangeNotifierProvider.value(value: tags),
          ChangeNotifierProvider.value(value: repo),
          ChangeNotifierProvider.value(value: center),
          ChangeNotifierProvider.value(value: chrome),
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
          home: const SettingsPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final scrollable = find.byType(Scrollable).first;
    for (final label in ['自定义调色盘', '配色风格', '液态玻璃档位', '顶栏玻璃描边', '底栏样式']) {
      await tester.scrollUntilVisible(
        find.text(label),
        180,
        scrollable: scrollable,
      );
      expect(find.text(label), findsWidgets, reason: '缺少「$label」');
    }

    // 顶栏玻璃描边开关落盘。
    await tester.scrollUntilVisible(
      find.text('顶栏玻璃描边'),
      -120,
      scrollable: scrollable,
    );
    final edgeRow = find.ancestor(
      of: find.text('顶栏玻璃描边'),
      matching: find.byType(HoboRow),
    );
    final edgeSwitch = find.descendant(
      of: edgeRow,
      matching: find.byType(Switch),
    );
    tester.widget<Switch>(edgeSwitch).onChanged!(true);
    await tester.pumpAndSettle();
    expect(settings.topBarGlassEdge, isTrue);

    // 底栏样式开关切到固定式。
    await tester.scrollUntilVisible(
      find.text('底栏样式'),
      120,
      scrollable: scrollable,
    );
    final dockRow = find.ancestor(
      of: find.text('底栏样式'),
      matching: find.byType(HoboRow),
    );
    final dockSwitch = find.descendant(
      of: dockRow,
      matching: find.byType(Switch),
    );
    tester.widget<Switch>(dockSwitch).onChanged!(true);
    await tester.pumpAndSettle();
    expect(settings.dockLayout, DockLayout.fixed);

    // 点整行打开自定义调色盘。
    await tester.scrollUntilVisible(
      find.text('自定义调色盘'),
      -160,
      scrollable: scrollable,
    );
    final paletteRow = find.ancestor(
      of: find.text('自定义调色盘'),
      matching: find.byType(HoboRow),
    );
    tester.widget<HoboRow>(paletteRow).onPressed!();
    await tester.pumpAndSettle();
    expect(find.byType(SettingsPalettePage), findsOneWidget);
    expect(find.text('预览'), findsOneWidget);
  });
}
