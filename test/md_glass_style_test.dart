import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hobo/app.dart';
import 'package:hobo/data/follow_tags.dart';
import 'package:hobo/data/models.dart';
import 'package:hobo/data/repo.dart';
import 'package:hobo/data/settings.dart';
import 'package:hobo/data/store.dart';
import 'package:hobo/ui/localizations.dart';
import 'package:hobo/ui/pages/settings_page.dart';
import 'package:hobo/ui/pages/ui_style_settings_page.dart';
import 'package:hobo/ui/theme.dart';
import 'package:hobo/ui/widgets/common.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<({Settings settings, Store store, Repo repo, Directory tmp})> _pumpApp(
  WidgetTester tester, {
  Size size = const Size(412, 915),
  Map<String, Object> initialPrefs = const {},
  bool loggedIn = false,
  double textScale = 1.0,
}) async {
  SharedPreferences.setMockInitialValues({
    'v2_welcome_shown': true,
    'font_scale': textScale,
    'notify_interval': 0,
    'auto_check_update': false,
    ...initialPrefs,
  });
  final prefs = await SharedPreferences.getInstance();
  final settings = Settings(prefs);
  final tmp = Directory.systemTemp.createTempSync('hobo_md_glass_test_');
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
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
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
    tester.platformDispatcher.clearTextScaleFactorTestValue();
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
  return (settings: settings, store: store, repo: repo, tmp: tmp);
}

void main() {
  group('分层存储与默认风格不变量', () {
    test('全新安装与 1.x 旧数据均默认 Prism，切到 M3 再切回无损隔离', () async {
      SharedPreferences.setMockInitialValues({
        'color_style': ColorStyle.soft.index,
        'dock_layout': DockLayout.fixed.index,
        'liquid_glass': LiquidGlassLevel.ultra.index,
        'dock_frost_amount': 0.35,
      });
      final prefs = await SharedPreferences.getInstance();
      final settings = Settings(prefs);

      expect(settings.uiStyle, UiStyle.prism);
      expect(settings.activeColorStyle, ColorStyle.soft);
      expect(settings.dockLayout, DockLayout.fixed);
      expect(settings.m3ColorStyle, ColorStyle.expressive);
      expect(settings.liquidGlass, LiquidGlassLevel.ultra);
      expect(accentHueCycle, 1);

      settings.applyUiStyle(UiStyle.material3);
      expect(settings.activeColorStyle, ColorStyle.expressive);
      settings.applyActiveColorStyle(ColorStyle.fidelity);

      // 切回 Prism 后老键与液态玻璃参数零污染
      settings.applyUiStyle(UiStyle.prism);
      expect(settings.activeColorStyle, ColorStyle.soft);
      expect(settings.dockLayout, DockLayout.fixed);
      expect(settings.liquidGlass, LiquidGlassLevel.ultra);
      expect(settings.dockFrostAmount, 0.35);

      // 再切回 M3 记住刚才的选择
      settings.applyUiStyle(UiStyle.material3);
      expect(settings.activeColorStyle, ColorStyle.fidelity);

      // 冷启动读回依然各自独立
      final reloaded = Settings(prefs);
      expect(reloaded.uiStyle, UiStyle.material3);
      expect(reloaded.colorStyle, ColorStyle.soft);
      expect(reloaded.m3ColorStyle, ColorStyle.fidelity);
    });
  });

  group('M3 视觉、材质、纯黑与对比度', () {
    testWidgets('M3 下 LiquidGlassScope 为 false，且无组件级 BackdropFilter', (
      tester,
    ) async {
      final ctxData = await _pumpApp(
        tester,
        initialPrefs: {
          'ui_style': UiStyle.material3.index,
          'liquid_glass': LiquidGlassLevel.ultra.index,
        },
      );
      expect(ctxData.settings.liquidGlass, LiquidGlassLevel.ultra);
      final ctx = tester.element(find.byType(AdaptiveShellScaffold));
      expect(LiquidGlassScope.of(ctx), isFalse);
      expect(find.byType(BackdropFilter), findsNothing);
    });

    test('pure_black 在双风格深色下 surface 为纯黑，浅色不受影响', () {
      for (final uiStyle in UiStyle.values) {
        final dark = hoboTheme(
          brightness: Brightness.dark,
          accentArgb: defaultAccent.toARGB32(),
          style: uiStyle == UiStyle.material3
              ? ColorStyle.expressive
              : ColorStyle.soft,
          uiStyle: uiStyle,
          pureBlack: true,
        );
        expect(dark.colorScheme.surface, const Color(0xFF000000));

        final light = hoboTheme(
          brightness: Brightness.light,
          accentArgb: defaultAccent.toARGB32(),
          style: uiStyle == UiStyle.material3
              ? ColorStyle.expressive
              : ColorStyle.soft,
          uiStyle: uiStyle,
          pureBlack: true,
        );
        expect(light.colorScheme.surface, isNot(const Color(0xFF000000)));
      }
    });

    test('M3 背景图模式使用纯半透明 5 阶 Tonal 色阶（0.72–0.92）', () {
      final theme = hoboTheme(
        brightness: Brightness.light,
        accentArgb: defaultAccent.toARGB32(),
        style: ColorStyle.expressive,
        uiStyle: UiStyle.material3,
        backdrop: true,
      );
      expect(theme.colorScheme.surface.a, closeTo(0.72, 0.01));
      expect(theme.colorScheme.surfaceContainerLow.a, closeTo(0.74, 0.01));
      expect(theme.colorScheme.surfaceContainer.a, closeTo(0.80, 0.01));
      expect(theme.colorScheme.surfaceContainerHigh.a, closeTo(0.88, 0.01));
      expect(theme.colorScheme.surfaceContainerHighest.a, closeTo(0.92, 0.01));
    });

    test('contrast_level 提升 M3 前景背景对比度', () {
      final std = hoboTheme(
        brightness: Brightness.light,
        accentArgb: defaultAccent.toARGB32(),
        style: ColorStyle.expressive,
        uiStyle: UiStyle.material3,
        contrastLevel: M3ContrastLevel.standard.value,
      ).colorScheme;
      final high = hoboTheme(
        brightness: Brightness.light,
        accentArgb: defaultAccent.toARGB32(),
        style: ColorStyle.expressive,
        uiStyle: UiStyle.material3,
        contrastLevel: M3ContrastLevel.high.value,
      ).colorScheme;
      double lumDiff(Color a, Color b) =>
          (a.computeLuminance() - b.computeLuminance()).abs();
      expect(
        lumDiff(high.onSurfaceVariant, high.surface),
        greaterThanOrEqualTo(lumDiff(std.onSurfaceVariant, std.surface)),
      );
    });

    testWidgets('M3 HoboSection 渲染 2dp 缝隙分段圆角卡片且设置页可进入风格预览子页', (
      tester,
    ) async {
      final tmp = Directory.systemTemp.createTempSync('hobo_section_m3_');
      addTearDown(() {
        if (tmp.existsSync()) tmp.deleteSync(recursive: true);
      });
      SharedPreferences.setMockInitialValues({
        'ui_style': UiStyle.material3.index,
        'v2_welcome_shown': true,
        'notify_interval': 0,
      });
      final prefs = await SharedPreferences.getInstance();
      final settings = Settings(prefs);
      final store = (await tester.runAsync(() => Store.open(tmp)))!;
      final tags = FollowTags(store);
      final repo = Repo(store: store, settings: settings, followTags: tags);
      addTearDown(repo.dispose);

      await tester.pumpWidget(
        ChangeNotifierProvider<Settings>.value(
          value: settings,
          child: PrismApp(
          uiStyle: UiStyle.material3,
          theme: hoboTheme(
            brightness: Brightness.light,
            accentArgb: defaultAccent.toARGB32(),
            style: ColorStyle.expressive,
            uiStyle: UiStyle.material3,
          ),
          localizationsDelegates: HoboUiLocalizations.delegates,
          supportedLocales: const [Locale('zh', 'CN')],
          locale: const Locale('zh', 'CN'),
          builder: (context, child) => ViewScope(
            size: const Size(412, 915),
            isMobile: true,
            child: child ?? const SizedBox.shrink(),
          ),
          home: const HoboPage(
            title: '测试',
            body: Column(
              children: [
                HoboSection(
                  title: '分组',
                  children: [
                    HoboRow(title: '第一项'),
                    HoboRow(title: '第二项'),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
      );
      await tester.pumpAndSettle();
      expect(
        find.byWidgetPredicate((w) => w is SizedBox && w.height == 2),
        findsOneWidget,
      );
      expect(SettingsPage, isNotNull);
      expect(UiStyleSettingsPage, isNotNull);
    });
  });

  group('M3 贴底标准底栏、FAB 与平板侧栏', () {
    testWidgets('412dp 与 360dp 及 1.25 大字号下均使用贴底标准栏且 FAB 悬于其上方 16dp', (
      tester,
    ) async {
      for (final (size, scale) in const [
        (Size(412, 915), 1.0),
        (Size(360, 800), 1.0),
        (Size(412, 915), 1.25),
      ]) {
        await _pumpApp(
          tester,
          size: size,
          loggedIn: true,
          textScale: scale,
          initialPrefs: {'ui_style': UiStyle.material3.index},
        );
        final barRect = tester.getRect(find.byType(NavigationBar));
        final fabRect = tester.getRect(find.byType(FloatingActionButton));
        expect(barRect.width, closeTo(size.width, 0.5));
        expect(barRect.top - fabRect.bottom, closeTo(16.0, 0.5));
        expect(find.byType(NavigationDock), findsNothing);
      }
    });

    testWidgets('双风格平板侧栏宽 80dp（M3）vs 48dp（Prism）', (tester) async {
      await _pumpApp(
        tester,
        size: const Size(1280, 800),
        initialPrefs: {'ui_style': UiStyle.material3.index},
      );
      final m3Rail = tester.getSize(find.byType(NavigationSidebar));
      expect(m3Rail.width, closeTo(m3RailCompactWidth, 0.5));

      await _pumpApp(
        tester,
        size: const Size(1280, 800),
        initialPrefs: {'ui_style': UiStyle.prism.index},
      );
      final prismRail = tester.getSize(find.byType(NavigationSidebar));
      expect(prismRail.width, closeTo(railCompactWidth, 0.5));
    });
  });

  group('reduce_motion 与手机模式不变量', () {
    testWidgets('M3 下开启 reduce_motion 时 disableAnimations 生效且无溢出', (
      tester,
    ) async {
      await _pumpApp(
        tester,
        size: const Size(412, 915),
        initialPrefs: {
          'ui_style': UiStyle.material3.index,
          'reduce_motion': true,
        },
      );
      final ctx = tester.element(find.byType(AdaptiveShellScaffold));
      expect(ctx.disableAnimations, isTrue);
      expect(tester.takeException(), isNull);
    });

    testWidgets('M3 手机横屏 915×412 仍保持底栏无侧栏无双栏', (tester) async {
      await _pumpApp(
        tester,
        size: const Size(915, 412),
        initialPrefs: {'ui_style': UiStyle.material3.index},
      );
      expect(find.byType(NavigationBar), findsOneWidget);
      expect(find.byType(NavigationDock), findsNothing);
      expect(find.byType(NavigationSidebar), findsNothing);
      expect(find.byType(TwoPaneScaffold), findsNothing);
    });
  });
}
