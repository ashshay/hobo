import 'package:flutter_test/flutter_test.dart';
import 'package:hobo/data/models.dart';

void main() {
  test('动图详情只有 pics[] + pic_ids 时不再额外拼一张 .jpg 占位', () {
    final status = Status.from({
      'id': '5380115980878580',
      'mid': '5380115980878580',
      'text': '一张动图',
      'user': {'id': 'u1', 'screen_name': '气象博主'},
      'pic_ids': ['b5ae6cffly1ikdew9tju3g20rs0nidhe'],
      'pics': [
        {
          'pid': 'b5ae6cffly1ikdew9tju3g20rs0nidhe',
          'type': 'gifvideos',
          'url': 'https://wx4.sinaimg.cn/orj360/b5ae6cffly1ikdew9tju3g20rs0nidhe.gif',
          'videoSrc': 'https://g.us.sinaimg.cn/o0/abc.mp4?label=gif_mp4',
          'large': {
            'url': 'https://wx4.sinaimg.cn/mw2000/b5ae6cffly1ikdew9tju3g20rs0nidhe.gif',
            'geo': {'width': '1000', 'height': '846'},
          },
        },
      ],
    })!;

    expect(status.pics.length, 1);
    expect(status.media.length, 1);
    expect(status.pics.single.large, endsWith('.gif'));
    expect(status.videos, isEmpty);
  });

  test('pic_ids 确实没有对应图片信息时仍保留 .jpg 兜底', () {
    final status = Status.from({
      'id': '5002',
      'mid': '5002',
      'text': '只有 pic_ids',
      'user': {'id': 'u1', 'screen_name': '博主'},
      'pic_ids': ['abc123'],
    })!;

    expect(status.pics.length, 1);
    expect(status.pics.single.large, 'https://wx1.sinaimg.cn/large/abc123.jpg');
  });
}
