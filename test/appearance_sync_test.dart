import 'package:flutter_test/flutter_test.dart';
import 'package:hobo/data/models.dart';
import 'package:hobo/data/settings.dart';
import 'package:hobo/ui/hue_cycle.dart';
import 'package:hobo/ui/scroll_activity.dart';
import 'package:hobo/ui/theme.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('外观设置：与 TiebaFrosted 对齐的新字段', () {
    test('默认值与旧版 monet_cards 迁移', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final s = Settings(prefs);
      expect(s.liquidGlass, LiquidGlassLevel.standard);
      expect(s.colorStyle, ColorStyle.soft);
      expect(s.cornerScale, 1.0);
      expect(s.reduceMotion, isFalse);
      expect(s.topBarGlassEdge, isFalse);
      expect(s.dockLayout, DockLayout.floating);
      expect(s.autoHideBars, isTrue);
      expect(s.autoHideBottomBar, isTrue);
      expect(s.keepTopBar, isFalse);
      expect(s.accentPalette, isEmpty);

      SharedPreferences.setMockInitialValues({'monet_cards': true});
      final migrated = Settings(await SharedPreferences.getInstance());
      expect(migrated.colorStyle, ColorStyle.tinted);

      SharedPreferences.setMockInitialValues({
        'monet_cards': true,
        'color_style': ColorStyle.monochrome.index,
      });
      final explicit = Settings(await SharedPreferences.getInstance());
      expect(explicit.colorStyle, ColorStyle.monochrome);
    });

    test('新设置项落盘并在重启后读回', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      Settings(prefs)
        ..applyColorStyle(ColorStyle.vivid)
        ..applyLiquidGlass(LiquidGlassLevel.ultra)
        ..applyCornerScale(0.5)
        ..applyReduceMotion(true)
        ..applyTopBarGlassEdge(true)
        ..applyDockLayout(DockLayout.fixed)
        ..applyAutoHideBars(false)
        ..applyAutoHideBottomBar(true)
        ..applyKeepTopBar(true);

      final reloaded = Settings(prefs);
      expect(reloaded.colorStyle, ColorStyle.vivid);
      expect(reloaded.liquidGlass, LiquidGlassLevel.ultra);
      expect(reloaded.cornerScale, 0.5);
      expect(reloaded.reduceMotion, isTrue);
      expect(reloaded.topBarGlassEdge, isTrue);
      expect(reloaded.dockLayout, DockLayout.fixed);
      expect(reloaded.autoHideBars, isFalse);
      expect(reloaded.autoHideBottomBar, isTrue);
      expect(reloaded.keepTopBar, isTrue);
      expect(reloaded.navigationDockStyle, NavigationDockStyle.fixed);
      expect(reloaded.bottomBarHidesOnScroll, isTrue);
      expect(reloaded.topBarHidesOnScroll, isFalse);
    });

    test('圆角夹在 0–1.5 并按 1% 取整；液态玻璃档位映射', () async {
      SharedPreferences.setMockInitialValues({});
      final s = Settings(await SharedPreferences.getInstance());
      s.applyCornerScale(2.0);
      expect(s.cornerScale, 1.5);
      s.applyCornerScale(-1);
      expect(s.cornerScale, 0.0);
      s.applyCornerScale(0.3333);
      expect(s.cornerScale, 0.33);

      s.applyLiquidGlass(LiquidGlassLevel.off);
      expect(s.liquidGlassQuality, isNull);
      s.applyLiquidGlass(LiquidGlassLevel.standard);
      expect(s.liquidGlassQuality, LiquidGlassQuality.standard);
      s.applyLiquidGlass(LiquidGlassLevel.ultra);
      expect(s.liquidGlassQuality, LiquidGlassQuality.ultra);
      s.applyBlurEffects(false);
      expect(s.liquidGlassQuality, isNull);
      expect(s.glassEnabled, isFalse);
    });

    test('自定义调色盘去重、补 alpha、封顶并落盘', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final s = Settings(prefs);
      s.applyAccentPalette([
        0x0030D158,
        0xFF30D158,
        0xFFFF8200,
        -1,
        0,
        for (var i = 0; i < 20; i++) 0xFF000000 | i,
      ]);
      expect(s.accentPalette.length, maxAccentPaletteColors);
      expect(s.accentPalette.first, 0xFF30D158);
      expect(s.accentPalette, isNot(contains(-1)));
      s.addAccentPaletteColor(0xFF123456);
      expect(s.accentPalette.first, 0xFF123456);
      s.removeAccentPaletteColor(0xFF123456);
      expect(s.accentPalette, isNot(contains(0xFF123456)));
      s.clearAccentPalette();
      expect(s.accentPalette, isEmpty);

      s.addAccentPaletteColor(0xFF123456);
      expect(Settings(prefs).accentPalette, [0xFF123456]);
    });

    test('本地用户备注读写、清除与落盘；性别解析', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final s = Settings(prefs);
      expect(s.nameForUser('42', '原昵称'), '原昵称');
      s.applyUserRemark('42', ' 老友 ');
      expect(s.remarkForUser('42'), '老友');
      expect(s.nameForUser('42', '原昵称'), '老友');
      expect(Settings(prefs).remarkForUser('42'), '老友');
      s.applyUserRemark('42', '');
      expect(s.remarkForUser('42'), '');
      expect(Settings(prefs).remarkForUser('42'), '');

      expect(User.from({'id': '1', 'screen_name': 'a', 'gender': 'm'})!.sex, 1);
      expect(User.from({'id': '1', 'screen_name': 'a', 'gender': 'f'})!.sex, 2);
      expect(User.from({'id': '1', 'screen_name': 'a'})!.sex, 0);
      expect(User.from({'id': '1', 'screen_name': 'a', 'sex': 2})!.sex, 2);
    });
  });

  group('色相循环量化与节拍器', () {
    final base = DateTime(2026, 12, 12, 12, 0, 0);

    test('600ms 一格，36 秒一圈，每格颜色不同', () {
      final step = hueCycleStepAt(base);
      expect(
        hueCycleStepAt(base.add(const Duration(milliseconds: 599))),
        step,
      );
      expect(
        hueCycleStepAt(base.add(const Duration(milliseconds: 600))),
        (step + 1) % hueCycleSteps,
      );
      expect(
        hueCycleStepAt(base.add(const Duration(milliseconds: hueCyclePeriodMs))),
        step,
      );
      expect(hueCycleSteps, 60);
      final colors = {
        for (var i = 0; i < hueCycleSteps; i++) hueCycleArgb(i, dark: false),
      };
      expect(colors.length, hueCycleSteps);
      expect(
        accentArgbAt(accentHueCycle, dark: false, now: base),
        hueCycleArgb(step, dark: false),
      );
    });

    test('HSV/ARGB 互转与 hex 解析', () {
      for (final argb in [0xFF4E9EF5, 0xFF30D158, 0xFFFF375F, 0xFF000000]) {
        final hsv = hsvFromArgb(argb);
        expect(argbFromHsv(hsv.hue, hsv.saturation, hsv.value), argb);
      }
      expect(argbToHex(0x0030D158), '#30D158');
      expect(parseArgbHex('#3c5'), 0xFF33CC55);
      expect(parseArgbHex('#12345'), isNull);
    });

    testWidgets('节拍器安静时走拍、暂停时跳过', (tester) async {
      var paused = false;
      final driver = HueCycleDriver(paused: () => paused);
      driver.start();
      await tester.pump(const Duration(milliseconds: 600));
      expect(driver.ticks, 1);
      paused = true;
      await tester.pump(const Duration(milliseconds: 1800));
      expect(driver.ticks, 1);
      paused = false;
      await tester.pump(const Duration(milliseconds: 600));
      expect(driver.ticks, 2);
      driver.dispose();
    });
  });

  test('滚动活动门计数', () {
    final gate = ScrollActivityGate()
      ..begin()
      ..begin();
    expect(gate.isScrolling, isTrue);
    gate.end();
    expect(gate.isScrolling, isTrue);
    gate.reset();
    expect(gate.isScrolling, isFalse);
  });
}
