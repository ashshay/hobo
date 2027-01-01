import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hobo/data/settings.dart';
import 'package:hobo/ui/localizations.dart';
import 'package:hobo/ui/pages/ui_style_settings_page.dart';
import 'package:hobo/ui/theme.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('Monet 总开关默认开启，关闭后落盘且保留各子开关', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final settings = Settings(prefs);

    expect(settings.monetColorEnabled, isTrue);
    settings.applyBackgroundMonet(true);
    settings.applyStatusColorsMonet(true);

    settings.applyMonetColorEnabled(false);
    expect(settings.backgroundMonet, isTrue);
    expect(settings.statusColorsMonet, isTrue);
    expect(settings.backgroundMonetActive, isFalse);
    expect(settings.statusColorsMonetActive, isFalse);

    final reloaded = Settings(prefs);
    expect(reloaded.monetColorEnabled, isFalse);
    expect(reloaded.backgroundMonet, isTrue);
    expect(reloaded.statusColorsMonet, isTrue);
    expect(reloaded.backgroundMonetActive, isFalse);
    expect(reloaded.statusColorsMonetActive, isFalse);

    reloaded.applyMonetColorEnabled(true);
    expect(reloaded.backgroundMonetActive, isTrue);
    expect(reloaded.statusColorsMonetActive, isTrue);
  });

  test('总开关关闭后忽略系统壁纸种子，强调色回退默认蓝', () {
    final oldLight = systemMonetLightSeed;
    final oldDark = systemMonetDarkSeed;
    systemMonetLightSeed = const Color(0xFFD81B60);
    systemMonetDarkSeed = const Color(0xFFF48FB1);
    addTearDown(() {
      systemMonetLightSeed = oldLight;
      systemMonetDarkSeed = oldDark;
    });

    expect(
      accentArgbAt(0, dark: false),
      const Color(0xFFD81B60).toARGB32(),
    );
    expect(
      accentArgbAt(0, dark: false, monetEnabled: false),
      defaultAccent.toARGB32(),
    );
    expect(
      accentArgbAt(0, dark: true, monetEnabled: false),
      defaultAccent.toARGB32(),
    );
    expect(
      accentArgbAt(0xFFFF8200, dark: false, monetEnabled: false),
      0xFFFF8200,
    );
  });

  test('总开关关闭后楼中楼底色不再叠加 Monet 容器色', () {
    final scheme = hoboTheme(
      brightness: Brightness.light,
      accentArgb: 0xFF3366FF,
    ).colorScheme;
    final tinted = monetSubPostSurface(scheme, SurfaceLevel.card);
    final plain = monetSubPostSurface(
      scheme,
      SurfaceLevel.card,
      monetEnabled: false,
    );
    expect(plain, scheme.surfaceBright);
    expect(plain, isNot(tinted));
  });

  testWidgets('主题与外观页提供 Monet 取色总开关', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final settings = Settings(await SharedPreferences.getInstance());
    await tester.pumpWidget(
      MultiProvider(
        providers: [ChangeNotifierProvider<Settings>.value(value: settings)],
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
          home: const UiStyleSettingsPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final scrollable = find.byType(Scrollable).first;
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('monet-color-switch')),
      160,
      scrollable: scrollable,
    );
    final toggle = find.byKey(const ValueKey('monet-color-switch'));
    expect(tester.widget<Switch>(toggle).value, isTrue);
    expect(find.text('Monet 取色总开关'), findsOneWidget);

    tester.widget<Switch>(toggle).onChanged!(false);
    await tester.pumpAndSettle();
    expect(settings.monetColorEnabled, isFalse);
    expect(find.text('已全部关闭：改用固定强调色与中性底色'), findsOneWidget);
  });
}
