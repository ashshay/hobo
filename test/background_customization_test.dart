import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hobo/data/models.dart';
import 'package:hobo/data/monet_color.dart';
import 'package:hobo/data/settings.dart';
import 'package:hobo/ui/localizations.dart';
import 'package:hobo/ui/pages/background_settings_page.dart';
import 'package:hobo/ui/theme.dart';
import 'package:hobo/ui/widgets/app_background.dart';
import 'package:hobo/ui/widgets/profile_header.dart';
import 'package:prism_ui/hct/hct.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 1×1 的合法 PNG：让 Image.file 有东西可解码，测试里不依赖真实相册。
const _onePixelPng =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUB'
    'AScY42YAAAAASUVORK5CYII=';

void main() {
  group('自定义背景与个人页头图设置', () {
    test('默认值、敏度边界与落盘读回', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final s = Settings(prefs);
      expect(s.backgroundImagePath, isEmpty);
      expect(s.backgroundBlur, defaultBackgroundBlur);
      expect(s.backgroundMonet, isFalse);
      expect(s.backgroundSeed, 0);
      expect(s.profileCoverFor('42'), isEmpty);
      expect(s.profileCoverFor(''), isEmpty);

      s.applyBackgroundImage('  /tmp/bg.jpg  ');
      expect(s.backgroundImagePath, '/tmp/bg.jpg');
      s.applyBackgroundBlur(99);
      expect(s.backgroundBlur, maxBackgroundBlur);
      s.applyBackgroundBlur(-3);
      expect(s.backgroundBlur, minBackgroundBlur);
      s.applyBackgroundBlur(18);
      s.applyBackgroundSeed(0x00123456);
      expect(s.backgroundSeed, 0xFF123456);
      s.applyBackgroundMonet(true);
      s.applyProfileCover('42', '/tmp/cover.jpg');
      expect(s.profileCoverFor('42'), '/tmp/cover.jpg');

      final reloaded = Settings(prefs);
      expect(reloaded.backgroundImagePath, '/tmp/bg.jpg');
      expect(reloaded.backgroundBlur, 18);
      expect(reloaded.backgroundMonet, isTrue);
      expect(reloaded.backgroundSeed, 0xFF123456);
      expect(reloaded.profileCoverFor('42'), '/tmp/cover.jpg');

      // 换背景图会作废旧种子；清除头图后读回为空。
      reloaded.applyBackgroundImage('/tmp/bg2.jpg');
      expect(reloaded.backgroundSeed, 0);
      expect(Settings(prefs).backgroundSeed, 0);
      reloaded.markBackgroundSeedFailed();
      expect(reloaded.backgroundSeedFailed, isTrue);
      reloaded.applyBackgroundSeed(0xFF3366FF);
      expect(reloaded.backgroundSeedFailed, isFalse);
      reloaded.markBackgroundSeedFailed();
      reloaded.applyBackgroundImage('/tmp/bg3.jpg');
      expect(reloaded.backgroundSeedFailed, isFalse);
      reloaded.applyProfileCover('42', ' ');
      expect(reloaded.profileCoverFor('42'), isEmpty);
      expect(Settings(prefs).profileCoverFor('42'), isEmpty);
    });

    test('坏存档不把设置读崩', () async {
      SharedPreferences.setMockInitialValues({
        'background_blur': 999,
        'profile_covers': 'not-json',
      });
      final s = Settings(await SharedPreferences.getInstance());
      expect(s.backgroundBlur, maxBackgroundBlur);
      expect(s.profileCoverFor('42'), isEmpty);
    });

    test('旧版本遗留的错误类型偏好项按默认值兜底，不挡启动', () async {
      SharedPreferences.setMockInitialValues({
        'dark_mode': 'legacy',
        'font_scale': 'legacy',
        'font_tuning': '{"body":{"scale":"legacy"}}',
        'accent_color': true,
        'color_style': 'legacy',
        'liquid_glass': 'legacy',
        'corner_scale': true,
        'dock_layout': 'legacy',
        'feed_tabs_visible': 'legacy',
        'accent_palette': 'legacy',
        'monet_cards': 'legacy',
        'profile_covers': 123,
        'background_blur': 'legacy',
        'background_seed': 'legacy',
        'notify_interval': 'legacy',
      });
      final s = Settings(await SharedPreferences.getInstance());
      expect(s.darkMode, 0);
      expect(s.fontScale, 1.0);
      expect(s.accentColor, 0);
      expect(s.colorStyle, ColorStyle.soft);
      expect(s.liquidGlass, LiquidGlassLevel.standard);
      expect(s.cornerScale, 1.0);
      expect(s.dockLayout, DockLayout.floating);
      expect(s.visibleFeedTabs, isNull);
      expect(s.accentPalette, isEmpty);
      expect(s.backgroundBlur, defaultBackgroundBlur);
      expect(s.backgroundSeed, 0);
      expect(s.notifyInterval, NotifyInterval.fifteen);
    });
  });

  group('从背景图 Monet 取色', () {
    test('有彩色时优先取面积大的彩色块，而不是灰白底', () {
      final pixels = <int>[
        for (var i = 0; i < 60; i++) 0xFFC62828, // 红
        for (var i = 0; i < 300; i++) 0xFF808080, // 灰底
        for (var i = 0; i < 20; i++) 0xFF1565C0, // 蓝
      ];
      final seed = monetSeedArgbFromPixels(pixels);
      expect(seed, isNot(0));
      final hct = Hct.fromInt(seed);
      expect(hct.hue < 60 || hct.hue > 330, isTrue, reason: '应落在红色相');
      expect(hct.chroma, greaterThan(20));
    });

    test('全灰图退回面积最大的颜色，全透明返回 0', () {
      final gray = monetSeedArgbFromPixels([
        for (var i = 0; i < 100; i++) 0xFFF5F5F5,
        for (var i = 0; i < 10; i++) 0xFF202020,
      ]);
      expect(gray, isNot(0));
      expect(Hct.fromInt(gray).chroma, lessThan(10));
      expect(
        monetSeedArgbFromPixels([
          for (var i = 0; i < 50; i++) 0x00FF0000,
        ]),
        0,
      );
      expect(monetSeedArgbFromPixels(const []), 0);
    });

    test('浅 / 深两档种子落在 tone 40 / 80，色相保持一致', () {
      final pair = monetSeedsFromArgb(0xFFC62828);
      final source = Hct.fromInt(0xFFC62828);
      final light = Hct.fromInt(pair.light);
      final dark = Hct.fromInt(pair.dark);
      expect((light.tone - 40).abs(), lessThan(2));
      expect((dark.tone - 80).abs(), lessThan(2));
      expect((light.hue - source.hue).abs(), lessThan(4));
      expect((dark.hue - source.hue).abs(), lessThan(4));
      expect(light.hue, closeTo(dark.hue, 4));
    });
  });

  test('背景图模式下表面色变半透明，普通模式保持不透明', () {
    final opaque = hoboTheme(
      brightness: Brightness.light,
      accentArgb: 0xFF3366FF,
      style: ColorStyle.soft,
    );
    final backdrop = hoboTheme(
      brightness: Brightness.light,
      accentArgb: 0xFF3366FF,
      style: ColorStyle.soft,
      backdrop: true,
    );
    expect(opaque.colorScheme.surfaceContainer.a, 1.0);
    expect(opaque.scaffoldBackgroundColor.a, 1.0);
    expect(backdrop.colorScheme.surfaceContainer.a, lessThan(1.0));
    expect(backdrop.colorScheme.surfaceBright.a, lessThan(1.0));
    expect(backdrop.scaffoldBackgroundColor.a, lessThan(1.0));
  });

  test('自定义头图变化会触发个人页折叠头重建', () {
    final user = User(id: '42', name: '自己');
    ProfileHeaderDelegate make(String cover) => ProfileHeaderDelegate(
      topInset: 24,
      nameLine: 28.6,
      user: user,
      showBack: true,
      onBack: () {},
      actions: const [],
      customCoverPath: cover,
    );
    final plain = make('');
    final custom = make('/tmp/cover.jpg');
    expect(custom.shouldRebuild(plain), isTrue);
    expect(plain.shouldRebuild(make('')), isFalse);
  });

  testWidgets('背景设置页：滑杆改模糊度、开关开启 Monet 取色', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final settings = Settings(await SharedPreferences.getInstance());
    final tmp = Directory.systemTemp.createTempSync('hobo_background_page_');
    addTearDown(() {
      if (tmp.existsSync()) tmp.deleteSync(recursive: true);
    });
    final image = File('${tmp.path}${Platform.pathSeparator}bg.png')
      ..writeAsBytesSync(base64Decode(_onePixelPng));
    settings.applyBackgroundImage(image.path);

    await tester.pumpWidget(
      MultiProvider(
        providers: [ChangeNotifierProvider<Settings>.value(value: settings)],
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
          home: const BackgroundSettingsPage(),
        ),
      ),
    );
    // 预览里的 Image.file 走真实解码，用固定帧推进而不是 pumpAndSettle。
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text('自定义背景'), findsWidgets);
    // 真的渲染了背景图预览组件（不是占位文案）。
    expect(find.text('还没有选择背景图'), findsNothing);
    expect(find.byType(HoboImageBackdrop), findsOneWidget);

    final scrollable = find.byType(Scrollable).first;
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('background-blur-slider')),
      160,
      scrollable: scrollable,
    );
    final slider = tester.widget<Slider>(
      find.byKey(const ValueKey('background-blur-slider')),
    );
    slider.onChanged!(20);
    await tester.pump();
    expect(settings.backgroundBlur, 20);

    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('background-monet-switch')),
      160,
      scrollable: scrollable,
    );
    final monetSwitch = tester.widget<Switch>(
      find.byKey(const ValueKey('background-monet-switch')),
    );
    expect(monetSwitch.onChanged, isNotNull);
    monetSwitch.onChanged!(true);
    await tester.pump();
    expect(settings.backgroundMonet, isTrue);
    expect(find.text('正在从背景图取色…'), findsOneWidget);
  });
}
