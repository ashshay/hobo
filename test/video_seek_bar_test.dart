import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hobo/ui/widgets/video_seek_bar.dart';

/// 把进度条放进一个「跟手返回」同款的外层横向拖动里：
/// 视频页外面就是 prism `CardPageRoute` 的 `DragBackRouteMixin`。
Widget _host({
  required ValueChanged<Duration> onSeek,
  required ValueChanged<bool> onScrubChanged,
  Duration position = const Duration(seconds: 30),
  Duration duration = const Duration(minutes: 2),
  VoidCallback? onOuterDrag,
}) {
  return Directionality(
    textDirection: TextDirection.ltr,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onHorizontalDragUpdate: onOuterDrag == null
          ? null
          : (details) => onOuterDrag(),
      child: Center(
        child: SizedBox(
          width: 300,
          child: VideoSeekBar(
            position: position,
            duration: duration,
            onSeek: onSeek,
            onScrubChanged: onScrubChanged,
          ),
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('拖动进度条只改播放位置，不会把整页（跟手返回）拖走', (tester) async {
    final seeks = <Duration>[];
    final scrubs = <bool>[];
    var outerDrags = 0;

    await tester.pumpWidget(
      _host(
        onSeek: seeks.add,
        onScrubChanged: scrubs.add,
        onOuterDrag: () => outerDrags++,
      ),
    );

    final rect = tester.getRect(find.byType(VideoSeekBar));
    final gesture = await tester.startGesture(
      Offset(rect.left + 30, rect.center.dy),
    );
    // 第一下移动触发拖动识别，第二下明确拖到 60% 处。
    await gesture.moveBy(const Offset(60, 0));
    await tester.pump();
    await gesture.moveBy(const Offset(90, 0));
    await tester.pump();
    await gesture.up();
    await tester.pump();

    expect(outerDrags, 0, reason: '进度条自己吃掉横向拖动，外层跟手返回不该被启动');
    expect(scrubs.first, isTrue);
    expect(scrubs.last, isFalse);
    expect(seeks, isNotEmpty);
    expect(seeks.last.inSeconds, closeTo(72, 4));
  });

  testWidgets('点进度条 25% 处直接跳到 30 秒', (tester) async {
    final seeks = <Duration>[];
    await tester.pumpWidget(
      _host(onSeek: seeks.add, onScrubChanged: (_) {}),
    );

    final rect = tester.getRect(find.byType(VideoSeekBar));
    await tester.tapAt(
      Offset(rect.left + rect.width * 0.25, rect.center.dy),
    );
    await tester.pump();

    expect(seeks, isNotEmpty);
    expect(seeks.last.inSeconds, closeTo(30, 2));
  });

  testWidgets('拖动中只更新预览，松手才提交一次 seek', (tester) async {
    final seeks = <Duration>[];
    await tester.pumpWidget(
      _host(onSeek: seeks.add, onScrubChanged: (_) {}),
    );

    final rect = tester.getRect(find.byType(VideoSeekBar));
    final gesture = await tester.startGesture(
      Offset(rect.left + 30, rect.center.dy),
    );
    await gesture.moveBy(const Offset(60, 0));
    await tester.pump();
    await gesture.moveBy(const Offset(90, 0));
    await tester.pump();
    expect(seeks, isEmpty, reason: '拖动中每帧都 seekTo 会把 ExoPlayer 打进缓冲');
    await gesture.up();
    await tester.pump();
    expect(seeks.length, 1);
    expect(seeks.single.inSeconds, closeTo(72, 4));
  });

  testWidgets('进度条命中区有 32dp 高（原来只有 4dp）', (tester) async {
    await tester.pumpWidget(
      _host(onSeek: (_) {}, onScrubChanged: (_) {}),
    );

    final size = tester.getSize(find.byType(VideoSeekBar));
    expect(size.height, greaterThanOrEqualTo(32));
    expect(size.width, 300);
  });

  testWidgets('还没拿到总时长时，点进度条不发 seek', (tester) async {
    final seeks = <Duration>[];
    await tester.pumpWidget(
      _host(
        onSeek: seeks.add,
        onScrubChanged: (_) {},
        duration: Duration.zero,
      ),
    );

    final rect = tester.getRect(find.byType(VideoSeekBar));
    await tester.tapAt(rect.center);
    await tester.pump();

    expect(seeks, isEmpty);
  });

  testWidgets('松手后进度条回到控制器给的进度，不被拖动值钉住', (tester) async {
    final seeks = <Duration>[];
    await tester.pumpWidget(
      _host(
        onSeek: seeks.add,
        onScrubChanged: (_) {},
        position: const Duration(seconds: 6),
      ),
    );

    final rect = tester.getRect(find.byType(VideoSeekBar));
    final gesture = await tester.startGesture(rect.center);
    await gesture.moveBy(const Offset(60, 0));
    await tester.pump();
    await gesture.up();
    await tester.pump();

    // 松手后重建成控制器的 6 秒（6/120 = 5%）：300 * 0.05 = 15。
    final fills = tester
        .widgetList<Positioned>(find.byType(Positioned))
        .where((p) => p.width != null && p.left == 0)
        .toList();
    expect(fills, isNotEmpty);
    expect(fills.last.width, closeTo(15, 0.5));
  });
}
