import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hobo/app.dart';
import 'package:hobo/data/follow_tags.dart';
import 'package:hobo/data/models.dart';
import 'package:hobo/data/repo.dart';
import 'package:hobo/data/settings.dart';
import 'package:hobo/data/store.dart';
import 'package:hobo/ui/pages/onboarding_page.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<({Settings settings, Store store, Repo repo})> _pumpApp(
  WidgetTester tester, {
  Size size = const Size(412, 915),
  Map<String, Object> initialPrefs = const {},
  bool loggedIn = false,
}) async {
  SharedPreferences.setMockInitialValues({
    'notify_interval': 0,
    'auto_check_update': false,
    ...initialPrefs,
  });
  final prefs = await SharedPreferences.getInstance();
  final settings = Settings(prefs);
  final tmp = Directory.systemTemp.createTempSync('hobo_v2_onboarding_test_');
  final store = (await tester.runAsync(() => Store.open(tmp)))!;
  final tags = FollowTags(store);
  final repo = Repo(store: store, settings: settings, followTags: tags);
  if (loggedIn) {
    final session = Session(
      cookie: 'SUB=TEST',
      uid: '2001',
      cookies: const {'.weibo.cn': 'SUB=TEST'},
      savedAt: DateTime.now().millisecondsSinceEpoch,
    );
    await tester.runAsync(() async {
      store.saveSession(
        'SUB=TEST',
        uid: '2001',
        cookies: const {'.weibo.cn': 'SUB=TEST'},
      );
      store.saveAccount(
        const Account(
          uid: '2001',
          name: '测试员',
          avatar: '',
          cookie: 'SUB=TEST',
          cookies: {'.weibo.cn': 'SUB=TEST'},
        ),
      );
      await store.flushWrites();
    });
    repo.session = session;
  }

  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(() {
    repo.dispose();
    if (tmp.existsSync()) {
      try {
        tmp.deleteSync(recursive: true);
      } on FileSystemException {
        // Windows 临时文件异步句柄未完全释放时忽略。
      }
    }
    tester.view.reset();
  });

  await tester.pumpWidget(
    HoboApp(
      key: UniqueKey(),
      settings: settings,
      repo: repo,
      store: store,
      followTags: tags,
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
  return (settings: settings, store: store, repo: repo);
}

void main() {
  testWidgets('新装与 1.x 旧数据未看过时均进入 4 屏欢迎页，第 2 屏直选 M3 立即生效', (tester) async {
    final env = await _pumpApp(
      tester,
      initialPrefs: {
        'color_style': ColorStyle.soft.index,
        'dock_layout': DockLayout.fixed.index,
      },
    );
    expect(find.byType(OnboardingPage), findsOneWidget);
    expect(find.text('欢迎来到 Hobo 2.0'), findsOneWidget);

    await tester.tap(find.text('开始探索 2.0'));
    await tester.pumpAndSettle();
    expect(find.text('选择你喜欢的设计语言'), findsOneWidget);

    await tester.tap(find.text('Material 3 Expressive'));
    await tester.pumpAndSettle();
    expect(env.settings.uiStyle, UiStyle.material3);
    expect(env.settings.activeColorStyle, ColorStyle.expressive);
    expect(env.settings.colorStyle, ColorStyle.soft);
    expect(env.settings.dockLayout, DockLayout.fixed);

    await tester.tap(find.text('下一步'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('下一步'));
    await tester.pumpAndSettle();
    expect(find.text('先登录账号再进入'), findsOneWidget);

    await tester.tap(find.text('进入 Hobo 2.0'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(env.settings.v2WelcomeShown, isTrue);
    expect(find.byType(OnboardingPage), findsNothing);
  });

  testWidgets('右上角跳过严格保留默认 Prism 并记录 v2_welcome_shown', (tester) async {
    final env = await _pumpApp(tester);
    expect(find.byType(OnboardingPage), findsOneWidget);

    await tester.tap(find.text('开始探索 2.0'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Material 3 Expressive'));
    await tester.pumpAndSettle();
    expect(env.settings.uiStyle, UiStyle.material3);

    await tester.tap(find.text('跳过'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(env.settings.v2WelcomeShown, isTrue);
    expect(env.settings.uiStyle, UiStyle.prism);
  });

  testWidgets('已登录态第 4 屏自动隐藏「先登录账号再进入」', (tester) async {
    await _pumpApp(tester, loggedIn: true);
    await tester.tap(find.text('开始探索 2.0'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('下一步'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('下一步'));
    await tester.pumpAndSettle();
    expect(find.text('进入 Hobo 2.0'), findsOneWidget);
    expect(find.text('先登录账号再进入'), findsNothing);
  });

  testWidgets('四个标准视口（412×915 / 915×412 / 800×1280 / 1280×800）零溢出', (
    tester,
  ) async {
    for (final size in const [
      Size(412, 915),
      Size(915, 412),
      Size(800, 1280),
      Size(1280, 800),
    ]) {
      await _pumpApp(tester, size: size);
      for (var step = 0; step < 3; step++) {
        expect(tester.takeException(), isNull, reason: 'step $step @ $size');
        await tester.tap(find.text(step == 0 ? '开始探索 2.0' : '下一步'));
        await tester.pumpAndSettle();
      }
      expect(tester.takeException(), isNull, reason: 'step 3 @ $size');
    }
  });
}
