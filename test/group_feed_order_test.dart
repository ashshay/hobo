import 'package:flutter_test/flutter_test.dart';
import 'package:hobo/data/models.dart';
import 'package:hobo/data/repo.dart';

Status _status(String id, int millis, {bool isTop = false}) => Status(
  id: id,
  mid: id,
  textHtml: id,
  createdAt: '$millis',
  source: '',
  isTop: isTop,
);

void main() {
  test('分组时间线游标优先根级 max_id，忽略 max_id_str / data.max_id 干扰', () {
    expect(
      desktopTimelineCursor({
        'max_id': 'real-cursor',
        'max_id_str': 'wrong-cursor',
        'data': {'since_id': 'data-cursor', 'max_id': 'page-2'},
      }),
      'real-cursor',
    );
    expect(
      desktopTimelineCursor({
        'max_id': '0',
        'data': {'since_id': 'data-cursor'},
      }),
      'data-cursor',
    );
    expect(
      desktopTimelineCursor({
        'max_id_str': 'wrong-cursor',
        'data': {'max_id': 'page-2'},
      }),
      isNull,
    );
  });

  test('旧置顶/热推插队到新微博中间时会被移除，并恢复时间倒序', () {
    final dec27Late = DateTime(2026, 12, 27, 22).millisecondsSinceEpoch;
    final dec27Early = DateTime(2026, 12, 27, 10).millisecondsSinceEpoch;
    final oct13 = DateTime(2026, 10, 13, 12).millisecondsSinceEpoch;
    final items = orderGroupTimelineItems([
      _status('new-1', dec27Early),
      _status('old-top', oct13, isTop: true),
      _status('new-2', dec27Late),
    ]);

    expect(items.map((s) => s.id).toList(), ['new-2', 'new-1']);
  });

  test('五分钟内的正常置顶不会误删', () {
    final newer = DateTime(2026, 12, 27, 10, 4).millisecondsSinceEpoch;
    final pinned = DateTime(2026, 12, 27, 10).millisecondsSinceEpoch;
    final items = orderGroupTimelineItems([
      _status('pinned', pinned, isTop: true),
      _status('newer', newer),
    ]);

    expect(items.map((s) => s.id).toList(), ['newer', 'pinned']);
  });

  test('Status.from 识别 mblogtype=2 与 followtop 标记为置顶', () {
    final byType = Status.from({
      'id': '1',
      'mid': '1',
      'text': 'a',
      'created_at': '2026-12-27 10:00:00',
      'mblogtype': 2,
    });
    final byMark = Status.from({
      'id': '2',
      'mid': '2',
      'text': 'b',
      'created_at': '2026-12-27 10:00:00',
      'mark': 'followtopweibo',
    });
    expect(byType?.isTop, isTrue);
    expect(byMark?.isTop, isTrue);
  });

  test('分组流保留已关注作者的推广标记微博，仍过滤未关注账号投放', () {
    final arr = [
      {
        'id': 'keep',
        'mid': 'keep',
        'text': 'followed',
        'created_at': '2026-12-27 10:00:00',
        'mark': 'WeiboAD',
        'user': {
          'id': 'u1',
          'screen_name': '已关注',
          'following': true,
        },
      },
      {
        'id': 'drop',
        'mid': 'drop',
        'text': 'ad',
        'created_at': '2026-12-27 10:00:00',
        'mark': 'WeiboAD',
        'user': {
          'id': 'u2',
          'screen_name': '广告号',
          'following': false,
        },
      },
    ];

    expect(statusesOf(arr), isEmpty);
    expect(
      statusesOf(arr, preserveFollowedPromoted: true).map((s) => s.id),
      ['keep'],
    );
  });
}
