import 'package:flutter_test/flutter_test.dart';
import 'package:hobo/data/models.dart';
import 'package:hobo/ui/pages/video_page.dart';
import 'package:video_player/video_player.dart';

VideoInfo _video(int qualityCount, {String statusId = '5001'}) => VideoInfo(
  title: 't',
  cover: '',
  url: 'https://f.video.weibocdn.com/a.mp4',
  statusId: statusId,
  qualities: [
    for (var i = 0; i < qualityCount; i++)
      VideoQuality(
        label: '档$i',
        url: 'https://f.video.weibocdn.com/a$i.mp4',
        height: 720 - i * 100,
      ),
  ],
);

void main() {
  test('只有两档及以下、且知道微博 id 的视频才回源补清晰度', () {
    expect(needsVideoQualityEnrichment(_video(2)), isTrue);
    expect(needsVideoQualityEnrichment(_video(1)), isTrue);
    expect(needsVideoQualityEnrichment(_video(3)), isFalse);
    expect(needsVideoQualityEnrichment(_video(2, statusId: '')), isFalse);
  });

  test('播完判定同时认 isCompleted 与 position 到达 duration', () {
    expect(
      videoPlaybackAtEnd(
        const VideoPlayerValue(
          duration: Duration(seconds: 10),
          position: Duration(seconds: 10),
        ),
      ),
      isTrue,
    );
    expect(
      videoPlaybackAtEnd(
        const VideoPlayerValue(
          duration: Duration(seconds: 10),
          position: Duration(seconds: 9),
          isCompleted: true,
        ),
      ),
      isTrue,
    );
    expect(
      videoPlaybackAtEnd(
        const VideoPlayerValue(
          duration: Duration(seconds: 10),
          position: Duration(seconds: 9),
        ),
      ),
      isFalse,
    );
    expect(
      videoPlaybackAtEnd(const VideoPlayerValue(duration: Duration.zero)),
      isFalse,
    );
  });

  test('补清晰度后按 URL 文件名保住原来选中的档位，不跳到最高档', () {
    const fresh = VideoInfo(
      title: 't',
      cover: '',
      url: 'https://f.video.weibocdn.com/o0/1080.mp4',
      qualities: [
        VideoQuality(
          label: '高清 1080p',
          url: 'https://f.video.weibocdn.com/o0/1080.mp4',
          height: 1920,
        ),
        VideoQuality(
          label: '高清 720p',
          url: 'https://f.video.weibocdn.com/o0/720.mp4',
          height: 1280,
        ),
        VideoQuality(
          label: '标清 480p',
          url: 'https://f.video.weibocdn.com/o0/480.mp4?label=mp4_hd',
          height: 960,
        ),
      ],
    );
    const preferred = VideoQuality(
      label: '标清',
      url: 'https://f.video.weibocdn.com/o0/480.mp4?label=mp4_hd&Expires=1',
    );
    expect(
      matchQualityAfterRefresh(fresh, preferred)?.label,
      '标清 480p',
    );
  });
}
