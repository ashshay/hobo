/// 收藏夹翻页的回归测试。
///
/// 对应的事故：真机上「收藏同步不到 11 月 19 号之前」。根因是判断「还有没有下一页」
/// 用了解析成功的条数，一页里只要有一条拿不到 id（原微博被删 / 仅粉丝可见 /
/// 换了包装结构），这一页就变成 19 条，游标判成 null，更旧的一律拉不到。
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:hobo/data/favorites_paging.dart';

/// 一条最简的微博：`Status.from` 只要求顶层有非空 id。
Map<String, dynamic> mblog(String id) => {
  'id': id,
  'mid': id,
  'mblogid': 'M$id',
  'text': '第 $id 条',
  'created_at': 'Wed Nov 19 10:00:00 +0800 2026',
  'user': {'id': '1', 'screen_name': '测试号'},
};

/// 服务端原样回的一页：`data` 直接是微博数组。
Map<String, dynamic> pageOf(List<Map<String, dynamic>> entries) => {
  'ok': 1,
  'count': entries.length,
  'data': entries,
};

List<Map<String, dynamic>> numbered(String prefix, int count) => [
  for (var i = 0; i < count; i++) mblog('$prefix$i'),
];

void main() {
  test('整页 20 条：给下一页游标', () {
    final page = parseFavoritePage(pageOf(numbered('a', 20)), page: 1);
    expect(page.items, hasLength(20));
    expect(page.rawCount, 20);
    expect(page.skipped, 0);
    expect(page.nextCursor, '2');
    expect(page.hasMore, isTrue);
    expect(page.reachedEnd, isFalse);
    expect(page.repeated, isFalse);
  });

  test('一页里混进解析不了的条目：仍然继续翻，不许提前判死', () {
    final entries = <Map<String, dynamic>>[
      ...numbered('b', 17),
      // 收藏的原微博被删 / 仅粉丝可见时，服务端照样算它一条，但拿不到 id。
      {'fid': '5000', 'deleted': 1},
      {'fid': '5001', 'status': null},
      {'text': '没有 id 的残片'},
    ];
    final page = parseFavoritePage(pageOf(entries), page: 2);
    expect(page.rawCount, 20);
    expect(page.items, hasLength(17));
    expect(page.skipped, 3);
    expect(page.nextCursor, '3', reason: '这一页服务端给满了 20 条，就必须继续往后翻');
    expect(page.reachedEnd, isFalse);
  });

  test('服务端这一页是空的：才算真的到底', () {
    final page = parseFavoritePage(pageOf(const []), page: 7);
    expect(page.items, isEmpty);
    expect(page.rawCount, 0);
    expect(page.nextCursor, isNull);
    expect(page.reachedEnd, isTrue);
    expect(page.repeated, isFalse);
  });

  test('服务端把同一页又回一遍：停手并标记 repeated，不能当成到底', () {
    final entries = numbered('c', 20);
    final known = {for (final e in entries) e['id'] as String};
    final page = parseFavoritePage(pageOf(entries), page: 3, known: known);
    expect(page.repeated, isTrue);
    expect(page.reachedEnd, isFalse);
    expect(page.nextCursor, isNull);
  });

  test('同一页里只有一部分是旧的：算新内容，继续翻', () {
    final entries = numbered('d', 20);
    final known = {for (final e in entries.take(19)) e['id'] as String};
    final page = parseFavoritePage(pageOf(entries), page: 2, known: known);
    expect(page.repeated, isFalse);
    expect(page.nextCursor, '3');
  });

  test('包一层的条目（mblog / status）取内层微博，id 不能取错', () {
    final root = {
      'ok': 1,
      'data': [
        {'fid': '9001', 'mblog': mblog('inner1')},
        {'fid': '9002', 'status': mblog('inner2')},
        mblog('flat1'),
      ],
    };
    final page = parseFavoritePage(root, page: 1);
    expect(page.items.map((s) => s.id), ['inner1', 'inner2', 'flat1']);
    expect(page.skipped, 0);
    expect(page.items.every((s) => s.favorited), isTrue);
  });

  test('data 是对象时认 statuses / list / favorites 三个键位', () {
    for (final key in ['statuses', 'list', 'favorites']) {
      final root = {
        'ok': 1,
        'data': {key: [mblog('x1'), mblog('x2')]},
      };
      final page = parseFavoritePage(root, page: 1);
      expect(page.items.map((s) => s.id), ['x1', 'x2'], reason: '键位 $key');
      expect(page.nextCursor, '2');
    }
  });

  test('根上直接挂 statuses 的形态也认', () {
    final page = parseFavoritePage({
      'ok': 1,
      'statuses': [mblog('r1')],
    }, page: 4);
    expect(page.items.map((s) => s.id), ['r1']);
    expect(page.nextCursor, '5');
  });

  test('同一页里重复的 id 只上屏一次', () {
    final page = parseFavoritePage(
      pageOf([mblog('dup'), mblog('dup'), mblog('other')]),
      page: 1,
    );
    expect(page.items.map((s) => s.id), ['dup', 'other']);
  });
}
