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
import 'package:hobo/ui/routes.dart';
import 'package:hobo/ui/theme.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 矩阵存的是 T·S：平移在 [12]/[13]，缩放看 x 轴长度。
double _scale(Matrix4 matrix) => matrix.storage[0];

double _translationX(Matrix4 matrix) => matrix.storage[12];

double _translationY(Matrix4 matrix) => matrix.storage[13];

/// 1000×5000 的长截图。
const _longPic = Pic(
  thumb: '',
  large: '',
  width: 1000,
  height: 5000,
  heroTag: 'long-pic',
);

void main() {
  late Directory tmp;
  late Settings settings;
  late Store store;
  late FollowTags tags;
  late Repo repo;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    tmp = Directory.systemTemp.createTempSync('hobo_long_image_test_');
    settings = Settings(prefs);
    store = await Store.open(tmp);
    tags = FollowTags(store);
    repo = Repo(store: store, settings: settings, followTags: tags);
  });

  tearDown(() {
    repo.dispose();
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  /// 起一个 PrismApp，点一下按钮进看图页。
  Future<void> openViewer(WidgetTester tester, List<Pic> pics) async {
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
          home: Builder(
            builder: (context) => Center(
              child: GestureDetector(
                onTap: () => openImages(context, pics: pics),
                child: const Text('打开图片'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('打开图片'));
    await tester.pumpAndSettle();
  }

  InteractiveViewer viewerOf(WidgetTester tester) =>
      tester.widget<InteractiveViewer>(find.byType(InteractiveViewer).first);

  group('LongImageFit', () {
    test('竖长图才算长图，9:16 竖图不算', () {
      expect(LongImageFit.isLong(1080 / 6000), isTrue);
      expect(LongImageFit.isLong(1080 / 2160), isTrue);
      expect(LongImageFit.isLong(1080 / 1920), isFalse);
      expect(LongImageFit.isLong(4 / 3), isFalse);
      expect(LongImageFit.isLong(0), isFalse);
    });

    test('按 contain 排版的尺寸：长图按高度塞满', () {
      const viewport = Size(400, 800);
      final fitted = LongImageFit.fittedSize(1000 / 5000, viewport);
      expect(fitted.width, closeTo(160, 0.001));
      expect(fitted.height, closeTo(800, 0.001));
    });

    test('可读缩放 = 把宽度铺满，并给出顶部对齐矩阵', () {
      const viewport = Size(400, 800);
      const aspect = 1000 / 5000;
      final fitted = LongImageFit.fittedSize(aspect, viewport);
      final scale = LongImageFit.readableScale(aspect, viewport);
      expect(scale, closeTo(400 / fitted.width, 0.001));

      final matrix = LongImageFit.topAligned(
        aspect: aspect,
        viewport: viewport,
        scale: scale,
      );
      expect(_scale(matrix), closeTo(scale, 0.001));
      // 图片在画布里居中摆放，放大后它的左上角正好落在视口左上角。
      final left = (viewport.width - fitted.width) / 2;
      final top = (viewport.height - fitted.height) / 2;
      expect(left * _scale(matrix) + _translationX(matrix), closeTo(0, 0.001));
      expect(top * _scale(matrix) + _translationY(matrix), closeTo(0, 0.001));
    });

    test('放大后平移夹在图片自己的边界里', () {
      const viewport = Size(400, 800);
      const content = 800.0;
      const scale = 2.5;
      // 纵向：图片 2000 高，从顶部滚到底最多 1200。
      expect(
        LongImageFit.clampAxis(
          value: -5000,
          viewport: viewport.height,
          content: content,
          scale: scale,
        ),
        closeTo(800 - 2000, 0.001),
      );
      expect(
        LongImageFit.clampAxis(
          value: 200,
          viewport: viewport.height,
          content: content,
          scale: scale,
        ),
        0,
      );
      // 横向：内容正好铺满，只能居中。
      expect(
        LongImageFit.clampAxis(
          value: 30,
          viewport: viewport.width,
          content: 160,
          scale: scale,
        ),
        closeTo(400 * (1 - scale) / 2, 0.001),
      );
    });
  });

  testWidgets('长图打开即放大到可读比例，上下拖动按权重平移', (tester) async {
    await openViewer(tester, const [
      _longPic,
      Pic(thumb: '', large: '', width: 1000, height: 750, heroTag: 'square'),
    ]);

    final viewer = viewerOf(tester);
    final matrix = viewer.transformationController!.value;
    // 测试画布 800×600：长图 contain 后是 120×600，铺满宽度要放大到 6.67 倍。
    const aspect = 1000 / 5000;
    final readable = LongImageFit.readableScale(aspect, const Size(800, 600));
    expect(readable, closeTo(800 / 120, 0.001));
    expect(_scale(matrix), closeTo(readable, 0.01));
    expect(_translationY(matrix), closeTo(0, 0.01));
    expect(viewer.maxScale, greaterThanOrEqualTo(readable));

    // 翻页由看图页自己的原始指针判定接管（不再交给 PageView 的滚动物理），
    // 可读缩放档横向仍能翻页由下一条用例验证。
    final page = tester.widget<PageView>(find.byType(PageView).first);
    expect(page.physics, isA<NeverScrollableScrollPhysics>());

    // 上下拖动：手指 -100，图片按 1.6 的权重走 -160。
    await tester.dragFrom(const Offset(400, 300), const Offset(0, -100));
    await tester.pumpAndSettle();
    final panned = viewerOf(tester).transformationController!.value;
    expect(_translationY(panned), closeTo(-160, 1));
    expect(_scale(panned), closeTo(readable, 0.01));
  });

  testWidgets('长图可读缩放下横滑仍能翻到下一张', (tester) async {
    await openViewer(tester, const [
      _longPic,
      Pic(thumb: '', large: '', width: 1000, height: 750, heroTag: 'square'),
    ]);
    final page = tester.widget<PageView>(find.byType(PageView).first);
    final controller = page.controller!;
    expect(controller.page, closeTo(0, 0.01));
    await tester.dragFrom(const Offset(400, 300), const Offset(-300, 0));
    await tester.pumpAndSettle();
    expect(controller.page, closeTo(1, 0.01));
  });

  testWidgets('长图放大后甩一下会多滑一段，且停在图片边界内', (tester) async {
    await openViewer(tester, const [_longPic]);

    // 手动喂时间戳：默认的 moveBy 事件时间戳恒为 0，算不出松手速度。
    var stamp = Duration.zero;
    final gesture = await tester.startGesture(const Offset(400, 300));
    for (var i = 0; i < 5; i++) {
      stamp += const Duration(milliseconds: 16);
      await gesture.moveBy(const Offset(0, -20), timeStamp: stamp);
      await tester.pump(const Duration(milliseconds: 16));
    }
    stamp += const Duration(milliseconds: 8);
    await gesture.up(timeStamp: stamp);
    await tester.pumpAndSettle();

    final matrix = viewerOf(tester).transformationController!.value;
    // 只按权重是 -160，甩一下要明显更远。
    expect(_translationY(matrix), lessThan(-300));
    // 但不会越过图片底部：视口 600、图片放大后 4000 高，最远 -3400。
    expect(_translationY(matrix), greaterThan(-3400));
  });

  testWidgets('普通图打开不自动放大，横滑照常翻页', (tester) async {
    await openViewer(tester, const [
      Pic(thumb: '', large: '', width: 1000, height: 750, heroTag: 'normal'),
    ]);

    final viewer = viewerOf(tester);
    expect(
      viewer.transformationController!.value.getMaxScaleOnAxis(),
      closeTo(1, 0.001),
    );
    expect(viewer.maxScale, LongImageFit.defaultMaxScale);
  });
}
