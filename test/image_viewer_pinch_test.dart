import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hobo/data/follow_tags.dart';
import 'package:hobo/data/models.dart';
import 'package:hobo/data/repo.dart';
import 'package:hobo/data/settings.dart';
import 'package:hobo/data/store.dart';
import 'package:hobo/ui/localizations.dart';
import 'package:hobo/ui/pages/image_viewer_page.dart';
import 'package:hobo/ui/theme.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _pics = [Pic(thumb: '', large: '', width: 800, height: 600)];

void main() {
  late Directory tmp;
  late Settings settings;
  late Store store;
  late FollowTags tags;
  late Repo repo;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    tmp = Directory.systemTemp.createTempSync('hobo_viewer_zoom_test_');
    settings = Settings(prefs);
    store = await Store.open(tmp);
    tags = FollowTags(store);
    repo = Repo(store: store, settings: settings, followTags: tags);
  });

  tearDown(() {
    repo.dispose();
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  Future<void> pumpViewer(WidgetTester tester, {List<Pic> pics = _pics}) async {
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: settings),
          Provider.value(value: store),
          ChangeNotifierProvider.value(value: tags),
          ChangeNotifierProvider.value(value: repo),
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
          home: ImageViewerPage(pics: pics),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  InteractiveViewer viewerOf(WidgetTester tester) =>
      tester.widget<InteractiveViewer>(find.byType(InteractiveViewer).first);

  testWidgets('双指横向张开放大图片', (tester) async {
    await pumpViewer(tester);
    final ctrl = viewerOf(tester).transformationController!;
    final center = tester.getCenter(find.byType(ImageViewerPage));
    final a = await tester.startGesture(
      center + const Offset(-30, 0),
      pointer: 11,
    );
    final b = await tester.startGesture(
      center + const Offset(30, 0),
      pointer: 12,
    );
    await tester.pump(const Duration(milliseconds: 20));
    for (var i = 0; i < 12; i++) {
      await a.moveBy(const Offset(-6, 0));
      await b.moveBy(const Offset(6, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await a.up();
    await b.up();
    await tester.pumpAndSettle();
    expect(ctrl.value.getMaxScaleOnAxis(), greaterThan(1.05));
  });

  testWidgets('先落一根手指轻微移动，再落第二根手指也能放大', (tester) async {
    await pumpViewer(tester);
    final ctrl = viewerOf(tester).transformationController!;
    final center = tester.getCenter(find.byType(ImageViewerPage));
    final a = await tester.startGesture(
      center + const Offset(-30, 0),
      pointer: 31,
    );
    await tester.pump(const Duration(milliseconds: 30));
    await a.moveBy(const Offset(-12, 0));
    await tester.pump(const Duration(milliseconds: 30));
    final b = await tester.startGesture(
      center + const Offset(30, 0),
      pointer: 32,
    );
    await tester.pump(const Duration(milliseconds: 20));
    for (var i = 0; i < 12; i++) {
      await a.moveBy(const Offset(-6, 0));
      await b.moveBy(const Offset(6, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await a.up();
    await b.up();
    await tester.pumpAndSettle();
    expect(ctrl.value.getMaxScaleOnAxis(), greaterThan(1.05));
  });

  testWidgets('先落一根手指拖动超过阈值，再落第二根手指仍能放大', (tester) async {
    await pumpViewer(tester);
    final ctrl = viewerOf(tester).transformationController!;
    final center = tester.getCenter(find.byType(ImageViewerPage));
    final a = await tester.startGesture(
      center + const Offset(-30, 0),
      pointer: 41,
    );
    await tester.pump(const Duration(milliseconds: 30));
    await a.moveBy(const Offset(-30, 0));
    await tester.pump(const Duration(milliseconds: 30));
    final b = await tester.startGesture(
      center + const Offset(30, 0),
      pointer: 42,
    );
    await tester.pump(const Duration(milliseconds: 20));
    for (var i = 0; i < 12; i++) {
      await a.moveBy(const Offset(-6, 0));
      await b.moveBy(const Offset(6, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await a.up();
    await b.up();
    await tester.pumpAndSettle();
    expect(ctrl.value.getMaxScaleOnAxis(), greaterThan(1.05));
  });

  testWidgets('双指斜向张开也能放大图片', (tester) async {
    await pumpViewer(tester);
    final ctrl = viewerOf(tester).transformationController!;
    final center = tester.getCenter(find.byType(ImageViewerPage));
    final a = await tester.startGesture(
      center + const Offset(-30, -20),
      pointer: 21,
    );
    final b = await tester.startGesture(
      center + const Offset(30, 20),
      pointer: 22,
    );
    await tester.pump(const Duration(milliseconds: 20));
    for (var i = 0; i < 12; i++) {
      await a.moveBy(const Offset(-6, -4));
      await b.moveBy(const Offset(6, 4));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await a.up();
    await b.up();
    await tester.pumpAndSettle();
    expect(ctrl.value.getMaxScaleOnAxis(), greaterThan(1.05));
  });

  testWidgets('多图翻页器里先拖动再双指张开也能放大', (tester) async {
    await pumpViewer(
      tester,
      pics: const [
        Pic(thumb: '', large: '', width: 800, height: 600),
        Pic(thumb: '', large: '', width: 800, height: 600),
      ],
    );
    final ctrl = viewerOf(tester).transformationController!;
    final center = tester.getCenter(find.byType(ImageViewerPage));
    final a = await tester.startGesture(
      center + const Offset(-30, 0),
      pointer: 51,
    );
    await tester.pump(const Duration(milliseconds: 30));
    await a.moveBy(const Offset(-24, 0));
    await tester.pump(const Duration(milliseconds: 30));
    final b = await tester.startGesture(
      center + const Offset(30, 0),
      pointer: 52,
    );
    await tester.pump(const Duration(milliseconds: 20));
    for (var i = 0; i < 12; i++) {
      await a.moveBy(const Offset(-6, 0));
      await b.moveBy(const Offset(6, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await a.up();
    await b.up();
    await tester.pumpAndSettle();
    expect(ctrl.value.getMaxScaleOnAxis(), greaterThan(1.05));
  });

  testWidgets('先落一根手指竖滑一段，再落第二根手指仍能放大', (tester) async {
    await pumpViewer(tester);
    final ctrl = viewerOf(tester).transformationController!;
    final center = tester.getCenter(find.byType(ImageViewerPage));
    final a = await tester.startGesture(
      center + const Offset(-30, 0),
      pointer: 71,
    );
    await tester.pump(const Duration(milliseconds: 30));
    await a.moveBy(const Offset(0, -24));
    await tester.pump(const Duration(milliseconds: 30));
    final b = await tester.startGesture(
      center + const Offset(30, 0),
      pointer: 72,
    );
    await tester.pump(const Duration(milliseconds: 20));
    for (var i = 0; i < 12; i++) {
      await a.moveBy(const Offset(-4, -3));
      await b.moveBy(const Offset(4, 3));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await a.up();
    await b.up();
    await tester.pumpAndSettle();
    expect(find.byType(ImageViewerPage), findsOneWidget);
    expect(ctrl.value.getMaxScaleOnAxis(), greaterThan(1.05));
  });

  testWidgets('双击放大后还能双指继续缩放', (tester) async {
    await pumpViewer(tester);
    final ctrl = viewerOf(tester).transformationController!;
    final center = tester.getCenter(find.byType(ImageViewerPage));
    await tester.tapAt(center);
    await tester.pump(const Duration(milliseconds: 80));
    await tester.tapAt(center);
    await tester.pumpAndSettle();
    final doubled = ctrl.value.getMaxScaleOnAxis();
    expect(doubled, greaterThan(2.0));
    final a = await tester.startGesture(
      center + const Offset(-80, 0),
      pointer: 61,
    );
    final b = await tester.startGesture(
      center + const Offset(80, 0),
      pointer: 62,
    );
    await tester.pump(const Duration(milliseconds: 20));
    for (var i = 0; i < 10; i++) {
      await a.moveBy(const Offset(5, 0));
      await b.moveBy(const Offset(-5, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await a.up();
    await b.up();
    await tester.pumpAndSettle();
    expect(ctrl.value.getMaxScaleOnAxis(), lessThan(doubled));
  });

  testWidgets('单指横滑翻页仍然可用', (tester) async {
    await pumpViewer(
      tester,
      pics: const [
        Pic(thumb: '', large: '', width: 800, height: 600),
        Pic(thumb: '', large: '', width: 800, height: 600),
      ],
    );
    final page = tester.widget<PageView>(find.byType(PageView).first);
    final controller = page.controller!;
    expect(controller.page, closeTo(0, 0.01));
    await tester.dragFrom(
      tester.getCenter(find.byType(ImageViewerPage)),
      const Offset(-300, 0),
    );
    await tester.pumpAndSettle();
    expect(controller.page, closeTo(1, 0.01));
  });
}
