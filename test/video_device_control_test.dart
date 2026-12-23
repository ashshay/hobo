import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hobo/data/video_device_control.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('屏幕常亮判定', () {
    test('仅在控制器就绪、播放中、未播完且位于前台时常亮', () {
      expect(
        shouldKeepVideoScreenOn(
          hasController: true,
          isInitialized: true,
          isPlaying: true,
          isCompleted: false,
          isForeground: true,
        ),
        isTrue,
      );
      expect(
        shouldKeepVideoScreenOn(
          hasController: false,
          isInitialized: true,
          isPlaying: true,
          isCompleted: false,
          isForeground: true,
        ),
        isFalse,
      );
      expect(
        shouldKeepVideoScreenOn(
          hasController: true,
          isInitialized: false,
          isPlaying: true,
          isCompleted: false,
          isForeground: true,
        ),
        isFalse,
      );
      expect(
        shouldKeepVideoScreenOn(
          hasController: true,
          isInitialized: true,
          isPlaying: false,
          isCompleted: false,
          isForeground: true,
        ),
        isFalse,
      );
      expect(
        shouldKeepVideoScreenOn(
          hasController: true,
          isInitialized: true,
          isPlaying: true,
          isCompleted: true,
          isForeground: true,
        ),
        isFalse,
      );
      expect(
        shouldKeepVideoScreenOn(
          hasController: true,
          isInitialized: true,
          isPlaying: true,
          isCompleted: false,
          isForeground: false,
        ),
        isFalse,
      );
    });
  });

  group('竖滑位移映射', () {
    test('上滑增大、下滑减小并限制上下边界', () {
      expect(
        adjustLevelByDrag(start: 0.5, deltaY: -50, trackHeight: 200),
        closeTo(0.75, 1e-6),
      );
      expect(
        adjustLevelByDrag(start: 0.5, deltaY: 50, trackHeight: 200),
        closeTo(0.25, 1e-6),
      );
      expect(
        adjustLevelByDrag(
          start: 0.2,
          deltaY: 200,
          trackHeight: 200,
          min: 0.01,
        ),
        0.01,
      );
      expect(
        adjustLevelByDrag(start: 0.8, deltaY: -200, trackHeight: 200),
        1.0,
      );
      expect(
        adjustLevelByDrag(start: 0.4, deltaY: -100, trackHeight: 0),
        0.4,
      );
    });

    test('有效行程随视口高度缩放并夹在 160–360dp', () {
      expect(videoAdjustTrackHeight(0), 220.0);
      expect(videoAdjustTrackHeight(200), 160.0);
      expect(videoAdjustTrackHeight(412), closeTo(226.6, 1e-6));
      expect(videoAdjustTrackHeight(915), 360.0);
    });
  });

  group('hobo/player 原生通道封装', () {
    final calls = <MethodCall>[];

    setUp(() {
      calls.clear();
      VideoDeviceControl.debugEnabledOverride = true;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(VideoDeviceControl.channel, (call) async {
            calls.add(call);
            return switch (call.method) {
              'getBrightness' => 0.35,
              'getVolume' => 0.6,
              'setVolume' => (call.arguments as Map)['value'],
              'setBrightness' => (call.arguments as Map)['value'],
              _ => null,
            };
          });
    });

    tearDown(() {
      VideoDeviceControl.debugEnabledOverride = null;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(VideoDeviceControl.channel, null);
    });

    test('透传常亮、亮度与音量调用并夹紧参数范围', () async {
      await VideoDeviceControl.setKeepScreenOn(true);
      await VideoDeviceControl.setKeepScreenOn(false);
      expect(await VideoDeviceControl.getBrightness(), closeTo(0.35, 1e-6));
      await VideoDeviceControl.setBrightness(0.0);
      await VideoDeviceControl.setBrightness(1.5);
      await VideoDeviceControl.resetBrightness();
      expect(await VideoDeviceControl.getVolume(), closeTo(0.6, 1e-6));
      expect(await VideoDeviceControl.setVolume(-0.2), 0.0);
      expect(await VideoDeviceControl.setVolume(1.4), 1.0);

      expect(calls.map((c) => c.method).toList(), [
        'setKeepScreenOn',
        'setKeepScreenOn',
        'getBrightness',
        'setBrightness',
        'setBrightness',
        'resetBrightness',
        'getVolume',
        'setVolume',
        'setVolume',
      ]);
      expect(calls[0].arguments, {'enabled': true});
      expect(calls[1].arguments, {'enabled': false});
      expect(calls[3].arguments, {'value': 0.01});
      expect(calls[4].arguments, {'value': 1.0});
      expect(calls[7].arguments, {'value': 0.0});
      expect(calls[8].arguments, {'value': 1.0});
    });
  });
}
