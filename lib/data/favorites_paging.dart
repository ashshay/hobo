/// 微博收藏夹（`weibo.com/ajax/favorites/all_fav`）一页的解析，以及「还有没有下一页」
/// 的判断。
///
/// 单独拎出来是因为这里出过一次「拉不到更旧收藏」的事故：早先判断下一页用的是
/// **解析成功**的条数（`items.length >= 20`），服务端一页里只要出现一条解析不了的
/// 条目——原微博被删、被设成半年/仅粉丝可见、或者换了包装结构——这一页就只剩 19 条，
/// 游标被判成 `null`，比它更旧的收藏再也拉不到。用户看到的现象就是「从某一天之后
/// 就没有了」，日期正好落在某一页的边界上。
///
/// 现在只看**服务端原始条目数**：一页原样给满就继续翻，解析失败只丢那一条；再用
/// [FavoritePage.repeated] 把「服务端把同一页又回了一遍」和「真的到底」区分开，
/// 界面才说得清是微博那边不给，还是本机没拉。
library;

import 'json.dart';
import 'models.dart';

/// 收藏夹一页的解析结果。
class FavoritePage {
  const FavoritePage({
    required this.items,
    required this.rawCount,
    required this.skipped,
    required this.nextCursor,
    required this.reachedEnd,
    required this.repeated,
  });

  /// 解析成功、可以上屏的条目。
  final List<Status> items;

  /// 服务端这一页实际给了几条原始条目（含解析失败被跳过的）。
  final int rawCount;

  /// 这一页里解析不出来被跳过的条目数。
  final int skipped;

  /// 下一页的游标（页码字符串）；null 表示别再翻了。
  final String? nextCursor;

  /// 服务端这一页是空的：真的没有更旧的收藏了。
  final bool reachedEnd;

  /// 服务端把已经拉过的条目又回了一遍：深页被截断，不是真的到底。
  final bool repeated;

  bool get hasMore => nextCursor != null;
}

/// 解析一页收藏。
///
/// [page] 是刚请求的页码（从 1 开始）；[known] 是前面几页已经拿到过的 id，用来
/// 识别「服务端重复回同一页」——收藏夹按收藏时间倒序，一整页都见过就说明深页
/// 翻不动了，继续翻只会一直拿到同一批。
FavoritePage parseFavoritePage(
  Map<String, dynamic>? root, {
  required int page,
  Set<String> known = const {},
}) {
  final entries = _entriesOf(root);
  final items = <Status>[];
  final seen = <String>{};
  var skipped = 0;
  for (final entry in entries) {
    final o = jObj(entry);
    if (o == null) {
      skipped++;
      continue;
    }
    // 收藏条目有两种形态：直接就是一条微博，或者 `{mblog: 微博}` / `{status: 微博}`
    // 包一层。包一层时**不能**拿外层的 id 当微博 id——写收藏要用的是内层 status id。
    final wrapped = o.obj('mblog') ?? o.obj('status');
    final status = wrapped != null ? Status.from(wrapped) : Status.from(o);
    if (status == null) {
      skipped++;
      continue;
    }
    if (!seen.add(status.id)) continue;
    items.add(status.favorited ? status : status.copyWith(favorited: true));
  }
  final repeated =
      entries.isNotEmpty &&
      items.isNotEmpty &&
      !items.any((status) => !known.contains(status.id));
  final reachedEnd = entries.isEmpty;
  return FavoritePage(
    items: items,
    rawCount: entries.length,
    skipped: skipped,
    nextCursor: reachedEnd || repeated ? null : '${page + 1}',
    reachedEnd: reachedEnd,
    repeated: repeated,
  );
}

/// 收藏接口把条目挂在哪个键上并不稳定：`data` 直接是数组最常见，也见过
/// `data.statuses` / `data.list` / `data.favorites`，以及根上的 `statuses`。
List<dynamic> _entriesOf(Map<String, dynamic>? root) {
  if (root == null) return const [];
  final data = root.obj('data');
  return root.arr('data') ??
      data?.arr('statuses') ??
      data?.arr('list') ??
      data?.arr('favorites') ??
      data?.arr('data') ??
      root.arr('statuses') ??
      const [];
}
