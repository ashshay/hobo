/// 发布页的可见范围与话题联想模型。
library;

import 'json.dart';

final _topicHashEdge = RegExp(r'^#+|#+$');

enum WeiboVisibility {
  public(0, '公开', '所有人可见'),
  circle(6, '好友圈', '仅互关好友可见'),
  self(1, '私密', '仅自己可见');

  const WeiboVisibility(this.code, this.label, this.summary);

  final int code;
  final String label;
  final String summary;

  static WeiboVisibility fromCode(int code) {
    for (final value in values) {
      if (value.code == code) return value;
    }
    return public;
  }
}

class TopicSuggestion {
  const TopicSuggestion(this.title, {this.desc = '', this.icon = ''});

  final String title;
  final String desc;
  final String icon;
}

List<TopicSuggestion> parseHotspotTopics(Map<String, dynamic>? root) {
  if (root == null || root.intOf('ok') != 1) return const [];
  final arr = root.arr('data');
  if (arr == null) return const [];
  final seen = <String>{};
  final out = <TopicSuggestion>[];
  for (final item in arr) {
    final o = jObj(item);
    if (o == null) continue;
    var title = o.str('title').trim().replaceAll(_topicHashEdge, '');
    if (title.isEmpty) {
      title = o.str('content').trim().replaceAll(_topicHashEdge, '');
    }
    if (title.isEmpty || !seen.add(title)) continue;
    var desc = o.str('description').trim();
    if (desc.isEmpty) desc = o.str('category_name').trim();
    var icon = o.str('image').trim();
    if (icon.isEmpty) icon = o.str('icon').trim();
    out.add(TopicSuggestion(title, desc: desc, icon: icon));
  }
  return out;
}
