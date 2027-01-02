/// 业务数据层：时间线、详情、评论、互动、发布、私信、用户、搜索、超话、投票。
///
/// 一对一翻译自 Kotlin 版 `data/Repo.kt`。接口地址、参数、分页游标、容错规则都保持一致；
/// 唯一的原则性差异是这里的「登录态续命」靠响应里的 `Set-Cookie`，不再有客户端容器登录。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import 'api.dart';
import 'composer_models.dart';
import 'cookie_vault.dart';
import 'emotions.dart';
import 'favorites_paging.dart';
import 'follow_tags.dart';
import 'followed_search.dart';
import 'json.dart';
import 'like_gate.dart';
import 'links.dart';
import 'models.dart';
import 'session_renewal.dart';
import 'settings.dart';
import 'store.dart';
import 'super_topic.dart';
import 'super_topic_id.dart';
import 'time_search.dart';

export 'time_search.dart';

const _stTtlMs = 10 * 60 * 1000;

/// `m.weibo.cn/api/config` 下发的 `mweibo_short_token` 有效期仅 15 秒；
/// 关注等高敏感写操作前若距上次拉 config 超过 10 秒，先主动刷新一次，
/// 确保 `XSRF-TOKEN` 与 `mweibo_short_token` 均在有效窗内。
const _shortTokenTtlMs = 10 * 1000;
const _defaultSpr = 'screen:390x844';
const _desktopFollowCreateUrl = 'https://weibo.com/ajax/friendships/create';
const _desktopFollowDestroyUrl = 'https://weibo.com/ajax/friendships/destory';
const _webHeartbeatMs = 6 * 60 * 60 * 1000;
const _heartbeatRetryMs = 5 * 60 * 1000;
const _sessionRenewIntervalMs = 24 * 60 * 60 * 1000;
const _sessionRenewRetryMs = 6 * 60 * 60 * 1000;
const _likeCooldownMs = 1500;
const _specialUidsTtlMs = 5 * 60 * 1000;
const _followGroupsTtlMs = 10 * 60 * 1000;
const _followedUsersTtlMs = 15 * 60 * 1000;
const _followedSyncMaxPages = 10;
const _groupFeedPageSize = 25;
const _relationPageSize = 20;
const _specialScanPages = 4;
const _specialPageSize = 12;
const _specialDirectMaxUsers = 15;
const _specialMembersMaxPages = 10;
const _specialRefreshBudgetMs = 15000;
const _visitorRetryMs = 60000;
const _tagFeedConcurrency = 4;
const _tagFeedPageSize = 20;
const _tagFeedCatchupRounds = 3;
const _tagCursorEnd = '';

const _guestBlocked = '纯本地模式看不了这里，登录后可用';
const _loginRequired = '纯本地模式不能这样操作，登录后可用';

/// 收藏的写接口在 weibo.com 的 ajax 上，不在 m.weibo.cn：
/// `m.weibo.cn/api/favorites/create|destroy` 一律 404（Cobo 1.1.19 当年撞的就是这堵墙）。
/// `destoryFavorites` 的拼写是微博自己写错的，改成「正确」的反而 404。
const _favoriteCreateUrl = 'https://weibo.com/ajax/statuses/createFavorites';
const _favoriteDestroyUrl = 'https://weibo.com/ajax/statuses/destoryFavorites';

/// 这两个接口按来源页校验，`weibo.com/` 不够，必须是收藏页。
const _favoriteReferer = 'https://weibo.com/fav';

/// 触发人机验证的接口渠道：决定验证完成后重发回移动端还是桌面端接口。
enum VerificationChannel { mobile, desktop }

/// 写操作被微博风控拦下、要求先过人机验证（`ok:0` + `error_type:captcha`，
/// 或消息里明确要求验证）。现代 m.weibo.cn 通过 `extra` 下发网易易盾 / 极验的
/// `captcha_id`，验证通过后把返回的 `validate` / `captcha_id` / `validate_type`
/// 随原请求重发；桌面端 weibo.com 也会通过 `error_code: 20062 / 20067` 下发验证；
/// 老形态仍兼容 `_code`。
class VerificationRequired extends ApiException {
  VerificationRequired(
    super.message, [
    super.errno,
    this.captchaId = '',
    this.validateType = '',
    this.verifyUrl = '',
    this.channel = VerificationChannel.mobile,
    this.extraFields = const {},
  ]);

  /// 网易易盾 / 极验验证码 id（响应中的 `extra` 或 `captcha_id` 字段）。
  final String captchaId;

  /// 验证渠道：`yidun` 或 `geetest`；有 `captchaId` 时默认 `yidun`。
  final String validateType;

  /// 服务端附带的网页验证跳转地址（如 `btn.url` / `url`），供网页兜底使用。
  final String verifyUrl;

  /// 触发本次验证的写接口渠道（移动端 `m.weibo.cn` 或桌面端 `weibo.com`）。
  final VerificationChannel channel;

  /// 服务端要求在重放请求时一并回传的附加字段（如桌面端 `20067` 的 `exception_key`）。
  final Map<String, String> extraFields;

  bool get hasCaptchaId => captchaId.trim().isNotEmpty;
}

/// 关注/取关在移动端与桌面端直连 API 均被微博以「账号使用环境异常」等风控拒绝：
/// 属于 [ApiException] 子类，供界面提供一键进入内置微博网页完成操作并自动回源同步状态。
class FollowEnvironmentException extends ApiException {
  FollowEnvironmentException(super.message, [super.errno]);
}

/// 识别「账号使用环境异常，关注失败」这类环境风控报错（含常见 errno `20567`/`20573`/`20521`/`432`）。
bool isFollowEnvironmentError(String message, [String? errno]) {
  final code = (errno ?? '').trim();
  if (code == '20567' ||
      code == '20573' ||
      code == '20521' ||
      code == '432') {
    return true;
  }
  final text = message.trim();
  if (text.isEmpty) return false;
  return text.contains('环境异常') ||
      text.contains('使用环境') ||
      text.contains('账号异常') ||
      text.contains('帐号异常') ||
      text.contains('操作异常') ||
      text.contains('行为异常') ||
      text.contains('安全限制') ||
      text.contains('风控');
}

/// 从 `m.weibo.cn/api/container/getIndex` 返回的 `userInfo.toolbar_menus` 中提取
/// 官方关注按钮携带的 `followcardid`，供关注请求原样附带。
String extractFollowCardId(Map<String, dynamic> root) {
  final menus = root.obj('data')?.obj('userInfo')?.arr('toolbar_menus');
  if (menus == null) return '';
  for (final item in menus) {
    final menu = jObj(item);
    if (menu == null) continue;
    final params = menu.obj('params');
    final ext = params?.obj('extparams');
    final cardId = firstNonEmpty([
      ext?.str('followcardid').trim() ?? '',
      params?.str('followcardid').trim() ?? '',
    ]);
    if (cardId.isNotEmpty) return cardId;
  }
  return '';
}

/// 解析桌面端 `weibo.com/ajax/*` 写接口返回体的人机验证要求（对应官方前端
/// `error_code === 20062` 易盾 / `error_code === 20067` 阿里验证，及通用 `captcha`）。
VerificationRequired? parseDesktopVerificationRequired(
  Map<String, dynamic> root,
) {
  if (root.intOf('ok', 0) > 0) return null;
  final errorCode = root.intOf('error_code', 0);
  final dataObj = root.obj('data');
  final validateObj = root.obj('validate') ?? dataObj?.obj('validate');
  final message = firstNonEmpty([
    root.str('msg'),
    root.str('message'),
    root.str('title'),
  ]);
  final verifyUrl = firstNonEmpty([
    root.obj('btn')?.str('url').trim() ?? '',
    root.str('url').trim(),
    dataObj?.str('url').trim() ?? '',
  ]);
  if (errorCode == 20062) {
    final captchaId = firstNonEmpty([
      root.str('captcha_id').trim(),
      dataObj?.str('captcha_id').trim() ?? '',
      root.str('extra').trim(),
    ]);
    return VerificationRequired(
      message.isEmpty ? '请完成安全验证' : message,
      '20062',
      captchaId,
      captchaId.isNotEmpty ? 'yidun' : '',
      verifyUrl,
      VerificationChannel.desktop,
    );
  }
  if (errorCode == 20067) {
    final challenge = firstNonEmpty([
      validateObj?.str('challenge').trim() ?? '',
      root.str('captcha_id').trim(),
    ]);
    final exceptionKey = validateObj?.str('exception_key').trim() ?? '';
    return VerificationRequired(
      message.isEmpty ? '请完成安全验证' : message,
      '20067',
      challenge,
      challenge.isNotEmpty ? 'yidun' : '',
      verifyUrl,
      VerificationChannel.desktop,
      exceptionKey.isNotEmpty ? {'exception_key': exceptionKey} : const {},
    );
  }
  final common = parseVerificationRequired(root);
  if (common == null) return null;
  return VerificationRequired(
    common.message,
    common.errno,
    common.captchaId,
    common.validateType,
    common.verifyUrl,
    VerificationChannel.desktop,
  );
}

/// 解析一次写接口返回体：要求人机验证时返回异常对象，否则返回 null。
///
/// m.weibo.cn 的通用拦截器认的是 `error_type === 'captcha'`（`msg` 是提示文案，
/// `extra` 是易盾 `captcha_id`），老接口则直接回「请完成验证」这类 `msg`，两种都收进来。
VerificationRequired? parseVerificationRequired(Map<String, dynamic> root) {
  if (root.intOf('ok', 0) == 1) return null;
  final message = firstNonEmpty([root.str('msg'), root.str('title')]);
  final type = root.str('error_type').trim().toLowerCase();
  if (type != 'captcha') {
    // 有些成功响应只回 `data` 不写 `ok`；只有明确要求验证的文案才算。
    if (root.has('data') || !message.contains('验证')) return null;
  }
  final dataObj = root.obj('data');
  final captchaId = firstNonEmpty([
    root.str('extra').trim(),
    dataObj?.str('extra').trim() ?? '',
    root.str('captcha_id').trim(),
    dataObj?.str('captcha_id').trim() ?? '',
  ]);
  final rawValidateType = firstNonEmpty([
    root.str('validate_type').trim(),
    dataObj?.str('validate_type').trim() ?? '',
  ]).toLowerCase();
  final validateType = rawValidateType.isNotEmpty
      ? rawValidateType
      : (captchaId.isNotEmpty ? 'yidun' : '');
  final verifyUrl = firstNonEmpty([
    root.obj('btn')?.str('url').trim() ?? '',
    root.str('url').trim(),
    dataObj?.str('url').trim() ?? '',
  ]);
  return VerificationRequired(
    message.isEmpty ? '请完成验证' : message,
    root.str('errno'),
    captchaId,
    validateType,
    verifyUrl,
  );
}

/// m.weibo.cn「我的收藏」容器：网页版 / 官方客户端里真正收藏过的微博。
/// 收藏列表：`containerid=230267` 实测只回「这里还没有内容」，现在走 weibo.com 的 ajax。
const _favoriteListUrl = 'https://weibo.com/ajax/favorites/all_fav';

/// 超话签到接口：实测在网页登录态（无需 gsid）下可稳定完成签到并实时更新服务端状态。
const _superTopicCheckInUrl = 'https://weibo.com/p/aj/general/button';
const _superTopicCheckInApi = 'http://i.huati.weibo.com/aj/super/checkin';

/// 「收藏」按钮的结果：[favorited] 是本地状态，[syncError] 非空说明微博收藏夹那次没写成功。
class FavoriteToggle {
  const FavoriteToggle(this.favorited, [this.syncError]);

  final bool favorited;
  final String? syncError;
}

/// 微博搜索结果的排序：综合 `type=1`、实时 `type=61`、热门 `type=60`。
enum SearchSort {
  comprehensive('综合', 1),
  latest('最新', 61),
  hot('最热', 60);

  const SearchSort(this.label, this.type);

  final String label;
  final int type;
}

/// 发现页推荐博文频道（对应 `m.weibo.cn` `102803` 热门容器分类）。
enum DiscoverChannel {
  hot('热门', '102803'),
  entertainment('文娱', '102803_ctg1_4388_-_ctg1_4388'),
  society('社会', '102803_ctg1_4188_-_ctg1_4188'),
  tech('科技', '102803_ctg1_2088_-_ctg1_2088'),
  sports('体育', '102803_ctg1_1388_-_ctg1_1388'),
  gaming('游戏', '102803_ctg1_4888_-_ctg1_4888'),
  lifestyle('生活', '102803_ctg1_3188_-_ctg1_3188');

  const DiscoverChannel(this.label, this.containerId);

  final String label;
  final String containerId;
}

enum SearchTimeRange {
  any('不限'),
  day('24 小时'),
  week('7 天'),
  month('30 天'),
  custom('自定义');

  const SearchTimeRange(this.label);

  final String label;
}

enum SearchMediaType {
  all('全部'),
  original('仅原创'),
  image('含图片'),
  video('含视频');

  const SearchMediaType(this.label);

  final String label;
}

enum SearchUserScope {
  all('全部用户'),
  verified('认证用户'),
  following('我关注的');

  const SearchUserScope(this.label);

  final String label;
}

/// 高级搜索筛选条件（时间区间 + 内容类型 + 用户范围）。
@immutable
class SearchFilter {
  const SearchFilter({
    this.timeRange = SearchTimeRange.any,
    this.startDate,
    this.endDate,
    this.mediaType = SearchMediaType.all,
    this.userScope = SearchUserScope.all,
  });

  static const empty = SearchFilter();

  final SearchTimeRange timeRange;
  final DateTime? startDate;
  final DateTime? endDate;
  final SearchMediaType mediaType;
  final SearchUserScope userScope;

  int get activeCount =>
      (timeRange != SearchTimeRange.any ? 1 : 0) +
      (mediaType != SearchMediaType.all ? 1 : 0) +
      (userScope != SearchUserScope.all ? 1 : 0);

  bool get isEmpty => activeCount == 0;

  bool get hasTimeFilter => WeiboTimeSelection.fromFilter(this).isActive;

  String timeLabel({DateTime? now, String emptyLabel = '按时间'}) =>
      WeiboTimeSelection.fromFilter(this).shortLabel(
        now: now,
        emptyLabel: emptyLabel,
      );

  SearchFilter withTimeSelection(WeiboTimeSelection selection) =>
      selection.applyTo(this);

  SearchFilter copyWith({
    SearchTimeRange? timeRange,
    DateTime? startDate,
    DateTime? endDate,
    bool clearDates = false,
    SearchMediaType? mediaType,
    SearchUserScope? userScope,
  }) => SearchFilter(
    timeRange: timeRange ?? this.timeRange,
    startDate: clearDates ? null : (startDate ?? this.startDate),
    endDate: clearDates ? null : (endDate ?? this.endDate),
    mediaType: mediaType ?? this.mediaType,
    userScope: userScope ?? this.userScope,
  );

  /// 转为微博搜索接口参数（`timescope` / `hasori` / `haspic` / `hasvideo` / `vip` / `scope`）。
  Map<String, String> toQueryParams({DateTime? now}) {
    final ref = now ?? DateTime.now();
    final out = <String, String>{};
    String fmt(DateTime d) =>
        '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}-${d.hour.toString().padLeft(2, '0')}';

    final range = effectiveDateBounds(now: ref);
    if (range.$1 != null || range.$2 != null) {
      final start = range.$1 != null ? fmt(range.$1!) : '';
      final end = range.$2 != null ? fmt(range.$2!) : '';
      out['timescope'] = 'custom:$start:$end';
    }
    switch (mediaType) {
      case SearchMediaType.all:
        break;
      case SearchMediaType.original:
        out['hasori'] = '1';
      case SearchMediaType.image:
        out['haspic'] = '1';
      case SearchMediaType.video:
        out['hasvideo'] = '1';
    }
    switch (userScope) {
      case SearchUserScope.all:
        break;
      case SearchUserScope.verified:
        out['vip'] = '1';
      case SearchUserScope.following:
        out['scope'] = 'ori';
        out['atten'] = '1';
    }
    return out;
  }

  (DateTime?, DateTime?) effectiveDateBounds({DateTime? now}) {
    final ref = now ?? DateTime.now();
    return switch (timeRange) {
      SearchTimeRange.any => (null, null),
      SearchTimeRange.day => (ref.subtract(const Duration(hours: 24)), ref),
      SearchTimeRange.week => (ref.subtract(const Duration(days: 7)), ref),
      SearchTimeRange.month => (ref.subtract(const Duration(days: 30)), ref),
      SearchTimeRange.custom => (
        startDate,
        endDate == null
            ? null
            : DateTime(endDate!.year, endDate!.month, endDate!.day, 23, 59, 59),
      ),
    };
  }

  /// 客户端兜底匹配：部分 `m.weibo.cn` 搜索页对部分筛选项不严格生效时保持语义一致。
  bool matches(Status status, {DateTime? now}) {
    if (isEmpty) return true;
    switch (mediaType) {
      case SearchMediaType.all:
        break;
      case SearchMediaType.original:
        if (status.retweeted != null) return false;
      case SearchMediaType.image:
        if (status.pics.isEmpty && (status.retweeted?.pics.isEmpty ?? true)) {
          return false;
        }
      case SearchMediaType.video:
        if (status.videos.isEmpty &&
            (status.retweeted?.videos.isEmpty ?? true)) {
          return false;
        }
    }
    switch (userScope) {
      case SearchUserScope.all:
        break;
      case SearchUserScope.verified:
        if (status.user?.verified != true) return false;
      case SearchUserScope.following:
        if (status.user?.following != true) return false;
    }
    if (timeRange != SearchTimeRange.any) {
      final millis = int.tryParse(status.createdAt);
      if (millis != null && millis > 0) {
        final created = DateTime.fromMillisecondsSinceEpoch(millis);
        final (start, end) = effectiveDateBounds(now: now);
        if (start != null && created.isBefore(start)) return false;
        if (end != null && created.isAfter(end)) return false;
      }
    }
    return true;
  }
}

/// 话题详情页顶部分类标签，对应搜索频道 `100103type=X`。
enum TopicChannel {
  comprehensive('综合', 1),
  latest('实时', 61),
  pictures('图片', 63),
  videos('视频', 64),
  following('关注', 62),
  hot('热门', 60);

  const TopicChannel(this.label, this.type);

  final String label;
  final int type;
}

/// 「特别关注」组合翻页游标：远端特别关注分组（`groupstimeline`）与本机额外标记用户的
/// 游标一起编码，保证两路都能持续往下翻且不会丢失截断点之后的内容。
class SpecialFeedCursor {
  const SpecialFeedCursor({
    required this.mode,
    this.gid = '',
    this.remote,
    this.local = const {},
    this.friends,
  });

  final String mode; // 'group' | 'users' | 'friends'
  final String gid;
  final String? remote;
  final Map<String, String> local;
  final String? friends;

  String encode() => jsonEncode({
    'm': mode,
    if (gid.isNotEmpty) 'gid': gid,
    if (remote != null && remote!.isNotEmpty) 'r': remote,
    if (local.isNotEmpty) 'l': local,
    if (friends != null && friends!.isNotEmpty) 'f': friends,
  });

  static SpecialFeedCursor? parse(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final mode = decoded['m']?.toString() ?? '';
      if (mode.isEmpty) return null;
      final localRaw = decoded['l'];
      final local = <String, String>{};
      if (localRaw is Map) {
        for (final entry in localRaw.entries) {
          local[entry.key.toString()] = entry.value?.toString() ?? '';
        }
      }
      final remoteStr = decoded['r']?.toString() ?? '';
      final friendsStr = decoded['f']?.toString() ?? '';
      return SpecialFeedCursor(
        mode: mode,
        gid: decoded['gid']?.toString() ?? '',
        remote: remoteStr.isEmpty ? null : remoteStr,
        local: local,
        friends: friendsStr.isEmpty ? null : friendsStr,
      );
    } on Object {
      return null;
    }
  }
}

/// 合并远端特别关注分组页与本机标记用户的微博，并按时间切点推进本机用户游标：
/// - 远端分组还有下一页时，以远端本页最旧一条的 id 为切点，保留所有 `id >= cut` 的条目，
///   避免本机用户更早的微博提前抢排在远端下一页之前；
/// - 远端已经到底时，按页大小继续输出本机剩余条目，直到两边全部到底才返回 null 游标。
FeedPage mergeSpecialGroupAndLocal({
  required String gid,
  required List<Status> remoteItems,
  required String? remoteNext,
  required List<String> localUids,
  required Map<String, List<Status>> localFetched,
  required Map<String, String> prevLocalCursor,
  required Set<String> localDone,
  int pageSize = _tagFeedPageSize,
}) {
  final merged = <String, (Status, String?)>{};
  for (final status in remoteItems) {
    merged.putIfAbsent(status.id, () => (status, null));
  }
  for (final entry in localFetched.entries) {
    for (final status in entry.value) {
      merged.putIfAbsent(status.id, () => (status, entry.key));
    }
  }
  final ordered = merged.values.toList()
    ..sort(
      (a, b) =>
          (int.tryParse(b.$1.id) ?? 0).compareTo(int.tryParse(a.$1.id) ?? 0),
    );

  final List<(Status, String?)> page;
  if (remoteNext != null && remoteNext.isNotEmpty && remoteItems.isNotEmpty) {
    final cut = _oldestStatusId(remoteItems);
    page = cut == null
        ? ordered
        : [
            for (final entry in ordered)
              if ((int.tryParse(entry.$1.id) ?? 0) >= cut) entry,
          ];
  } else if (remoteNext != null && remoteNext.isNotEmpty) {
    page = ordered.take(pageSize).toList();
  } else {
    page = ordered.take(pageSize).toList();
  }

  final emittedOldest = <String, String>{};
  final emittedCount = <String, int>{};
  for (final (status, uid) in page) {
    if (uid == null) continue;
    emittedOldest[uid] = status.id;
    emittedCount[uid] = (emittedCount[uid] ?? 0) + 1;
  }

  final nextLocal = <String, String>{};
  var hasMoreLocal = false;
  for (final uid in localUids) {
    final total = localFetched[uid]?.length ?? 0;
    final sent = emittedCount[uid] ?? 0;
    final oldest = emittedOldest[uid];
    final old = prevLocalCursor[uid];
    if (localDone.contains(uid) && sent >= total) {
      nextLocal[uid] = _tagCursorEnd;
    } else if (oldest != null) {
      nextLocal[uid] = oldest;
      hasMoreLocal = true;
    } else if (old != null) {
      nextLocal[uid] = old;
      if (old != _tagCursorEnd) hasMoreLocal = true;
    } else if (total > 0 || !localDone.contains(uid)) {
      hasMoreLocal = true;
    }
  }

  final hasMoreRemote = remoteNext != null && remoteNext.isNotEmpty;
  final nextCursor = (hasMoreRemote || hasMoreLocal)
      ? SpecialFeedCursor(
          mode: 'group',
          gid: gid,
          remote: hasMoreRemote ? remoteNext : null,
          local: nextLocal,
        ).encode()
      : null;

  return FeedPage(
    [for (final (status, _) in page) status],
    nextCursor,
    hasMore: nextCursor != null,
  );
}

/// 解析 `desktop:<page>:<sinceId>` 游标；非桌面游标返回 null。
({int page, String sinceId})? parseDesktopUserCursor(String? cursor) {
  final trimmed = (cursor ?? '').trim();
  if (!trimmed.startsWith('desktop:')) return null;
  final rest = trimmed.substring('desktop:'.length);
  final colon = rest.indexOf(':');
  if (colon <= 0) return null;
  final page = int.tryParse(rest.substring(0, colon));
  final sinceId = rest.substring(colon + 1);
  if (page == null || page < 2 || sinceId.isEmpty) return null;
  return (page: page, sinceId: sinceId);
}

/// 「本地关注」的翻页游标：uid → 这个人翻到的 since_id，空串表示没有更早的微博了。
String encodeTagCursor(Map<String, String> next) => jsonEncode(next);

Map<String, String> parseTagCursor(String? cursor) {
  if (cursor == null || cursor.isEmpty) return const {};
  try {
    final decoded = jsonDecode(cursor);
    if (decoded is! Map) return const {};
    return {
      for (final entry in decoded.entries)
        entry.key.toString(): entry.value?.toString() ?? '',
    };
  } on Object {
    return const {};
  }
}

/// 分组时间线游标：网页端真实游标在根级 `max_id`，部分响应放在 `data.since_id`。
/// `max_id_str` / `data.max_id` 可能只是页码或展示字段，不能优先拿来翻页，否则会
/// 跳页造成分组漏博文、并把更早的旧微博接到当前页后面。
String? desktopTimelineCursor(Map<String, dynamic> root) {
  final data = jObj(root['data']);
  for (final raw in <Object?>[root['max_id'], data?['since_id'], root['since_id']]) {
    final text = raw?.toString().trim() ?? '';
    if (text.isNotEmpty &&
        text != '0' &&
        text.toLowerCase() != 'null') {
      return text;
    }
  }
  return null;
}

/// 整理分组时间线：丢掉逆序插队到新微博前面的旧置顶 / 热推，再按发布时间倒序。
/// 置顶本身不是问题；问题是服务端把旧置顶塞进新内容中间，导致分组时间线混乱。
List<Status> orderGroupTimelineItems(List<Status> items) {
  if (items.length < 2) return items;
  const toleranceMs = 5 * 60 * 1000;
  final keep = List<bool>.filled(items.length, true);
  var maxLaterOrganicMs = 0;
  for (var i = items.length - 1; i >= 0; i--) {
    final status = items[i];
    final time = int.tryParse(status.createdAt) ?? 0;
    if (!status.isTop) {
      if (time > maxLaterOrganicMs) maxLaterOrganicMs = time;
      continue;
    }
    if (time > 0 &&
        maxLaterOrganicMs > 0 &&
        maxLaterOrganicMs - time > toleranceMs) {
      keep[i] = false;
    }
  }
  final kept = <(int, Status)>[
    for (var i = 0; i < items.length; i++)
      if (keep[i]) (i, items[i]),
  ];
  kept.sort((a, b) {
    final ta = int.tryParse(a.$2.createdAt) ?? 0;
    final tb = int.tryParse(b.$2.createdAt) ?? 0;
    if (ta != tb) return tb.compareTo(ta);
    return a.$1.compareTo(b.$1);
  });
  return [for (final entry in kept) entry.$2];
}

typedef MobileFollowPoster =
    Future<Map<String, dynamic>> Function(
      String url,
      Map<String, String> form, {
      String? cookie,
      String? st,
      String? referer,
    });

typedef DesktopFollowPoster =
    Future<Map<String, dynamic>> Function(
      String url,
      Map<String, String> form, {
      String? cookie,
      String? xsrfToken,
      required String referer,
    });

typedef DesktopSearchFetcher =
    Future<Map<String, dynamic>> Function(
      String url,
      String? cookie, {
      String? xsrfToken,
      required String referer,
    });

class Repo extends ChangeNotifier {
  Repo({
    required this.store,
    required this.settings,
    required this.followTags,
    Future<String> Function(String url, String? cookie)? webHeartbeatFetcher,
    Future<Map<String, dynamic>> Function(String url, String? cookie)?
    followGroupsFetcher,
    Future<Map<String, dynamic>> Function(String url, String? cookie)?
    configFetcher,
    Future<String> Function(String url, String? cookie)? desktopWarmFetcher,
    MobileFollowPoster? mobileFollowPoster,
    DesktopFollowPoster? desktopFollowPoster,
    DesktopSearchFetcher? desktopSearchFetcher,
    Future<String> Function(String url, String? cookie)? sWeiboHtmlFetcher,
    Future<Status?> Function(String id)? statusDetailFetcher,
    Future<Map<String, String>> Function()? webViewCookieReader,
  }) : _webHeartbeatFetcher = webHeartbeatFetcher ?? Api.getHtml,
       _followGroupsFetcher = followGroupsFetcher,
       _configFetcher = configFetcher ?? _defaultConfigFetcher,
       _desktopWarmFetcher = desktopWarmFetcher ?? Api.getDesktopHtml,
       _mobileFollowPoster = mobileFollowPoster ?? _defaultMobileFollowPoster,
       _desktopFollowPoster =
           desktopFollowPoster ?? _defaultDesktopFollowPoster,
       _desktopSearchFetcher =
           desktopSearchFetcher ?? _defaultDesktopSearchFetcher,
       _sWeiboHtmlFetcher = sWeiboHtmlFetcher ?? _defaultSWeiboHtmlFetcher,
       _customDetailFetcher = statusDetailFetcher,
       _webViewCookieReader = webViewCookieReader ?? CookieVault.readDomains {
    session = store.session();
    visitorCookie = store.visitorCookie();
    for (final status in store.favorites()) {
      localFavoriteIds[status.id] = true;
    }
    Api.cookieSink = _absorbCookies;
  }

  static Future<Map<String, dynamic>> _defaultConfigFetcher(
    String url,
    String? cookie,
  ) => Api.get(url, cookie, force: true);

  static Future<Map<String, dynamic>> _defaultMobileFollowPoster(
    String url,
    Map<String, String> form, {
    String? cookie,
    String? st,
    String? referer,
  }) => Api.post(url, form, cookie: cookie, st: st, referer: referer);

  static Future<Map<String, dynamic>> _defaultDesktopFollowPoster(
    String url,
    Map<String, String> form, {
    String? cookie,
    String? xsrfToken,
    required String referer,
  }) => Api.postDesktopForm(
    url,
    form,
    cookie: cookie,
    xsrfToken: xsrfToken,
    referer: referer,
  );

  static Future<Map<String, dynamic>> _defaultDesktopSearchFetcher(
    String url,
    String? cookie, {
    String? xsrfToken,
    required String referer,
  }) => Api.getDesktop(
    url,
    cookie,
    referer: referer,
    xsrfToken: xsrfToken,
  );

  static Future<String> _defaultSWeiboHtmlFetcher(
    String url,
    String? cookie,
  ) => Api.getDesktopHtml(url, cookie, referer: 'https://s.weibo.com/');

  final Store store;
  final Settings settings;
  final FollowTags followTags;
  final Future<String> Function(String url, String? cookie)
  _webHeartbeatFetcher;
  final Future<Map<String, dynamic>> Function(String url, String? cookie)?
  _followGroupsFetcher;
  final Future<Map<String, dynamic>> Function(String url, String? cookie)
  _configFetcher;
  final Future<String> Function(String url, String? cookie) _desktopWarmFetcher;
  final MobileFollowPoster _mobileFollowPoster;
  final DesktopFollowPoster _desktopFollowPoster;
  final DesktopSearchFetcher _desktopSearchFetcher;
  final Future<String> Function(String url, String? cookie) _sWeiboHtmlFetcher;
  final Future<Status?> Function(String id)? _customDetailFetcher;
  final Future<Map<String, String>> Function() _webViewCookieReader;

  /// 最近查看过的博主主页下发的 `followcardid`（uid → followcardid）。
  final Map<String, String> _followCardIds = <String, String>{};

  /// 同一次网页心跳的并发调用（冷启动 + 回到前台 + 定时器可能撞在一起）合并成一个请求。
  Future<bool>? _heartbeatPending;

  /// 上次尝试发心跳的时间；请求失败时用它做退避，避免每次回到前台都重试。
  int _lastHeartbeatAttemptAt = 0;

  /// 同一次 ALC 静默续期的并发调用合并成一个请求。
  Future<bool>? _renewPending;

  /// 上次尝试续期的时间（失败后退避）。
  int _lastRenewAttemptAt = 0;

  /// SUB 全部消失前的会话：即使内存里已经判成未登录，只要还有 ALC 就还能恢复。
  Session? _renewalBase;

  /// 登录换票期间不把新账号的 Set-Cookie 合进当前会话 / 访客身份。
  bool _absorbSuspended = false;

  /// 最近一次注入 WebView 的 cookie 表签名；冷启动与首次前台恢复可能同时触发注入，
  /// 表没变就不重复清空 / 重建 CookieManager。
  String _injectedCookieSignature = '';

  Session? session;
  Config? _cachedConfig;
  String? _configCookie;
  int _cachedConfigAt = 0;

  /// 访客 cookie：没登录时所有只读请求都带它。
  String? visitorCookie;
  int _visitorAt = 0;
  Future<String>? _visitorPending;

  /// 全局本地收藏状态：跨账号与纯本地模式共用，切号与登出都保留。
  final Map<String, bool> localFavoriteIds = {};
  int favoritesVersion = 0;

  /// 微博收藏夹那一侧的版本号：每写成功一次 +1，收藏页据此强制重拉。
  int onlineFavoritesVersion = 0;

  /// 超话当日签到状态的版本号：每次签到成功或同步服务端已签状态 +1。
  int superTopicCheckInVersion = 0;
  String _superTopicCheckInKey = '';
  Set<String> _checkedInSuperTopics = <String>{};

  final Map<String, bool> deletedStatusIds = {};
  int deletedVersion = 0;

  String? _avatarCacheKey;
  String _avatarCache = '';

  List<EmojiSection> _cachedEmotionSections = const [];
  String? _cachedEmotionCookie;
  List<User> _cachedMentionFriends = const [];
  String? _cachedMentionUid;
  List<TopicSuggestion> _cachedHotspotTopics = const [];

  String _followedUsersOwner = '';
  Map<String, User> _followedUsers = <String, User>{};
  int _followedUsersAt = 0;
  bool _followedUsersDirty = false;
  Future<List<User>>? _followedSyncPending;
  bool _taggedUsersLoaded = false;
  Map<String, User> _taggedUsers = <String, User>{};

  List<FollowGroup> _cachedFollowGroups = const [];
  int _cachedFollowGroupsAt = 0;
  String? _cachedSpecialGid;
  int _cachedSpecialGidAt = 0;
  Set<String> _specialUids = const {};
  int _specialUidsAt = 0;

  final Map<String, VoteInfo> _voteCache = {};
  final Map<String, String> _statusVoteIdCache = {};
  final Map<String, String> _uidByNameCache = {};
  final Map<String, int> _likeBusy = {};

  /// 近期已确认成功的点赞 / 取消赞覆盖表（TTL 内兜底微博信息流边缘缓存或未下发
  /// `attitudes_status` 的接口，避免刚赞完立刻刷新红心短暂回弹）。
  static const _likeOverrideTtlMs = 2 * 60 * 1000;
  final Map<String, ({bool liked, int at})> _likeOverrides = {};

  /// 点赞被服务端限流后的退避闸门，见 [LikeGate]。
  final _likeGate = LikeGate();

  /// 刚被微博限流过、还在冷却期。界面据此直接提示，不再走「先点亮再回弹」。
  bool get likeBlocked => _likeGate.blocked;

  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    Api.cookieSink = null;
    super.dispose();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  /// 读数据用的 cookie：登录了就是账号的，纯本地模式下是访客的。
  String? cookie() => session?.cookie ?? visitorCookie;

  bool hasSession() => session?.loggedIn == true;

  /// 纯本地模式：没有登录账号，只读浏览。
  bool get guest => !hasSession();

  bool isFavorited(String id) => id.isNotEmpty && localFavoriteIds[id] == true;

  bool isDeleted(String id) => id.isNotEmpty && deletedStatusIds[id] == true;

  bool toggleLocalFavorite(Status status) {
    final nowFavorited = store.toggleFavorite(status);
    if (nowFavorited) {
      localFavoriteIds[status.id] = true;
    } else {
      localFavoriteIds.remove(status.id);
    }
    favoritesVersion++;
    _notify();
    return nowFavorited;
  }

  String _loginCookie() {
    final active = session;
    if (active == null || !active.loggedIn) throw ApiException(_loginRequired);
    return active.cookie;
  }

  /// 只读请求的统一入口：纯本地模式下换访客 cookie，被拒（HTTP 432 / `ok:-100`）重领一次。
  Future<Map<String, dynamic>> _get(
    String url,
    String? cookie, {
    bool force = false,
  }) async {
    final active = session;
    if (active != null || (cookie != null && cookie != visitorCookie)) {
      final root = await Api.get(url, cookie, force: force);
      if (root.intOf('ok', 1) == -100 && session?.loggedIn == true) {
        // 登录请求被拒：先试一次 ALC 静默续期，成功后续页会自然恢复；
        // 失败只退避，不把会话删掉。
        unawaited(_renewSession(force: true));
      }
      return root;
    }
    final first = cookie ?? await _visitorFor(null);
    Map<String, dynamic>? root;
    try {
      root = await Api.get(url, first, force: force);
    } on ApiHttpException catch (e) {
      if (e.code != 432) rethrow;
      root = null;
    }
    if (root != null && root.intOf('ok', 1) != -100) return root;
    final fresh = await _visitorFor(first);
    if (fresh == first) throw ApiException(_guestBlocked);
    final retry = await Api.get(url, fresh, force: true);
    if (retry.intOf('ok', 1) == -100) throw ApiException(_guestBlocked);
    return retry;
  }

  Future<String> _visitorFor(String? stale) {
    final pending = _visitorPending;
    if (pending != null) return pending;
    final current = visitorCookie;
    if (current != null && current != stale) return Future.value(current);
    if (current != null &&
        DateTime.now().millisecondsSinceEpoch - _visitorAt < _visitorRetryMs) {
      return Future.value(current);
    }
    final future = () async {
      try {
        final fresh = await Api.genVisitor();
        store.saveVisitorCookie(fresh);
        visitorCookie = fresh;
        _visitorAt = DateTime.now().millisecondsSinceEpoch;
        return fresh;
      } finally {
        _visitorPending = null;
      }
    }();
    _visitorPending = future;
    return future;
  }

  /// 把响应里的 `Set-Cookie` 合进当前会话；纯本地模式下落到访客 cookie 上。
  void _absorbCookies(Uri url, List<String> setCookies) {
    if (setCookies.isEmpty || _absorbSuspended) return;
    final active = session;
    if (active == null) {
      final seed = CookieVault.seed(visitorCookie ?? '', '.${url.host}');
      final merged = CookieVault.absorb(seed, url, setCookies);
      final header = CookieVault.header(merged, 'm.weibo.cn');
      if (header.isEmpty || header == visitorCookie) return;
      visitorCookie = header;
      store.saveVisitorCookie(header);
      return;
    }
    final base = active.cookies.isEmpty
        ? CookieVault.seed(active.cookie)
        : active.cookies;
    final merged = CookieVault.absorb(base, url, setCookies);
    if (mapEquals(merged, base)) return;
    store.updateCookies(merged);
    final header = CookieVault.authHeader(merged, 'm.weibo.cn');
    if (!header.contains('SUB=')) {
      // `SUB=deleted` 针对的是单个域，不等于整个账号登出；只有所有微博域
      // 都没有 SUB 时才判失效。保留原会话表，有 ALC 时立刻尝试静默恢复。
      _renewalBase = active.copyWith(cookies: merged);
      session = null;
      _notify();
      unawaited(_renewSession(base: _renewalBase, force: true));
      return;
    }
    session = active.copyWith(
      cookies: merged,
      cookie: header.isEmpty ? active.cookie : header,
    );
    _clearAccountScopedCaches();
    // 滚动下发 Cookie 属于静默续期，账号身份未变，不必触发全局 UI 重建。
  }

  Future<void> injectCookies([
    Map<String, String>? cookies,
    bool replace = true,
  ]) async {
    final table = cookies ?? session?.cookies ?? const <String, String>{};
    if (table.isEmpty) return;
    final keys = table.keys.toList()..sort();
    final signature = keys.map((key) => '$key\n${table[key]}').join('\n\n');
    if (signature == _injectedCookieSignature) return;
    _injectedCookieSignature = signature;
    await (replace ? CookieVault.inject(table) : CookieVault.plant(table));
  }

  void _clearAccountScopedCaches() {
    _cachedConfig = null;
    _configCookie = null;
    _cachedConfigAt = 0;
    _cachedEmotionSections = const [];
    _cachedEmotionCookie = null;
    _cachedMentionFriends = const [];
    _cachedMentionUid = null;
    _cachedHotspotTopics = const [];
    _followedUsersOwner = '';
    _followedUsers = <String, User>{};
    _followedUsersAt = 0;
    _followedUsersDirty = false;
    _followedSyncPending = null;
  }

  Future<Config> _configFor(String cookie, {bool force = false}) async {
    final fresh =
        DateTime.now().millisecondsSinceEpoch - _cachedConfigAt < _stTtlMs;
    final cached = _cachedConfig;
    if (!force && fresh && cached != null && _configCookie == cookie) {
      return cached;
    }
    final root = await _configFetcher('https://m.weibo.cn/api/config', cookie);
    final data = root.obj('data');
    // 只认服务端明确的 login=true。游客也会带 uid / SUB，不能拿“有 uid”当登录。
    final config = Config(
      data?.str('uid') ?? '',
      data?.str('st') ?? '',
      data?.boolean('login') == true,
    );
    _cachedConfig = config;
    // `/api/config` 的 Set-Cookie 可能在请求期间通过 `_absorbCookies` 更新了
    // `session.cookie`（如新的 XSRF-TOKEN / mweibo_short_token），这里与最新值对齐。
    _configCookie = (!_absorbSuspended && session != null)
        ? session!.cookie
        : cookie;
    _cachedConfigAt = DateTime.now().millisecondsSinceEpoch;
    return config;
  }

  /// 把内置 WebView 里最新拿到的多域 Cookie 安全合并回本地会话（如在网页里完成安全验证
  /// 或关注后服务端下发的风控/会话 Cookie）。只增不减，避免丢失 `ALC` 等长期凭证。
  Future<void> syncCookiesFromWebView() async {
    final active = session;
    if (active == null || !active.loggedIn) return;
    Map<String, String> incoming;
    try {
      incoming = await _webViewCookieReader();
    } on Object {
      return;
    }
    if (incoming.isEmpty) return;
    final incomingAuth = CookieVault.authHeader(incoming, 'm.weibo.cn');
    if (!incomingAuth.contains('SUB=')) return;
    final base = active.cookies.isEmpty
        ? CookieVault.seed(active.cookie)
        : active.cookies;
    final merged = CookieVault.merge(base, incoming);
    if (mapEquals(merged, base)) return;
    final header = CookieVault.authHeader(merged, 'm.weibo.cn');
    if (!header.contains('SUB=')) return;
    store.updateCookies(merged);
    session = active.copyWith(
      cookies: merged,
      cookie: header.isEmpty ? active.cookie : header,
    );
    _clearAccountScopedCaches();
  }

  Future<Config> config({bool force = false}) async {
    final cookie = session?.cookie;
    if (cookie == null) return Config.empty;
    return _configFor(cookie, force: force);
  }

  Future<String> st() async => (await config()).st;

  Future<Account?> loginWithCookie(
    String cookie, {
    Map<String, String>? cookies,
  }) async {
    _lastHeartbeatAttemptAt = 0;
    _injectedCookieSignature = '';
    late final Config cfg;
    User? user;
    _absorbSuspended = true;
    try {
      cfg = await _configFor(cookie, force: true);
      if (!cfg.loggedIn || cfg.uid.isEmpty) return null;
      try {
        user = await profileFor(cookie, cfg.uid, force: true);
      } on Object {
        user = null;
      }
    } finally {
      _absorbSuspended = false;
    }
    await resetAccountCaches();
    settings.applyLocalMode(false);
    final table = (cookies != null && cookies.isNotEmpty)
        ? Map<String, String>.from(cookies)
        : CookieVault.seed(cookie);
    store.saveSession(cookie, uid: cfg.uid, cookies: table);
    session = store.session();
    _cachedConfig = cfg;
    _configCookie = cookie;
    _cachedConfigAt = DateTime.now().millisecondsSinceEpoch;
    final persistedCookies = session?.cookies ?? table;
    await injectCookies(persistedCookies);
    final account = Account(
      uid: cfg.uid,
      name: user?.name ?? '',
      avatar: user?.avatar ?? '',
      cookie: cookie,
      cookies: persistedCookies,
    );
    store.saveAccount(account);
    _notify();
    return account;
  }

  /// 网页会话续期：像浏览器一样打开一次 `m.weibo.cn` 首页，让微博重新下发
  /// `SUB` / `SUBP` / `_T_WM` 等 cookie。
  ///
  /// 何时调用：冷启动（`main`）、应用回到前台、前台定时器（`HoboShell`）。
  /// 只在冷启动跑的话，iOS 挂起后不杀进程、Android 后台常驻的机器上可能几天都
  /// 不会真的访问一次网页，服务端会话就慢慢过期了。
  ///
  /// 是否到期按 [Session.heartbeatAt] 判断，不看 `savedAt`：后者会被 `_T_WM` /
  /// `XSRF-TOKEN` 这类短期 cookie 的每次更新刷新，拿它计时会让心跳被一直跳过。
  ///
  /// [syncWebView] 为 true 时把会话 cookie 同步注入 WebView（冷启动 / 心跳成功时）；
  /// 前台恢复且还没到心跳时间时只做检查，不重复清空重建 CookieManager。
  Future<void> refreshSessionIfStale({bool syncWebView = true}) async {
    await _refreshSessionRenewal();
    final didHeartbeat = await _refreshSessionHeartbeat();
    if (syncWebView || didHeartbeat) {
      // 只补不删：WebView 里可能留着比本地表更新的 passport 会话（ALC）。
      await injectCookies(session?.cookies, false);
    }
  }

  /// 到期前用 ALC 静默换发 Cookie；`SUB` 全部消失时也会尝试恢复。
  Future<void> _refreshSessionRenewal() async {
    if (session == null) {
      final stored = store.sessionForRenewal();
      if (stored != null && SessionRenewal.hasAlc(stored.cookies)) {
        await _renewSession(base: stored, force: true);
      }
      return;
    }
    await _renewSession();
  }

  Future<bool> _renewSession({Session? base, bool force = false}) {
    final pending = _renewPending;
    if (pending != null) return pending;
    late final Future<bool> tracked;
    tracked = _doRenewSession(base: base, force: force).whenComplete(() {
      if (identical(_renewPending, tracked)) _renewPending = null;
    });
    _renewPending = tracked;
    return tracked;
  }

  Future<bool> _doRenewSession({Session? base, bool force = false}) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final active = base ?? session ?? store.sessionForRenewal();
    if (active == null || active.uid.isEmpty) return false;
    final table = active.cookies.isNotEmpty
        ? active.cookies
        : CookieVault.seed(active.cookie);
    if (!SessionRenewal.hasAlc(table)) return false;
    if (!force) {
      if (_lastRenewAttemptAt > 0 &&
          now - _lastRenewAttemptAt < _sessionRenewRetryMs) {
        return false;
      }
      final last = active.renewedAt;
      if (last > 0 && now - last < _sessionRenewIntervalMs) return false;
    }
    _lastRenewAttemptAt = now;
    try {
      final renewed = await SessionRenewal.renew(
        cookies: table,
        expectedUid: active.uid,
        request: (method, url, {form, cookie, referer, origin, ajax = false}) =>
            Api.rawRequest(
              url,
              method: method,
              form: form,
              cookie: cookie,
              referer: referer,
              origin: origin,
              ajax: ajax,
            ),
      );
      if (renewed == null) return false;
      if ((CookieVault.cookieValue(renewed, 'm.weibo.cn', 'SUB') ?? '')
          .isEmpty) {
        return false;
      }
      final current = store.sessionForRenewal();
      if (current == null ||
          (active.uid.isNotEmpty && current.uid != active.uid)) {
        return false;
      }
      final header = CookieVault.authHeader(renewed, 'm.weibo.cn');
      final at = DateTime.now().millisecondsSinceEpoch;
      store.updateCookies(renewed);
      store.markSessionRenewed(active.uid, at);
      session = current.copyWith(
        cookie: header,
        cookies: renewed,
        renewedAt: at,
      );
      _renewalBase = null;
      _lastRenewAttemptAt = 0;
      _notify();
      return true;
    } on Object {
      // 续期失败保留原会话，绝不把一次网络错误当成登出。
      return false;
    }
  }

  Future<bool> _refreshSessionHeartbeat() {
    final pending = _heartbeatPending;
    if (pending != null) return pending;
    late final Future<bool> tracked;
    tracked = _doRefreshSessionHeartbeat().whenComplete(() {
      if (identical(_heartbeatPending, tracked)) _heartbeatPending = null;
    });
    _heartbeatPending = tracked;
    return tracked;
  }

  Future<bool> _doRefreshSessionHeartbeat() async {
    final active = session;
    if (active == null) return false;
    final now = DateTime.now().millisecondsSinceEpoch;
    final lastHeartbeat = active.heartbeatAt;
    final stale = lastHeartbeat <= 0 || now - lastHeartbeat >= _webHeartbeatMs;
    final backedOff = now - _lastHeartbeatAttemptAt < _heartbeatRetryMs;
    if (!active.loggedIn || !stale || backedOff) return false;

    _lastHeartbeatAttemptAt = now;
    final uid = active.uid;
    try {
      await _webHeartbeatFetcher('https://m.weibo.cn/', active.cookie);
    } on Object {
      // 心跳失败不影响正常使用；等退避窗口过去后由前台恢复 / 定时器再试。
      return false;
    }
    // 心跳响应经过 `_absorbCookies` 后，session 里的 cookie 可能已经滚动更新，
    // 也可能因为服务端删除 SUB 而变成 null；只有仍是同一账号时才记这次心跳。
    final current = session;
    if (current == null || current.uid != uid) return false;
    final at = DateTime.now().millisecondsSinceEpoch;
    store.markWebHeartbeat(uid, at);
    session = current.copyWith(heartbeatAt: at);
    // 退避只针对失败请求；成功后清掉，下次是否再发完全由 heartbeatAt 决定。
    _lastHeartbeatAttemptAt = 0;
    return true;
  }

  Future<void> enterLocalMode() async {
    final hadSession = session != null;
    _lastHeartbeatAttemptAt = 0;
    _injectedCookieSignature = '';
    if (hadSession) {
      await resetAccountCaches(clearSnapshotsAndScrolls: true);
      store.clearFeedSnapshots();
      store.clearFollowGroups();
      store.clearSession();
      session = null;
      await CookieVault.clearWebViewCookies();
    }
    settings.applyLocalMode(true);
    if (hadSession) _notify();
    await visitorForStartup();
  }

  /// 纯本地模式下尽量先领一个访客身份，首页才不会一路 432。
  Future<void> visitorForStartup() async {
    try {
      await _visitorFor(null);
    } on Object {
      // 领不到就等首次请求时再试。
    }
  }

  Future<void> resetAccountCaches({
    bool clearSnapshotsAndScrolls = false,
  }) async {
    Api.cache?.clear();
    if (clearSnapshotsAndScrolls) {
      settings.clearFeedScrolls();
    }
    settings.clearGroupFeedTab();
    _avatarCacheKey = null;
    _avatarCache = '';
    _cachedFollowGroups = const [];
    _cachedFollowGroupsAt = 0;
    _cachedSpecialGid = null;
    _cachedSpecialGidAt = 0;
    _specialUids = const {};
    _specialUidsAt = 0;
    _cachedConfig = null;
    _configCookie = null;
    _cachedConfigAt = 0;
    _cachedEmotionSections = const [];
    _cachedEmotionCookie = null;
    _cachedMentionFriends = const [];
    _cachedMentionUid = null;
    _cachedHotspotTopics = const [];
    _followedUsersOwner = '';
    _followedUsers = <String, User>{};
    _followedUsersAt = 0;
    _followedUsersDirty = false;
    _followedSyncPending = null;
    _voteCache.clear();
    _statusVoteIdCache.clear();
    _followCardIds.clear();
    _likeOverrides.clear();
    _superTopicCheckInKey = '';
    _checkedInSuperTopics = <String>{};
  }

  /// 对解析出的微博套用本会话近期已确认成功的点赞/取消赞状态（TTL 2 分钟）。
  ///
  /// 服务端正常返回 `attitudes_status` 时与之保持一致；若服务端流接口存在短时缓存
  /// 延迟或未下发该字段，则在 TTL 内保留刚确认成功的点赞状态。
  @visibleForTesting
  Status applyLikeState(Status status, {int? nowMs}) {
    if (_likeOverrides.isEmpty) return status;
    final now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    var result = status;
    final retweeted = status.retweeted;
    if (retweeted != null) {
      final updatedRetweeted = applyLikeState(retweeted, nowMs: now);
      if (!identical(updatedRetweeted, retweeted)) {
        result = result.copyWith(retweeted: updatedRetweeted);
      }
    }
    final override = _likeOverrides[result.id];
    if (override == null) return result;
    if (now - override.at > _likeOverrideTtlMs) {
      _likeOverrides.remove(result.id);
      return result;
    }
    if (result.liked == override.liked) return result;
    return result.copyWith(
      liked: override.liked,
      attitudes: override.liked
          ? math.max(1, result.attitudes)
          : result.attitudes,
    );
  }

  List<Status> _applyLikeStates(List<Status> items) {
    if (_likeOverrides.isEmpty || items.isEmpty) return items;
    final now = DateTime.now().millisecondsSinceEpoch;
    return [for (final s in items) applyLikeState(s, nowMs: now)];
  }

  FeedPage _applyLikeStatesPage(FeedPage page) {
    if (_likeOverrides.isEmpty || page.items.isEmpty) return page;
    return FeedPage(
      _applyLikeStates(page.items),
      page.sinceId,
      hasMore: page.hasMore,
    );
  }

  Future<void> updateSession(
    String cookie,
    String uid, {
    Map<String, String>? cookies,
  }) async {
    _lastHeartbeatAttemptAt = 0;
    _injectedCookieSignature = '';
    await resetAccountCaches();
    settings.applyLocalMode(false);
    final table = (cookies != null && cookies.isNotEmpty)
        ? Map<String, String>.from(cookies)
        : CookieVault.seed(cookie);
    store.saveSession(cookie, uid: uid, cookies: table);
    session = store.session();
    await injectCookies(session?.cookies);
    _notify();
  }

  Future<void> switchAccount(Account account) async {
    _lastHeartbeatAttemptAt = 0;
    _injectedCookieSignature = '';
    await resetAccountCaches();
    settings.applyLocalMode(false);
    final table = account.cookies.isNotEmpty
        ? Map<String, String>.from(account.cookies)
        : CookieVault.seed(account.cookie);
    store.saveSession(account.cookie, uid: account.uid, cookies: table);
    session = store.session();
    await injectCookies(session?.cookies);
    _notify();
  }

  Future<void> logout() async {
    _lastHeartbeatAttemptAt = 0;
    _injectedCookieSignature = '';
    await resetAccountCaches(clearSnapshotsAndScrolls: true);
    store.clearFeedSnapshots();
    store.clearFollowGroups();
    store.clearSession();
    session = null;
    await CookieVault.clearWebViewCookies();
    _notify();
  }

  /// 用 `/api/config` 复核当前会话是否真的登录着。
  ///
  /// 微博现在也会给未登录访客下发 SUB，单看本地 cookie 有没有 SUB 不可靠。
  /// 只有服务端明确回答“未登录”时才丢掉本地会话（不清 WebView Cookie，
  /// 登录页还能用 passport 会话自动恢复）；网络错误一律当仍然登录。
  Future<bool> verifyLogin() async {
    final active = session;
    if (active == null) return false;
    try {
      final cfg = await _configFor(active.cookie, force: true);
      if (cfg.loggedIn && cfg.uid.isNotEmpty) return true;
      await dropInvalidSession();
      return false;
    } on Object {
      return true;
    }
  }

  /// 丢掉服务端已确认失效的本地会话，保留账号表与 WebView Cookie，
  /// 让用户回到登录入口并可用原来的 passport 会话重新登录。
  Future<void> dropInvalidSession() async {
    if (session == null) return;
    _lastHeartbeatAttemptAt = 0;
    _injectedCookieSignature = '';
    await resetAccountCaches();
    store.clearSession();
    session = null;
    _notify();
  }

  // ---- 时间线 ----

  Future<FeedPage> container(
    String cid, {
    String? sinceId,
    Map<String, String> extra = const {},
    bool force = false,
    String? cookie,
    String? allowPromotedUid,
  }) async {
    final trimmed = (sinceId ?? '').trim();
    final int? pageNum = trimmed.startsWith('page:')
        ? int.tryParse(trimmed.substring('page:'.length))
        : null;
    final params = <String, String?>{
      'containerid': cid,
      if (pageNum != null && pageNum > 1)
        'page': '$pageNum'
      else if (trimmed.isNotEmpty && pageNum == null)
        'since_id': trimmed,
      ...extra,
    };
    final root = await _get(
      Api.url('https://m.weibo.cn/api/container/getIndex', params),
      cookie ?? this.cookie(),
      force: force,
    );
    final currentPage = pageNum ?? (int.tryParse(extra['page'] ?? '') ?? 1);
    final page = parseCards(
      root,
      allowPromotedUid: allowPromotedUid,
      currentPage: currentPage,
    );
    if (page.items.isEmpty && root.intOf('ok', 1) != 1) {
      if (root.intOf('ok', 1) == -100 && currentPage > 1) {
        return const FeedPage([], null, hasMore: false);
      }
      final message = root.str('msg', '加载失败');
      if (message.contains('还没有内容') || message.contains('暂无')) {
        return const FeedPage([], null);
      }
      throw ApiException(message);
    }
    return page;
  }

  static const _desktopFollowPrefix = 'desktop:';

  /// 「关注」流：优先走网页版严格按时间的「最新微博」
  /// `ajax/feed/friendstimeline`（只下发关注的人、按时间严格递减），
  /// 不可用时回退移动端 `/feed/friends`。
  ///
  /// 游标带 `desktop:` 前缀，保证一次翻页会话只用一个来源，不把两套流混在一起。
  Future<FeedPage> friends({
    String? maxId,
    bool force = false,
    int count = 25,
  }) async {
    final trimmed = (maxId ?? '').trim();
    final desktopCursor = trimmed.startsWith(_desktopFollowPrefix)
        ? trimmed.substring(_desktopFollowPrefix.length)
        : null;
    FeedPage? page;
    if (hasSession() && (trimmed.isEmpty || desktopCursor != null)) {
      try {
        page = await _friendsDesktop(desktopCursor, count: count);
      } on Object {
        // 已经用桌面端游标翻到一半时不能悄悄切回移动端，否则两套流会错位。
        if (desktopCursor != null) rethrow;
        page = null;
      }
    }
    page ??= await _statusFeed('https://m.weibo.cn/feed/friends', maxId, force);
    if (hasSession() && page.items.isNotEmpty) {
      final own = session?.uid ?? '';
      _rememberFollowedUsers([
        for (final status in page.items)
          if (status.user != null &&
              status.user!.id.isNotEmpty &&
              status.user!.id != own &&
              status.user!.following)
            status.user!,
      ]);
    }
    return _applyLikeStatesPage(page);
  }

  Future<FeedPage> _friendsDesktop(String? maxId, {int count = 25}) async {
    final params = <String, String?>{
      'list_id': '',
      'refresh': '4',
      'since_id': '0',
      'count': '${count.clamp(10, 100)}',
      if (maxId != null && maxId.isNotEmpty) 'max_id': maxId,
    };
    final xsrf = _desktopXsrf();
    final root = await Api.getDesktop(
      Api.url('https://weibo.com/ajax/feed/friendstimeline', params),
      _desktopCookieOrFallback(),
      referer: 'https://weibo.com/',
      xsrfToken: xsrf.isEmpty ? null : xsrf,
    );
    final items = _applyLikeStates(
      orderGroupTimelineItems(
        statusesOf(
          root.arr('statuses') ?? root.obj('data')?.arr('statuses'),
          preserveFollowedPromoted: true,
        ),
      ),
    );
    if (items.isEmpty && root.intOf('ok', 1) != 1) {
      throw ApiException(
        _firstNonEmpty([root.str('msg'), root.str('message'), '关注流加载失败']),
      );
    }
    final next = desktopTimelineCursor(root);
    return FeedPage(items, next == null ? null : '$_desktopFollowPrefix$next');
  }

  Future<FeedPage> circle({String? maxId, bool force = false}) =>
      _statusFeed('https://m.weibo.cn/feed/circle', maxId, force);

  /// 「特别关注」流：
  /// 1. 优先走微博官方的「特别关注」分组时间线（`groupFeed(gid)`），自带完整 `max_id`
  ///    分页，不会像扫关注流前 4 页那样漏掉冷门/低频博主或卡在 24 条；
  /// 2. 若本机还手动标记了额外特别关注用户，按各自游标补齐并按时间切点合并去重；
  /// 3. 分组接口不可用时回退到支持分页的 [_byUsers]。
  Future<FeedPage> special({String? maxId, bool force = false}) async {
    final localTagged = followTags.uids(FollowTag.special);
    final parsed = SpecialFeedCursor.parse(maxId);

    if (parsed != null && parsed.mode == 'group' && parsed.gid.isNotEmpty) {
      return _specialGroupPage(
        gid: parsed.gid,
        remoteCursor: parsed.remote,
        localCursor: parsed.local,
        localTagged: localTagged,
        force: force,
      );
    }
    if (parsed != null &&
        (parsed.mode == 'users' || parsed.mode == 'friends')) {
      final uids = <String>{...await _specialFollowUids(false), ...localTagged};
      return _byUsers(uids, maxId, force);
    }

    // 首屏：优先用远端「特别关注」分组时间线。
    String? gid;
    if (hasSession()) {
      try {
        gid = await _specialGroupId(force: force);
      } on Object {
        gid = null;
      }
    }
    if (gid != null && gid.isNotEmpty) {
      try {
        return await _specialGroupPage(
          gid: gid,
          remoteCursor: null,
          localCursor: const {},
          localTagged: localTagged,
          force: force,
          isFirstPage: true,
        );
      } on Object {
        // 远端分组接口不可用时回退到关注流/个人主页筛选路径。
      }
    }

    final uids = <String>{...await _specialFollowUids(force), ...localTagged};
    return _byUsers(uids, maxId, force);
  }

  Future<FeedPage> _specialGroupPage({
    required String gid,
    required String? remoteCursor,
    required Map<String, String> localCursor,
    required List<String> localTagged,
    required bool force,
    bool isFirstPage = false,
  }) async {
    final remoteFuture =
        (isFirstPage || (remoteCursor != null && remoteCursor.isNotEmpty))
        ? groupFeed(gid, maxId: remoteCursor)
        : Future.value(const FeedPage([], null));

    // 只为「本机手动标记但不在远端特别关注分组里」的用户补拉主页流，避免重复请求。
    var localOnly = const <String>[];
    if (localTagged.isNotEmpty) {
      Set<String> remoteMembers;
      try {
        remoteMembers = await _specialFollowUids(false);
      } on Object {
        remoteMembers = const {};
      }
      localOnly = [
        for (final uid in localTagged)
          if (!remoteMembers.contains(uid)) uid,
      ];
    }

    if (localOnly.isEmpty) {
      final remote = await remoteFuture;
      final next = remote.sinceId;
      if (next == null || next.isEmpty) {
        return FeedPage(remote.items, null, hasMore: false);
      }
      return FeedPage(
        remote.items,
        SpecialFeedCursor(mode: 'group', gid: gid, remote: next).encode(),
        hasMore: true,
      );
    }

    final remote = await remoteFuture;
    final pulled = await _pullUsersBatch(
      localOnly,
      positions: localCursor,
      force: force,
      cookie: cookie(),
    );
    return mergeSpecialGroupAndLocal(
      gid: gid,
      remoteItems: remote.items,
      remoteNext: remote.sinceId,
      localUids: localOnly,
      localFetched: pulled.fetched,
      prevLocalCursor: localCursor,
      localDone: pulled.done,
    );
  }

  Future<FeedPage> secret({String? maxId, bool force = false}) =>
      _byUsers(followTags.uids(FollowTag.secret).toSet(), maxId, force);

  Future<FeedPage> _statusFeed(
    String base,
    String? maxId,
    bool force, {
    String? cookie,
    Map<String, String?> extra = const {},
  }) async {
    final params = <String, String?>{
      if (maxId != null && maxId.isNotEmpty) 'max_id': maxId,
      ...extra,
    };
    final root = await _get(
      Api.url(base, params),
      cookie ?? this.cookie(),
      force: force,
    );
    final data = root.obj('data');
    if (data == null) {
      if (root.intOf('ok', 1) == 1) return const FeedPage([], null);
      final message = root.str('msg', '加载失败');
      if (message.contains('还没有内容') || message.contains('暂无')) {
        return const FeedPage([], null);
      }
      throw ApiException(message);
    }
    final arr = data.arr('statuses');
    final items = _applyLikeStates(statusesOf(arr));
    final next = _firstNonEmpty([data.str('max_id'), data.str('since_id')]);
    return FeedPage(items, next.isEmpty ? null : next);
  }

  /// 当前账号是否已有关注分组缓存（包括已确认服务端为空列表的情况）。
  bool hasCachedFollowGroups() {
    if (guest) return false;
    return _cachedFollowGroupsAt > 0 ||
        store.hasFollowGroups(session?.uid ?? '');
  }

  /// 同步读取已缓存的关注分组（内存优先，其次本地落盘），用于冷启动首帧直接还原上次分组。
  List<FollowGroup> cachedFollowGroups() {
    if (guest) return const [];
    if (_cachedFollowGroups.isNotEmpty) return _cachedFollowGroups;
    final stored = store.followGroups(session?.uid ?? '');
    if (stored.isNotEmpty) _cachedFollowGroups = stored;
    return stored;
  }

  /// 账号里的自建关注分组（网页版 `ajax/feed/allGroups`）。
  Future<List<FollowGroup>> followGroups({bool force = false}) async {
    if (guest) return const [];
    final fresh =
        DateTime.now().millisecondsSinceEpoch - _cachedFollowGroupsAt <
        _followGroupsTtlMs;
    if (!force && fresh) return _cachedFollowGroups;
    final ownerUid = session?.uid ?? '';
    final url = Api.url('https://weibo.com/ajax/feed/allGroups', const {
      'is_new_segment': '1',
      'fetch_hot': '1',
    });
    final cookie = _desktopCookieOrFallback();
    final fetcher = _followGroupsFetcher;
    final root = fetcher != null
        ? await fetcher(url, cookie)
        : await Api.getDesktop(url, cookie);
    // 请求期间可能已经切号或登出，丢弃过期响应，避免串写新账号或复活已清缓存。
    if (!hasSession() || (session?.uid ?? '') != ownerUid) return const [];
    final groups = parseFollowGroups(root);
    _cachedFollowGroups = groups;
    _cachedFollowGroupsAt = DateTime.now().millisecondsSinceEpoch;
    store.saveFollowGroups(ownerUid, groups);
    return groups;
  }

  /// 某个关注分组的时间线（网页版 `ajax/feed/groupstimeline`）。
  Future<FeedPage> groupFeed(String gid, {String? maxId, int? count}) async {
    if (gid.isEmpty) return const FeedPage([], null);
    final effectiveCount = (count ?? _groupFeedPageSize).clamp(10, 100);
    final params = <String, String?>{
      'list_id': gid,
      'refresh': '4',
      'fast_refresh': '1',
      'count': '$effectiveCount',
      if (maxId != null && maxId.isNotEmpty) 'max_id': maxId,
    };
    final Map<String, dynamic> root;
    try {
      root = await Api.getDesktop(
        Api.url('https://weibo.com/ajax/feed/groupstimeline', params),
        _desktopCookieOrFallback(),
      );
    } on ApiHttpException catch (e) {
      if (e.body.contains('列表不存在')) {
        throw ApiException('这个分组已经不存在了，在「更多」里换一个');
      }
      rethrow;
    }
    final items = _applyLikeStates(
      orderGroupTimelineItems(
        statusesOf(
          root.arr('statuses') ?? root.obj('data')?.arr('statuses'),
          preserveFollowedPromoted: true,
        ),
      ),
    );
    if (items.isEmpty && root.intOf('ok', 1) != 1) {
      final message = _firstNonEmpty([
        root.str('msg'),
        root.str('message'),
        '加载失败',
      ]);
      if (message.contains('还没有') || message.contains('暂无')) {
        return const FeedPage([], null);
      }
      throw ApiException(message);
    }
    return FeedPage(items, desktopTimelineCursor(root));
  }

  /// 「本地关注」：把本机打了「本地」标记的人的主页时间线合并成一条能一直往下翻的流。
  Future<FeedPage> localFollows({String? maxId, bool force = false}) async {
    final uids = followTags.uids(FollowTag.local);
    if (uids.isEmpty) return const FeedPage([], null);
    return _userSetFeed(
      uids,
      maxId: maxId,
      force: force,
      cookie: _localFollowCookie(),
      rememberTagged: true,
    );
  }

  Future<({Map<String, List<Status>> fetched, Set<String> done})>
  _pullUsersBatch(
    List<String> uids, {
    required Map<String, String> positions,
    required bool force,
    required String? cookie,
  }) async {
    final deadline =
        DateTime.now().millisecondsSinceEpoch + _specialRefreshBudgetMs;
    final fetched = <String, List<Status>>{};
    final pending = <String, String?>{};
    final done = <String>{};
    for (final uid in uids) {
      if (positions[uid] == _tagCursorEnd) {
        done.add(uid);
      } else {
        pending[uid] = positions[uid];
      }
    }

    Future<void> pull(List<String> targets) async {
      for (var i = 0; i < targets.length; i += _tagFeedConcurrency) {
        if (DateTime.now().millisecondsSinceEpoch > deadline) break;
        final slice = targets.skip(i).take(_tagFeedConcurrency).toList();
        await Future.wait([
          for (final uid in slice)
            () async {
              final since = pending[uid];
              FeedPage page;
              try {
                page = await container(
                  '107603$uid',
                  sinceId: since,
                  extra: {'type': 'uid', 'value': uid},
                  force: force,
                  cookie: cookie,
                  allowPromotedUid: uid,
                );
              } on Object {
                return;
              }
              final cutoff = int.tryParse(since ?? '');
              final items = cutoff == null
                  ? page.items
                  : page.items
                        .where(
                          (s) =>
                              (int.tryParse(s.id) ?? -9223372036854775808) <
                              cutoff,
                        )
                        .toList();
              fetched.putIfAbsent(uid, () => []).addAll(items);
              if (page.sinceId == null || page.sinceId!.isEmpty) {
                done.add(uid);
                pending.remove(uid);
              } else {
                pending[uid] = page.sinceId;
              }
            }(),
        ]);
      }
    }

    final alive = uids.where((uid) => !done.contains(uid)).toList();
    await pull(alive);
    for (var round = 1; round < _tagFeedCatchupRounds; round++) {
      final cut = _tagFeedCut(fetched, _tagFeedPageSize);
      if (cut == null) break;
      final behind = alive.where((uid) {
        if (done.contains(uid)) return false;
        final oldest = _oldestStatusId(fetched[uid]) ?? 9223372036854775807;
        return oldest > cut;
      }).toList();
      if (behind.isEmpty) break;
      await pull(behind);
    }
    return (fetched: fetched, done: done);
  }

  /// 按每个用户各自的时间线游标并发拉取、合并去重并持续翻页。
  Future<FeedPage> _userSetFeed(
    List<String> uids, {
    String? maxId,
    bool force = false,
    String? cookie,
    bool rememberTagged = false,
  }) async {
    if (uids.isEmpty) return const FeedPage([], null);
    final positions = parseTagCursor(maxId);
    final pulled = await _pullUsersBatch(
      uids,
      positions: positions,
      force: force,
      cookie: cookie,
    );
    final fetched = pulled.fetched;
    final done = pulled.done;

    final merged = <String, (Status, String)>{};
    for (final entry in fetched.entries) {
      for (final status in entry.value) {
        merged.putIfAbsent(status.id, () => (status, entry.key));
      }
    }
    final ordered = merged.values.toList()
      ..sort(
        (a, b) =>
            (int.tryParse(b.$1.id) ?? 0).compareTo(int.tryParse(a.$1.id) ?? 0),
      );
    final page = ordered.take(_tagFeedPageSize).toList();
    if (page.isEmpty) return const FeedPage([], null);
    if (rememberTagged) {
      for (final (status, _) in page) {
        final user = status.user;
        if (user != null &&
            user.id.isNotEmpty &&
            followTags.tagOf(user.id) != null) {
          rememberTaggedUser(user);
        }
      }
    }

    final emittedOldest = <String, String>{};
    final emittedCount = <String, int>{};
    for (final (status, uid) in page) {
      emittedOldest[uid] = status.id;
      emittedCount[uid] = (emittedCount[uid] ?? 0) + 1;
    }
    final cursor = <String, String>{};
    var hasMore = false;
    for (final uid in uids) {
      final total = fetched[uid]?.length ?? 0;
      final sent = emittedCount[uid] ?? 0;
      final oldest = emittedOldest[uid];
      final old = positions[uid];
      if (done.contains(uid) && sent >= total) {
        cursor[uid] = _tagCursorEnd;
      } else if (oldest != null) {
        cursor[uid] = oldest;
        hasMore = true;
      } else if (old != null) {
        cursor[uid] = old;
        if (old != _tagCursorEnd) hasMore = true;
      } else if (total > 0 || !done.contains(uid)) {
        hasMore = true;
      }
    }
    return FeedPage(
      page.map((entry) => entry.$1).toList(),
      hasMore ? encodeTagCursor(cursor) : null,
      hasMore: hasMore,
    );
  }

  String? _localFollowCookie() {
    if (guest) return cookie();
    final selected = settings.localFollowUid;
    if (selected.isEmpty) return cookie();
    for (final account in store.accounts()) {
      if (account.uid == selected && account.cookie.isNotEmpty) {
        return account.cookie;
      }
    }
    return cookie();
  }

  /// 把一组人的微博拼成一条可连续翻页的流：
  /// - 成员数较少（悄悄关注 / 少量特别关注）直接并发拉取各自时间线并按人维护游标；
  /// - 成员数较多时按关注流逐页筛选，保留上游 `max_id` 游标继续翻页，不再截断丢弃。
  Future<FeedPage> _byUsers(
    Set<String> uids,
    String? maxId,
    bool force, {
    String? cookie,
  }) async {
    if (uids.isEmpty) return const FeedPage([], null);
    final parsed = SpecialFeedCursor.parse(maxId);
    final useFriendsScan =
        parsed?.mode == 'friends' ||
        (parsed == null && uids.length > _specialDirectMaxUsers);
    if (!useFriendsScan) {
      final inner = parsed?.mode == 'users'
          ? encodeTagCursor(parsed!.local)
          : maxId;
      final page = await _userSetFeed(
        uids.toList(),
        maxId: inner,
        force: force,
        cookie: cookie ?? this.cookie(),
      );
      if (page.sinceId == null || page.sinceId!.isEmpty) {
        return FeedPage(page.items, null, hasMore: false);
      }
      return FeedPage(
        page.items,
        SpecialFeedCursor(
          mode: 'users',
          local: parseTagCursor(page.sinceId),
        ).encode(),
        hasMore: true,
      );
    }

    final kept = <String, Status>{};
    var cursor = parsed?.mode == 'friends' ? parsed!.friends : maxId;
    var scanned = 0;
    final deadline =
        DateTime.now().millisecondsSinceEpoch + _specialRefreshBudgetMs;
    while (scanned < _specialScanPages && kept.length < _specialPageSize) {
      if (scanned > 0 && DateTime.now().millisecondsSinceEpoch > deadline) {
        break;
      }
      final page = await _statusFeed(
        'https://m.weibo.cn/feed/friends',
        cursor,
        force && scanned == 0,
        cookie: cookie ?? this.cookie(),
      );
      scanned++;
      for (final status in page.items) {
        final user = status.user;
        if (user == null) continue;
        if (uids.contains(user.id)) kept[status.id] = status;
      }
      final next = page.sinceId;
      if (next == null || next.isEmpty || next == cursor) {
        cursor = null;
        break;
      }
      cursor = next;
    }
    final items = kept.values.toList()
      ..sort(
        (a, b) => (int.tryParse(b.id) ?? 0).compareTo(int.tryParse(a.id) ?? 0),
      );
    final nextCursor = (cursor != null && cursor.isNotEmpty)
        ? SpecialFeedCursor(mode: 'friends', friends: cursor).encode()
        : null;
    return FeedPage(items, nextCursor, hasMore: nextCursor != null);
  }

  /// 特别关注名单：weibo.com 分组表里「特别关注」那一组，翻全多页名单。
  Future<Set<String>> _specialFollowUids(bool force) async {
    final fresh =
        DateTime.now().millisecondsSinceEpoch - _specialUidsAt <
        _specialUidsTtlMs;
    if (!force && fresh) return _specialUids;
    final ids = <String>{};
    String? gid;
    try {
      gid = await _specialGroupId(force: force);
    } on Object {
      gid = null;
    }
    if (gid != null && gid.isNotEmpty) {
      for (var page = 1; page <= _specialMembersMaxPages; page++) {
        try {
          final root = await _get(
            Api.url('https://m.weibo.cn/api/container/getIndex', {
              'containerid': '231093_-_selfgroupfollow_-_$gid',
              'page': '$page',
            }),
            cookie(),
            force: force && page == 1,
          );
          final before = ids.length;
          _collectUserIds(root, ids);
          if (ids.length == before) break;
        } on Object {
          break;
        }
      }
      if (ids.isEmpty) {
        try {
          final root = await Api.getDesktop(
            'https://weibo.com/ajax/feed/groupstimeline?list_id=$gid',
            _desktopCookieOrFallback(),
          );
          for (final item in root.arr('statuses') ?? const []) {
            final uid = jObj(item)?.obj('user')?.str('id') ?? '';
            if (uid.isNotEmpty) ids.add(uid);
          }
        } on Object {
          // 同上。
        }
      }
    }
    _specialUids = ids;
    _specialUidsAt = DateTime.now().millisecondsSinceEpoch;
    return ids;
  }

  Future<String?> _specialGroupId({bool force = false}) async {
    final fresh =
        DateTime.now().millisecondsSinceEpoch - _cachedSpecialGidAt <
        _followGroupsTtlMs;
    if (!force && fresh && _cachedSpecialGid != null) {
      return _cachedSpecialGid;
    }
    final root = await Api.getDesktop(
      Api.url('https://weibo.com/ajax/feed/allGroups', const {
        'is_new_segment': '1',
        'fetch_hot': '1',
      }),
      _desktopCookieOrFallback(),
    );
    String? found;
    for (final category in root.arr('groups') ?? const []) {
      final items = jObj(category)?.arr('group');
      if (items == null) continue;
      for (final item in items) {
        final o = jObj(item);
        if (o == null) continue;
        if (o.str('title') == '特别关注') {
          final gid = firstNonEmpty([o.str('gid'), o.str('id')]);
          if (gid.isNotEmpty) {
            found = gid;
            break;
          }
        }
      }
      if (found != null) break;
    }
    _cachedSpecialGid = found;
    _cachedSpecialGidAt = DateTime.now().millisecondsSinceEpoch;
    return found;
  }

  void _collectUserIds(Object? node, Set<String> into) {
    if (node is Map) {
      final o = jObj(node);
      if (o != null) {
        final uid = o.obj('user')?.str('id') ?? '';
        if (uid.isNotEmpty) into.add(uid);
        for (final entry in o.entries) {
          if (entry.key == 'user') continue;
          _collectUserIds(entry.value, into);
        }
      }
    } else if (node is List) {
      for (final item in node) {
        _collectUserIds(item, into);
      }
    }
  }

  Future<List<HotItem>> hot({
    HotBoard board = HotBoard.realtime,
    bool force = false,
  }) async {
    final cid =
        '106003type=25&t=3&disable_hot=1&filter_type=${board.filterType}';
    final root = await _get(
      Api.url('https://m.weibo.cn/api/container/getIndex', {
        'containerid': cid,
      }),
      cookie(),
      force: force,
    );
    return parseHotItems(root);
  }

  /// 搜索联想词：接口要 `X-XSRF-TOKEN` 与 cookie 配套，不带令牌只会回「请求失败」。
  Future<List<String>> suggest(String keyword) async {
    final url = Api.url('https://m.weibo.cn/api/search/suggest', {
      'keyword': keyword,
    });
    var activeCookie = cookie();
    if (activeCookie == null) return const [];
    var st = (await _configFor(activeCookie)).st;
    Map<String, dynamic>? data;
    for (var attempt = 0; attempt < 3; attempt++) {
      if (attempt > 0) {
        await Future<void>.delayed(const Duration(milliseconds: 150));
      }
      try {
        data = (await Api.getWithSt(url, activeCookie, st)).obj('data');
        if (data != null) break;
      } on ApiHttpException catch (e) {
        if (e.code != 432 || session != null) return const [];
        activeCookie = await _visitorFor(activeCookie);
        st = (await _configFor(activeCookie, force: true)).st;
      }
    }
    final arr = data?.arr('suggestion');
    if (arr == null) return const [];
    final out = <String>[];
    for (final item in arr) {
      final text = jObj(item)?.str('suggestion') ?? '';
      if (text.isNotEmpty && !out.contains(text)) out.add(text);
    }
    return out;
  }

  Future<SuperTopicPage> superTopic(
    String containerId, {
    String? sinceId,
  }) async {
    final id = superTopicId(containerId);
    if (id == null) throw ApiException('无效的超话地址');
    final cursor = (sinceId ?? '').isEmpty ? null : sinceId;
    if (cursor != null && !RegExp(r'^\d+$').hasMatch(cursor)) {
      throw ApiException('无效的超话翻页参数');
    }
    return superTopicTab(id, '${id}_-_feed', cursor: cursor);
  }

  Future<SuperTopicPage> superTopicTab(
    String baseContainerId,
    String tabContainerId, {
    String? cursor,
  }) async {
    final id = superTopicId(baseContainerId);
    if (id == null) throw ApiException('无效的超话地址');
    if (!hasSession()) throw ApiException('超话需要登录后查看', '-100');
    final trimmed = tabContainerId.trim();
    final tabId = trimmed.toLowerCase().startsWith(id)
        ? trimmed
        : '${id}_-_feed';
    final pageCursor = (cursor ?? '').isEmpty ? null : cursor;
    final int? pageNumber;
    if (pageCursor != null && pageCursor.startsWith('page:')) {
      final parsed = int.tryParse(pageCursor.substring(5));
      pageNumber = (parsed ?? 1) < 2 ? 2 : parsed;
      if (parsed == null) throw ApiException('无效的超话翻页参数');
    } else {
      pageNumber = null;
    }
    final params = <String, String?>{
      'containerid': tabId,
      if (pageNumber != null) 'page': '$pageNumber' else 'since_id': pageCursor,
    };
    final Map<String, dynamic> root;
    try {
      root = await _get(
        Api.url('https://m.weibo.cn/api/container/getIndex', params),
        _loginCookie(),
        force: true,
      );
    } on ApiHttpException catch (e) {
      if (e.code == 432) throw ApiException('超话需要登录后查看', '432');
      throw ApiException('超话加载失败（HTTP ${e.code}）');
    } on ApiException catch (e) {
      if (e.errno == '-100' || e.message == _guestBlocked) {
        throw ApiException('超话需要登录后查看', '-100');
      }
      throw ApiException('超话加载失败');
    }
    var page = tabId.toLowerCase() == '${id}_-_feed'
        ? parseSuperTopicPage(root, id)
        : parseSuperTopicPage(
            root,
            id,
            tabContainerId: tabId,
            currentPage: pageNumber ?? 1,
          );
    if (page.info.checkedIn) {
      _recordSuperTopicsCheckedIn([id]);
    } else if (isSuperTopicCheckedInToday(id)) {
      page = SuperTopicPage(
        info: page.info.copyWith(checkedIn: true),
        items: page.items,
        nextCursor: page.nextCursor,
        tabs: page.tabs,
      );
    }
    if (tabId.toLowerCase().endsWith('_-_video') && page.items.isNotEmpty) {
      return _hydrateSuperTopicVideos(page);
    }
    return page;
  }

  static const int _maxSuperTopicScanPages = 4;

  /// 超话内帖子搜索。
  ///
  /// 1. 优先用 `超话名超话 关键词` 走搜索接口（避免 `#xxx超话# 关键词` 误进 `231522`
  ///    空话题容器），剔除明确属于其他超话的串台结果，并把本超话精准命中排在前面；
  /// 2. 若第 1 页搜索没有命中目标超话的帖子（小众超话 / 刚发新帖 / 搜索全串台），
  ///    自动扫描本超话自身帖子流（最多 4 页）做本地关键词与时间过滤兜底；
  /// 3. 若仍为空，回退到中性结果或去掉「超话」后缀的宽泛检索（同样剔除其他超话帖）。
  Future<FeedPage> searchSuperTopicPosts(
    String containerId,
    String title,
    String query, {
    int page = 1,
    SearchSort sort = SearchSort.comprehensive,
    SearchFilter filter = SearchFilter.empty,
    bool force = true,
  }) async {
    final id = superTopicId(containerId);
    if (id == null) throw ApiException('无效的超话地址');
    final cleanKeyword = query.trim();
    final scoped = superTopicPostSearchQuery(title, cleanKeyword);
    if (scoped.isEmpty) {
      return const FeedPage([], null, hasMore: false);
    }

    final primary = await search(
      scoped,
      page: page,
      force: force,
      sort: sort,
      filter: filter,
    );
    final partitioned = partitionSuperTopicPosts(primary.items, id);
    final combined = <Status>[];
    final seen = <String>{};
    void addAll(Iterable<Status> list) {
      for (final item in list) {
        if (item.id.isEmpty || seen.add(item.id)) combined.add(item);
      }
    }

    addAll(partitioned.exact);

    var usedLocalFeed = false;
    if (page == 1 && combined.isEmpty && hasSession()) {
      final scanned = await _scanSuperTopicFeed(
        id,
        keyword: cleanKeyword,
        sort: sort,
        filter: filter,
      );
      if (scanned.isNotEmpty) {
        addAll(scanned);
        usedLocalFeed = true;
      }
    }

    if (combined.isEmpty) {
      addAll(partitioned.neutral);
    } else if (!usedLocalFeed && partitioned.exact.length < 3) {
      addAll(partitioned.neutral);
    }

    if (page == 1 && combined.isEmpty) {
      final baseTitle = cleanSuperTopicTitle(title);
      final broadQuery = baseTitle.isEmpty
          ? cleanKeyword
          : '$baseTitle $cleanKeyword';
      if (broadQuery != scoped) {
        try {
          final fallback = await search(
            broadQuery,
            page: 1,
            force: force,
            sort: sort,
            filter: filter,
          );
          final fbPart = partitionSuperTopicPosts(fallback.items, id);
          addAll(fbPart.exact);
          if (combined.isEmpty) addAll(fbPart.neutral);
          return FeedPage(
            combined,
            combined.isNotEmpty ? fallback.sinceId : null,
            hasMore: combined.isNotEmpty && (fallback.hasMore ?? false),
          );
        } on Object {
          // 宽泛检索失败时静默保持空结果。
        }
      }
    }

    final hasMore = primary.items.isNotEmpty
        ? (primary.hasMore ?? true)
        : false;
    return FeedPage(
      combined,
      hasMore ? primary.sinceId : null,
      hasMore: hasMore,
    );
  }

  Future<List<Status>> _scanSuperTopicFeed(
    String containerId, {
    required String keyword,
    required SearchSort sort,
    required SearchFilter filter,
  }) async {
    var tabId = switch (sort) {
      SearchSort.latest => '${containerId}_-_sort_time',
      SearchSort.hot => '${containerId}_-_recommend',
      SearchSort.comprehensive => '${containerId}_-_feed',
    };
    final matched = <Status>[];
    final seen = <String>{};
    String? cursor;
    for (var i = 0; i < _maxSuperTopicScanPages; i++) {
      SuperTopicPage page;
      try {
        page = await superTopicTab(containerId, tabId, cursor: cursor);
      } on Object {
        if (i == 0 && tabId != '${containerId}_-_feed') {
          tabId = '${containerId}_-_feed';
          try {
            page = await superTopicTab(containerId, tabId);
          } on Object {
            break;
          }
        } else {
          break;
        }
      }
      if (page.items.isEmpty) break;
      var allBeforeStart = filter.hasTimeFilter;
      for (final status in page.items) {
        if (status.id.isNotEmpty && !seen.add(status.id)) continue;
        if (filter.hasTimeFilter && !status.isTop) {
          if (!isStatusBeforeTimeStart(status, filter)) {
            allBeforeStart = false;
          }
        }
        if (!statusMatchesSuperTopicKeyword(status, keyword)) continue;
        if (!filter.matches(status)) continue;
        matched.add(status);
      }
      final next = page.nextCursor;
      if (next == null || next.isEmpty || next == cursor) break;
      if (sort == SearchSort.latest &&
          filter.hasTimeFilter &&
          allBeforeStart) {
        break;
      }
      cursor = next;
    }
    return matched;
  }

  /// 当前账号今日（北京时间）是否已在本地确认签到过该超话。
  bool isSuperTopicCheckedInToday(String containerId) {
    final id = normalizedSuperTopicId(containerId);
    if (id == null) return false;
    return _todayCheckedInSuperTopics().contains(id);
  }

  Set<String> _todayCheckedInSuperTopics() {
    final uid = session?.uid ?? '';
    if (uid.isEmpty) return const <String>{};
    final dateKey = beijingDateKey();
    final key = '$uid:$dateKey';
    if (_superTopicCheckInKey != key) {
      _superTopicCheckInKey = key;
      _checkedInSuperTopics = store.checkedInSuperTopics(uid, dateKey);
    }
    return _checkedInSuperTopics;
  }

  void _recordSuperTopicsCheckedIn(
    Iterable<String> containerIds, {
    bool notify = false,
  }) {
    final uid = session?.uid ?? '';
    if (uid.isEmpty) return;
    final clean = <String>[
      for (final raw in containerIds) ?normalizedSuperTopicId(raw),
    ];
    if (clean.isEmpty) return;
    final dateKey = beijingDateKey();
    final current = _todayCheckedInSuperTopics();
    final before = current.length;
    current.addAll(clean);
    store.markSuperTopicsCheckedIn(uid, clean, dateKey);
    if (notify || current.length != before) {
      superTopicCheckInVersion++;
      if (notify) _notify();
    }
  }

  SuperTopicListPage _syncFollowedSuperTopicCheckIns(SuperTopicListPage page) {
    final signed = <String>[
      for (final item in page.items)
        if (item.checkedIn == true) item.containerId,
    ];
    if (signed.isNotEmpty) {
      _recordSuperTopicsCheckedIn(signed);
    }
    final today = _todayCheckedInSuperTopics();
    if (today.isEmpty) return page;
    final items = [
      for (final item in page.items)
        item.checkedIn != true && today.contains(item.containerId)
            ? item.copyWith(checkedIn: true)
            : item,
    ];
    return SuperTopicListPage(items: items, nextCursor: page.nextCursor);
  }

  /// 超话签到：走 `weibo.com/p/aj/general/button` 代理调用 `i.huati.weibo.com/aj/super/checkin`。
  ///
  /// 首次缺少或过期 `XSRF-TOKEN` 时自动预热一次 `weibo.com/` 再重试，与在线收藏同一套路。
  Future<SuperTopicCheckInResult> checkInSuperTopic(String containerId) async {
    final id = superTopicId(containerId);
    if (id == null) throw ApiException('无效的超话地址');
    if (!hasSession()) throw ApiException(_loginRequired);

    var warmed = _desktopXsrf().isNotEmpty;
    if (!warmed) {
      await _warmDesktopXsrf(_desktopCookie());
      warmed = true;
    }

    while (true) {
      try {
        final target = Api.url(_superTopicCheckInUrl, {
          'ajwvr': '6',
          'api': _superTopicCheckInApi,
          'texta': '签到',
          'textb': '已签到',
          'status': '0',
          'id': id,
          'location': 'page_100808_super_index',
          'timezone': 'GMT+0800',
          'lang': 'zh-cn',
          'plat': 'Win32',
          'ua': Api.desktopUa,
          'screen': '1920*1080',
          '__rnd': '${DateTime.now().millisecondsSinceEpoch}',
        });
        final root = await Api.getDesktop(
          target,
          _desktopCookie(),
          referer: 'https://weibo.com/p/$id/super_index',
          xsrfToken: _desktopXsrf(),
          origin: 'https://weibo.com',
        );
        final result = parseSuperTopicCheckIn(root, id);
        _recordSuperTopicsCheckedIn([id], notify: true);
        Api.cache?.invalidate(
          Api.url('https://m.weibo.cn/api/container/getIndex', {
            'containerid': '100803_-_followsuper',
          }),
          cookie(),
        );
        return result;
      } on ApiHttpException catch (e) {
        if (!warmed && (e.code == 400 || e.code == 403)) {
          warmed = true;
          await _warmDesktopXsrf(_desktopCookie());
          continue;
        }
        final decoded = _decodeBody(e.body);
        throw ApiException(
          _firstNonEmpty([
            decoded?.str('msg') ?? '',
            decoded?.str('message') ?? '',
            '签到失败（HTTP ${e.code}）',
          ]),
        );
      } on ApiException catch (e) {
        if (e.message == '响应不是 JSON') {
          if (!warmed) {
            warmed = true;
            await _warmDesktopXsrf(_desktopCookie());
            continue;
          }
          throw ApiException('签到失败，请重新登录微博账号后再试');
        }
        rethrow;
      }
    }
  }

  /// 关注 / 取消关注超话。
  ///
  /// 走桌面端 `/ajax_proxy/chaohua/page/follow|unfollow` 表单（`page_id`）。
  /// 关注成功 `code == 100000`，取关成功 `code == 10000`；返回最终是否关注。
  Future<bool> setSuperTopicFollow(
    String containerId, {
    required bool follow,
  }) async {
    final id = superTopicId(containerId);
    if (id == null) throw ApiException('无效的超话地址');
    if (!hasSession()) throw ApiException(_loginRequired);
    var xsrf = _desktopXsrf();
    if (xsrf.isEmpty) {
      await _warmDesktopXsrf(_desktopCookie());
      xsrf = _desktopXsrf();
    }
    final Map<String, dynamic> root;
    try {
      root = await Api.postDesktopForm(
        'https://weibo.com${follow ? '/ajax_proxy/chaohua/page/follow' : '/ajax_proxy/chaohua/page/unfollow'}',
        {'page_id': id},
        cookie: _desktopCookie(),
        xsrfToken: xsrf.isEmpty ? null : xsrf,
        referer: 'https://weibo.com/p/$id/super_index',
      );
    } on ApiHttpException catch (e) {
      if (e.code == 432) {
        throw ApiException(
          '微博触发风控拦截或登录凭证受限（HTTP 432），请重试或重新登录',
          '432',
        );
      }
      if (e.code == 401 || e.code == 403) {
        throw ApiException('登录态已失效，请重新登录（HTTP ${e.code}）', '${e.code}');
      }
      throw ApiException(
        '${follow ? '关注' : '取消关注'}超话失败（HTTP ${e.code}）',
        '${e.code}',
      );
    }
    final actual = parseSuperTopicFollowMutation(root, follow: follow);
    if (actual != follow) {
      throw ApiException(follow ? '关注超话失败' : '取消关注超话失败');
    }
    Api.cache?.invalidate(
      Api.url('https://m.weibo.cn/api/container/getIndex', {
        'containerid': '100803_-_followsuper',
      }),
      cookie(),
    );
    _notify();
    return actual;
  }

  /// 超话「视频」流的卡片缺头图与可播放地址，按 mid 并发补全完整微博。
  Future<SuperTopicPage> _hydrateSuperTopicVideos(SuperTopicPage page) async {
    final hydrated = <Status>[];
    for (var i = 0; i < page.items.length; i += 6) {
      final slice = page.items.skip(i).take(6);
      final results = await Future.wait([
        for (final item in slice)
          () async {
            if (item.video != null && (item.user?.avatar ?? '').isNotEmpty) {
              return item;
            }
            try {
              return await detail(item.id) ?? item;
            } on Object {
              return item;
            }
          }(),
      ]);
      hydrated.addAll(results);
    }
    return SuperTopicPage(
      info: page.info,
      items: hydrated,
      nextCursor: page.nextCursor,
      tabs: page.tabs,
    );
  }

  /// 我关注的超话列表：优先 m.weibo.cn 容器 `100803_-_followsuper`，
  /// 首页为空或失败时回退到桌面端 `ajax/profile/topicContent`。
  Future<SuperTopicListPage> followedSuperTopics({
    String? cursor,
    bool force = false,
  }) async {
    if (!hasSession()) throw ApiException('超话需要登录后查看', '-100');
    final trimmed = (cursor ?? '').trim();
    if (trimmed.startsWith('desktop:')) {
      final page = int.tryParse(trimmed.substring('desktop:'.length)) ?? 2;
      return _followedSuperTopicsDesktop(page: page);
    }
    final int? pageNumber = trimmed.startsWith('page:')
        ? (int.tryParse(trimmed.substring('page:'.length)) ?? 2)
        : null;
    final params = <String, String?>{
      'containerid': '100803_-_followsuper',
      if (pageNumber != null)
        'page': '$pageNumber'
      else if (trimmed.isNotEmpty)
        'since_id': trimmed,
    };
    try {
      final root = await _get(
        Api.url('https://m.weibo.cn/api/container/getIndex', params),
        _loginCookie(),
        force: force,
      );
      final parsed = _syncFollowedSuperTopicCheckIns(
        parseSuperTopicList(
          root,
          currentPage: pageNumber ?? 1,
          followedOnly: true,
        ),
      );
      if (parsed.items.isNotEmpty || trimmed.isNotEmpty) return parsed;
    } on ApiException catch (e) {
      if (e.errno == '-100' || e.errno == '432') rethrow;
      if (trimmed.isNotEmpty) rethrow;
    } on Object {
      if (trimmed.isNotEmpty) rethrow;
    }
    return _followedSuperTopicsDesktop(page: 1);
  }

  Future<SuperTopicListPage> _followedSuperTopicsDesktop({
    required int page,
  }) async {
    final root = await Api.getDesktop(
      Api.url('https://weibo.com/ajax/profile/topicContent', {
        'tabid': '231093_-_chaohua',
        'page': '$page',
      }),
      _loginCookie(),
    );
    final parsed = _syncFollowedSuperTopicCheckIns(
      parseSuperTopicList(root, currentPage: page),
    );
    final next = parsed.nextCursor != null ? 'desktop:${page + 1}' : null;
    return SuperTopicListPage(items: parsed.items, nextCursor: next);
  }

  /// 超话广场 / 热门超话。
  Future<SuperTopicListPage> hotSuperTopics({
    String? cursor,
    bool force = false,
  }) async {
    final trimmed = (cursor ?? '').trim();
    final int? pageNumber = trimmed.startsWith('page:')
        ? (int.tryParse(trimmed.substring('page:'.length)) ?? 2)
        : null;
    const candidates = ['100803_-_page_hot_list', '100803'];
    Object? lastError;
    for (final cid in candidates) {
      final params = <String, String?>{
        'containerid': cid,
        if (pageNumber != null)
          'page': '$pageNumber'
        else if (trimmed.isNotEmpty)
          'since_id': trimmed,
      };
      try {
        final root = await _get(
          Api.url('https://m.weibo.cn/api/container/getIndex', params),
          cookie(),
          force: force,
        );
        final parsed = parseSuperTopicList(root, currentPage: pageNumber ?? 1);
        if (parsed.items.isNotEmpty) return parsed;
      } on Object catch (e) {
        lastError = e;
      }
      if (trimmed.isNotEmpty) break;
    }
    if (lastError != null) throw lastError;
    return const SuperTopicListPage(items: []);
  }

  Future<List<TopicItem>> searchSuperTopics(String query) async {
    if (!hasSession()) throw ApiException('超话需要登录后查看', '-100');
    try {
      final topics = await _searchIndex(
        '100103type=1&q=$query',
        page: 1,
        force: true,
        parse: parseSuperTopicSearch,
      );
      final out = <TopicItem>[];
      for (final topic in topics) {
        if (topic.title == '超话') {
          final id = topic.containerId;
          if (id == null) throw ApiException('超话身份缺失');
          final page = await superTopic(id);
          out.add(
            TopicItem(
              title: page.info.title,
              desc1: topic.desc1,
              desc2: topic.desc2,
              scheme: topic.scheme,
              containerId: topic.containerId,
              avatar: topic.avatar.isNotEmpty ? topic.avatar : page.info.avatar,
            ),
          );
        } else {
          out.add(topic);
        }
      }
      return out;
    } on ApiHttpException catch (e) {
      if (e.code == 432) throw ApiException('超话需要登录后查看', '432');
      throw ApiException('超话搜索失败（HTTP ${e.code}）');
    } on ApiException catch (e) {
      if (e.errno == '432') throw ApiException('超话需要登录后查看', '432');
      if (e.errno == '-100' || e.message == _guestBlocked) {
        throw ApiException('超话需要登录后查看', '-100');
      }
      throw ApiException('超话搜索失败');
    }
  }

  /// 发现页推荐博文流（官方版 Discover 热门 / 频道推荐）。
  Future<FeedPage> discoverFeed(
    DiscoverChannel channel, {
    String? sinceId,
    bool force = false,
  }) => container(channel.containerId, sinceId: sinceId, force: force);

  Future<Status?> _hydrateSearchMid(String mid) {
    final fetcher = _customDetailFetcher;
    if (fetcher != null) return fetcher(mid);
    return detail(mid);
  }

  /// 全站按时间窗检索：走 `https://s.weibo.com/weibo`（真正生效的 `timescope` 服务端过滤），
  /// 提取结果 `mid` 后并发拉取完整微博详情；若未登录或被跳转登录页返回 null 供上层回退。
  Future<FeedPage?> _searchSWeiboByTime(
    String query, {
    required int page,
    required SearchSort sort,
    required SearchFilter filter,
  }) async {
    final params = buildSWeiboSearchParams(
      query,
      page: page,
      sort: sort,
      filter: filter,
    );
    final target = Api.url('https://s.weibo.com/weibo', params);
    final String html;
    try {
      html = await _sWeiboHtmlFetcher(target, _desktopCookie());
    } on Object {
      return null;
    }
    final parsed = parseSWeiboSearchHtml(html);
    if (parsed.requiresLogin) return null;
    if (parsed.mids.isEmpty) {
      return const FeedPage([], null, hasMore: false);
    }
    final hydrated = <Status>[];
    for (var i = 0; i < parsed.mids.length; i += 5) {
      final batch = parsed.mids.skip(i).take(5);
      final results = await Future.wait<Status?>([
        for (final mid in batch)
          _hydrateSearchMid(mid).catchError((_) => null),
      ]);
      for (final item in results) {
        if (item == null) continue;
        if (filter.matches(item)) hydrated.add(item);
      }
    }
    return FeedPage(
      hydrated,
      parsed.hasMore ? '${page + 1}' : null,
      hasMore: parsed.hasMore,
    );
  }

  Future<FeedPage> search(
    String query, {
    int page = 1,
    bool force = true,
    SearchSort sort = SearchSort.comprehensive,
    SearchFilter filter = SearchFilter.empty,
  }) async {
    if (filter.hasTimeFilter && hasSession()) {
      final byTime = await _searchSWeiboByTime(
        query,
        page: page,
        sort: sort,
        filter: filter,
      );
      if (byTime != null) return byTime;
    }
    final filterParams = filter.toQueryParams();
    final cidParts = <String>[
      '100103type=${sort.type}',
      'q=$query',
      if (filter.userScope == SearchUserScope.following) 't=1',
    ];
    final cid = cidParts.join('&');
    final res = await container(
      cid,
      extra: {if (page > 1) 'page': '$page', ...filterParams},
      force: force,
    );
    if (filter.isEmpty) return res;
    final filtered = [
      for (final s in res.items)
        if (filter.matches(s)) s,
    ];
    return FeedPage(
      filtered,
      res.sinceId,
      hasMore: res.hasMore ?? res.items.isNotEmpty,
    );
  }

  Future<FeedPage> topicChannelFeed(
    String query,
    TopicChannel channel, {
    String? cursor,
    bool force = false,
  }) async {
    final page = math.max(1, int.tryParse(cursor ?? '') ?? 1);
    final cid = '100103type=${channel.type}&q=$query';
    final res = await container(
      cid,
      extra: page > 1 ? {'page': '$page'} : const {},
      force: force,
    );
    return FeedPage(res.items, res.items.isNotEmpty ? '${page + 1}' : null);
  }

  Future<List<User>> searchUsers(
    String query, {
    int page = 1,
    bool force = true,
  }) => _searchIndex(
    '100103type=3&q=$query&t=0',
    page: page,
    force: force,
    parse: parseUserCards,
  );

  Future<List<TopicItem>> searchTopics(
    String query, {
    int page = 1,
    bool force = true,
  }) => _searchIndex(
    '100103type=38&q=$query&t=0',
    page: page,
    force: force,
    parse: parseTopicCards,
  );

  Future<List<T>> _searchIndex<T>(
    String cid, {
    required int page,
    required bool force,
    required List<T> Function(Map<String, dynamic>?) parse,
  }) async {
    final root = await _get(
      Api.url('https://m.weibo.cn/api/container/getIndex', {
        'containerid': cid,
        'page_type': 'searchall',
        'page': '${math.max(1, page)}',
      }),
      cookie(),
      force: force,
    );
    final items = parse(root);
    if (items.isEmpty && root.intOf('ok', 1) != 1) {
      final message = root.str('msg', '搜索失败');
      if (message.contains('还没有内容') || message.contains('暂无')) {
        return const [];
      }
      throw ApiException(message);
    }
    return items;
  }

  Future<Status?> detail(String id, {bool force = false}) async {
    final root = await _get(
      Api.url('https://m.weibo.cn/statuses/show', {'id': id}),
      cookie(),
      force: force,
    );
    final parsed = Status.from(root.obj('data'));
    if (parsed == null) return null;
    final favorited = isFavorited(id);
    final withFavorite = parsed.favorited == favorited
        ? parsed
        : parsed.copyWith(favorited: favorited);
    return applyLikeState(withFavorite);
  }

  /// 桌面端微博详情（`weibo.com/ajax/statuses/show`）：与分组流 `groupstimeline` 同源，
  /// 包含 `playback_list` 多清晰度实时签名 HTTPS 视频流。
  Future<Status?> detailDesktop(String id) async {
    final cleanId = id.trim();
    if (cleanId.isEmpty) return null;
    final target = Api.url('https://weibo.com/ajax/statuses/show', {
      'id': cleanId,
    });
    final loggedIn = hasSession();
    var warmed = !loggedIn || _desktopXsrf().isNotEmpty;
    while (true) {
      String? cookieHeader;
      String? xsrf;
      if (loggedIn) {
        cookieHeader = _desktopCookieOrFallback();
        final token = _desktopXsrf();
        xsrf = token.isEmpty ? null : token;
      } else {
        cookieHeader = cookie();
        if (cookieHeader == null || cookieHeader.isEmpty) {
          cookieHeader = await _visitorFor(null);
        }
      }
      try {
        final root = await Api.getDesktop(
          target,
          cookieHeader,
          xsrfToken: xsrf,
        );
        if (root.has('ok') && root.intOf('ok', 1) != 1) return null;
        final payload = root.obj('data') ?? root;
        final parsed = Status.from(payload);
        if (parsed == null) return null;
        final favorited = isFavorited(cleanId);
        final withFavorite = parsed.favorited == favorited
            ? parsed
            : parsed.copyWith(favorited: favorited);
        return applyLikeState(withFavorite);
      } on ApiHttpException catch (e) {
        if (loggedIn && !warmed && (e.code == 400 || e.code == 403)) {
          warmed = true;
          try {
            await _warmDesktopXsrf(_desktopCookie());
          } on Object {
            return null;
          }
          continue;
        }
        return null;
      } on Object {
        return null;
      }
    }
  }

  /// 为视频播放与下载回源刷新新鲜签名流：移动端 `statuses/show` 与桌面端
  /// `weibo.com/ajax/statuses/show` 双源互备，保证分组页多清晰度与好友圈/移动端视频
  /// 都能快速拿到未过期的可播直链。
  Future<Status?> refreshStatusForVideo(
    String id, {
    bool preferDesktop = false,
  }) async {
    final cleanId = id.trim();
    if (cleanId.isEmpty) return null;

    bool hasFreshVideo(Status? s) {
      if (s == null) return false;
      final vids = [...s.videos, ...?s.retweeted?.videos];
      return vids.any((v) => v.url.isNotEmpty && !isMediaUrlExpired(v.url));
    }

    Future<Status?> tryMobile() async {
      try {
        return await detail(cleanId, force: true);
      } on Object {
        return null;
      }
    }

    Future<Status?> tryDesktop() => detailDesktop(cleanId);

    final first = preferDesktop ? await tryDesktop() : await tryMobile();
    if (hasFreshVideo(first)) return first;
    final second = preferDesktop ? await tryMobile() : await tryDesktop();
    if (hasFreshVideo(second)) return second;
    return first ?? second;
  }

  Future<List<EditVersion>> editHistory(String mid, {int page = 1}) async {
    final result = await editHistoryPage(mid, page: page);
    return result.versions;
  }

  /// 分页拉取一条微博的编辑历史（`weibo.com/ajax/statuses/editHistory`）。
  ///
  /// 登录态下走桌面端 cookie 与 `XSRF-TOKEN`，首次缺令牌被 400/403 或非 JSON 拦下时
  /// 自动预热一次 `weibo.com/` 再重试；未登录时尝试访客态，被拒则返回明确提示。
  Future<EditHistoryPageData> editHistoryPage(
    String mid, {
    int page = 1,
    int loadedBefore = 0,
  }) async {
    if (mid.isEmpty) {
      return const EditHistoryPageData(versions: [], total: 0);
    }
    final target = Api.url('https://weibo.com/ajax/statuses/editHistory', {
      'mid': mid,
      'page': '${math.max(1, page)}',
    });
    final loggedIn = hasSession();
    var warmed = !loggedIn || _desktopXsrf().isNotEmpty;
    while (true) {
      String cookieHeader;
      String? xsrf;
      if (loggedIn) {
        cookieHeader = _desktopCookie();
        final token = _desktopXsrf();
        xsrf = token.isEmpty ? null : token;
      } else {
        cookieHeader = cookie() ?? '';
        if (cookieHeader.isEmpty) {
          cookieHeader = await _visitorFor(null);
        }
      }
      try {
        final root = await Api.getDesktop(
          target,
          cookieHeader,
          xsrfToken: xsrf,
        );
        final parsed = parseEditHistoryPage(root, loadedBefore: loadedBefore);
        if (parsed.error != null) {
          throw ApiException(parsed.error!);
        }
        return parsed;
      } on ApiHttpException catch (e) {
        if (loggedIn && !warmed && (e.code == 400 || e.code == 403)) {
          warmed = true;
          await _warmDesktopXsrf(_desktopCookie());
          continue;
        }
        final decoded = _decodeBody(e.body);
        final msg = _firstNonEmpty([
          decoded?.str('message') ?? '',
          decoded?.str('msg') ?? '',
        ]);
        if (msg.isNotEmpty) throw ApiException(msg);
        if (!loggedIn && (e.code == 403 || e.code == 432)) {
          throw ApiException('查看编辑历史需要登录后再试');
        }
        rethrow;
      } on ApiException catch (e) {
        if (loggedIn && !warmed && e.message == '响应不是 JSON') {
          warmed = true;
          await _warmDesktopXsrf(_desktopCookie());
          continue;
        }
        if (!loggedIn && e.message == '响应不是 JSON') {
          throw ApiException('查看编辑历史需要登录后再试');
        }
        rethrow;
      }
    }
  }

  Future<String> resolveShortUrl(String url) async {
    try {
      return await Api.resolveRedirect(url, cookie());
    } on Object {
      return url;
    }
  }

  Future<String?> resolveStatusVoteId(String statusId, String textHtml) async {
    final cached = _statusVoteIdCache[statusId];
    if (cached != null) return cached;
    final short = RegExp(r'https?://t\.cn/[a-zA-Z0-9]+').firstMatch(textHtml);
    if (short != null) {
      final redirected = await resolveShortUrl(short.group(0)!);
      final vid = extractVoteId(redirected);
      if (vid != null) {
        _statusVoteIdCache[statusId] = vid;
        return vid;
      }
    }
    String? resolved;
    try {
      final root = await Api.getDesktop(
        'https://weibo.com/ajax/statuses/show?id=$statusId',
        cookie(),
      );
      final page = root.obj('page_info');
      final voteObj = page?.obj('card_info')?.obj('vote_object');
      resolved = voteObj?.str('id') ?? extractVoteId(page?.str('page_url'));
      resolved ??= extractVoteIdFromUrlStruct(root.arr('url_struct'));
      if (resolved != null && resolved.isEmpty) resolved = null;
    } on Object {
      resolved = null;
    }
    if (resolved != null) _statusVoteIdCache[statusId] = resolved;
    return resolved;
  }

  Future<VoteInfo> fetchVote(String voteId, {bool force = false}) async {
    if (!force) {
      final cached = _voteCache[voteId];
      if (cached != null) return cached;
    }
    final html = await Api.getHtml(
      'https://vote.weibo.com/h5/index/index?vote_id=$voteId',
      cookie(),
    );
    final match = RegExp(
      r"window\.__DATA__\s*=\s*(\{.*?\})\s*\|\|\s*''\s*;",
      dotAll: true,
    ).firstMatch(html);
    if (match == null) throw ApiException('无法解析投票页面数据');
    Map<String, dynamic> root;
    try {
      final decoded = jsonDecode(match[1]!);
      if (decoded is! Map) throw const FormatException();
      root = {for (final e in decoded.entries) e.key.toString(): e.value};
    } on Object {
      throw ApiException('投票数据格式错误');
    }
    final sk = root.str('sk');
    final vi = root.obj('vote_info');
    if (vi == null) throw ApiException('未找到投票信息');
    final parsed = parseVoteInfoJson(voteId, sk, vi);
    _voteCache[voteId] = parsed;
    return parsed;
  }

  Future<VoteInfo> castVote(
    String voteId,
    List<String> optionIds,
    String sk,
  ) async {
    if (optionIds.isEmpty) throw ApiException('请选择投票选项');
    final cookie = _loginCookie();
    final root = await Api.postVote(
      'https://vote.weibo.com/vote/h5/aj/vote/index',
      {'vote_id': voteId, 'vote_optionids': optionIds.join(','), 'sk': sk},
      cookie: cookie,
      referer: 'https://vote.weibo.com/h5/index/index?vote_id=$voteId',
    );
    final code = root.intOf('code');
    if (code != 1) {
      throw ApiException(_firstNonEmpty([root.str('msg'), '投票失败 ($code)']));
    }
    final vi = root.obj('data')?.obj('vote_info');
    if (vi != null) {
      final parsed = parseVoteInfoJson(voteId, sk, vi);
      _voteCache[voteId] = parsed;
      return parsed;
    }
    return fetchVote(voteId, force: true);
  }

  Future<VoteInfo> uncastVote(String voteId, String sk) async {
    final cookie = _loginCookie();
    final root = await Api.postVote(
      'https://vote.weibo.com/vote/h5/aj/cancelvote/index',
      {'vote_id': voteId, 'sk': sk},
      cookie: cookie,
      referer: 'https://vote.weibo.com/h5/index/index?vote_id=$voteId',
    );
    final code = root.intOf('code');
    if (code != 1) {
      throw ApiException(_firstNonEmpty([root.str('msg'), '取消投票失败 ($code)']));
    }
    final vi = root.obj('data')?.obj('vote_info');
    if (vi != null) {
      final parsed = parseVoteInfoJson(voteId, sk, vi);
      _voteCache[voteId] = parsed;
      return parsed;
    }
    return fetchVote(voteId, force: true);
  }

  static const _buildCommentsUrl =
      'https://weibo.com/ajax/statuses/buildComments';

  Future<CommentPage> comments(
    String id, {
    required String mid,
    String uid = '',
    CommentSort sort = CommentSort.hot,
    String? maxId,
    int maxIdType = 0,
    int page = 1,
    bool force = false,
  }) async {
    final targetId = mid.isEmpty ? id : mid;
    if (sort == CommentSort.time) {
      final hasCursor = maxId != null && maxId.isNotEmpty;
      // 只有已经在旧版页码流翻页（page > 1 且无游标）时留在旧接口；
      // 首屏与游标翻页统一优先走 `buildComments?flow=1`：按时间倒序且保留完整
      // 楼中楼（`comments[]`、`total_number`）与铁粉标识（`fansIcon`）。
      if (page <= 1 || hasCursor) {
        try {
          return await _desktopBuildComments(
            id: targetId,
            uid: uid,
            flow: 1,
            maxId: hasCursor ? maxId : null,
            maxIdType: maxIdType,
            fetchLevel: 0,
          );
        } on Object {
          if (hasCursor) rethrow;
          // 首屏桌面接口受阻时平滑回退到移动端旧接口。
        }
      }
      return _legacyTimeComments(id, page: page, force: force);
    }
    final params = <String, String?>{
      'id': id,
      'mid': targetId,
      if (maxId == null || maxId.isEmpty)
        'max_id_type': '0'
      else ...{
        'max_id': maxId,
        'max_id_type': '$maxIdType',
      },
    };
    final root = await _get(
      Api.url('https://m.weibo.cn/comments/hotflow', params),
      cookie(),
      force: force,
    );
    final data = root.obj('data');
    if (data == null) return const CommentPage([], '', 0);
    final items = <Comment>[];
    for (final item in data.arr('data') ?? const []) {
      final comment = Comment.from(jObj(item));
      if (comment != null) items.add(comment);
    }
    return CommentPage(
      items,
      _nextCursor(data.str('max_id')),
      data.intOf('max_id_type'),
    );
  }

  Future<CommentPage> _legacyTimeComments(
    String id, {
    required int page,
    required bool force,
  }) async {
    final root = await _get(
      Api.url('https://m.weibo.cn/api/comments/show', {
        'id': id,
        'page': '${math.max(1, page)}',
      }),
      cookie(),
      force: force,
    );
    final data = root.obj('data');
    if (data == null) return const CommentPage([], '', 0);
    final items = <Comment>[];
    for (final item in data.arr('data') ?? const []) {
      final comment = Comment.from(jObj(item));
      if (comment != null) items.add(comment);
    }
    final last = data.intOf('max');
    return CommentPage(
      items,
      '',
      0,
      items.isNotEmpty && page < last ? page + 1 : 0,
    );
  }

  /// 构造桌面端 `buildComments` 请求参数（一级评论与楼中楼共用）。
  /// `flow=0` 按热度、`flow=1` 按时间。
  static Map<String, String?> buildDesktopCommentsParams({
    required String id,
    String uid = '',
    int flow = 1,
    String? maxId,
    int maxIdType = 0,
    required int fetchLevel,
  }) => <String, String?>{
    'flow': '$flow',
    'is_reload': '1',
    'id': id,
    'is_show_bulletin': '2',
    'is_mix': fetchLevel > 0 ? '1' : '0',
    'count': '20',
    'fetch_level': '$fetchLevel',
    if (uid.isNotEmpty) 'uid': uid,
    if (maxId != null && maxId.isNotEmpty) ...{
      'max_id': maxId,
      'max_id_type': '$maxIdType',
    } else if (fetchLevel > 0)
      'max_id': '0',
  };

  Future<CommentPage> _desktopBuildComments({
    required String id,
    String uid = '',
    int flow = 1,
    String? maxId,
    int maxIdType = 0,
    required int fetchLevel,
    String cursorPrefix = '',
  }) async {
    final params = buildDesktopCommentsParams(
      id: id,
      uid: uid,
      flow: flow,
      maxId: maxId,
      maxIdType: maxIdType,
      fetchLevel: fetchLevel,
    );
    final target = Api.url(_buildCommentsUrl, params);
    final loggedIn = hasSession();
    var warmed = !loggedIn;
    for (var attempt = 0; attempt < 2; attempt++) {
      String cookieHeader;
      String? xsrf;
      if (loggedIn) {
        cookieHeader = _desktopCookie();
        final token = _desktopXsrf();
        xsrf = token.isEmpty ? null : token;
      } else {
        cookieHeader = cookie() ?? '';
        if (cookieHeader.isEmpty) {
          cookieHeader = await _visitorFor(null);
        }
      }
      try {
        final root = await Api.getDesktop(
          target,
          cookieHeader,
          xsrfToken: xsrf,
        );
        if (root.intOf('ok', 0) == 1) {
          return parseBuildCommentsPage(
            root,
            depth: fetchLevel > 0 ? 1 : 0,
            cursorPrefix: cursorPrefix,
          );
        }
        if (loggedIn && !warmed) {
          warmed = true;
          await _warmDesktopXsrf(cookieHeader);
          continue;
        }
        throw ApiException(
          _firstNonEmpty([root.str('msg'), root.str('message'), '评论加载失败']),
        );
      } on ApiHttpException catch (e) {
        if (loggedIn && !warmed && (e.code == 400 || e.code == 403)) {
          warmed = true;
          await _warmDesktopXsrf(cookieHeader);
          continue;
        }
        rethrow;
      } on ApiException catch (e) {
        if (loggedIn && !warmed && e.message == '响应不是 JSON') {
          warmed = true;
          await _warmDesktopXsrf(cookieHeader);
          continue;
        }
        rethrow;
      }
    }
    throw ApiException('评论加载失败');
  }

  /// 楼中楼：优先走桌面端 `buildComments?fetch_level=1`（支持 `flow=0` 按热度 /
  /// `flow=1` 按时间，且完整返回 `reply_comment` 父评论链供线程式评论区还原多级对话树，
  /// 支持登录与访客态）；首屏为空或失败时平滑回退移动端 `comments/hotFlowChild`。
  Future<CommentPage> commentReplies(
    String cid, {
    String uid = '',
    CommentSort sort = CommentSort.time,
    String? maxId,
    int maxIdType = 0,
    bool force = false,
  }) async {
    final trimmed = (maxId ?? '').trim();
    if (trimmed.startsWith('mobile:')) {
      final page = await _mobileHotFlowChild(
        cid,
        maxId: trimmed.substring('mobile:'.length),
        maxIdType: maxIdType,
        force: force,
      );
      return _sortMobileFallbackReplies(page, sort);
    }
    final isFirstPage = trimmed.isEmpty || trimmed == '0';
    final isDesktopCursor = trimmed.startsWith('desktop:');
    if (isFirstPage || isDesktopCursor) {
      try {
        final page = await _desktopBuildComments(
          id: cid,
          uid: uid,
          flow: sort == CommentSort.hot ? 0 : 1,
          maxId: isDesktopCursor ? trimmed.substring('desktop:'.length) : null,
          maxIdType: maxIdType,
          fetchLevel: 1,
          cursorPrefix: 'desktop:',
        );
        if (page.items.isNotEmpty || isDesktopCursor) return page;
      } on Object {
        if (isDesktopCursor) rethrow;
      }
    }
    try {
      final page = await _mobileHotFlowChild(
        cid,
        maxId: isFirstPage ? '0' : trimmed,
        maxIdType: maxIdType,
        force: force,
      );
      return _sortMobileFallbackReplies(page, sort);
    } on Object {
      if (!isFirstPage) rethrow;
      return const CommentPage([], '', 0);
    }
  }

  CommentPage _sortMobileFallbackReplies(CommentPage page, CommentSort sort) {
    if (sort != CommentSort.hot || page.items.length <= 1) return page;
    final sorted = List<Comment>.of(page.items)
      ..sort((a, b) => b.likes.compareTo(a.likes));
    return CommentPage(sorted, page.maxId, page.maxIdType, page.nextPage);
  }

  Future<CommentPage> _mobileHotFlowChild(
    String cid, {
    required String maxId,
    required int maxIdType,
    required bool force,
  }) async {
    final root = await _get(
      Api.url('https://m.weibo.cn/comments/hotFlowChild', {
        'cid': cid,
        'max_id': maxId.isEmpty ? '0' : maxId,
        'max_id_type': '$maxIdType',
      }),
      cookie(),
      force: force,
    );
    final items = <Comment>[];
    for (final item in root.arr('data') ?? const []) {
      final comment = Comment.from(jObj(item), depth: 1);
      if (comment != null) items.add(comment);
    }
    final total = root.intOf('total_number');
    final rawNext = _nextCursor(root.str('max_id'));
    final nextCursor = rawNext.isEmpty ? '' : 'mobile:$rawNext';
    return CommentPage(
      items,
      nextCursor,
      root.intOf('max_id_type'),
      total > 0 ? total : 0,
    );
  }

  /// `max_id` 回来是 `0` 就是没有下一页了：热门榜拿它当结束标记，不是游标。
  /// 当成空串交给上层，按钮才会显示「没有更多」，而不是再请求一次首页。
  static String _nextCursor(String raw) => raw == '0' ? '' : raw;

  /// 正文里的 @ 只有昵称，按可靠程度依次解析出 uid：
  /// 1. weibo.com 桌面精准昵称接口（无搜索误匹配）；
  /// 2. m.weibo.cn `/n/<昵称>` 302 跳转提取 `/u/<uid>`；
  /// 3. m.weibo.cn 用户搜索兜底（精确匹配优先）。
  Future<String?> uidForName(String name) async {
    final clean = name.trim().replaceFirst(RegExp(r'^@+'), '');
    if (clean.isEmpty) return null;
    final cached = _uidByNameCache[clean];
    if (cached != null && cached.isNotEmpty) return cached;

    String? remember(String? uid) {
      if (uid != null && uid.isNotEmpty && RegExp(r'^\d+$').hasMatch(uid)) {
        _uidByNameCache[clean] = uid;
        return uid;
      }
      return null;
    }

    // 1. 桌面端按 screen_name 精准查资料。
    try {
      final root = await Api.getDesktop(
        Api.url('https://weibo.com/ajax/profile/info', {'screen_name': clean}),
        cookie(),
      );
      final user = root.obj('data')?.obj('user');
      final id = firstNonEmpty([
        user?.str('idstr') ?? '',
        user?.str('id') ?? '',
      ]);
      final hit = remember(id);
      if (hit != null) return hit;
    } on Object {
      // 访客态或接口波动时落到下一层。
    }

    // 2. `/n/<昵称>` 跳转目标里直接带 `/u/<uid>`。
    try {
      final redirected = await Api.resolveRedirect(
        'https://m.weibo.cn/n/${Uri.encodeComponent(clean)}',
        cookie(),
      );
      final hit = remember(weiboUserId(redirected));
      if (hit != null) return hit;
    } on Object {
      // 同上。
    }

    // 3. 移动端用户搜索兜底：同时扫 card.user 与 card_group[].user。
    try {
      final root = await _get(
        Api.url('https://m.weibo.cn/api/container/getIndex', {
          'containerid': '100103type=3&q=${Uri.encodeQueryComponent(clean)}',
        }),
        cookie(),
      );
      final cards = root.obj('data')?.arr('cards');
      if (cards == null) return null;
      final lowerClean = clean.toLowerCase();
      String? ciMatch;
      String? fallback;
      void inspectUser(Map<String, dynamic>? user) {
        if (user == null) return;
        final id = firstNonEmpty([user.str('idstr'), user.str('id')]);
        if (id.isEmpty) return;
        final screenName = user.str('screen_name');
        if (screenName == clean) {
          ciMatch = id;
        } else if (ciMatch == null && screenName.toLowerCase() == lowerClean) {
          ciMatch = id;
        }
        fallback ??= id;
      }

      for (final card in cards) {
        final obj = jObj(card);
        if (obj == null) continue;
        final directUser = obj.obj('user');
        if (directUser != null) {
          if (directUser.str('screen_name') == clean) {
            final hit = remember(
              firstNonEmpty([directUser.str('idstr'), directUser.str('id')]),
            );
            if (hit != null) return hit;
          }
          inspectUser(directUser);
        }
        final group = obj.arr('card_group');
        if (group == null) continue;
        for (final item in group) {
          final user = jObj(item)?.obj('user');
          if (user == null) continue;
          if (user.str('screen_name') == clean) {
            final hit = remember(
              firstNonEmpty([user.str('idstr'), user.str('id')]),
            );
            if (hit != null) return hit;
          }
          inspectUser(user);
        }
      }
      return remember(ciMatch ?? fallback);
    } on Object {
      return null;
    }
  }

  Future<Map<String, dynamic>> _postJson(
    String url,
    Map<String, String> form, {
    String? referer,
  }) async {
    _loginCookie();
    var st = await this.st();
    Map<String, String> payload(String token) => {
      ...form,
      'st': token,
      if (!form.containsKey('_spr')) '_spr': _defaultSpr,
    };
    Map<String, dynamic> root;
    try {
      // 每次 POST 现取 `_loginCookie()`：避免 `this.st()` 拉 `/api/config` 刷新
      // `XSRF-TOKEN` / `mweibo_short_token` 后仍拿着请求前的旧 Cookie 发包。
      root = await Api.post(
        url,
        payload(st),
        cookie: _loginCookie(),
        st: st,
        referer: referer,
      );
    } on ApiHttpException catch (e) {
      if (!_isCsrfHttp(e)) rethrow;
      st = (await config(force: true)).st;
      root = await Api.post(
        url,
        payload(st),
        cookie: _loginCookie(),
        st: st,
        referer: referer,
      );
    }
    if (root.intOf('ok', 0) != 1 &&
        (root.str('msg').toLowerCase().contains('st') || _isCsrfBody(root))) {
      st = (await config(force: true)).st;
      root = await Api.post(
        url,
        payload(st),
        cookie: _loginCookie(),
        st: st,
        referer: referer,
      );
    }
    return root;
  }

  bool _isCsrfBody(Map<String, dynamic> root) =>
      root.str('errno') == '100006' || root.str('msg').contains('非法');

  bool _isCsrfHttp(ApiHttpException e) =>
      e.code == 403 || e.body.contains('100006') || e.body.contains('请求非法');

  Future<bool> _postOk(String url, Map<String, String> form) async {
    final root = await _postJson(url, form);
    if (root.intOf('ok', 0) != 1) {
      // errno 要一起带出去：调用方靠它区分「点赞太频繁」和其它失败。
      throw ApiException(root.str('msg', '操作失败'), root.str('errno'));
    }
    return true;
  }

  Future<bool> likeComment(String id, {required bool liked}) async {
    // 网页版现在走 api/likes/update|destroy（id + type=comment）。旧的
    // comment/like 在服务端是「回 ok:1 但不落库」的空实现；新接口对一部分
    // 账号会回 errno 20000（未知错误），所以两个都试，谁成功算谁的。
    try {
      final root = await _postJson(
        liked
            ? 'https://m.weibo.cn/api/likes/destroy'
            : 'https://m.weibo.cn/api/likes/update',
        {'id': id, 'type': 'comment'},
      );
      if (root.intOf('ok', 0) == 1) return true;
    } on ApiException {
      // 落到下面的旧接口。
    } on ApiHttpException {
      // 404 / 403 这类也退回旧接口。
    }
    return _postOk(
      liked
          ? 'https://m.weibo.cn/comment/dislike'
          : 'https://m.weibo.cn/comment/like',
      {'id': id},
    );
  }

  static const _desktopLikeUrl = 'https://weibo.com/ajax/statuses/setLike';
  static const _desktopCancelLikeUrl =
      'https://weibo.com/ajax/statuses/cancelLike';

  static bool _isLikeRateLimit(String? errno, String message) {
    if (errno == '20016') return true;
    final lower = message.toLowerCase();
    return message.contains('频繁') || lower.contains('too fast');
  }

  /// 桌面端点赞 / 取消点赞（`weibo.com/ajax/statuses/setLike|cancelLike`）。
  /// 移动端 `m.weibo.cn/api/attitudes/create` 短时间连赞 3~4 条就会触发严格风控
  /// （「操作频繁，请您稍后再试」），改走桌面端 AJAX 可显著降低误限流。
  Future<bool> _likeDesktop(
    String id, {
    required bool liked,
    String? setLikeUrl,
    String? cancelLikeUrl,
  }) async {
    final target = liked
        ? (cancelLikeUrl ?? _desktopCancelLikeUrl)
        : (setLikeUrl ?? _desktopLikeUrl);
    var refreshedXsrf = false;
    if (_desktopXsrf().isEmpty) {
      await _warmDesktopXsrf(_desktopCookie());
      refreshedXsrf = true;
    }
    while (true) {
      try {
        final root = await Api.postDesktopForm(
          target,
          {'id': id},
          cookie: _desktopCookie(),
          xsrfToken: _desktopXsrf().isEmpty ? null : _desktopXsrf(),
          referer: 'https://weibo.com/',
        );
        if (root.intOf('ok', 0) == 1 || root.str('code') == '100000') {
          return true;
        }
        final msg = _favoriteError(root, '操作失败');
        final errno = firstNonEmpty([root.str('errno'), root.str('error_code')]);
        throw ApiException(msg, errno.isEmpty ? null : errno);
      } on ApiHttpException catch (e) {
        if (!refreshedXsrf && (e.code == 400 || e.code == 403)) {
          refreshedXsrf = true;
          await _warmDesktopXsrf(_desktopCookie());
          continue;
        }
        rethrow;
      }
    }
  }

  Future<bool> like(
    String id, {
    required bool liked,
    @visibleForTesting String? desktopSetLikeUrl,
    @visibleForTesting String? desktopCancelLikeUrl,
    @visibleForTesting String? mobileCreateUrl,
    @visibleForTesting String? mobileDestroyUrl,
  }) async {
    // 微博被限流后会把窗口一直往后推，所以撞上以后先自己停手，
    // 而不是让用户每点一次就再去撞一次。
    if (_likeGate.blocked) {
      throw ApiException('点赞太频繁，稍后再试');
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    final last = _likeBusy[id];
    if (last != null && now - last < _likeCooldownMs) {
      throw ApiException('点得太快了，稍等一下');
    }
    _likeBusy[id] = now;
    try {
      bool ok;
      try {
        ok = await _likeDesktop(
          id,
          liked: liked,
          setLikeUrl: desktopSetLikeUrl,
          cancelLikeUrl: desktopCancelLikeUrl,
        );
      } on ApiException catch (e) {
        // 明确命中频率限制时不重复撞移动端接口，直接记录退避。
        if (_isLikeRateLimit(e.errno, e.message)) rethrow;
        // 部分会话仅带 m.weibo.cn cookie 或桌面端返回未登录/未知错误时，回退移动端接口。
        ok = await _postOk(
          liked
              ? (mobileDestroyUrl ?? 'https://m.weibo.cn/api/attitudes/destroy')
              : (mobileCreateUrl ?? 'https://m.weibo.cn/api/attitudes/create'),
          liked ? {'id': id} : {'id': id, 'attitude': 'heart'},
        );
      } on ApiHttpException {
        ok = await _postOk(
          liked
              ? (mobileDestroyUrl ?? 'https://m.weibo.cn/api/attitudes/destroy')
              : (mobileCreateUrl ?? 'https://m.weibo.cn/api/attitudes/create'),
          liked ? {'id': id} : {'id': id, 'attitude': 'heart'},
        );
      }
      if (ok) {
        _likeOverrides[id] = (
          liked: !liked,
          at: DateTime.now().millisecondsSinceEpoch,
        );
      }
      Api.cache?.invalidate(
        Api.url('https://m.weibo.cn/statuses/show', {'id': id}),
        cookie(),
      );
      Api.cache?.invalidate(
        Api.url('https://weibo.com/ajax/statuses/show', {'id': id}),
        _desktopCookieOrFallback(),
      );
      _likeGate.onAccepted();
      return ok;
    } on ApiException catch (e) {
      _likeBusy.remove(id);
      // 20016 = 「update weibo too fast」/ 「操作频繁」：服务端限流，退避。
      if (_isLikeRateLimit(e.errno, e.message)) {
        _likeGate.onRejected();
      }
      rethrow;
    } on Object {
      _likeBusy.remove(id);
      rethrow;
    }
  }

  /// 只动本机那份星标（换机恢复、纯本地模式用）；界面上的收藏按钮走 [toggleFavorite]。
  Future<bool> favorite(String id, {required bool favorited}) async {
    if (favorited) {
      store.removeFavorite(id);
      localFavoriteIds.remove(id);
      favoritesVersion++;
      _notify();
      return true;
    }
    final status = await detail(id);
    if (status == null) throw ApiException('微博不存在');
    store.addFavorite(status);
    localFavoriteIds[id] = true;
    favoritesVersion++;
    _notify();
    return true;
  }

  /// 桌面端 cookie：`XSRF-TOKEN` 只种在 `.weibo.com` 下面，所以按 weibo.com 拼。
  String _desktopCookie() {
    final active = session;
    if (active == null || !active.loggedIn) throw ApiException(_loginRequired);
    final merged = CookieVault.desktopAuthHeader(active.cookies, 'weibo.com');
    return merged.isEmpty ? active.cookie : merged;
  }

  String? _desktopCookieOrFallback() {
    final active = session;
    if (active != null && active.loggedIn) {
      final merged = CookieVault.desktopAuthHeader(active.cookies, 'weibo.com');
      return merged.isEmpty ? active.cookie : merged;
    }
    return cookie();
  }

  String _desktopXsrf() {
    final active = session;
    if (active == null) return '';
    final raw =
        CookieVault.cookieValue(active.cookies, 'weibo.com', 'XSRF-TOKEN') ??
        '';
    if (raw.isEmpty) return '';
    // cookie 里存的是 URL 编码过的，请求头要的是解码后的原值。
    try {
      return Uri.decodeComponent(raw);
    } on Object {
      return raw;
    }
  }

  bool _desktopSessionReady() {
    final active = session;
    if (active == null) return false;
    final xsrf = _desktopXsrf();
    if (xsrf.isEmpty) return false;
    final wbpsess =
        CookieVault.cookieValue(active.cookies, 'weibo.com', 'WBPSESS') ?? '';
    return wbpsess.isNotEmpty;
  }

  /// weibo.com 的 `XSRF-TOKEN` 与 `WBPSESS` 不见得种着（网页登录过的会话往往只有 SUB/SUBP）。
  /// 必须使用桌面 UA 访问 `weibo.com`，否则服务端会 302 弹回 `m.weibo.cn` 而不下发
  /// 桌面端令牌；响应里的 `Set-Cookie` 由 [Repo._absorbCookies] 自动合进会话。
  Future<void> _warmDesktopXsrf(String cookie, {String? uid}) async {
    final target = (uid != null && uid.isNotEmpty)
        ? 'https://weibo.com/u/$uid'
        : 'https://weibo.com/';
    try {
      await _desktopWarmFetcher(target, cookie);
    } on Object {
      if (target != 'https://weibo.com/') {
        try {
          await _desktopWarmFetcher('https://weibo.com/', cookie);
        } on Object {
          // 种不下来就让写接口自己回 403，界面会把原因带出来。
        }
      }
    }
  }

  /// 收藏接口失败时把服务端那句话捞出来：业务错误也是 HTTP 400 + `{"ok":0,"message":"…"}`，
  /// 直接甩一句 HTTP 400 谁也看不懂。
  String _favoriteError(Map<String, dynamic>? root, String fallback) {
    final message = root?.str('message') ?? '';
    if (message.isNotEmpty) return message;
    final msg = root?.str('msg') ?? '';
    return msg.isEmpty ? fallback : msg;
  }

  Map<String, dynamic>? _decodeBody(String body) {
    if (body.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map) {
        return {for (final e in decoded.entries) e.key.toString(): e.value};
      }
    } on Object {
      // 不是 JSON 就算了，错误提示退回兜底文案。
    }
    return null;
  }

  Future<Map<String, dynamic>> _postFavorite(
    String id, {
    required bool favorited,
  }) {
    return Api.postDesktopJson(
      favorited ? _favoriteCreateUrl : _favoriteDestroyUrl,
      jsonEncode({'id': id}),
      cookie: _desktopCookie(),
      xsrfToken: _desktopXsrf(),
      referer: _favoriteReferer,
    );
  }

  /// 收藏 / 取消收藏一次，直接落到微博的收藏夹（不是本机那份星标）。
  ///
  /// 第一次写如果被 400/403 挡回来，先补一次 XSRF 令牌再重试一遍：网页登录留下的
  /// 会话里常常没有这个 cookie，第一次写大概率是「令牌还没种下来」。
  Future<bool> setOnlineFavorite(String id, {required bool favorited}) async {
    if (id.isEmpty) throw ApiException('微博不存在');
    var warmed = _desktopXsrf().isNotEmpty;
    if (!warmed) {
      await _warmDesktopXsrf(_desktopCookie());
      warmed = true;
    }
    while (true) {
      try {
        final root = await _postFavorite(id, favorited: favorited);
        if (root.intOf('ok', 0) == 1 || root.has('data')) {
          Api.cache?.clear();
          onlineFavoritesVersion++;
          _notify();
          return true;
        }
        throw ApiException(_favoriteError(root, '收藏失败'));
      } on ApiHttpException catch (e) {
        // 令牌缺失/过期时服务端回 400/403；补一次再试，别让用户点两下。
        if (warmed) {
          throw ApiException(_favoriteError(_decodeBody(e.body), '收藏失败'));
        }
        warmed = true;
        await _warmDesktopXsrf(_desktopCookie());
      }
    }
  }

  /// 「收藏」按钮的完整动作：先落本机（界面立刻有反馈），登录态下再写一次微博收藏夹。
  ///
  /// 写失败不回滚本机：用户点的是收藏，本机那份不该因为服务端拦了一下就丢掉；
  /// 失败原因交给界面提示，同时说明「本机已经收下了」。
  Future<FavoriteToggle> toggleFavorite(Status status) async {
    final favorited = toggleLocalFavorite(status);
    if (!_shouldSyncFavorites()) return FavoriteToggle(favorited);
    try {
      await setOnlineFavorite(status.id, favorited: favorited);
      return FavoriteToggle(favorited);
    } on Object catch (e) {
      final message = e.toString().trim();
      return FavoriteToggle(favorited, message.isEmpty ? '收藏失败' : message);
    }
  }

  /// 纯本地模式、或设置里关掉了同步时，收藏只写本机。
  bool _shouldSyncFavorites() =>
      (session?.loggedIn ?? false) && settings.favoriteSync;

  /// 上一页收藏的 id。收藏夹按时间倒序，服务端深页翻不动时会把同一页原样再回
  /// 一遍；调用方不一定有办法把「已经上过屏的 id」传进来（信息流栏目里就没有），
  /// 所以在 Repo 里也留一份，至少能认出「这一页和上一页一模一样」。
  Set<String> _prevFavoriteIds = const {};

  /// 微博收藏夹（在线收藏）。和 [favorites] 那份本机星标不是一回事：这里拿的是
  /// 网页版 / 官方客户端里真正收藏过的微博。
  ///
  /// 走 `weibo.com/ajax/favorites/all_fav`：m.weibo.cn 的 `containerid=230267` 实测只回
  /// 「这里还没有内容」，它已经不是收藏夹了。分页按 `page` 走，一页 20 条。
  ///
  /// 「还有没有下一页」交给 [parseFavoritePage]：按服务端**原始条目数**判断，
  /// 不再用解析成功的条数——一页里混进一条被删 / 仅粉丝可见的收藏就会让游标提前
  /// 判死，比它更旧的收藏一律拉不到。
  ///
  /// 拉回来的条目顺手镜像进本机表，这样卡片上的星标和「取消收藏」对得上；
  /// 这里**不要**动 [favoritesVersion]，否则收藏页会因为自己的刷新而无限重拉。
  ///
  /// [force] 只是给调用方留的统一签名（收藏夹不进 `CacheStore`，每次都现拉）；
  /// [known] 是调用方已经上过屏的 id，用来识别服务端把同一页又回了一遍。
  Future<FavoritePage> onlineFavorites({
    String? cursor,
    bool force = false,
    Set<String> known = const {},
  }) async {
    if (session?.loggedIn != true) throw ApiException(_loginRequired);
    final page = int.tryParse(cursor ?? '') ?? 1;
    if (page <= 1) _prevFavoriteIds = const {};
    final uid = await ownUid();
    final root = await Api.getDesktop(
      Api.url(_favoriteListUrl, {'uid': uid, 'page': '$page'}),
      _desktopCookie(),
      referer: _favoriteReferer,
    );
    // 一条都认不出来时不要装成「收藏夹是空的」：`ok:1` + 陌生键位也是有可能的，
    // 那种情况必须报错，否则界面会写「已到收藏夹最早一条，共 0 条」。
    final data = root.obj('data');
    final hasEntries =
        root.arr('data') != null ||
        data?.arr('statuses') != null ||
        data?.arr('list') != null ||
        data?.arr('favorites') != null ||
        root.arr('statuses') != null;
    if (!hasEntries) {
      throw ApiException(_favoriteError(root, '收藏没拉到'));
    }
    final result = parseFavoritePage(
      root,
      page: page,
      known: {...known, ..._prevFavoriteIds},
    );
    final items = _applyLikeStates(result.items);
    _prevFavoriteIds = {for (final status in items) status.id};
    if (items.isNotEmpty) {
      store.addFavorites(items);
      // 星标读的是这张内存表，镜像完顺手填上，卡片才不至于显示成「未收藏」。
      for (final status in items) {
        localFavoriteIds[status.id] = true;
      }
    }
    if (identical(items, result.items)) return result;
    return FavoritePage(
      items: items,
      rawCount: result.rawCount,
      skipped: result.skipped,
      nextCursor: result.nextCursor,
      reachedEnd: result.reachedEnd,
      repeated: result.repeated,
    );
  }

  /// 信息流「收藏」栏目：登录态直接读微博收藏夹，和顶栏收藏页读的是同一份。
  ///
  /// 早先这里是 `favorites()`——只有本机那份星标，于是两个都叫「收藏」的地方给出
  /// 两套内容：顶栏是微博收藏夹（几百条、能翻到很早），栏目里只有用本 App 点过
  /// 的那些。用户看起来就是「旧收藏同步不过来」。纯本地模式照旧只有本机。
  Future<FeedPage> favoriteFeed({String? cursor, bool force = false}) async {
    if (session?.loggedIn != true) {
      return FeedPage(_applyLikeStates(store.favorites()), null, hasMore: false);
    }
    final page = await onlineFavorites(cursor: cursor, force: force);
    return FeedPage(page.items, page.nextCursor, hasMore: page.hasMore);
  }

  void _rememberFollowCardId(String uid, String cardId) {
    final cleanUid = uid.trim();
    final cleanCard = cardId.trim();
    if (cleanUid.isEmpty || cleanCard.isEmpty) return;
    if (_followCardIds.length >= 100 && !_followCardIds.containsKey(cleanUid)) {
      _followCardIds.remove(_followCardIds.keys.first);
    }
    _followCardIds[cleanUid] = cleanCard;
  }

  /// 明确的业务拒绝（黑名单/上限/不存在/未登录）不需要再试桌面端回退。
  bool _isPermanentFollowRejection(String message, String? errno) {
    if ((errno ?? '').trim() == '-100') return true;
    final text = message.trim();
    if (text.isEmpty) return false;
    return text.contains('黑名单') ||
        text.contains('拉黑') ||
        text.contains('上限') ||
        text.contains('不存在') ||
        text.contains('不能关注自己') ||
        text.contains('不能对自己') ||
        text.contains('对方设置') ||
        text.contains('禁止关注') ||
        text.contains('请先登录') ||
        text.contains('未登录');
  }

  Future<Map<String, dynamic>> _postMobileFollow(
    String url,
    Map<String, String> form, {
    required String cookie,
    required String st,
    required String referer,
  }) => _mobileFollowPoster(url, form, cookie: cookie, st: st, referer: referer);

  Future<Map<String, dynamic>> _postDesktopFollow(
    String url,
    Map<String, String> form, {
    required String cookie,
    required String? xsrfToken,
    required String referer,
  }) => _desktopFollowPoster(
    url,
    form,
    cookie: cookie,
    xsrfToken: xsrfToken,
    referer: referer,
  );

  void _onFollowSucceeded(String uid, {required bool follow, User? user}) {
    if (follow) {
      _ensureTaggedLoaded();
      final known = user ?? _taggedUsers[uid];
      if (known != null && known.name.isNotEmpty) {
        rememberFollowedUser(known.copyWith(following: true));
      } else {
        _followedUsersDirty = true;
      }
    } else {
      _evictFollowedUser(uid);
    }
    final profileUrl = Api.url('https://m.weibo.cn/api/container/getIndex', {
      'type': 'uid',
      'value': uid,
    });
    Api.cache?.invalidate(profileUrl, cookie());
    _notify();
  }

  /// 桌面端关注 / 取关（`weibo.com/ajax/friendships/create|destory`）。
  ///
  /// 实测该接口只认 `application/x-www-form-urlencoded`（发 JSON 会回 HTTP 400），
  /// 关注参数为 `friend_uid` + `page=profile`（可选 `followcardid`），取关参数为 `uid`。
  Future<bool> _followDesktop(
    String uid, {
    required bool follow,
    User? user,
    Map<String, String> verification = const {},
  }) async {
    final url = follow ? _desktopFollowCreateUrl : _desktopFollowDestroyUrl;
    final referer = 'https://weibo.com/u/$uid';
    final cardId = _followCardIds[uid] ?? '';
    final form = <String, String>{
      if (follow) ...{
        'friend_uid': uid,
        'page': 'profile',
        if (cardId.isNotEmpty) 'followcardid': cardId,
      } else
        'uid': uid,
    };
    for (final entry in verification.entries) {
      final key = entry.key.trim();
      final value = entry.value.trim();
      if (key.isNotEmpty && value.isNotEmpty) form[key] = value;
    }

    var warmed = false;
    if (!_desktopSessionReady()) {
      await _warmDesktopXsrf(_desktopCookie(), uid: uid);
      warmed = true;
    }

    Map<String, dynamic> root;
    while (true) {
      try {
        final xsrf = _desktopXsrf();
        root = await _postDesktopFollow(
          url,
          form,
          cookie: _desktopCookie(),
          xsrfToken: xsrf.isEmpty ? null : xsrf,
          referer: referer,
        );
        break;
      } on ApiHttpException catch (e) {
        final bodyJson = _decodeBody(e.body);
        if (bodyJson != null) {
          final verify = parseDesktopVerificationRequired(bodyJson);
          if (verify != null) throw verify;
        }
        if (!warmed && (e.code == 400 || e.code == 403)) {
          warmed = true;
          await _warmDesktopXsrf(_desktopCookie(), uid: uid);
          continue;
        }
        final msg = _favoriteError(bodyJson, 'HTTP ${e.code}');
        final errno = firstNonEmpty([
          bodyJson?.str('errno') ?? '',
          bodyJson?.str('error_code') ?? '',
          '${e.code}',
        ]);
        throw ApiException(msg, errno);
      }
    }

    final verify = parseDesktopVerificationRequired(root);
    if (verify != null) throw verify;
    if (root.intOf('ok', 0) > 0) {
      _onFollowSucceeded(uid, follow: follow, user: user);
      return true;
    }
    final msg = _favoriteError(root, follow ? '关注失败' : '取消关注失败');
    final errno = firstNonEmpty([
      root.str('errno'),
      root.str('error_code'),
      root.intOf('ok', 0) == -100 ? '-100' : '',
    ]);
    throw ApiException(msg, errno);
  }

  Future<bool> follow(
    String uid, {
    required bool follow,
    User? user,
    String captchaCode = '',
    Map<String, String> verification = const {},
    VerificationChannel verificationChannel = VerificationChannel.mobile,
  }) async {
    _loginCookie();
    if (verification.isNotEmpty &&
        verificationChannel == VerificationChannel.desktop) {
      try {
        return await _followDesktop(
          uid,
          follow: follow,
          user: user,
          verification: verification,
        );
      } on VerificationRequired {
        rethrow;
      } on ApiException catch (e) {
        if (isFollowEnvironmentError(e.message, e.errno)) {
          throw FollowEnvironmentException(e.message, e.errno);
        }
        rethrow;
      }
    }

    final url = follow
        ? 'https://m.weibo.cn/api/friendships/create'
        : 'https://m.weibo.cn/api/friendships/destory';
    final referer = 'https://m.weibo.cn/u/$uid';
    final cardId = follow ? (_followCardIds[uid] ?? '') : '';
    Map<String, String> form(String st) {
      final out = <String, String>{
        'uid': uid,
        'st': st,
        '_spr': _defaultSpr,
        if (cardId.isNotEmpty) 'extparams[followcardid]': cardId,
      };
      for (final entry in verification.entries) {
        final key = entry.key.trim();
        final value = entry.value.trim();
        if (key.isNotEmpty && value.isNotEmpty) out[key] = value;
      }
      if (captchaCode.trim().isNotEmpty && !out.containsKey('_code')) {
        out['_code'] = captchaCode.trim();
      }
      return out;
    }

    // `mweibo_short_token` 仅 15 秒有效；首次关注前若缓存超过 10 秒先刷新 `/api/config`，
    // 并在刷新之后再读 `_loginCookie()`，确保 Cookie 里的 `XSRF-TOKEN` / `mweibo_short_token`
    // 与请求头/表单中的 `st` 完全一致。
    final configAge = DateTime.now().millisecondsSinceEpoch - _cachedConfigAt;
    final needFreshToken =
        verification.isEmpty &&
        (_cachedConfig == null || configAge >= _shortTokenTtlMs);
    var st = needFreshToken ? (await config(force: true)).st : await this.st();

    Future<Map<String, dynamic>> sendMobile(String token) => _postMobileFollow(
      url,
      form(token),
      cookie: _loginCookie(),
      st: token,
      referer: referer,
    );

    ApiException? mobileError;
    try {
      Map<String, dynamic> root;
      try {
        root = await sendMobile(st);
      } on ApiHttpException catch (e) {
        if (!_isCsrfHttp(e)) rethrow;
        st = (await config(force: true)).st;
        root = await sendMobile(st);
      }
      if (!root.has('data') &&
          root.intOf('ok', 0) != 1 &&
          (root.str('msg').toLowerCase().contains('st') || _isCsrfBody(root))) {
        st = (await config(force: true)).st;
        root = await sendMobile(st);
      }
      final verify = parseVerificationRequired(root);
      if (verify != null) throw verify;
      final ok = root.has('data') || root.intOf('ok', 0) == 1;
      if (ok) {
        _onFollowSucceeded(uid, follow: follow, user: user);
        return true;
      }
      mobileError = ApiException(
        root.str('msg', follow ? '关注失败' : '操作失败'),
        root.str('errno'),
      );
    } on VerificationRequired {
      rethrow;
    } on ApiHttpException catch (e) {
      final bodyJson = _decodeBody(e.body);
      if (bodyJson != null) {
        final verify = parseVerificationRequired(bodyJson);
        if (verify != null) throw verify;
      }
      mobileError = ApiException(
        _favoriteError(bodyJson, 'HTTP ${e.code}'),
        firstNonEmpty([bodyJson?.str('errno') ?? '', '${e.code}']),
      );
    }

    if (_isPermanentFollowRejection(mobileError.message, mobileError.errno)) {
      throw mobileError;
    }

    // 移动端被「账号使用环境异常，关注失败」或网关风控拦截时，自动切到桌面端
    // `weibo.com/ajax/friendships/create|destory` 重试一次（独立风控与会话通道）。
    try {
      return await _followDesktop(uid, follow: follow, user: user);
    } on VerificationRequired {
      rethrow;
    } on ApiException catch (desktopError) {
      if (isFollowEnvironmentError(mobileError.message, mobileError.errno)) {
        throw FollowEnvironmentException(
          mobileError.message,
          mobileError.errno,
        );
      }
      if (isFollowEnvironmentError(desktopError.message, desktopError.errno)) {
        throw FollowEnvironmentException(
          desktopError.message,
          desktopError.errno,
        );
      }
      throw mobileError;
    } on Object {
      if (isFollowEnvironmentError(mobileError.message, mobileError.errno)) {
        throw FollowEnvironmentException(
          mobileError.message,
          mobileError.errno,
        );
      }
      throw mobileError;
    }
  }

  /// 微博的图片验证码：拿当前登录态去取，界面上显示后让用户输入。
  Future<List<int>> captchaImage() => Api.captchaImage(_loginCookie());

  Future<bool> comment(
    String id,
    String mid,
    String text, {
    bool alsoRepost = false,
    bool commentOriginal = false,
    String picId = '',
  }) async {
    final cleanPic = picId.trim();
    final ok = await _postOk('https://m.weibo.cn/api/comments/create', {
      'id': id,
      'mid': mid.isEmpty ? id : mid,
      'content': text.isEmpty && cleanPic.isNotEmpty ? '图片评论' : text,
      if (cleanPic.isNotEmpty) 'pic_id': cleanPic,
      if (alsoRepost) 'is_repost': '1',
      if (commentOriginal) 'comment_ori': '1',
    });
    Api.cache?.clear();
    return ok;
  }

  Future<Comment> replyComment(
    String id,
    String mid,
    String cid,
    String text, {
    bool alsoRepost = false,
    String picId = '',
  }) async {
    final cleanPic = picId.trim();
    final root = await _postJson('https://m.weibo.cn/api/comments/reply', {
      'id': id,
      'mid': mid.isEmpty ? id : mid,
      'cid': cid,
      'content': text.isEmpty && cleanPic.isNotEmpty ? '图片评论' : text,
      if (cleanPic.isNotEmpty) 'pic_id': cleanPic,
      if (alsoRepost) 'is_repost': '1',
    });
    if (root.intOf('ok', 0) != 1) {
      throw ApiException(root.str('msg', '回复失败'));
    }
    Api.cache?.clear();
    final comment = Comment.from(root.obj('data'), depth: 1);
    if (comment == null) throw ApiException('回复失败');
    return comment;
  }

  /// 删除自己发出的评论：优先走 H5 `comments/destroy`，失败时兼容 `api/comments/destroy`。
  Future<bool> deleteComment(String cid) async {
    final clean = cid.trim();
    if (clean.isEmpty) throw ApiException('评论 ID 为空');
    final form = {'cid': clean};
    try {
      final ok = await _postOk('https://m.weibo.cn/comments/destroy', form);
      Api.cache?.clear();
      return ok;
    } on ApiHttpException catch (e) {
      if (e.code != 404 && e.code != 405) rethrow;
    }
    final ok = await _postOk('https://m.weibo.cn/api/comments/destroy', form);
    Api.cache?.clear();
    return ok;
  }

  /// 微博详情页「转发列表」。
  Future<({List<Status> items, int nextPage})> repostsTimeline(
    String id, {
    int page = 1,
    bool force = false,
  }) async {
    final root = await _get(
      Api.url('https://m.weibo.cn/api/statuses/repostTimeline', {
        'id': id,
        'page': '${math.max(1, page)}',
      }),
      cookie(),
      force: force,
    );
    final data = root.obj('data');
    final rawList = data?.arr('data') ?? const [];
    final items = <Status>[];
    for (final raw in rawList) {
      final status = Status.from(jObj(raw));
      if (status != null) items.add(status);
    }
    final maxPage = data?.intOf('max') ?? 0;
    final hasNext = items.isNotEmpty && (maxPage <= 0 || page < maxPage);
    return (items: items, nextPage: hasNext ? page + 1 : 0);
  }

  /// 微博详情页「赞列表」。
  Future<({List<AttitudeItem> items, int nextPage})> attitudesTimeline(
    String id, {
    int page = 1,
    bool force = false,
  }) async {
    final root = await _get(
      Api.url('https://m.weibo.cn/api/attitudes/show', {
        'id': id,
        'page': '${math.max(1, page)}',
      }),
      cookie(),
      force: force,
    );
    final data = root.obj('data');
    final rawList = data?.arr('data') ?? const [];
    final items = <AttitudeItem>[];
    for (final raw in rawList) {
      final item = AttitudeItem.from(jObj(raw));
      if (item != null) items.add(item);
    }
    final maxPage = data?.intOf('max') ?? 0;
    final hasNext = items.isNotEmpty && (maxPage <= 0 || page < maxPage);
    return (items: items, nextPage: hasNext ? page + 1 : 0);
  }

  /// 拉取头条文章详情（用于原生无广告阅读页）。
  Future<ArticleDetail?> fetchArticle(ArticleCardInfo card) async {
    final id = card.articleId.isNotEmpty
        ? card.articleId
        : extractArticleId(card.url);
    if (id.isEmpty) return null;
    final target = Api.url('https://card.weibo.com/article/m/aj/detail', {
      'id': id,
    });
    final root = await Api.getDesktop(
      target,
      cookie(),
      referer: 'https://card.weibo.com/article/m/show/id/$id',
    );
    return parseArticleDetail(
      root,
      fallbackTitle: card.title,
      fallbackUrl: card.url.isNotEmpty
          ? card.url
          : 'https://card.weibo.com/article/m/show/id/$id',
      fallbackCover: card.cover,
    );
  }

  /// 个人主页「搜 TA 的微博」与「按时间查找」统一入口：
  ///
  /// - 支持**只选时间不输入关键词**（纯按时间查某年/某月/某段时间的全部微博），也支持
  ///   关键词 + 时间区间 + 内容类型组合检索；
  /// - 登录态优先走桌面端 `weibo.com/ajax/statuses/searchProfile`（原生支持 `starttime` /
  ///   `endtime` 与 `since_id` 翻页）；
  /// - 未登录或桌面接口不可用时自动降级：有关键词回退移动端 `231002`，纯按时间则沿
  ///   博主时间线向历史翻页并按时间下界提前截断。
  Future<FeedPage> searchUserStatusesByFilter(
    String uid, {
    String query = '',
    String? cursor,
    SearchFilter filter = SearchFilter.empty,
    bool force = false,
  }) async {
    final cleanUid = uid.trim();
    final cleanQuery = query.trim();
    if (cleanUid.isEmpty || (cleanQuery.isEmpty && filter.isEmpty)) {
      return const FeedPage([], null, hasMore: false);
    }

    final parsedCursor = ProfileSearchCursor.parse(cursor);
    if (filter.isEmpty && cleanQuery.isNotEmpty && parsedCursor == null) {
      final page = math.max(1, int.tryParse(cursor ?? '1') ?? 1);
      return searchUserStatuses(cleanUid, cleanQuery, page: page, force: force);
    }

    final preferDesktop =
        hasSession() &&
        (parsedCursor == null || parsedCursor.mode == 'desktop');
    if (preferDesktop) {
      final desktopPage = await _searchUserStatusesDesktop(
        cleanUid,
        query: cleanQuery,
        page: parsedCursor?.page ?? 1,
        sinceId: parsedCursor?.sinceId ?? '',
        filter: filter,
      );
      if (desktopPage != null) return desktopPage;
      // 已经进入 desktop 分页后中途失败，不再混切到其它游标体系。
      if (parsedCursor != null) {
        return const FeedPage([], null, hasMore: false);
      }
    }

    if (cleanQuery.isNotEmpty) {
      var page = parsedCursor?.mode == 'mobile'
          ? math.max(1, parsedCursor!.page)
          : math.max(1, int.tryParse(cursor ?? '1') ?? 1);
      final matched = <Status>[];
      var hasMore = false;
      for (var step = 0; step < 3; step++) {
        final res = await container(
          '231002${cleanUid}_-_MIX',
          extra: {'q': cleanQuery, if (page > 1) 'page': '$page'},
          force: force && step == 0,
        );
        for (final s in res.items) {
          if (filter.matches(s)) matched.add(s);
        }
        hasMore = res.items.isNotEmpty && res.hasMore != false;
        page++;
        if (matched.isNotEmpty || !hasMore) break;
      }
      return FeedPage(
        matched,
        hasMore ? ProfileSearchCursor(mode: 'mobile', page: page).encode() : null,
        hasMore: hasMore,
      );
    }

    // 纯按时间查找的兜底：沿博主时间线逐页扫描，超过时间下界即提前停止。
    var scanCursor = parsedCursor?.mode == 'scan'
        ? (parsedCursor!.sinceId.isEmpty ? null : parsedCursor.sinceId)
        : null;
    final matched = <Status>[];
    var hasMore = true;
    for (var step = 0; step < 5; step++) {
      final res = await userStatuses(
        cleanUid,
        sinceId: scanCursor,
        force: force && step == 0,
      );
      if (res.items.isEmpty) {
        hasMore = false;
        scanCursor = null;
        break;
      }
      var sawOlderNonPinned = false;
      for (final s in res.items) {
        if (filter.matches(s)) {
          matched.add(s);
        } else if (!s.isTop && isStatusBeforeTimeStart(s, filter)) {
          sawOlderNonPinned = true;
        }
      }
      scanCursor = res.sinceId;
      final canContinue =
          scanCursor != null && scanCursor.isNotEmpty && res.hasMore != false;
      if (sawOlderNonPinned || !canContinue) {
        hasMore = false;
        scanCursor = null;
        break;
      }
      if (matched.isNotEmpty) break;
    }
    return FeedPage(
      matched,
      hasMore && scanCursor != null
          ? ProfileSearchCursor(mode: 'scan', sinceId: scanCursor).encode()
          : null,
      hasMore: hasMore && scanCursor != null,
    );
  }

  Future<FeedPage?> _searchUserStatusesDesktop(
    String uid, {
    required String query,
    required int page,
    required String sinceId,
    required SearchFilter filter,
  }) async {
    var warmed = false;
    if (!_desktopSessionReady()) {
      await _warmDesktopXsrf(_desktopCookie(), uid: uid);
      warmed = true;
    }
    final params = buildProfileSearchParams(
      uid,
      query: query,
      page: page,
      sinceId: sinceId,
      filter: filter,
    );
    final target = Api.url(
      'https://weibo.com/ajax/statuses/searchProfile',
      params,
    );
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        final xsrf = _desktopXsrf();
        final root = await _desktopSearchFetcher(
          target,
          _desktopCookie(),
          referer: 'https://weibo.com/u/$uid',
          xsrfToken: xsrf.isEmpty ? null : xsrf,
        );
        if (root.intOf('ok', 0) <= 0) return null;
        final data = root.obj('data');
        if (data == null) return null;
        final list = data.arr('list') ?? const [];
        final items = <Status>[];
        for (final raw in list) {
          final s = Status.from(jObj(raw));
          if (s != null) items.add(s);
        }
        final bottomVisible = data.boolean('bottom_tips_visible');
        final rawSince = data.str('since_id').trim();
        final ended =
            bottomVisible ||
            rawSince == '-1' ||
            (items.isEmpty && (rawSince.isEmpty || rawSince == '0'));
        final nextSince = (rawSince == '-1' || rawSince == '0') ? '' : rawSince;
        final hasMore = !ended && (items.isNotEmpty || nextSince.isNotEmpty);
        return FeedPage(
          items,
          hasMore
              ? ProfileSearchCursor(
                  mode: 'desktop',
                  page: page + 1,
                  sinceId: nextSince,
                ).encode()
              : null,
          hasMore: hasMore,
        );
      } on ApiHttpException catch (e) {
        if (!warmed && (e.code == 400 || e.code == 403)) {
          warmed = true;
          await _warmDesktopXsrf(_desktopCookie(), uid: uid);
          continue;
        }
        return null;
      } on Object {
        return null;
      }
    }
    return null;
  }

  /// 个人主页「搜 TA 的微博」：优先桌面端 `searchProfile`，失败回退移动端 `231002`。
  Future<FeedPage> searchUserStatuses(
    String uid,
    String query, {
    int page = 1,
    bool force = false,
  }) async {
    final q = query.trim();
    if (uid.trim().isEmpty || q.isEmpty) return const FeedPage([], null);
    if (hasSession()) {
      final desktop = await _searchUserStatusesDesktop(
        uid.trim(),
        query: q,
        page: math.max(1, page),
        sinceId: '',
        filter: SearchFilter.empty,
      );
      if (desktop != null) {
        return FeedPage(
          desktop.items,
          desktop.hasMore == true ? '${page + 1}' : null,
          hasMore: desktop.hasMore,
        );
      }
    }
    final res = await container(
      '231002${uid}_-_MIX',
      extra: {'q': q, if (page > 1) 'page': '$page'},
      force: force,
    );
    return FeedPage(
      res.items,
      res.items.isEmpty ? null : '${page + 1}',
      hasMore: res.items.isNotEmpty,
    );
  }

  Future<bool> repost(
    String id,
    String mid,
    String text, {
    int visible = 0,
    bool alsoComment = false,
    bool commentOriginal = false,
  }) async {
    final isComment = (alsoComment ? 1 : 0) + (commentOriginal ? 2 : 0);
    final form = <String, String>{
      'id': id,
      'mid': mid.isEmpty ? id : mid,
      'content': text,
      if (visible != 0) 'visible': '$visible',
      if (isComment > 0) 'is_comment': '$isComment',
    };
    final ok = await _postOk('https://m.weibo.cn/api/statuses/repost', form);
    Api.cache?.clear();
    return ok;
  }

  /// 在微博线上拉黑 / 取消拉黑用户。
  ///
  /// 走桌面端 `weibo.com/ajax/profile/createBlock|destroyBlock`；若服务端返回
  /// 风控/验证错误，如实抛出由界面提示用户。
  Future<bool> setUserBlock(String uid, {required bool block}) async {
    _loginCookie();
    final cleanUid = uid.trim();
    if (cleanUid.isEmpty) throw ApiException('用户 ID 为空');
    await _warmDesktopXsrf(_desktopCookie());
    final url = block
        ? 'https://weibo.com/ajax/profile/createBlock'
        : 'https://weibo.com/ajax/profile/destroyBlock';
    final root = await Api.postDesktopJson(
      url,
      jsonEncode({'uid': cleanUid}),
      cookie: _desktopCookie(),
      xsrfToken: _desktopXsrf().isEmpty ? null : _desktopXsrf(),
      referer: 'https://weibo.com/u/$cleanUid',
    );
    if (root.intOf('ok', 0) == 1 || root.boolean('result')) return true;
    final verify = parseVerificationRequired(root);
    if (verify != null) throw verify;
    throw ApiException(root.str('msg', block ? '拉黑失败' : '取消拉黑失败'));
  }

  /// 把已关注的用户加入 / 移出指定的关注分组。
  Future<bool> assignFollowGroup(
    String uid,
    String gid, {
    required bool add,
  }) async {
    final cleanUid = uid.trim();
    final cleanGid = gid.trim();
    if (cleanUid.isEmpty || cleanGid.isEmpty) {
      throw ApiException('用户或分组信息为空');
    }
    final url = add
        ? 'https://m.weibo.cn/api/friendships/groups/members/add'
        : 'https://m.weibo.cn/api/friendships/groups/members/destroy';
    try {
      final ok = await _postOk(url, {'uid': cleanUid, 'list_id': cleanGid});
      if (ok) return true;
    } on ApiHttpException {
      // 回退到桌面端 setGroup 试一次。
    } on ApiException catch (e) {
      if (e is VerificationRequired) rethrow;
    }
    _loginCookie();
    await _warmDesktopXsrf(_desktopCookie());
    final root = await Api.postDesktopJson(
      'https://weibo.com/ajax/profile/setGroup',
      jsonEncode({
        'uid': cleanUid,
        'list_ids': add ? [cleanGid] : <String>[],
      }),
      cookie: _desktopCookie(),
      xsrfToken: _desktopXsrf().isEmpty ? null : _desktopXsrf(),
      referer: 'https://weibo.com/u/$cleanUid',
    );
    if (root.intOf('ok', 0) == 1) return true;
    throw ApiException(root.str('msg', '更新分组失败，可前往微博网页版调整'));
  }

  /// 尝试通过微博网页接口修改个人资料（昵称 / 简介 / 性别）。
  ///
  /// 微博对改昵称/资料的风控很严（可能要求年度会员、手机验证或特定网页令牌）；
  /// 服务端拒绝时会直接抛出真实原因，不会伪造成功。
  Future<bool> updateProfile({
    String? name,
    String? description,
    String? gender,
  }) async {
    _loginCookie();
    await _warmDesktopXsrf(_desktopCookie());
    final payload = <String, dynamic>{
      if (name != null) 'screen_name': name.trim(),
      if (description != null) 'description': description.trim(),
      if (gender != null && gender.isNotEmpty) 'gender': gender,
    };
    if (payload.isEmpty) return true;
    final root = await Api.postDesktopJson(
      'https://weibo.com/ajax/profile/edit',
      jsonEncode(payload),
      cookie: _desktopCookie(),
      xsrfToken: _desktopXsrf().isEmpty ? null : _desktopXsrf(),
      referer: 'https://weibo.com/',
    );
    if (root.intOf('ok', 0) == 1) {
      Api.cache?.clear();
      _avatarCacheKey = null;
      _notify();
      return true;
    }
    final verify = parseVerificationRequired(root);
    if (verify != null) throw verify;
    throw ApiException(root.str('msg', '微博网页接口暂不支持直接修改此项，请在网页版账号设置中完成'));
  }

  /// 尝试通过微博图床 + 网页接口更换在线头像。
  ///
  /// 先复用已有 [uploadImage] 上传得到 `pid`，再提交给网页资料接口；
  /// 若微博网页端风控拦截，抛出清晰提示引导用户在内置网页里完成裁剪与保存。
  Future<bool> uploadAvatar(
    List<int> bytes, {
    String mime = 'image/jpeg',
  }) async {
    _loginCookie();
    final pid = await uploadImage(bytes, mime: mime);
    if (pid.isEmpty) throw ApiException('头像上传失败');
    await _warmDesktopXsrf(_desktopCookie());
    final root = await Api.postDesktopJson(
      'https://weibo.com/ajax/profile/uploadAvatar',
      jsonEncode({'pid': pid}),
      cookie: _desktopCookie(),
      xsrfToken: _desktopXsrf().isEmpty ? null : _desktopXsrf(),
      referer: 'https://weibo.com/',
    );
    if (root.intOf('ok', 0) == 1) {
      Api.cache?.clear();
      _avatarCacheKey = null;
      _notify();
      return true;
    }
    throw ApiException(root.str('msg', '图片已上传，但微博网页接口拒绝直接更换头像，请在网页版账号设置中完成'));
  }

  Future<bool> publish(
    String text,
    List<String> picIds, {
    int visible = 0,
  }) async {
    final form = <String, String>{
      'content': text,
      'visible': '$visible',
      if (picIds.isNotEmpty) 'pic_ids': picIds.join(','),
    };
    final ok = await _postOk('https://m.weibo.cn/api/statuses/update', form);
    Api.cache?.clear();
    _notify();
    return ok;
  }

  Future<bool> deleteStatus(String id, {String mid = ''}) async {
    final targetMid = mid.isEmpty ? id : mid;
    final ok = await _postOk('https://m.weibo.cn/profile/delMyblog', {
      'mid': targetMid,
    });
    store.removeFavorite(id);
    if (targetMid != id) store.removeFavorite(targetMid);
    var changed = localFavoriteIds.remove(id) != null;
    if (targetMid != id && localFavoriteIds.remove(targetMid) != null) {
      changed = true;
    }
    if (changed) favoritesVersion++;
    deletedStatusIds[id] = true;
    if (targetMid.isNotEmpty) deletedStatusIds[targetMid] = true;
    deletedVersion++;
    Api.cache?.clear();
    _notify();
    return ok;
  }

  Future<List<EmojiSection>> emotions() async {
    final activeCookie = cookie() ?? '';
    if (_cachedEmotionSections.isNotEmpty &&
        _cachedEmotionCookie == activeCookie) {
      return _cachedEmotionSections;
    }
    List<EmojiSection> sections;
    try {
      final root = await Api.getDesktop(
        'https://weibo.com/ajax/statuses/config',
        activeCookie,
      );
      sections = parseWeiboEmotions(root);
    } on Object {
      sections = const [];
    }
    if (sections.isNotEmpty) {
      _cachedEmotionSections = sections;
      _cachedEmotionCookie = activeCookie;
      return sections;
    }
    return fallbackEmojiSections;
  }

  Future<List<User>> mentionCandidates(String query) async {
    final friends = await _loadMentionFriends();
    final trimmed = query.trim();
    if (trimmed.isEmpty) return friends.take(20).toList();
    final merged = <String, User>{};
    for (final user in friends) {
      if (user.name.toLowerCase().contains(trimmed.toLowerCase())) {
        merged.putIfAbsent(user.id, () => user);
      }
    }
    try {
      final searched = await searchUsers(trimmed, page: 1, force: false);
      for (final user in searched) {
        merged.putIfAbsent(user.id, () => user);
      }
    } on Object {
      // 搜索挂了就只用好友列表。
    }
    return merged.values.take(20).toList();
  }

  Future<List<User>> _loadMentionFriends() async {
    final uid = session?.uid ?? '';
    if (_cachedMentionFriends.isNotEmpty && _cachedMentionUid == uid) {
      return _cachedMentionFriends;
    }
    final activeCookie = cookie();
    if (activeCookie == null) return const [];
    var result = <User>[];
    try {
      final root = await _get(
        Api.url('https://m.weibo.cn/api/friendships/friends', {'page': '1'}),
        activeCookie,
        force: false,
      );
      final arr = root.obj('data')?.arr('users') ?? const [];
      result = [
        for (final item in arr)
          if (User.from(jObj(item)) case final user?) user,
      ];
    } on Object {
      result = const [];
    }
    if (result.isEmpty && uid.isNotEmpty) {
      try {
        result = await relations(
          uid,
          RelationKind.following,
          page: 1,
          force: false,
        );
      } on Object {
        result = const [];
      }
    }
    if (result.isNotEmpty) {
      _cachedMentionFriends = result;
      _cachedMentionUid = uid;
    }
    return result;
  }

  Future<List<TopicSuggestion>> topicCandidates(String query) async {
    final trimmed = query.trim().replaceAll(RegExp(r'^#+|#+$'), '');
    final activeCookie = cookie();
    if (trimmed.isEmpty) {
      if (_cachedHotspotTopics.isNotEmpty) return _cachedHotspotTopics;
      var topics = <TopicSuggestion>[];
      try {
        final root = await _get(
          'https://m.weibo.cn/api/suggest/hotspot',
          activeCookie,
          force: false,
        );
        topics = parseHotspotTopics(root);
      } on Object {
        topics = const [];
      }
      if (topics.isEmpty) {
        try {
          final hotItems = await hot(board: HotBoard.realtime, force: false);
          topics = [
            for (final item in hotItems.take(20))
              TopicSuggestion(item.title, desc: item.label),
          ];
        } on Object {
          topics = const [];
        }
      }
      if (topics.isNotEmpty) _cachedHotspotTopics = topics;
      return topics.take(20).toList();
    }
    final out = <String, TopicSuggestion>{};
    try {
      final root = await _get(
        Api.url('https://m.weibo.cn/api/suggest/shotspot', {
          'keyword': trimmed,
        }),
        activeCookie,
        force: false,
      );
      for (final topic in parseHotspotTopics(root)) {
        out.putIfAbsent(topic.title, () => topic);
      }
    } on Object {
      // 联想挂了还有搜索兜底。
    }
    if (out.isEmpty) {
      try {
        final topics = await searchTopics(trimmed, page: 1, force: false);
        for (final topic in topics) {
          final clean = topic.title.replaceAll(RegExp(r'^#+|#+$'), '');
          if (clean.isNotEmpty) {
            out.putIfAbsent(
              clean,
              () => TopicSuggestion(clean, desc: topic.desc1),
            );
          }
        }
      } on Object {
        // 同上。
      }
    }
    out.putIfAbsent(trimmed, () => TopicSuggestion(trimmed, desc: '新话题'));
    return out.values.take(20).toList();
  }

  Future<String> uploadImage(
    List<int> bytes, {
    String mime = 'image/jpeg',
  }) async {
    final cookie = _loginCookie();
    final fileName = mime.contains('png')
        ? 'pic.png'
        : mime.contains('gif')
        ? 'pic.gif'
        : mime.contains('webp')
        ? 'pic.webp'
        : 'pic.jpg';
    Future<Map<String, dynamic>> send(String token) => Api.upload(
      'https://m.weibo.cn/api/statuses/uploadPic',
      bytes: bytes,
      fileName: fileName,
      mime: mime,
      cookie: cookie,
      st: token,
    );
    var st = await this.st();
    Map<String, dynamic> root;
    try {
      root = await send(st);
    } on ApiHttpException catch (e) {
      if (!_isCsrfHttp(e)) rethrow;
      st = (await config(force: true)).st;
      root = await send(st);
    }
    if (root.str('pic_id').isEmpty &&
        (root.str('msg').toLowerCase().contains('st') || _isCsrfBody(root))) {
      st = (await config(force: true)).st;
      root = await send(st);
    }
    final id = root.str('pic_id');
    if (id.isEmpty) {
      throw ApiException(root.str('msg', '图片上传失败'), root.str('errno'));
    }
    return id;
  }

  Future<List<MessageItem>> messages(int page, {bool force = false}) async {
    final root = await _get(
      Api.url('https://m.weibo.cn/message/msglist', {'page': '$page'}),
      cookie(),
      force: force,
    );
    final arr = root.arr('data');
    if (arr == null) return const [];
    final out = <MessageItem>[];
    for (final item in arr) {
      final o = jObj(item);
      if (o == null) continue;
      out.add(
        MessageItem(
          id: o.str('id'),
          text: o.str('text'),
          createdAt: normalizeWeiboTime(o.str('created_at')),
          user: User.from(o.obj('user')),
          unread: o.intOf('unread'),
          scheme: o.str('scheme'),
          gid: chatGidOf(o.str('scheme')),
        ),
      );
    }
    return out;
  }

  /// 消息中心统一入口：`message/mentionsAt`、`message/mentionsCmt`、
  /// `message/cmt`、`message/attitude` 都是 `page=N` 翻页，翻到底时
  /// `data` 从数组变成 `false`（不是空数组，别按长度判断）。
  Future<NoticeBatch<T>> _notices<T>(
    String target,
    int page,
    T? Function(Map<String, dynamic>) parse, {
    bool force = false,
  }) async {
    final root = await _get(
      Api.url(target, {'page': '$page'}),
      cookie(),
      force: force,
    );
    if (root.intOf('ok', 0) != 1) {
      throw ApiException(
        firstNonEmpty([root.str('msg'), '通知加载失败']),
        root.str('errno'),
      );
    }
    final arr = root.arr('data');
    if (arr == null || arr.isEmpty) return NoticeBatch<T>(<T>[]);
    final items = <T>[];
    for (final item in arr) {
      final parsed = parse(jObj(item) ?? const {});
      if (parsed != null) items.add(parsed);
    }
    return NoticeBatch<T>(items, hasMore: items.isNotEmpty);
  }

  /// @我的微博。
  Future<NoticeBatch<Status>> atMe(int page, {bool force = false}) => _notices(
    'https://m.weibo.cn/message/mentionsAt',
    page,
    Status.from,
    force: force,
  );

  /// @我的评论：别人在评论里 @ 了你。
  Future<NoticeBatch<Comment>> atComments(int page, {bool force = false}) =>
      _notices(
        'https://m.weibo.cn/message/mentionsCmt',
        page,
        (o) => Comment.from(o, withStatus: true),
        force: force,
      );

  /// 收到的评论：别人评论了你的微博。
  Future<NoticeBatch<Comment>> commentsToMe(int page, {bool force = false}) =>
      _notices(
        'https://m.weibo.cn/message/cmt',
        page,
        (o) => Comment.from(o, withStatus: true),
        force: force,
      );

  static const _desktopLikesUrl = 'https://weibo.com/ajax/message/attitudes';
  static const _desktopLikesReferer = 'https://weibo.com/like/inbox';

  /// 收到的赞（含微博被赞与评论被赞）。
  ///
  /// `m.weibo.cn/message/attitude` 只返回微博被赞，不含自己的评论被点赞；
  /// 网页端 `weibo.com/ajax/message/attitudes` 同时返回微博赞与评论赞，按
  /// `max_id` / `next_cursor` 游标翻页。首屏优先走网页端，若桌面会话受阻则回退移动端。
  Future<NoticeBatch<LikeNotice>> likesToMe(
    int page, {
    String? cursor,
    bool force = false,
  }) async {
    final trimmedCursor = cursor?.trim() ?? '';
    final useDesktop = hasSession() && (page <= 1 || trimmedCursor.isNotEmpty);
    if (useDesktop) {
      try {
        return await _desktopLikesToMe(maxId: page <= 1 ? null : trimmedCursor);
      } on Object {
        // 续页已经处于桌面游标流时，不能混用移动端页码接口，直接把错误交给上层。
        if (page > 1) rethrow;
      }
    }
    return _notices(
      'https://m.weibo.cn/message/attitude',
      page,
      LikeNotice.from,
      force: force,
    );
  }

  Future<NoticeBatch<LikeNotice>> _desktopLikesToMe({String? maxId}) async {
    final target = Api.url(_desktopLikesUrl, {
      if (maxId != null && maxId.isNotEmpty) 'max_id': maxId,
    });
    var warmed = false;
    for (var attempt = 0; attempt < 2; attempt++) {
      final cookieHeader = _desktopCookie();
      final xsrf = _desktopXsrf();
      try {
        final root = await Api.getDesktop(
          target,
          cookieHeader,
          referer: _desktopLikesReferer,
          xsrfToken: xsrf.isEmpty ? null : xsrf,
        );
        if (root.intOf('ok', 0) == 1) {
          return parseDesktopLikesPage(root, currentCursor: maxId);
        }
        if (!warmed) {
          warmed = true;
          await _warmDesktopXsrf(cookieHeader);
          continue;
        }
        throw ApiException(_favoriteError(root, '通知加载失败'), root.str('errno'));
      } on ApiHttpException catch (e) {
        if (!warmed && (e.code == 400 || e.code == 403)) {
          warmed = true;
          await _warmDesktopXsrf(cookieHeader);
          continue;
        }
        rethrow;
      } on ApiException catch (e) {
        if (!warmed && e.message == '响应不是 JSON') {
          warmed = true;
          await _warmDesktopXsrf(cookieHeader);
          continue;
        }
        rethrow;
      }
    }
    throw ApiException('通知加载失败');
  }

  /// 聊天记录：接口给的是最新在前，群聊接口给的是旧→新，这里统一成最新在前。
  Future<ChatPage> chat({
    String uid = '',
    String gid = '',
    String? maxId,
    String? sinceId,
    int count = 20,
    bool force = false,
  }) async {
    final isGroup = gid.isNotEmpty;
    final params = <String, String?>{
      isGroup ? 'gid' : 'uid': isGroup ? gid : uid,
      'count': '$count',
      'max_id': maxId,
      'since_id': sinceId,
      if (sinceId != null) 'is_continuous': '1',
    };
    final root = await _get(
      Api.url(
        isGroup
            ? 'https://m.weibo.cn/api/groupchat/list'
            : 'https://m.weibo.cn/api/chat/list',
        params,
      ),
      cookie(),
      force: force,
    );
    if (root.intOf('ok', 1) == 0) {
      // errno 要带出去：20003 是对方注销，界面据此不再给「重试」。
      throw ApiException(root.str('msg', '聊天记录加载失败'), root.str('errno'));
    }
    final data = root.obj('data');
    if (data == null) return ChatPage.empty;
    return ChatPage.parse(data, isGroup: isGroup);
  }

  Future<ChatMessage?> sendChat(String uid, String text, {String gid = ''}) =>
      _sendChatForm(
        gid.isNotEmpty
            ? 'https://m.weibo.cn/api/groupchat/send'
            : 'https://m.weibo.cn/api/chat/send',
        gid.isNotEmpty
            ? {'gid': gid, 'content': text}
            : {'uid': uid, 'content': text},
      );

  Future<ChatMessage?> sendChatImage(
    String uid,
    String fids, {
    String gid = '',
  }) => _sendChatForm(
    gid.isNotEmpty
        ? 'https://m.weibo.cn/api/groupchat/send'
        : 'https://m.weibo.cn/api/chat/send',
    gid.isNotEmpty
        ? {'gid': gid, 'content': '', 'media_type': '1', 'fids': fids}
        : {'uid': uid, 'content': '', 'media_type': '1', 'fids': fids},
  );

  Future<ChatMessage?> _sendChatForm(
    String url,
    Map<String, String> form,
  ) async {
    final root = await _postJson(url, form);
    if (root.intOf('ok', 0) != 1) {
      // 关注门槛这类业务拦截，人话在 extra 里，msg 只有「出错了，未知错误」。
      throw ApiException(
        _firstNonEmpty([root.str('extra'), root.str('msg', '发送失败')]),
        root.str('errno'),
      );
    }
    final msgs = root.obj('data')?.arr('msgs');
    return ChatMessage.from(
      msgs == null || msgs.isEmpty ? null : jObj(msgs.first),
    );
  }

  /// 上传私信图片，返回 `fids`。
  Future<String> uploadChatImage(
    String uid,
    List<int> bytes, {
    String gid = '',
    String mime = 'image/jpeg',
  }) async {
    final cookie = _loginCookie();
    final name = 'chat.${mime.split('/').last}';
    Future<Map<String, dynamic>> send(String token) => Api.upload(
      'https://m.weibo.cn/api/chat/upload',
      bytes: bytes,
      fileName: name,
      mime: mime,
      cookie: cookie,
      st: token,
      field: 'file',
      extra: gid.isNotEmpty ? {'tochatid': gid} : {'tuid': uid},
    );
    var st = await this.st();
    Map<String, dynamic> root;
    try {
      root = await send(st);
    } on ApiHttpException catch (e) {
      if (!_isCsrfHttp(e)) rethrow;
      st = (await config(force: true)).st;
      root = await send(st);
    }
    if (root.intOf('ok', 0) != 1 &&
        (root.str('msg').toLowerCase().contains('st') || _isCsrfBody(root))) {
      st = (await config(force: true)).st;
      root = await send(st);
    }
    final fids = root.obj('data')?.str('fids') ?? '';
    if (fids.isEmpty) {
      throw ApiException(root.str('msg', '图片上传失败'), root.str('errno'));
    }
    return fids;
  }

  Future<User?> profileFor(
    String? cookie,
    String uid, {
    bool force = false,
  }) async {
    final url = Api.url('https://m.weibo.cn/api/container/getIndex', {
      'type': 'uid',
      'value': uid,
    });
    User? pick(Map<String, dynamic> root) {
      final user = User.from(root.obj('data')?.obj('userInfo'));
      if (user != null) {
        final cardId = extractFollowCardId(root);
        if (cardId.isNotEmpty) _rememberFollowCardId(uid, cardId);
      }
      return user;
    }
    User? remember(User? user) {
      if (user != null) _syncFollowedFromProfile(user, cookie);
      return user;
    }

    final first = remember(pick(await _get(url, cookie, force: force)));
    if (first != null) return first;
    // 首读可能来自缓存或风控页，强制刷新一次再判空。
    final second = remember(pick(await _get(url, cookie, force: true)));
    if (second != null) return second;
    final alt = Api.url('https://m.weibo.cn/api/container/getIndex', {
      'containerid': '100505$uid',
    });
    final third = remember(pick(await _get(alt, cookie, force: true)));
    if (third != null) return third;
    // 移动端 getIndex 在风控 / 部分账号上会回空 userInfo，桌面资料接口往往还正常；
    // 不兜这一层的话个人页会把正常账号显示成「找不到这个人」。
    try {
      final root = await Api.getDesktop(
        Api.url('https://weibo.com/ajax/profile/info', {'uid': uid}),
        cookie,
      );
      final desktop = remember(User.from(root.obj('data')?.obj('user')));
      if (desktop != null) return desktop;
    } on Object {
      // 兜底也失败就交给上层显示重试。
    }
    return null;
  }

  void _syncFollowedFromProfile(User user, String? usedCookie) {
    if (!hasSession() || usedCookie != session?.cookie) return;
    if (user.id.isEmpty || user.id == session?.uid) return;
    if (user.following) {
      rememberFollowedUser(user);
    } else {
      _ensureFollowedLoaded();
      if (_followedUsers.containsKey(user.id)) {
        _evictFollowedUser(user.id);
      }
    }
  }

  Future<User?> profile(String uid, {bool force = false}) =>
      profileFor(cookie(), uid, force: force);

  Future<String> ownUid() async {
    final uid = session?.uid ?? '';
    if (uid.isNotEmpty) return uid;
    return (await config()).uid;
  }

  /// 当前账号的头像地址。账号表在磁盘上，按「uid + 登录时间」缓存，
  /// 免得每个顶栏 / 底栏重建都读一次 `accounts.json`。
  String ownAvatar() {
    final active = session;
    final uid = active?.uid ?? '';
    final key = '$uid:${active?.savedAt ?? 0}';
    if (_avatarCacheKey == key) return _avatarCache;
    _avatarCacheKey = key;
    _avatarCache = '';
    if (uid.isEmpty) return _avatarCache;
    for (final account in store.accounts()) {
      if (account.uid == uid) {
        _avatarCache = account.avatar;
        break;
      }
    }
    return _avatarCache;
  }

  /// 博主主页微博流：
  /// - 登录态下优先走桌面端 `weibo.com/ajax/statuses/mymblog`（更完整、每页 20 条、
  ///   不漏掉移动端 H5 `107603` 偶发隐藏/跳页的微博，且保留博主自己的置顶/商业博）；
  /// - 桌面接口不可用或访客态时走移动端 `107603{uid}`，同时兼容 `since_id` 与 `page:N` 翻页。
  Future<FeedPage> userStatuses(
    String uid, {
    String? sinceId,
    bool force = false,
  }) async {
    final trimmed = (sinceId ?? '').trim();
    final desktopCursor = parseDesktopUserCursor(trimmed);
    if (desktopCursor != null) {
      return _userStatusesDesktop(
        uid,
        page: desktopCursor.page,
        sinceId: desktopCursor.sinceId,
      );
    }
    if (trimmed.isEmpty && hasSession()) {
      try {
        final page = await _userStatusesDesktop(uid, page: 1);
        if (page.items.isNotEmpty) return page;
      } on Object {
        // 桌面接口被拒或波动时自动回退到移动端 107603。
      }
    }
    return container(
      '107603$uid',
      sinceId: sinceId,
      extra: {'type': 'uid', 'value': uid},
      force: force,
      allowPromotedUid: uid,
    );
  }

  Future<FeedPage> _userStatusesDesktop(
    String uid, {
    required int page,
    String? sinceId,
  }) async {
    final target = Api.url('https://weibo.com/ajax/statuses/mymblog', {
      'uid': uid,
      'page': '$page',
      'feature': '0',
      if (sinceId != null && sinceId.isNotEmpty) 'since_id': sinceId,
    });
    var warmed = false;
    for (var attempt = 0; attempt < 2; attempt++) {
      final cookieHeader = _desktopCookie();
      final xsrf = _desktopXsrf();
      try {
        final root = await Api.getDesktop(
          target,
          cookieHeader,
          referer: 'https://weibo.com/u/$uid',
          xsrfToken: xsrf.isEmpty ? null : xsrf,
        );
        if (root.intOf('ok', 0) == 1 && root.obj('data') != null) {
          return _applyLikeStatesPage(
            parseDesktopUserStatuses(
              root,
              uid: uid,
              page: page,
              currentSinceId: sinceId,
            ),
          );
        }
        if (!warmed) {
          warmed = true;
          await _warmDesktopXsrf(cookieHeader);
          continue;
        }
        throw ApiException(
          _firstNonEmpty([root.str('message'), root.str('msg'), '加载失败']),
        );
      } on ApiHttpException catch (e) {
        if (!warmed && (e.code == 400 || e.code == 403)) {
          warmed = true;
          await _warmDesktopXsrf(cookieHeader);
          continue;
        }
        rethrow;
      } on ApiException catch (e) {
        if (!warmed && e.message == '响应不是 JSON') {
          warmed = true;
          await _warmDesktopXsrf(cookieHeader);
          continue;
        }
        rethrow;
      }
    }
    throw ApiException('加载失败');
  }

  /// 主页「精选」：这个人的热门微博（`231002{uid}_-_HOTMBLOG`）。
  ///
  /// 接口按页码翻页，`cardlistInfo.page` 给的是下一页的页码；未登录时翻页会回
  /// `ok:-100`（要登录），这时当到底处理，不要一直重试。
  Future<FeedPage> userFeatured(
    String uid, {
    int page = 1,
    bool force = false,
  }) async {
    final root = await _get(
      Api.url('https://m.weibo.cn/api/container/getIndex', {
        'containerid': '231002${uid}_-_HOTMBLOG',
        if (page > 1) 'page': '$page',
      }),
      cookie(),
      force: force,
    );
    if (root.intOf('ok', 1) == -100) {
      return const FeedPage([], null, hasMore: false);
    }
    final result = parseCards(root);
    final next = root.obj('data')?.obj('cardlistInfo')?.intOf('page', 0) ?? 0;
    final hasMore = result.items.isNotEmpty && next > page;
    return FeedPage(result.items, result.sinceId, hasMore: hasMore);
  }

  /// 主页「视频」：只列视频微博（`231567{uid}`），游标同样是 `since_id`。
  Future<FeedPage> userVideos(
    String uid, {
    String? sinceId,
    bool force = false,
  }) => container('231567$uid', sinceId: sinceId, force: force);

  /// 主页「相册」：网页版的图片墙（`ajax/profile/getImageWall`）。
  ///
  /// 这个接口只认 `weibo.com` 的 Referer，手机端 Referer 会回 403，所以走
  /// [Api.getDesktop]。第一页带上 `has_album=true` 才会把相册封面一起带回来；
  /// 翻页游标就是响应里的 `since_id`。
  Future<AlbumPage> userPhotos(
    String uid, {
    String? sinceId,
    bool force = false,
  }) async {
    final first = sinceId == null || sinceId.isEmpty;
    final url = Api.url('https://weibo.com/ajax/profile/getImageWall', {
      'uid': uid,
      if (first) 'has_album': 'true' else 'sinceid': sinceId,
    });
    var cookie = this.cookie() ?? '';
    if (cookie.isEmpty) cookie = await _visitorFor(null);
    final Map<String, dynamic> root;
    try {
      root = await Api.getDesktop(url, cookie);
    } on ApiHttpException catch (e) {
      if (e.code == 403 || e.code == 432) {
        throw ApiException('相册打不开，登录之后再试一次');
      }
      rethrow;
    }
    final data = root.obj('data');
    if (data == null) {
      final message = _firstNonEmpty([root.str('msg'), root.str('message')]);
      if (message.contains('登录')) {
        throw ApiException('相册需要登录后查看');
      }
      return const AlbumPage([], null);
    }
    final photos = <AlbumPhoto>[];
    for (final item in data.arr('list') ?? const []) {
      final photo = AlbumPhoto.from(jObj(item));
      if (photo != null) photos.add(photo);
    }
    final next = data.str('since_id');
    return AlbumPage(photos, next.isEmpty || next == sinceId ? null : next);
  }

  /// 共同关注列表：先试桌面端 `friendsInCommon`，回退移动端容器。
  Future<List<User>> commonFollows(
    String uid, {
    int page = 1,
    bool force = false,
  }) async {
    final cleanUid = uid.trim();
    if (cleanUid.isEmpty) return const [];
    final current = math.max(1, page);
    if (hasSession()) {
      try {
        final root = await Api.getDesktop(
          Api.url('https://weibo.com/ajax/friendships/friendsInCommon', {
            'uid': cleanUid,
            'page': '$current',
          }),
          _desktopCookieOrFallback(),
          xsrfToken: _desktopXsrf().isEmpty ? null : _desktopXsrf(),
          referer: 'https://weibo.com/u/$cleanUid',
        );
        final list =
            root.obj('data')?.arr('users') ??
            root.arr('users') ??
            root.arr('data');
        if (list != null) {
          return [
            for (final raw in list)
              if (User.from(jObj(raw)) != null) User.from(jObj(raw))!,
          ];
        }
      } on Object {
        // 回退移动端容器。
      }
    }
    final root = await _get(
      Api.url('https://m.weibo.cn/api/container/getIndex', {
        'containerid': '231051_-_common_-_$cleanUid',
        'page': '$current',
      }),
      cookie(),
      force: force,
    );
    return parseRelationUsers(root);
  }

  /// 「赞过的微博」列表：优先走网页版 `ajax/statuses/likelist`，隐私受限时返回空页。
  Future<FeedPage> userLikes(
    String uid, {
    int page = 1,
    bool force = false,
  }) async {
    final cleanUid = uid.trim();
    if (cleanUid.isEmpty) return const FeedPage([], null, hasMore: false);
    final current = math.max(1, page);
    if (hasSession()) {
      try {
        final root = await Api.getDesktop(
          Api.url('https://weibo.com/ajax/statuses/likelist', {
            'uid': cleanUid,
            'page': '$current',
          }),
          _desktopCookieOrFallback(),
          xsrfToken: _desktopXsrf().isEmpty ? null : _desktopXsrf(),
          referer: 'https://weibo.com/u/$cleanUid?tabtype=like',
        );
        if (root.intOf('ok', 1) == 1) {
          final arr =
              root.obj('data')?.arr('list') ??
              root.obj('data')?.arr('statuses');
          final items = _applyLikeStates(statusesOf(arr));
          return FeedPage(
            items,
            items.isNotEmpty ? '${current + 1}' : null,
            hasMore: items.length >= 10,
          );
        }
      } on Object {
        // 回退移动端容器。
      }
    }
    final res = await container(
      '231002${cleanUid}_-_LIKEMBLOG',
      extra: current > 1 ? {'page': '$current'} : const {},
      force: force,
    );
    return FeedPage(
      res.items,
      res.items.isNotEmpty ? '${current + 1}' : null,
      hasMore: res.items.isNotEmpty && res.hasMore != false,
    );
  }

  /// 微博线上黑名单用户列表（与 [setUserBlock] 配套）。
  Future<List<User>> onlineBlockList({int page = 1, bool force = false}) async {
    _loginCookie();
    final current = math.max(1, page);
    await _warmDesktopXsrf(_desktopCookie());
    final root = await Api.getDesktop(
      Api.url('https://weibo.com/ajax/setting/getFilteredUsers', {
        'page': '$current',
        'count': '20',
      }),
      _desktopCookie(),
      xsrfToken: _desktopXsrf().isEmpty ? null : _desktopXsrf(),
      referer: 'https://weibo.com/set/shield',
    );
    final data = root.obj('data');
    final arr =
        data?.arr('users') ??
        data?.arr('list') ??
        data?.arr('card_group') ??
        root.arr('users') ??
        root.arr('data');
    if (arr != null) {
      final out = <User>[];
      for (final raw in arr) {
        final obj = jObj(raw);
        final nested = obj?.obj('user') ?? obj;
        final user = User.from(nested);
        if (user != null) out.add(user);
      }
      return out;
    }
    if (root.intOf('ok', 1) != 1) {
      throw ApiException(root.str('msg', '获取黑名单失败'));
    }
    return const [];
  }

  /// 一键快转（`repost_type=2` / 空转发语快速转发）。
  Future<bool> fastRepost(String id, String mid) async {
    _loginCookie();
    try {
      await _warmDesktopXsrf(_desktopCookie());
      final root = await Api.postDesktopJson(
        'https://weibo.com/ajax/statuses/normal_repost',
        jsonEncode({
          'id': mid.isEmpty ? id : mid,
          'comment': '转发微博',
          'pic_id': '',
          'is_repost': 1,
          'comment_ori': 0,
          'is_comment': 0,
          'visible': 0,
        }),
        cookie: _desktopCookie(),
        xsrfToken: _desktopXsrf().isEmpty ? null : _desktopXsrf(),
        referer: 'https://weibo.com/',
      );
      if (root.intOf('ok', 0) == 1) {
        Api.cache?.clear();
        return true;
      }
    } on Object {
      // 回退移动端快转参数。
    }
    return repost(id, mid, '转发微博');
  }

  /// 网页端二维码扫码登录：申请二维码与 qrid。
  Future<({String qrid, String imageUrl})> qrLoginInit() async {
    final ts = DateTime.now().millisecondsSinceEpoch;
    final root = await Api.getDesktop(
      Api.url('https://passport.weibo.com/sso/v2/qrcode/image', {
        'entry': 'miniblog',
        'size': '180',
        '_t': '$ts',
      }),
      null,
      referer: 'https://weibo.com/',
    );
    final data = root.obj('data') ?? root;
    final qrid = data.str('qrid').trim();
    var imageUrl = normalizeMediaUrl(data.str('image').trim());
    if (qrid.isEmpty) {
      throw ApiException(root.str('msg', '获取登录二维码失败'));
    }
    if (imageUrl.isEmpty) {
      imageUrl = 'https://passport.weibo.com/sso/v2/qrcode/image?qrid=$qrid';
    }
    return (qrid: qrid, imageUrl: imageUrl);
  }

  /// 网页端二维码扫码登录：轮询状态。
  ///
  /// 返回 `status`: `waiting` / `scanned` / `confirmed` / `expired` / `error`。
  Future<({String status, String message, String alt})> qrLoginCheck(
    String qrid,
  ) async {
    final clean = qrid.trim();
    if (clean.isEmpty) {
      return (status: 'expired', message: '二维码已失效', alt: '');
    }
    final root = await Api.getDesktop(
      Api.url('https://passport.weibo.com/sso/v2/qrcode/check', {
        'entry': 'miniblog',
        'qrid': clean,
        '_t': '${DateTime.now().millisecondsSinceEpoch}',
      }),
      null,
      referer: 'https://weibo.com/',
    );
    final retcode = root.intOf('retcode', -1);
    final msg = root.str('msg');
    final data = root.obj('data');
    if (retcode == 20000000) {
      return (
        status: 'confirmed',
        message: '登录成功',
        alt: data?.str('alt') ?? '',
      );
    }
    if (retcode == 50114001) {
      return (status: 'waiting', message: '等待扫码', alt: '');
    }
    if (retcode == 50114002) {
      return (status: 'scanned', message: '已扫码，请在手机上确认', alt: '');
    }
    if (retcode == 50114003) {
      return (status: 'expired', message: '二维码已过期，请刷新', alt: '');
    }
    return (
      status: 'error',
      message: msg.isEmpty ? '扫码状态查询失败（$retcode）' : msg,
      alt: '',
    );
  }

  /// 用扫码确认后拿到的 `alt` 票据兑换完整微博 Cookie 并登录。
  Future<Account?> qrLoginComplete(String alt) async {
    final clean = alt.trim();
    if (clean.isEmpty) throw ApiException('缺少扫码登录票据');
    final uri = Api.url('https://passport.weibo.com/sso/v2/login', {
      'entry': 'miniblog',
      'returntype': 'TEXT',
      'crossdomain': '1',
      'cdult': '3',
      'domain': 'sina.com.cn',
      'alt': clean,
      'savestate': '30',
    });
    // 保留域表：passport.weibo.com 的 ALC / login.sina.com.cn 的长期凭证
    // 是后续静默续期的唯一依据，不能像旧实现那样全塞进 .weibo.cn。
    var collected = <String, String>{};
    final prevSink = Api.cookieSink;
    Api.cookieSink = (url, setCookies) {
      collected = CookieVault.absorb(collected, url, setCookies);
    };
    try {
      await Api.getDesktop(uri, null, referer: 'https://weibo.com/');
    } finally {
      Api.cookieSink = prevSink;
    }
    final cookieHeader = CookieVault.authHeader(collected, 'm.weibo.cn');
    if (!cookieHeader.contains('SUB=')) {
      throw ApiException('扫码票据兑换 Cookie 失败，请重试或使用网页登录');
    }
    return loginWithCookie(cookieHeader, cookies: collected);
  }

  /// 尝试调用微博网页端自带翻译接口（若不可用则抛出异常交由翻译器降级）。
  Future<String> translateWithWeibo(
    String text, {
    String targetLang = 'zh-CN',
  }) async {
    final clean = text.trim();
    if (clean.isEmpty) return '';
    await _warmDesktopXsrf(_desktopCookie());
    final root = await Api.postDesktopJson(
      'https://weibo.com/ajax/statuses/translate',
      jsonEncode({'text': clean, 'target': targetLang}),
      cookie: _desktopCookie(),
      xsrfToken: _desktopXsrf().isEmpty ? null : _desktopXsrf(),
      referer: 'https://weibo.com/',
    );
    final translated = firstNonEmpty([
      root.obj('data')?.str('translated_text') ?? '',
      root.obj('data')?.str('text') ?? '',
      root.str('translated_text'),
    ]).trim();
    if (translated.isNotEmpty) return translated;
    throw ApiException(root.str('msg', '微博翻译接口不可用'));
  }

  /// 发博地理位置 POI 搜索。
  Future<List<NearbyPlace>> searchPois(
    String query, {
    double lat = 39.9042,
    double lon = 116.4074,
  }) async {
    final root = await _get(
      Api.url('https://m.weibo.cn/api/container/getIndex', {
        'containerid': '2306860024_____8008631000000000000',
        'q': query.trim(),
        'lat': '$lat',
        'lon': '$lon',
        'needlocation': '1',
      }),
      cookie(),
      force: true,
    );
    return parseNearbyPlaces(root);
  }

  /// 设置自己某条微博的评论权限（`0=所有人`、`1=仅我关注`、`2=仅粉丝`、`3=关闭评论`）。
  Future<bool> setCommentPermission(String id, int permissionCode) async {
    _loginCookie();
    await _warmDesktopXsrf(_desktopCookie());
    final root = await Api.postDesktopJson(
      'https://weibo.com/ajax/statuses/modifyCommentManage',
      jsonEncode({
        'id': id,
        'comment_manage_info': {'approval_comment_type': permissionCode},
      }),
      cookie: _desktopCookie(),
      xsrfToken: _desktopXsrf().isEmpty ? null : _desktopXsrf(),
      referer: 'https://weibo.com/',
    );
    if (root.intOf('ok', 0) == 1) return true;
    throw ApiException(root.str('msg', '修改评论权限失败'));
  }

  /// 修改自己某条微博的可见范围（0=公开，1=仅自己，6=好友圈，10=粉丝）。
  Future<bool> modifyStatusVisibility(String id, int visibleCode) async {
    _loginCookie();
    await _warmDesktopXsrf(_desktopCookie());
    final root = await Api.postDesktopJson(
      'https://weibo.com/ajax/statuses/modifyVisible',
      jsonEncode({'ids': id, 'visible': visibleCode}),
      cookie: _desktopCookie(),
      xsrfToken: _desktopXsrf().isEmpty ? null : _desktopXsrf(),
      referer: 'https://weibo.com/',
    );
    if (root.intOf('ok', 0) == 1) {
      Api.cache?.clear();
      return true;
    }
    throw ApiException(root.str('msg', '修改可见范围失败'));
  }

  /// 置顶 / 取消置顶自己的某条微博。
  Future<bool> setStatusTop(String id, {required bool top}) async {
    _loginCookie();
    await _warmDesktopXsrf(_desktopCookie());
    final url = top
        ? 'https://weibo.com/ajax/statuses/setTop'
        : 'https://weibo.com/ajax/statuses/cancelTop';
    final root = await Api.postDesktopJson(
      url,
      jsonEncode({'id': id}),
      cookie: _desktopCookie(),
      xsrfToken: _desktopXsrf().isEmpty ? null : _desktopXsrf(),
      referer: 'https://weibo.com/',
    );
    if (root.intOf('ok', 0) == 1) {
      Api.cache?.clear();
      return true;
    }
    throw ApiException(root.str('msg', top ? '置顶失败' : '取消置顶失败'));
  }

  /// 编辑已发布的微博（受官方会员/时间窗限制）。
  Future<bool> editStatus(
    String id,
    String mid,
    String text, {
    List<String> picIds = const [],
    int visible = 0,
  }) async {
    _loginCookie();
    await _warmDesktopXsrf(_desktopCookie());
    final root = await Api.postDesktopJson(
      'https://weibo.com/ajax/statuses/edit',
      jsonEncode({
        'id': id,
        'mid': mid.isEmpty ? id : mid,
        'content': text,
        'pic_id': picIds.join(','),
        'visible': visible,
      }),
      cookie: _desktopCookie(),
      xsrfToken: _desktopXsrf().isEmpty ? null : _desktopXsrf(),
      referer: 'https://weibo.com/',
    );
    if (root.intOf('ok', 0) == 1) {
      Api.cache?.clear();
      return true;
    }
    throw ApiException(root.str('msg', '编辑微博失败'));
  }

  /// 发起投票并挂载返回对象 ID / 链接。
  Future<String> createVote({
    required String title,
    required List<String> options,
    required bool multiSelect,
    required Duration duration,
  }) async {
    _loginCookie();
    await _warmDesktopXsrf(_desktopCookie());
    final endTime = DateTime.now().add(duration).millisecondsSinceEpoch ~/ 1000;
    final root = await Api.postDesktopJson(
      'https://weibo.com/ajax/vote/create',
      jsonEncode({
        'title': title.trim(),
        'type': multiSelect ? 1 : 0,
        'options': [
          for (final opt in options) {'title': opt.trim()},
        ],
        'end_time': endTime,
      }),
      cookie: _desktopCookie(),
      xsrfToken: _desktopXsrf().isEmpty ? null : _desktopXsrf(),
      referer: 'https://weibo.com/',
    );
    final url = firstNonEmpty([
      root.obj('data')?.str('url') ?? '',
      root.obj('data')?.str('page_url') ?? '',
      root.str('url'),
    ]);
    if (url.isNotEmpty) return url;
    final voteId = firstNonEmpty([
      root.obj('data')?.str('id') ?? '',
      root.str('id'),
    ]);
    if (voteId.isNotEmpty) {
      return 'https://vote.weibo.com/h5/index/index?vote_id=$voteId';
    }
    throw ApiException(root.str('msg', '发起投票失败'));
  }

  /// 查询定时待发微博列表。
  Future<List<Map<String, dynamic>>> scheduledStatuses() async {
    _loginCookie();
    await _warmDesktopXsrf(_desktopCookie());
    final root = await Api.getDesktop(
      'https://weibo.com/ajax/statuses/schedule/list',
      _desktopCookie(),
      xsrfToken: _desktopXsrf().isEmpty ? null : _desktopXsrf(),
      referer: 'https://weibo.com/',
    );
    final arr = root.obj('data')?.arr('list') ?? root.arr('list') ?? const [];
    return [
      for (final e in arr)
        if (jObj(e) != null) jObj(e)!,
    ];
  }

  /// 取消一条定时待发微博。
  Future<bool> cancelScheduledStatus(String id) async {
    _loginCookie();
    await _warmDesktopXsrf(_desktopCookie());
    final root = await Api.postDesktopJson(
      'https://weibo.com/ajax/statuses/schedule/cancel',
      jsonEncode({'id': id}),
      cookie: _desktopCookie(),
      xsrfToken: _desktopXsrf().isEmpty ? null : _desktopXsrf(),
      referer: 'https://weibo.com/',
    );
    if (root.intOf('ok', 0) == 1) return true;
    throw ApiException(root.str('msg', '取消定时微博失败'));
  }

  /// 撤回一条私信（仅自己 2 分钟内发出的消息）。
  Future<bool> recallDirectMessage(String msgId, {String gid = ''}) async {
    _loginCookie();
    final form = <String, String>{'id': msgId, if (gid.isNotEmpty) 'gid': gid};
    return _postOk('https://m.weibo.cn/api/chat/recall', form);
  }

  /// 删除单条私信记录。
  Future<bool> deleteDirectMessage(String msgId, {String gid = ''}) async {
    _loginCookie();
    final form = <String, String>{'id': msgId, if (gid.isNotEmpty) 'gid': gid};
    return _postOk('https://m.weibo.cn/api/chat/delete', form);
  }

  /// 将一条微博直接作为私信发送给好友。
  Future<bool> shareStatusToDm(
    String uid,
    Status status, {
    String note = '',
  }) async {
    _loginCookie();
    final link = 'https://m.weibo.cn/detail/${status.id}';
    final snippet = status.plainText.trim().replaceAll(RegExp(r'\s+'), ' ');
    final trimmed = snippet.length > 60
        ? '${snippet.substring(0, 60)}…'
        : snippet;
    final body = [
      if (note.trim().isNotEmpty) note.trim(),
      '【${status.user?.name ?? '微博'}】$trimmed',
      link,
    ].join('\n');
    final sent = await sendChat(uid, body);
    return sent != null;
  }

  /// 关注 / 粉丝列表：自己的走 `selffollowed` / `selffans`，别人的走 `231051`。
  Future<List<User>> relations(
    String uid,
    RelationKind kind, {
    required int page,
    bool force = false,
  }) async {
    final own = uid.isNotEmpty && uid == await ownUid();
    final cid = switch (kind) {
      RelationKind.following =>
        own ? '231093_-_selffollowed' : '231051_-_followers_-_$uid',
      RelationKind.followers =>
        own ? '231016_-_selffans' : '231051_-_fans_-_$uid',
    };
    final current = math.max(1, page);
    final params = <String, String?>{
      'containerid': cid,
      if (kind == RelationKind.following)
        'page': '$current'
      else
        'since_id': '${(current - 1) * _relationPageSize}',
    };
    final root = await _get(
      Api.url('https://m.weibo.cn/api/container/getIndex', params),
      cookie(),
      force: force,
    );
    final users = parseRelationUsers(root);
    if (own && kind == RelationKind.following && users.isNotEmpty) {
      _rememberFollowedUsers([
        for (final user in users)
          user.following ? user : user.copyWith(following: true),
      ]);
    }
    return users;
  }

  // ---- 已关注博主索引与搜索候选推荐 ----

  void _ensureFollowedLoaded() {
    final uid = session?.uid ?? '';
    if (uid.isEmpty) {
      _followedUsersOwner = '';
      _followedUsers = <String, User>{};
      _followedUsersAt = 0;
      return;
    }
    if (_followedUsersOwner == uid) return;
    _followedUsersOwner = uid;
    final stored = store.followedUsers(uid);
    _followedUsers = {for (final user in stored.users) user.id: user};
    _followedUsersAt = stored.updatedAt;
    _followedUsersDirty = false;
  }

  void _ensureTaggedLoaded() {
    if (_taggedUsersLoaded) return;
    _taggedUsersLoaded = true;
    _taggedUsers = store.taggedUsers();
  }

  /// 记下一位当前账号已关注的博主（供搜索候选项即时匹配）。
  void rememberFollowedUser(User user, {bool persist = true}) {
    _rememberFollowedUsers([user], persist: persist);
  }

  void _rememberFollowedUsers(Iterable<User> users, {bool persist = true}) {
    final ownerUid = session?.uid ?? '';
    if (ownerUid.isEmpty) return;
    _ensureFollowedLoaded();
    var changed = false;
    for (final raw in users) {
      if (raw.id.isEmpty || raw.name.isEmpty || raw.id == ownerUid) continue;
      final normalized = raw.following ? raw : raw.copyWith(following: true);
      final prev = _followedUsers[normalized.id];
      final merged = prev == null
          ? normalized
          : mergeUserSnapshot(prev, normalized);
      if (prev == null ||
          prev.name != merged.name ||
          prev.remark != merged.remark ||
          prev.avatar != merged.avatar ||
          prev.verified != merged.verified ||
          prev.description != merged.description ||
          prev.verifiedReason != merged.verifiedReason ||
          prev.specialFollow != merged.specialFollow ||
          prev.followers != merged.followers) {
        _followedUsers[merged.id] = merged;
        changed = true;
      }
    }
    if (changed && persist) {
      store.saveFollowedUsers(
        ownerUid,
        _followedUsers.values.toList(),
        updatedAt: _followedUsersAt > 0
            ? _followedUsersAt
            : DateTime.now().millisecondsSinceEpoch,
      );
    }
  }

  void _evictFollowedUser(String uid, {bool persist = true}) {
    final ownerUid = session?.uid ?? '';
    if (ownerUid.isEmpty || uid.isEmpty) return;
    _ensureFollowedLoaded();
    if (_followedUsers.remove(uid) == null) return;
    if (persist) {
      store.saveFollowedUsers(
        ownerUid,
        _followedUsers.values.toList(),
        updatedAt: _followedUsersAt > 0
            ? _followedUsersAt
            : DateTime.now().millisecondsSinceEpoch,
      );
    }
  }

  /// 记下一位本机打了「特别 / 悄悄 / 本地」关注标记的博主快照。
  void rememberTaggedUser(User user) {
    if (user.id.isEmpty || user.name.isEmpty) return;
    _ensureTaggedLoaded();
    final prev = _taggedUsers[user.id];
    final merged = prev == null ? user : mergeUserSnapshot(prev, user);
    _taggedUsers[user.id] = merged;
    store.saveTaggedUser(merged);
  }

  /// 清除本机关注标记时移除对应快照（若微博账号仍关注对方，在线缓存不受影响）。
  void removeTaggedUser(String uid) {
    if (uid.isEmpty) return;
    _ensureTaggedLoaded();
    if (_taggedUsers.remove(uid) != null) {
      store.removeTaggedUser(uid);
    }
  }

  Iterable<User> _knownFollowedSnapshot() {
    _ensureFollowedLoaded();
    _ensureTaggedLoaded();
    final out = <String, User>{};
    if (hasSession()) {
      out.addAll(_followedUsers);
    }
    for (final entry in _taggedUsers.entries) {
      if (followTags.tagOf(entry.key) == null) continue;
      final prev = out[entry.key];
      out[entry.key] = prev == null
          ? entry.value
          : mergeUserSnapshot(prev, entry.value);
    }
    return out.values;
  }

  /// 后台预热当前账号的已关注博主列表（分页拉取并落盘），供搜索框 0ms 本地联想。
  Future<List<User>> warmFollowedUsers({bool force = false}) {
    if (!hasSession()) return Future.value(const []);
    _ensureFollowedLoaded();
    final fresh =
        !_followedUsersDirty &&
        _followedUsers.isNotEmpty &&
        DateTime.now().millisecondsSinceEpoch - _followedUsersAt <
            _followedUsersTtlMs;
    if (!force && fresh) {
      return Future.value(_followedUsers.values.toList());
    }
    final pending = _followedSyncPending;
    if (pending != null) return pending;
    final future = _syncFollowedUsers(force: force);
    _followedSyncPending = future;
    future.whenComplete(() {
      if (identical(_followedSyncPending, future)) {
        _followedSyncPending = null;
      }
    });
    return future;
  }

  Future<List<User>> _syncFollowedUsers({required bool force}) async {
    final activeCookie = session?.cookie;
    if (activeCookie == null) return const [];
    final ownerUid = await ownUid();
    if (ownerUid.isEmpty) return const [];

    final fetched = <String, User>{};
    var useRelationsFallback = false;
    var reachedEnd = false;

    for (var page = 1; page <= _followedSyncMaxPages; page++) {
      List<User> batch = const [];
      if (!useRelationsFallback) {
        try {
          final root = await _get(
            Api.url('https://m.weibo.cn/api/friendships/friends', {
              'page': '$page',
            }),
            activeCookie,
            force: force && page == 1,
          );
          final arr = root.obj('data')?.arr('users') ?? const [];
          batch = [
            for (final item in arr)
              if (User.from(jObj(item)) case final user?)
                user.following ? user : user.copyWith(following: true),
          ];
        } on Object {
          batch = const [];
        }
        if (page == 1 && batch.isEmpty) {
          useRelationsFallback = true;
        }
      }
      if (useRelationsFallback) {
        try {
          final users = await relations(
            ownerUid,
            RelationKind.following,
            page: page,
            force: force && page == 1,
          );
          batch = [
            for (final user in users)
              user.following ? user : user.copyWith(following: true),
          ];
        } on Object {
          break;
        }
      }
      if (batch.isEmpty) {
        reachedEnd = true;
        break;
      }
      var added = 0;
      for (final user in batch) {
        if (user.id.isEmpty || user.name.isEmpty || user.id == ownerUid) {
          continue;
        }
        if (!fetched.containsKey(user.id)) added++;
        final prev = fetched[user.id];
        fetched[user.id] = prev == null ? user : mergeUserSnapshot(prev, user);
      }
      if (added == 0) {
        reachedEnd = true;
        break;
      }
    }

    // 同步期间如果切换了账号或退出登录，丢弃这批旧账号结果。
    if (!hasSession() || (session?.uid ?? '') != ownerUid) return const [];

    _ensureFollowedLoaded();
    if (fetched.isNotEmpty) {
      if (reachedEnd) {
        final next = <String, User>{};
        for (final entry in fetched.entries) {
          final prev = _followedUsers[entry.key];
          next[entry.key] = prev == null
              ? entry.value
              : mergeUserSnapshot(prev, entry.value);
        }
        _followedUsers = next;
      } else {
        for (final entry in fetched.entries) {
          final prev = _followedUsers[entry.key];
          _followedUsers[entry.key] = prev == null
              ? entry.value
              : mergeUserSnapshot(prev, entry.value);
        }
      }
      _followedUsersAt = DateTime.now().millisecondsSinceEpoch;
      _followedUsersDirty = false;
      store.saveFollowedUsers(
        ownerUid,
        _followedUsers.values.toList(),
        updatedAt: _followedUsersAt,
      );
      if (_cachedMentionFriends.isEmpty || _cachedMentionUid != ownerUid) {
        _cachedMentionFriends = _followedUsers.values.take(40).toList();
        _cachedMentionUid = ownerUid;
      }
    }
    return _followedUsers.values.toList();
  }

  /// 本地即时匹配已关注博主（0ms，不发网络请求）：覆盖在线关注缓存与本机关注标记。
  List<User> matchFollowedUsersLocally(String query, {int limit = 5}) {
    return matchFollowedCandidates(
      query: query,
      followed: _knownFollowedSnapshot(),
      tagOf: followTags.tagOf,
      limit: limit,
    );
  }

  /// 完整匹配已关注博主：结合预热的关注列表与用户搜索结果（补齐超出缓存页数的关注，
  /// 并顺手清理在网页端已取关的旧缓存）。
  Future<List<User>> matchFollowedUsers(String query, {int limit = 5}) async {
    final clean = normalizeFollowedQuery(query);
    if (clean.isEmpty) return const [];

    var remoteHits = const <User>[];
    if (hasSession()) {
      final results = await Future.wait<Object?>([
        warmFollowedUsers().catchError((_) => const <User>[]),
        searchUsers(
          clean,
          page: 1,
          force: false,
        ).catchError((_) => const <User>[]),
      ]);
      final searched = (results[1] as List<User>?) ?? const <User>[];
      final own = session?.uid ?? '';
      final followedRemote = <User>[];
      for (final user in searched) {
        if (user.id.isEmpty || user.id == own) continue;
        if (user.following) {
          followedRemote.add(user);
        } else if (followTags.tagOf(user.id) != null) {
          followedRemote.add(user);
        } else {
          _ensureFollowedLoaded();
          if (_followedUsers.containsKey(user.id)) {
            _evictFollowedUser(user.id);
          }
        }
      }
      if (followedRemote.isNotEmpty) {
        _rememberFollowedUsers([
          for (final user in followedRemote)
            if (user.following) user,
        ]);
      }
      remoteHits = followedRemote;
    }

    return matchFollowedCandidates(
      query: clean,
      followed: _knownFollowedSnapshot(),
      remoteHits: remoteHits,
      tagOf: followTags.tagOf,
      limit: limit,
    );
  }

  Future<FeedPage> favorites({String? cursor, bool force = false}) async =>
      FeedPage(store.favorites(), null);

  /// 解析同城分页游标：格式 `p=<页码>|<原max_id>`（兼容旧版裸 `max_id`）。
  /// `m.weibo.cn/api/feed/trendtop` 翻页时会返回相同 `max_id`，靠递增 `page` 并跳过缓存
  /// 持续拉取新内容，避免第 3 页命中第 2 页磁盘缓存导致提前到底。
  static ({int page, String? rawMaxId}) parseNearbyCursor(String? cursor) {
    if (cursor == null || cursor.isEmpty) {
      return (page: 1, rawMaxId: null);
    }
    if (cursor.startsWith('p=')) {
      final sep = cursor.indexOf('|');
      final pageStr = sep < 0 ? cursor.substring(2) : cursor.substring(2, sep);
      final raw = sep < 0 ? '' : cursor.substring(sep + 1);
      final page = math.max(1, int.tryParse(pageStr) ?? 1);
      return (page: page, rawMaxId: raw.isEmpty ? null : raw);
    }
    return (page: 2, rawMaxId: cursor);
  }

  Future<FeedPage> nearby(
    String lat,
    String lon, {
    String? maxId,
    bool force = false,
  }) async {
    final parsed = parseNearbyCursor(maxId);
    final page = await _statusFeed(
      'https://m.weibo.cn/api/feed/trendtop',
      parsed.rawMaxId,
      force || parsed.page > 1,
      extra: {
        'containerid': '102803_2222',
        'lat': lat,
        'lon': lon,
        if (parsed.page > 1) 'page': '${parsed.page}',
      },
    );
    if (page.items.isEmpty) return const FeedPage([], null);
    final nextRaw = page.sinceId ?? parsed.rawMaxId ?? '';
    return FeedPage(page.items, 'p=${parsed.page + 1}|$nextRaw');
  }

  Future<List<NearbyPlace>> nearbyCities({bool force = false}) async {
    final root = await _get(
      Api.url('https://m.weibo.cn/api/container/getIndex', {
        'containerid': '2306860024_____8008631000000000000',
        'needlocation': '1',
        'extparam': 'city',
      }),
      cookie(),
      force: force,
    );
    return parseNearbyPlaces(root);
  }

  void clearLocalHistory() => store.clearHistory();
}

String _firstNonEmpty(List<String> values) {
  for (final value in values) {
    if (value.isNotEmpty) return value;
  }
  return '';
}

int? _oldestStatusId(List<Status>? items) {
  if (items == null || items.isEmpty) return null;
  int? oldest;
  for (final item in items) {
    final id = int.tryParse(item.id);
    if (id == null) continue;
    oldest = oldest == null ? id : math.min(oldest, id);
  }
  return oldest;
}

/// 合并后的第 [size] 条微博 id，作为这一页的时间切点。
int? _tagFeedCut(Map<String, List<Status>> fetched, int size) {
  if (size <= 0) return null;
  final ids =
      fetched.values
          .expand((items) => items)
          .map((s) => int.tryParse(s.id))
          .whereType<int>()
          .toList()
        ..sort((a, b) => b.compareTo(a));
  if (ids.length < size) return null;
  return ids[size - 1];
}
