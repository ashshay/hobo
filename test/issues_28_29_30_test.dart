import 'package:flutter_test/flutter_test.dart';
import 'package:hobo/data/models.dart';
import 'package:hobo/ui/pages/image_viewer_page.dart';
import 'package:hobo/ui/widgets/feed_list.dart';
import 'package:video_player/video_player.dart';

Status _status(String id, {String text = 't'}) => Status(
  id: id,
  mid: id,
  textHtml: text,
  createdAt: '1000',
  source: '',
);

void main() {
  group('Issue #28 回归', () {
    test('默认最高清晰度优先选择更高档位，不沿用低清默认 url', () {
      const mobileVideo = VideoInfo(
        title: 't',
        cover: '',
        url: 'https://f.video.weibocdn.com/sd.mp4',
        qualities: [
          VideoQuality(label: '标清', url: 'https://f.video.weibocdn.com/sd.mp4'),
          VideoQuality(label: '高清', url: 'https://f.video.weibocdn.com/hd.mp4'),
        ],
      );
      expect(selectPreferredVideoQuality(mobileVideo, '')?.label, '高清');

      const desktopVideo = VideoInfo(
        title: 't',
        cover: '',
        url: 'https://f.video.weibocdn.com/480.mp4',
        qualities: [
          VideoQuality(
            label: '标清 480p',
            url: 'https://f.video.weibocdn.com/480.mp4',
            width: 854,
            height: 480,
          ),
          VideoQuality(
            label: '超清 1080p',
            url: 'https://f.video.weibocdn.com/1080.mp4',
            width: 1920,
            height: 1080,
          ),
          VideoQuality(
            label: '高清 720p',
            url: 'https://f.video.weibocdn.com/720.mp4',
            width: 1280,
            height: 720,
          ),
        ],
      );
      expect(selectPreferredVideoQuality(desktopVideo, '')?.label, '超清 1080p');
      expect(
        compareVideoQualityDesc(
          desktopVideo.qualities[1],
          desktopVideo.qualities[0],
        ),
        lessThan(0),
      );
    });

    test('gifvideos 提取 gifVideoUrl 且不误判为实况图', () {
      final status = Status.from({
        'id': '9001',
        'mid': '9001',
        'text': '动图测试',
        'pics': [
          {
            'type': 'gifvideos',
            'url': 'https://wx4.sinaimg.cn/orj360/demo.gif',
            'videoSrc': 'https://g.us.sinaimg.cn/o0/demo.mp4?label=gif_mp4',
            'large': {'url': 'https://wx4.sinaimg.cn/mw2000/demo.gif'},
          },
        ],
      })!;
      final pic = status.pics.single;
      expect(pic.isGif, isTrue);
      expect(pic.isLive, isFalse);
      expect(pic.gifVideoUrl, contains('demo.mp4'));
      expect(status.videos, isEmpty);

      final roundtrip = Status.from(status.toJson())!;
      expect(roundtrip.pics.single.gifVideoUrl, pic.gifVideoUrl);
      expect(roundtrip.pics.single.isGif, isTrue);
    });

    test('实况播完判定兼容 isCompleted 与末尾阈值', () {
      expect(
        livePlaybackDidComplete(
          const VideoPlayerValue(
            duration: Duration(seconds: 3),
            position: Duration(milliseconds: 2900),
            isPlaying: false,
          ),
        ),
        isTrue,
      );
      expect(
        livePlaybackDidComplete(
          const VideoPlayerValue(
            duration: Duration(seconds: 3),
            position: Duration(seconds: 1),
            isCompleted: true,
          ),
        ),
        isTrue,
      );
      expect(
        livePlaybackDidComplete(
          const VideoPlayerValue(
            duration: Duration(seconds: 3),
            position: Duration(seconds: 2),
            isPlaying: true,
          ),
        ),
        isFalse,
      );
    });
  });

  group('时间流刷新断档补齐回归', () {
    test('刷新首屏无重叠时自动向前翻页直到与旧列表衔接', () async {
      final pages = <String?, FeedPage>{
        null: FeedPage([_status('300'), _status('290')], 'c2'),
        'c2': FeedPage([_status('250'), _status('210')], 'c3'),
        'c3': FeedPage([_status('150'), _status('100')], 'c4'),
      };
      final controller = FeedController(
        (cursor, {required force}) async => pages[cursor] ?? const FeedPage([], null),
        keepPreviousOnRefresh: true,
      );
      controller.restore([_status('100'), _status('90')], cursor: 'old_bottom');

      await controller.refresh();

      expect(
        controller.items.map((s) => s.id).toList(),
        ['300', '290', '250', '210', '150', '100', '90'],
      );
      expect(controller.hasGap, isFalse);
      expect(controller.newItemsDividerBeforeId, '100');
      expect(controller.lastNewCount, 5);
      expect(controller.cursor, 'old_bottom');
      controller.dispose();
    });

    test('跨度超过旧的自动补齐上限时，刷新仍一次补齐到旧列表', () async {
      final pages = <String?, FeedPage>{
        null: FeedPage([_status('900')], 'p2'),
        'p2': FeedPage([_status('800')], 'p3'),
        'p3': FeedPage([_status('700')], 'p4'),
        'p4': FeedPage([_status('600')], 'p5'),
        'p5': FeedPage([_status('500')], 'p6'),
        'p6': FeedPage([_status('400')], 'p7'),
        'p7': FeedPage([_status('300')], 'p8'),
        'p8': FeedPage([_status('200'), _status('100')], 'p9'),
      };
      final controller = FeedController(
        (cursor, {required force}) async => pages[cursor] ?? const FeedPage([], null),
        keepPreviousOnRefresh: true,
      );
      controller.restore([_status('100'), _status('50')], cursor: 'old_bottom');

      await controller.refresh();
      expect(controller.hasGap, isFalse);
      expect(
        controller.items.map((s) => s.id).toList(),
        ['900', '800', '700', '600', '500', '400', '300', '200', '100', '50'],
      );
      expect(controller.lastNewCount, 8);
      expect(controller.cursor, 'old_bottom');
      controller.dispose();
    });

    test('补齐中途失败保留断档，点击 loadGap 会继续补到衔接', () async {
      var failOnce = true;
      final pages = <String?, FeedPage>{
        null: FeedPage([_status('900')], 'p2'),
        'p2': FeedPage([_status('800')], 'p3'),
        'p3': FeedPage([_status('700')], 'p4'),
        'p4': FeedPage([_status('600')], 'p5'),
        'p5': FeedPage([_status('500')], 'p6'),
        'p6': FeedPage([_status('400')], 'p7'),
        'p7': FeedPage([_status('300')], 'p8'),
        'p8': FeedPage([_status('200')], 'p9'),
        'p9': FeedPage([_status('100')], 'p10'),
      };
      final controller = FeedController((cursor, {required force}) async {
        if (failOnce && cursor == 'p3') {
          failOnce = false;
          throw Exception('network');
        }
        return pages[cursor] ?? const FeedPage([], null);
      }, keepPreviousOnRefresh: true);
      controller.restore([_status('100'), _status('50')], cursor: 'old_bottom');

      await controller.refresh();
      expect(controller.hasGap, isTrue);
      expect(controller.gapCursor, 'p3');
      expect(
        controller.items.map((s) => s.id).toList(),
        ['900', '800', '100', '50'],
      );

      await controller.loadGap();
      expect(controller.hasGap, isFalse);
      expect(
        controller.items.map((s) => s.id).toList(),
        ['900', '800', '700', '600', '500', '400', '300', '200', '100', '50'],
      );
      expect(controller.lastNewCount, 8);
      controller.dispose();
    });
  });
}
