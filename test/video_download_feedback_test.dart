import 'package:flutter_test/flutter_test.dart';
import 'package:hobo/ui/pages/video_page.dart';

void main() {
  test('视频下载进度按整数百分比与时间窗口节流', () {
    final throttle = VideoDownloadProgressThrottle();

    expect(throttle.shouldEmit(0, 100, 1000), isTrue);
    expect(throttle.shouldEmit(1, 100, 1010), isFalse);
    expect(throttle.shouldEmit(2, 100, 1020), isFalse);
    expect(throttle.shouldEmit(2, 100, 1200), isTrue);
    expect(throttle.shouldEmit(2, 100, 1400), isFalse, reason: '同百分比不重复刷新');
    expect(throttle.shouldEmit(3, 100, 1400), isTrue);
    expect(throttle.shouldEmit(4, 100, 1600), isTrue);
  });

  test('下载完成时即使未满时间窗口也立即刷新到 100%', () {
    final throttle = VideoDownloadProgressThrottle();
    expect(throttle.shouldEmit(0, 100, 1000), isTrue);
    expect(throttle.shouldEmit(100, 100, 1010), isTrue);
    expect(throttle.shouldEmit(100, 100, 2000), isFalse);
  });

  test('总大小未知时不发进度', () {
    final throttle = VideoDownloadProgressThrottle();
    expect(throttle.shouldEmit(10, 0, 1000), isFalse);
  });
}
