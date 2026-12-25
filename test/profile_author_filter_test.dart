import 'package:flutter_test/flutter_test.dart';
import 'package:hobo/data/models.dart';
import 'package:hobo/ui/pages/profile_page.dart';

Status _status(String id, String uid) => Status(
  id: id,
  mid: id,
  textHtml: '微博 $id',
  createdAt: '2026-12-15 10:00:00',
  source: 'iPhone',
  user: User(id: uid, name: '博主$uid'),
);

void main() {
  test('博主主页微博流过滤掉其它作者混进来的推荐 / 热门微博', () {
    final own = _status('1', '777');
    final other = _status('2', '999');
    final repost = _status('3', '777');
    final kept = onlyProfileAuthorStatuses([own, other, repost], '777');
    expect(kept.map((s) => s.id).toList(), ['1', '3']);
    expect(onlyProfileAuthorStatuses([other], '777'), isEmpty);
  });

  test('uid 为空或条目没有作者时不做误杀', () {
    final noUser = Status(
      id: '4',
      mid: '4',
      textHtml: '没有作者信息',
      createdAt: '',
      source: '',
      user: null,
    );
    expect(onlyProfileAuthorStatuses([noUser], '777'), hasLength(1));
    expect(onlyProfileAuthorStatuses([_status('2', '999')], ''), hasLength(1));
  });
}
