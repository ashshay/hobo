import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hobo/data/settings.dart';
import 'package:hobo/ui/localizations.dart';
import 'package:hobo/ui/theme.dart';
import 'package:hobo/ui/widgets/capsule.dart';
import 'package:hobo/ui/widgets/common.dart';
import 'package:hobo/ui/widgets/glyphs.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _segments = <(int, String)>[(0, '@我'), (1, '评论'), (2, '赞'), (3, '私信')];

Widget _host(
  Settings settings, {
  required bool centerTitle,
  required bool wrapInCenter,
}) {
  final capsule = HoboCapsule<int>(
    segments: _segments,
    value: 0,
    onChanged: (_) {},
  );
  return MultiProvider(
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
      home: PrismScaffold(
        bar: HoboAppBar(
          centerTitle: centerTitle,
          title: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 244),
            child: wrapInCenter ? Center(child: capsule) : capsule,
          ),
          actions: [
            IconButton(
              onPressed: () {},
              tooltip: '刷新',
              icon: const GlyphIcon(HoboGlyphs.refresh, size: 22),
            ),
          ],
        ),
        body: const SizedBox.shrink(),
      ),
    ),
  );
}

void main() {
  late Settings settings;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    settings = Settings(await SharedPreferences.getInstance());
  });

  /// 800×600 画布：四格胶囊该落在 x=400 正中。
  double centerGap(WidgetTester tester) {
    final capsule = tester.getRect(find.byType(HoboCapsule<int>));
    final bar = tester.getRect(find.byType(HoboAppBar));
    return capsule.center.dx - bar.center.dx;
  }

  testWidgets('开了 centerTitle：右侧有刷新键，四格胶囊仍在正中', (tester) async {
    await tester.pumpWidget(
      _host(settings, centerTitle: true, wrapInCenter: false),
    );
    await tester.pumpAndSettle();

    expect(centerGap(tester).abs(), lessThan(1.5));
  });

  testWidgets('默认布局会把胶囊挤偏左，所以消息页必须开 centerTitle', (tester) async {
    await tester.pumpWidget(
      _host(settings, centerTitle: false, wrapInCenter: true),
    );
    await tester.pumpAndSettle();

    // 偏左半个刷新键的宽度（约 24dp），不是居中。
    expect(centerGap(tester), lessThan(-10));
  });
}
