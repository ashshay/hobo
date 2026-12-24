import 'package:flutter_test/flutter_test.dart';
import 'package:hobo/data/system_share.dart';
import 'package:hobo/data/video_device_control.dart';
import 'package:hobo/ui/pages/image_viewer_page.dart';

void main() {
  group('videoScrubTarget', () {
    test('short video scrubs proportionally across full duration', () {
      const duration = Duration(seconds: 60);
      expect(
        videoScrubTarget(
          start: const Duration(seconds: 10),
          duration: duration,
          deltaX: 200,
          viewportWidth: 400,
        ),
        const Duration(seconds: 40),
      );
      expect(
        videoScrubTarget(
          start: const Duration(seconds: 10),
          duration: duration,
          deltaX: -200,
          viewportWidth: 400,
        ),
        Duration.zero,
      );
    });

    test('long video caps full-width scrub span to maxSpan', () {
      const duration = Duration(minutes: 20);
      expect(
        videoScrubTarget(
          start: const Duration(minutes: 5),
          duration: duration,
          deltaX: 400,
          viewportWidth: 400,
        ),
        const Duration(minutes: 6, seconds: 30),
      );
    });

    test('clamps bounds and handles invalid inputs', () {
      expect(
        videoScrubTarget(
          start: const Duration(seconds: 50),
          duration: const Duration(seconds: 60),
          deltaX: 500,
          viewportWidth: 300,
        ),
        const Duration(seconds: 60),
      );
      expect(
        videoScrubTarget(
          start: const Duration(seconds: 10),
          duration: Duration.zero,
          deltaX: 100,
          viewportWidth: 300,
        ),
        Duration.zero,
      );
      expect(
        videoScrubTarget(
          start: const Duration(seconds: 12),
          duration: const Duration(seconds: 60),
          deltaX: 100,
          viewportWidth: 0,
        ),
        const Duration(seconds: 12),
      );
    });
  });

  test('formatSeekDelta formats positive, negative and zero offsets', () {
    expect(formatSeekDelta(12), '+12s');
    expect(formatSeekDelta(-8), '-8s');
    expect(formatSeekDelta(0), '0s');
  });

  group('formatImageProgress', () {
    test('formats percent and sizes when total is known', () {
      expect(
        formatImageProgress(1024 * 1024, 2 * 1024 * 1024),
        '50% · 1.0 MB / 2.0 MB',
      );
      expect(formatImageProgress(512 * 1024, 1024 * 1024), '50% · 512 KB / 1.0 MB');
      expect(formatImageProgress(300, 600), '50% · 300 B / 600 B');
    });

    test('formats loaded bytes only when total is unknown', () {
      expect(formatImageProgress(1536 * 1024, null), '1.5 MB');
      expect(formatImageProgress(2048, 0), '2 KB');
    });

    test('returns empty string when nothing loaded and no total', () {
      expect(formatImageProgress(0, null), '');
      expect(formatImageProgress(0, 0), '');
    });
  });

  test('SystemShare.sanitizeFilename strips unsafe characters', () {
    expect(
      SystemShare.sanitizeFilename('../hobo image:1?.png'),
      '.._hobo_image_1_.png',
    );
    expect(SystemShare.sanitizeFilename(''), 'hobo_share.bin');
  });
}
