/// 微博按时间查找的数据模型、接口参数编码与 `s.weibo.com` 检索页解析。
///
/// 同时服务三条链路：
/// 1. 个人主页 / 搜 TA 的微博：桌面端 `weibo.com/ajax/statuses/searchProfile`
///    （原生支持 `starttime`/`endtime` 秒级时间戳，且允许不输关键词纯按时间查找）；
/// 2. 全站搜索 / 超话内搜索：桌面端 `s.weibo.com/weibo` 的 `timescope` 服务端时间窗检索；
/// 3. 未登录或桌面接口受限时的移动端/时间线扫描兜底与客户端时间过滤。
library;

import 'package:flutter/foundation.dart' show immutable;

import 'models.dart';
import 'repo.dart' show SearchFilter, SearchMediaType, SearchSort, SearchTimeRange, SearchUserScope;

/// 统一的微博时间查找选择结果（供日期选择器与各页面复用）。
@immutable
class WeiboTimeSelection {
  const WeiboTimeSelection({
    this.timeRange = SearchTimeRange.any,
    this.startDate,
    this.endDate,
  });

  static const any = WeiboTimeSelection();

  factory WeiboTimeSelection.fromFilter(SearchFilter filter) =>
      WeiboTimeSelection(
        timeRange: filter.timeRange,
        startDate: filter.startDate,
        endDate: filter.endDate,
      );

  /// 选定单个自然日。
  factory WeiboTimeSelection.day(DateTime day) {
    final normalized = dateOnly(day);
    return WeiboTimeSelection(
      timeRange: SearchTimeRange.custom,
      startDate: normalized,
      endDate: normalized,
    );
  }

  /// 选定整个自然月（如 2025 年 3 月 → 2025-03-01 至 2025-03-31；若为当月则截断至今天）。
  factory WeiboTimeSelection.month(int year, int month, {DateTime? now}) {
    final start = DateTime(year, month, 1);
    final monthEnd = DateTime(year, month + 1, 0);
    final today = dateOnly(now ?? DateTime.now());
    final end = monthEnd.isAfter(today) && !start.isAfter(today)
        ? today
        : monthEnd;
    return WeiboTimeSelection(
      timeRange: SearchTimeRange.custom,
      startDate: start,
      endDate: end,
    );
  }

  /// 选定整个自然年（如 2025 年 → 2025-01-01 至 2025-12-31；若为今年则截断至今天）。
  factory WeiboTimeSelection.year(int year, {DateTime? now}) {
    final start = DateTime(year, 1, 1);
    final yearEnd = DateTime(year, 12, 31);
    final today = dateOnly(now ?? DateTime.now());
    final end = yearEnd.isAfter(today) && !start.isAfter(today)
        ? today
        : yearEnd;
    return WeiboTimeSelection(
      timeRange: SearchTimeRange.custom,
      startDate: start,
      endDate: end,
    );
  }

  /// 选定自定义日期区间（自动纠正起止顺序）。
  factory WeiboTimeSelection.customRange(DateTime start, DateTime end) {
    final a = dateOnly(start);
    final b = dateOnly(end);
    return a.isAfter(b)
        ? WeiboTimeSelection(
            timeRange: SearchTimeRange.custom,
            startDate: b,
            endDate: a,
          )
        : WeiboTimeSelection(
            timeRange: SearchTimeRange.custom,
            startDate: a,
            endDate: b,
          );
  }

  final SearchTimeRange timeRange;
  final DateTime? startDate;
  final DateTime? endDate;

  bool get isActive {
    if (timeRange == SearchTimeRange.any) return false;
    if (timeRange == SearchTimeRange.custom) {
      return startDate != null || endDate != null;
    }
    return true;
  }

  SearchFilter applyTo(SearchFilter base) {
    if (!isActive) {
      return base.copyWith(timeRange: SearchTimeRange.any, clearDates: true);
    }
    return base.copyWith(
      timeRange: timeRange,
      startDate: startDate,
      endDate: endDate,
      clearDates: timeRange != SearchTimeRange.custom,
    );
  }

  /// 胶囊按钮上的紧凑文案：如 `按时间`、`近7天`、`2025年3月`、`2025年`、`12.01-12.31`。
  String shortLabel({DateTime? now, String emptyLabel = '按时间'}) {
    if (!isActive) return emptyLabel;
    final ref = now ?? DateTime.now();
    switch (timeRange) {
      case SearchTimeRange.any:
        return emptyLabel;
      case SearchTimeRange.day:
        return '近24小时';
      case SearchTimeRange.week:
        return '近7天';
      case SearchTimeRange.month:
        return '近30天';
      case SearchTimeRange.custom:
        final s = startDate;
        final e = endDate;
        if (s != null && e != null) {
          if (isWholeYear(s, e, now: ref)) return '${s.year}年';
          if (isWholeMonth(s, e, now: ref)) return '${s.year}年${s.month}月';
          if (isSameDay(s, e)) {
            return s.year == ref.year
                ? '${s.month}月${s.day}日'
                : formatYmd(s);
          }
          if (s.year == e.year) {
            return s.year == ref.year
                ? '${s.month}.${s.day}-${e.month}.${e.day}'
                : '${s.year}.${s.month}.${s.day}-${e.month}.${e.day}';
          }
          return '${s.year}.${s.month}.${s.day}-${e.year}.${e.month}.${e.day}';
        }
        if (s != null) return '${formatYmd(s)} 起';
        if (e != null) return '截至 ${formatYmd(e)}';
        return emptyLabel;
    }
  }

  /// 弹层摘要条上的完整可读描述。
  String detailLabel({DateTime? now}) {
    if (!isActive) return '不限发布时间';
    final ref = now ?? DateTime.now();
    switch (timeRange) {
      case SearchTimeRange.any:
        return '不限发布时间';
      case SearchTimeRange.day:
        return '最近 24 小时';
      case SearchTimeRange.week:
        return '最近 7 天';
      case SearchTimeRange.month:
        return '最近 30 天';
      case SearchTimeRange.custom:
        final s = startDate;
        final e = endDate;
        if (s != null && e != null) {
          if (isSameDay(s, e)) return '${formatYmd(s)}（单日）';
          final days = dateOnly(e).difference(dateOnly(s)).inDays + 1;
          final prefix = isWholeYear(s, e, now: ref)
              ? '${s.year}年 · '
              : (isWholeMonth(s, e, now: ref) ? '${s.year}年${s.month}月 · ' : '');
          return '$prefix${formatYmd(s)} 至 ${formatYmd(e)}（共 $days 天）';
        }
        if (s != null) return '${formatYmd(s)} 起至今';
        if (e != null) return '截至 ${formatYmd(e)}';
        return '不限发布时间';
    }
  }

  @override
  bool operator ==(Object other) =>
      other is WeiboTimeSelection &&
      other.timeRange == timeRange &&
      _sameNullableDay(other.startDate, startDate) &&
      _sameNullableDay(other.endDate, endDate);

  @override
  int get hashCode => Object.hash(
    timeRange,
    startDate == null ? null : dateOnly(startDate!),
    endDate == null ? null : dateOnly(endDate!),
  );
}

DateTime dateOnly(DateTime d) => DateTime(d.year, d.month, d.day);

bool isSameDay(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;

bool _sameNullableDay(DateTime? a, DateTime? b) {
  if (a == null && b == null) return true;
  if (a == null || b == null) return false;
  return isSameDay(a, b);
}

String formatYmd(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

bool isWholeMonth(DateTime start, DateTime end, {DateTime? now}) {
  if (start.year != end.year || start.month != end.month || start.day != 1) {
    return false;
  }
  final monthEnd = DateTime(start.year, start.month + 1, 0);
  if (isSameDay(end, monthEnd)) return true;
  final today = dateOnly(now ?? DateTime.now());
  return start.year == today.year &&
      start.month == today.month &&
      isSameDay(end, today);
}

bool isWholeYear(DateTime start, DateTime end, {DateTime? now}) {
  if (start.year != end.year || start.month != 1 || start.day != 1) {
    return false;
  }
  if (end.month == 12 && end.day == 31) return true;
  final today = dateOnly(now ?? DateTime.now());
  return start.year == today.year && isSameDay(end, today);
}

/// 把 [SearchFilter] 转成桌面端 `weibo.com/ajax/statuses/searchProfile` 的查询参数。
///
/// 对齐官方网页前端 `searchProfile` 规范：
/// - `starttime`：起日 00:00:00 的 Unix 秒级时间戳；
/// - `endtime`：止日次日 00:00:00（左闭右开上界）的 Unix 秒级时间戳；
/// - 当仅按时间筛选且 `mediaType == all` 时附带 6 项全选标志，避免服务端按空类型过滤。
Map<String, String> buildProfileSearchParams(
  String uid, {
  String query = '',
  int page = 1,
  String? sinceId,
  SearchFilter filter = SearchFilter.empty,
  DateTime? now,
}) {
  final ref = now ?? DateTime.now();
  final cleanQuery = query.trim();
  final params = <String, String>{
    'uid': uid.trim(),
    'page': '${page < 1 ? 1 : page}',
    if (sinceId != null && sinceId.trim().isNotEmpty)
      'since_id': sinceId.trim(),
    if (cleanQuery.isNotEmpty) 'q': cleanQuery,
  };

  final (start, end) = filter.effectiveDateBounds(now: ref);
  if (start != null) {
    final startTs = filter.timeRange == SearchTimeRange.custom
        ? dateOnly(start).millisecondsSinceEpoch ~/ 1000
        : start.millisecondsSinceEpoch ~/ 1000;
    params['starttime'] = '$startTs';
  }
  if (end != null) {
    final endTs = filter.timeRange == SearchTimeRange.custom
        ? dateOnly(end).add(const Duration(days: 1)).millisecondsSinceEpoch ~/
              1000
        : end.millisecondsSinceEpoch ~/ 1000;
    params['endtime'] = '$endTs';
  }

  switch (filter.mediaType) {
    case SearchMediaType.all:
      if (start != null || end != null) {
        params['hasori'] = '1';
        params['hasret'] = '1';
        params['hastext'] = '1';
        params['haspic'] = '1';
        params['hasvideo'] = '1';
        params['hasmusic'] = '1';
      }
    case SearchMediaType.original:
      params['hasori'] = '1';
    case SearchMediaType.image:
      params['haspic'] = '1';
    case SearchMediaType.video:
      params['hasvideo'] = '1';
  }
  return params;
}

/// 生成桌面端 `https://s.weibo.com/weibo` 检索页查询参数（真正支持 `timescope` 服务端时间窗）。
Map<String, String> buildSWeiboSearchParams(
  String query, {
  int page = 1,
  SearchSort sort = SearchSort.comprehensive,
  SearchFilter filter = SearchFilter.empty,
  DateTime? now,
}) {
  final ref = now ?? DateTime.now();
  final params = <String, String>{
    'q': query.trim(),
    'Refer': 'g',
    if (page > 1) 'page': '$page',
  };

  switch (sort) {
    case SearchSort.comprehensive:
      break;
    case SearchSort.latest:
      params['xsort'] = 'time';
    case SearchSort.hot:
      params['xsort'] = 'hot';
  }

  final (start, end) = filter.effectiveDateBounds(now: ref);
  if (start != null || end != null) {
    String fmtHour(DateTime d) => '${formatYmd(d)}-${d.hour}';
    final s = start != null ? fmtHour(start) : '';
    final e = end != null ? fmtHour(end) : '';
    params['timescope'] = 'custom:$s:$e';
  }

  switch (filter.mediaType) {
    case SearchMediaType.all:
      params['typeall'] = '1';
      params['suball'] = '1';
    case SearchMediaType.original:
      params['scope'] = 'ori';
      params['suball'] = '1';
    case SearchMediaType.image:
      params['typeall'] = '1';
      params['haspic'] = '1';
    case SearchMediaType.video:
      params['typeall'] = '1';
      params['hasvideo'] = '1';
  }

  switch (filter.userScope) {
    case SearchUserScope.all:
      break;
    case SearchUserScope.verified:
      params['vip'] = '1';
    case SearchUserScope.following:
      params['atten'] = '1';
  }
  return params;
}

/// `s.weibo.com/weibo` HTML 搜索结果解析结果。
class SWeiboSearchResult {
  const SWeiboSearchResult({
    this.mids = const [],
    this.hasMore = false,
    this.requiresLogin = false,
  });

  final List<String> mids;
  final bool hasMore;
  final bool requiresLogin;
}

final _sWeiboCardMidPattern = RegExp(
  r'''action-type=["']feed_list_item["'][^>]*?\bmid=["'](\d+)["']|\bmid=["'](\d+)["'][^>]*?action-type=["']feed_list_item["']''',
  caseSensitive: false,
);
final _sWeiboNextPagePattern = RegExp(
  r'''class=["'][^"']*\bnext\b[^"']*["'][^>]*href=|>\s*下一页\s*<''',
  caseSensitive: false,
);

/// 从 `https://s.weibo.com/weibo?...` HTML 中提取有序 `mid` 列表与分页标记。
SWeiboSearchResult parseSWeiboSearchHtml(String html) {
  if (html.trim().isEmpty) return const SWeiboSearchResult();
  final lower = html.toLowerCase();
  if (lower.contains('<title>登录') ||
      lower.contains('sina visitor system') ||
      lower.contains('passport.weibo.com/sso/signin')) {
    return const SWeiboSearchResult(requiresLogin: true);
  }
  final mids = <String>[];
  final seen = <String>{};
  for (final match in _sWeiboCardMidPattern.allMatches(html)) {
    final mid = (match.group(1) ?? match.group(2) ?? '').trim();
    if (mid.isNotEmpty && seen.add(mid)) {
      mids.add(mid);
    }
  }
  final hasMore = mids.isNotEmpty && _sWeiboNextPagePattern.hasMatch(html);
  return SWeiboSearchResult(mids: mids, hasMore: hasMore);
}

/// 判断一条微博是否已经早于时间筛选下界（用于逆序时间线扫描的提前截断）。
bool isStatusBeforeTimeStart(
  Status status,
  SearchFilter filter, {
  DateTime? now,
}) {
  if (filter.timeRange == SearchTimeRange.any) return false;
  final (start, _) = filter.effectiveDateBounds(now: now);
  if (start == null) return false;
  final millis = int.tryParse(status.createdAt);
  if (millis == null || millis <= 0) return false;
  return DateTime.fromMillisecondsSinceEpoch(millis).isBefore(start);
}

/// 博主按时间/条件检索的分页游标：兼容桌面端 `searchProfile` 与移动端/时间线扫描两路。
class ProfileSearchCursor {
  const ProfileSearchCursor({
    required this.mode,
    this.page = 1,
    this.sinceId = '',
  });

  /// `desktop` | `mobile` | `scan`
  final String mode;
  final int page;
  final String sinceId;

  String encode() => '$mode:$page:$sinceId';

  static ProfileSearchCursor? parse(String? raw) {
    final trimmed = (raw ?? '').trim();
    if (trimmed.isEmpty) return null;
    final first = trimmed.indexOf(':');
    if (first <= 0) return null;
    final second = trimmed.indexOf(':', first + 1);
    if (second <= first) return null;
    final mode = trimmed.substring(0, first);
    final page = int.tryParse(trimmed.substring(first + 1, second));
    if (page == null) return null;
    final sinceId = trimmed.substring(second + 1);
    return ProfileSearchCursor(mode: mode, page: page, sinceId: sinceId);
  }
}
