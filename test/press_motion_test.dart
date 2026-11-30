import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hobo/ui/widgets/common.dart';
import 'package:hobo/ui/widgets/press_scale.dart';
import 'package:prism_ui/prism_ui.dart';

/// 测试画布 800×600，内容居中：200×100 的盒子落在 (300,250)–(500,350)。
const _center = Offset(400, 300);

/// [of] 里那层 Transform 的当前缩放。
///
/// 取矩阵的 x 轴长度：`getMaxScaleOnAxis` 会把恒为 1 的 z 轴也算进去，永远返回 1。
double _scaleOf(WidgetTester tester, Type of) {
  final transform = tester.widget<Transform>(
    find.descendant(of: find.byType(of), matching: find.byType(Transform)).first,
  );
  final storage = transform.transform.storage;
  return math.sqrt(storage[0] * storage[0] + storage[1] * storage[1]);
}

/// 按下后先空跑一帧让 ticker 起跳，再走满时长。
Future<void> _settle(WidgetTester tester, int milliseconds) async {
  await tester.pump();
  await tester.pump(Duration(milliseconds: milliseconds));
}

Widget _host(Widget child) => MediaQuery(
  data: const MediaQueryData(size: Size(800, 600)),
  child: Directionality(
    textDirection: TextDirection.ltr,
    child: Center(
      child: SizedBox(
        width: 200,
        height: 100,
        child: ColoredBox(color: const Color(0xFF101010), child: child),
      ),
    ),
  ),
);

/// 可滚动宿主：内容比屏幕高，`_center` 落在第一张卡上。
Widget _scrollingHost(Widget child) => MediaQuery(
  data: const MediaQueryData(size: Size(800, 600)),
  child: Directionality(
    textDirection: TextDirection.ltr,
    child: ListView(
      physics: const ClampingScrollPhysics(),
      children: [
        Center(child: SizedBox(width: 400, height: 500, child: child)),
        for (var i = 0; i < 8; i++)
          const SizedBox(width: 400, height: 200, child: ColoredBox(color: Color(0xFF202020))),
      ],
    ),
  ),
);

void main() {
  group('PressScale', () {
    testWidgets('滚动区域外按下立即缩小，松手回弹', (tester) async {
      await tester.pumpWidget(
        _host(
          const PressScale(
            scale: 0.97,
            child: ColoredBox(color: Color(0xFF123456)),
          ),
        ),
      );
      expect(_scaleOf(tester, PressScale), 1);

      final gesture = await tester.startGesture(_center);
      await _settle(tester, 90);
      expect(_scaleOf(tester, PressScale), closeTo(0.97, 0.001));

      await gesture.up();
      await _settle(tester, 140);
      expect(_scaleOf(tester, PressScale), closeTo(1, 0.001));
    });

    testWidgets('滚动区域里按住不放才缩，点一下立刻松手不缩', (tester) async {
      await tester.pumpWidget(
        _scrollingHost(
          const PressScale(
            scale: 0.97,
            child: ColoredBox(color: Color(0xFF123456)),
          ),
        ),
      );
      expect(_scaleOf(tester, PressScale), 1);

      // 按下当帧：还在等 holdDelay，不缩。
      final tap = await tester.startGesture(_center);
      await tester.pump();
      expect(_scaleOf(tester, PressScale), 1);
      await tap.up();
      await _settle(tester, 140);
      expect(_scaleOf(tester, PressScale), 1);

      // 按住超过 holdDelay + 缩放时长：缩到位。
      final hold = await tester.startGesture(_center);
      await _settle(tester, 60);
      await _settle(tester, 90);
      expect(_scaleOf(tester, PressScale), closeTo(0.97, 0.001));
      await hold.up();
      await _settle(tester, 140);
      expect(_scaleOf(tester, PressScale), closeTo(1, 0.001));
    });

    testWidgets('滚动区域里滑动卡片不缩', (tester) async {
      await tester.pumpWidget(
        _scrollingHost(
          const PressScale(
            scale: 0.97,
            child: ColoredBox(color: Color(0xFF123456)),
          ),
        ),
      );
      final gesture = await tester.startGesture(_center);
      await tester.pump();
      // 手指一动就属于滑动：全程不许缩。
      await gesture.moveBy(const Offset(0, -40));
      await tester.pump();
      expect(_scaleOf(tester, PressScale), 1);
      await _settle(tester, 90);
      expect(_scaleOf(tester, PressScale), 1);
      await gesture.moveBy(const Offset(0, -60));
      await _settle(tester, 90);
      expect(_scaleOf(tester, PressScale), 1);
      await gesture.up();
      await _settle(tester, 140);
      expect(_scaleOf(tester, PressScale), 1);
    });

    testWidgets('滚动区域里按下后超过 10px 就回弹，不黏住', (tester) async {
      await tester.pumpWidget(
        _scrollingHost(
          const PressScale(
            scale: 0.97,
            child: ColoredBox(color: Color(0xFF123456)),
          ),
        ),
      );
      final gesture = await tester.startGesture(_center);
      await _settle(tester, 60);
      await _settle(tester, 90);
      expect(_scaleOf(tester, PressScale), closeTo(0.97, 0.001));

      await gesture.moveBy(const Offset(0, -30));
      await _settle(tester, 140);
      expect(_scaleOf(tester, PressScale), closeTo(1, 0.001));
      await gesture.up();
    });

    testWidgets('系统关闭动画时不动', (tester) async {
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(
            size: Size(800, 600),
            disableAnimations: true,
          ),
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: Center(
              child: SizedBox(
                width: 200,
                height: 100,
                child: PressScale(
                  scale: 0.97,
                  child: const ColoredBox(color: Color(0xFF123456)),
                ),
              ),
            ),
          ),
        ),
      );
      final gesture = await tester.startGesture(_center);
      await _settle(tester, 90);
      expect(_scaleOf(tester, PressScale), 1);
      await gesture.up();
    });
  });

  group('HoboCard 按压', () {
    testWidgets('卡片在列表里滑动时不缩，按住才缩', (tester) async {
      await tester.pumpWidget(
        _scrollingHost(
          HoboCard(
            onPressed: () {},
            onLongPress: () {},
            child: const SizedBox(width: 200, height: 100),
          ),
        ),
      );
      expect(_scaleOf(tester, HoboCard), 1);

      final swipe = await tester.startGesture(const Offset(400, 150));
      await tester.pump();
      await swipe.moveBy(const Offset(0, -60));
      await _settle(tester, 90);
      expect(_scaleOf(tester, HoboCard), 1);
      await swipe.up();
      await _settle(tester, 140);
      expect(_scaleOf(tester, HoboCard), 1);
    });

    testWidgets('prism 按压面自己不再缩放', (tester) async {
      await tester.pumpWidget(
        _host(
          HoboCard(
            onPressed: () {},
            onLongPress: () {},
            child: const SizedBox(width: 200, height: 100),
          ),
        ),
      );
      final surface = tester.widget<PressSurface>(
        find.descendant(
          of: find.byType(HoboCard),
          matching: find.byType(PressSurface),
        ).first,
      );
      expect(surface.pressScale, 1);
    });
  });

  group('PressSurface.pressScale', () {
    testWidgets('按下缩小，松手回弹', (tester) async {
      await tester.pumpWidget(
        _host(
          PressSurface(
            fill: const Color(0xFF202020),
            shape: AppShape.all(12),
            pressScale: 0.985,
            onPressed: () {},
            child: const SizedBox(width: 200, height: 100),
          ),
        ),
      );
      expect(_scaleOf(tester, PressSurface), 1);

      final gesture = await tester.startGesture(_center);
      await _settle(tester, 90);
      expect(_scaleOf(tester, PressSurface), closeTo(0.985, 0.001));

      await gesture.up();
      await _settle(tester, 140);
      expect(_scaleOf(tester, PressSurface), closeTo(1, 0.001));
    });

    testWidgets('pressScale 为 1 时不插 Transform', (tester) async {
      await tester.pumpWidget(
        _host(
          PressSurface(
            fill: const Color(0xFF202020),
            shape: AppShape.all(12),
            onPressed: () {},
            child: const SizedBox(width: 200, height: 100),
          ),
        ),
      );
      expect(find.byType(Transform), findsNothing);
    });
  });
}
