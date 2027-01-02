import 'follow_tags.dart';
import 'models.dart';

final _leadingAt = RegExp(r'^@+');

/// 规范化博主搜索词：去掉首尾空白及开头的 `@`，支持 `@昵称` 直接命中。
String normalizeFollowedQuery(String raw) =>
    raw.trim().replaceFirst(_leadingAt, '').trim();

/// 把命中子串拆成高亮与普通两类片段（不区分大小写），供搜索候选项着色。
///
/// 当 Unicode 大小写折叠改变字符长度（例如 `'İ'.toLowerCase() == 'i\u0307'`）时，
/// 通过原始下标映射避免 `substring` 越界或错位，保证拼接结果恒等于 [text]。
List<({String text, bool hit})> highlightMatchSlices(
  String text,
  String query,
) {
  final clean = normalizeFollowedQuery(query);
  if (text.isEmpty || clean.isEmpty) {
    return text.isEmpty ? const [] : [(text: text, hit: false)];
  }
  final lowerText = text.toLowerCase();
  final lowerQuery = clean.toLowerCase();
  if (lowerQuery.isEmpty) return [(text: text, hit: false)];
  if (lowerText.length == text.length && lowerQuery.length == clean.length) {
    final out = <({String text, bool hit})>[];
    var cursor = 0;
    while (cursor < text.length) {
      final idx = lowerText.indexOf(lowerQuery, cursor);
      if (idx < 0) {
        out.add((text: text.substring(cursor), hit: false));
        break;
      }
      if (idx > cursor) {
        out.add((text: text.substring(cursor, idx), hit: false));
      }
      out.add((text: text.substring(idx, idx + clean.length), hit: true));
      cursor = idx + clean.length;
    }
    return out;
  }

  // Unicode 变长折叠回退：建立 lowerText 每个 code unit 对应的原字符串下标。
  final buf = StringBuffer();
  final origStart = <int>[];
  final origEnd = <int>[];
  for (var i = 0; i < text.length; i++) {
    final folded = text[i].toLowerCase();
    buf.write(folded);
    for (var j = 0; j < folded.length; j++) {
      origStart.add(i);
      origEnd.add(i + 1);
    }
  }
  final foldedText = buf.toString();
  final out = <({String text, bool hit})>[];
  var searchFrom = 0;
  var origCursor = 0;
  while (searchFrom < foldedText.length) {
    final idx = foldedText.indexOf(lowerQuery, searchFrom);
    if (idx < 0) break;
    final matchOrigStart = origStart[idx];
    final matchOrigEnd = origEnd[idx + lowerQuery.length - 1];
    if (matchOrigStart >= origCursor) {
      if (matchOrigStart > origCursor) {
        out.add((text: text.substring(origCursor, matchOrigStart), hit: false));
      }
      out.add((text: text.substring(matchOrigStart, matchOrigEnd), hit: true));
      origCursor = matchOrigEnd;
    }
    searchFrom = idx + lowerQuery.length;
  }
  if (origCursor < text.length) {
    out.add((text: text.substring(origCursor), hit: false));
  }
  return out;
}

/// 合并同一位博主的缓存与远端快照，保留更完整的头像、简介、备注与认证信息。
User mergeUserSnapshot(User base, User incoming) {
  final avatar = incoming.avatar.isNotEmpty ? incoming.avatar : base.avatar;
  final name = incoming.name.isNotEmpty ? incoming.name : base.name;
  final remark = incoming.remark.isNotEmpty ? incoming.remark : base.remark;
  final description = incoming.description.isNotEmpty
      ? incoming.description
      : base.description;
  final verifiedReason = incoming.verifiedReason.isNotEmpty
      ? incoming.verifiedReason
      : base.verifiedReason;
  return User(
    id: base.id.isNotEmpty ? base.id : incoming.id,
    name: name,
    sex: incoming.sex != 0 ? incoming.sex : base.sex,
    remark: remark,
    avatar: avatar,
    verified: incoming.verified || base.verified,
    following: incoming.following || base.following,
    followMe: incoming.followMe || base.followMe,
    description: description,
    verifiedReason: verifiedReason,
    followers: incoming.followers > 0 ? incoming.followers : base.followers,
    friends: incoming.friends > 0 ? incoming.friends : base.friends,
    statuses: incoming.statuses > 0 ? incoming.statuses : base.statuses,
    covers: incoming.covers.isNotEmpty ? incoming.covers : base.covers,
    specialFollow: incoming.specialFollow || base.specialFollow,
    mbtype: incoming.mbtype > 0 ? incoming.mbtype : base.mbtype,
    mbrank: incoming.mbrank > 0 ? incoming.mbrank : base.mbrank,
    svip: incoming.svip || base.svip,
    fanBadge: incoming.fanBadge ?? base.fanBadge,
  );
}

/// 在已关注博主（本地缓存 + 本机关注标记 + 远端搜索命中的已关注用户）中筛选并排序候选博主。
///
/// 排序优先级：
/// 0. 昵称完全匹配 → 1. 备注完全匹配 → 2. UID 完全匹配 →
/// 3. 昵称前缀匹配 → 4. 备注前缀匹配 → 5. 昵称包含 → 6. 备注包含 →
/// 7. 远端用户搜索返回的已关注博主（如拼音/认证信息命中）。
/// 同优先级内，特别关注优先，其次昵称更短、粉丝数更多。
List<User> matchFollowedCandidates({
  required String query,
  required Iterable<User> followed,
  Iterable<User> remoteHits = const [],
  FollowTag? Function(String uid)? tagOf,
  int limit = 5,
}) {
  final clean = normalizeFollowedQuery(query);
  if (clean.isEmpty || limit <= 0) return const [];
  final lower = clean.toLowerCase();

  final merged = <String, User>{};
  final remoteIds = <String>{};

  for (final user in followed) {
    if (user.id.isEmpty || user.name.isEmpty) continue;
    final prev = merged[user.id];
    merged[user.id] = prev == null ? user : mergeUserSnapshot(prev, user);
  }

  for (final user in remoteHits) {
    if (user.id.isEmpty || user.name.isEmpty) continue;
    final isFollowed = user.following || tagOf?.call(user.id) != null;
    if (!isFollowed) continue;
    remoteIds.add(user.id);
    final prev = merged[user.id];
    merged[user.id] = prev == null ? user : mergeUserSnapshot(prev, user);
  }

  final scored = <({User user, int tier, bool special})>[];
  for (final user in merged.values) {
    final name = user.name.toLowerCase();
    final remark = user.remark.toLowerCase();
    int? tier;
    if (name == lower) {
      tier = 0;
    } else if (remark.isNotEmpty && remark == lower) {
      tier = 1;
    } else if (user.id == clean) {
      tier = 2;
    } else if (name.startsWith(lower)) {
      tier = 3;
    } else if (remark.isNotEmpty && remark.startsWith(lower)) {
      tier = 4;
    } else if (name.contains(lower)) {
      tier = 5;
    } else if (remark.isNotEmpty && remark.contains(lower)) {
      tier = 6;
    } else if (remoteIds.contains(user.id)) {
      tier = 7;
    }
    if (tier == null) continue;
    final special =
        user.specialFollow || tagOf?.call(user.id) == FollowTag.special;
    scored.add((user: user, tier: tier, special: special));
  }

  scored.sort((a, b) {
    final byTier = a.tier.compareTo(b.tier);
    if (byTier != 0) return byTier;
    if (a.special != b.special) return a.special ? -1 : 1;
    final byLen = a.user.name.length.compareTo(b.user.name.length);
    if (byLen != 0) return byLen;
    final byFollowers = b.user.followers.compareTo(a.user.followers);
    if (byFollowers != 0) return byFollowers;
    return a.user.id.compareTo(b.user.id);
  });

  return [for (final item in scored.take(limit)) item.user];
}

/// 本地关注列表快照对比结果：新增关注 & 疑似不再在关注列表中的账号（可能已取关/销号）。
class FollowSnapshotDiff {
  const FollowSnapshotDiff({
    required this.added,
    required this.removed,
    required this.previousCount,
    required this.currentCount,
  });

  final List<User> added;
  final List<User> removed;
  final int previousCount;
  final int currentCount;

  bool get hasChanges => added.isNotEmpty || removed.isNotEmpty;
}

/// 对比上次与本次全量关注快照（纯本地集合 diff，不额外发网络请求）。
FollowSnapshotDiff diffFollowSnapshots(
  List<User> previous,
  List<User> current,
) {
  final prevMap = <String, User>{
    for (final u in previous)
      if (u.id.isNotEmpty) u.id: u,
  };
  final curMap = <String, User>{
    for (final u in current)
      if (u.id.isNotEmpty) u.id: u,
  };
  final added = <User>[
    for (final entry in curMap.entries)
      if (!prevMap.containsKey(entry.key)) entry.value,
  ];
  final removed = <User>[
    for (final entry in prevMap.entries)
      if (!curMap.containsKey(entry.key)) entry.value,
  ];
  return FollowSnapshotDiff(
    added: added,
    removed: removed,
    previousCount: prevMap.length,
    currentCount: curMap.length,
  );
}
