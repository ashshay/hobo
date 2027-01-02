/// 屏蔽与白名单规则体系：关键词 / 正则 / 用户（优先 UID）/ 话题，白名单优先放行。
///
/// 规则模型与匹配语义对齐 TiebaFrosted v1.6.0，持久化在 `Store` 的 `blocks.json`。
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'models.dart';
import 'settings.dart';
import 'store.dart';

enum BlockRuleType {
  keyword('关键词'),
  user('用户'),
  topic('话题'),
  source('来源小尾巴'),
  noRetweetUser('不看转发');

  const BlockRuleType(this.label);

  final String label;

  static BlockRuleType fromIndex(int index) =>
      values[index.clamp(0, values.length - 1)];

  static BlockRuleType fromName(String? raw) {
    for (final value in values) {
      if (value.name == raw) return value;
    }
    return keyword;
  }
}

/// 命中黑名单规则后的处理动作（对标 YAWF 过滤动作）。
enum BlockAction {
  hide('彻底隐藏'),
  collapse('折叠提示'),
  highlight('高亮标记');

  const BlockAction(this.label);

  final String label;

  static BlockAction fromName(String? raw) {
    for (final value in values) {
      if (value.name == raw) return value;
    }
    return hide;
  }
}

class BlockRule {
  const BlockRule({
    this.id = 0,
    required this.type,
    required this.value,
    this.label = '',
    this.isRegex = false,
    this.isWhitelist = false,
    this.action = BlockAction.hide,
    this.createdAt = 0,
    this.hitCount = 0,
  });

  final int id;
  final BlockRuleType type;
  final String value;

  /// 规则展示别名（按 UID 屏蔽用户时记录当时昵称，便于列表中认出是谁）。
  final String label;
  final bool isRegex;
  final bool isWhitelist;

  /// 命中动作：隐藏 / 折叠成单行提示（可点开）/ 高亮标记。
  final BlockAction action;
  final int createdAt;

  /// 本机累计命中次数（仅统计黑名单/白名单生效时匹配到的不同条目）。
  final int hitCount;

  String get displayTitle => label.trim().isNotEmpty ? label.trim() : value;

  BlockRule copyWith({
    int? id,
    BlockRuleType? type,
    String? value,
    String? label,
    bool? isRegex,
    bool? isWhitelist,
    BlockAction? action,
    int? createdAt,
    int? hitCount,
  }) => BlockRule(
    id: id ?? this.id,
    type: type ?? this.type,
    value: value ?? this.value,
    label: label ?? this.label,
    isRegex: isRegex ?? this.isRegex,
    isWhitelist: isWhitelist ?? this.isWhitelist,
    action: action ?? this.action,
    createdAt: createdAt ?? this.createdAt,
    hitCount: hitCount ?? this.hitCount,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'type': type.name,
    'value': value,
    if (label.isNotEmpty) 'label': label,
    if (isRegex) 'is_regex': true,
    if (isWhitelist) 'is_whitelist': true,
    if (action != BlockAction.hide) 'action': action.name,
    'created_at': createdAt,
    if (hitCount > 0) 'hit_count': hitCount,
  };

  factory BlockRule.fromJson(Map<String, dynamic> o) {
    final rawType = o['type'];
    final type = rawType is num
        ? BlockRuleType.fromIndex(rawType.toInt())
        : BlockRuleType.fromName(rawType?.toString());
    int asInt(Object? raw) {
      if (raw is num) return raw.toInt();
      return int.tryParse(raw?.toString() ?? '') ?? 0;
    }

    bool asBool(Object? raw) {
      if (raw is bool) return raw;
      if (raw is num) return raw != 0;
      return raw?.toString().toLowerCase() == 'true';
    }

    return BlockRule(
      id: asInt(o['id']),
      type: type,
      value: o['value']?.toString().trim() ?? '',
      label: o['label']?.toString().trim() ?? '',
      isRegex: asBool(o['is_regex']),
      isWhitelist: asBool(o['is_whitelist']),
      action: BlockAction.fromName(o['action']?.toString()),
      createdAt: asInt(o['created_at']),
      hitCount: asInt(o['hit_count']).clamp(0, 1 << 30),
    );
  }
}

/// 判定被转发的原微博是否属于「已删除 / 不可见」空转发。
bool looksLikeEmptyRetweet(Status status) {
  final rt = status.retweeted;
  if (rt == null) return false;
  final text = rt.plainText.trim();
  if (text.isEmpty && rt.media.isEmpty) return true;
  return text.contains('抱歉，此微博已被作者删除') ||
      text.contains('该微博已不可见') ||
      text.contains('此微博已不可见') ||
      text.contains('由于作者设置，你暂时没有这条微博的查看权限');
}

/// 常见的购物 / 返利 / 带货推广特征域名与链接关键字。
final _promoLinkPattern = RegExp(
  r'(taobao\.com|tmall\.com|tb\.cn|uland\.taobao\.com|click\.simba\.taobao\.com|'
  r's\.click\.taobao\.com|jd\.com|3\.cn|union-click\.jd\.com|pinduoduo\.com|'
  r'yangkeduo\.com|pddpic\.com|vip\.com|suning\.com|xiaohongshu\.com/goods|'
  r'weibo\.com/aj/v6/buy|mall\.weibo\.com|e\.weibo\.com)',
  caseSensitive: false,
);

/// 明显的带货推广文案提示（保守匹配，降低误伤正常分享的概率）。
final _promoPhrasePattern = RegExp(
  r'(领券立减|点击购买|秒杀链接|小黄车|商品链接|同款链接|券后价|直达链接|淘口令)',
  caseSensitive: false,
);

/// 判断单条微博（含转发原博）是否疑似推广 / 购物外链。
bool looksLikePromoLinkStatus(Status status) {
  bool check(Status s) {
    if (s.textHtml.isNotEmpty && _promoLinkPattern.hasMatch(s.textHtml)) {
      return true;
    }
    final plain = s.plainText;
    if (plain.isNotEmpty &&
        (_promoLinkPattern.hasMatch(plain) ||
            _promoPhrasePattern.hasMatch(plain))) {
      return true;
    }
    return false;
  }

  if (check(status)) return true;
  final rt = status.retweeted;
  return rt != null && check(rt);
}

final _topicHashEdge = RegExp(r'^#+|#+$');

class _CompiledRule {
  _CompiledRule(this.rule, this.order)
    : lowerValue = normalizeValue(rule.type, rule.value),
      regex = rule.type == BlockRuleType.keyword && rule.isRegex
          ? _tryCompile(rule.value)
          : null;

  final BlockRule rule;
  final int order;
  final String lowerValue;
  final RegExp? regex;

  static String normalizeValue(BlockRuleType type, String raw) {
    final trimmed = raw.trim();
    if (type == BlockRuleType.topic) {
      return trimmed.replaceAll(_topicHashEdge, '').trim().toLowerCase();
    }
    return trimmed.toLowerCase();
  }

  static RegExp? _tryCompile(String pattern) {
    final trimmed = pattern.trim();
    if (trimmed.isEmpty) return null;
    try {
      return RegExp(trimmed, caseSensitive: false);
    } on FormatException {
      return null;
    }
  }

  bool isBetterThan(_CompiledRule? other, {required bool byAction}) {
    if (other == null) return true;
    if (byAction) {
      final cmp = rule.action.index.compareTo(other.rule.action.index);
      if (cmp != 0) return cmp < 0;
    }
    return order < other.order;
  }
}

/// Aho-Corasick 多模式自动机：单趟 O(L) 扫描同时匹配任意数量的关键词 / 话题规则，
/// 并在每个状态预计算最高优先级命中规则（强动作优先，其次先定义优先）。
class _AhoCorasick {
  _AhoCorasick._(
    this._transitions,
    this._rootAscii,
    this._fail,
    this._best,
    this._byAction,
  );

  final List<Map<int, int>> _transitions;
  final List<int> _rootAscii;
  final List<int> _fail;
  final List<_CompiledRule?> _best;
  final bool _byAction;

  static _AhoCorasick? build(
    List<_CompiledRule> rules, {
    required bool byAction,
  }) {
    if (rules.isEmpty) return null;
    final transitions = <Map<int, int>>[<int, int>{}];
    final best = <_CompiledRule?>[null];

    for (final rule in rules) {
      final pat = rule.lowerValue;
      if (pat.isEmpty) continue;
      var state = 0;
      for (var i = 0; i < pat.length; i++) {
        final ch = pat.codeUnitAt(i);
        var next = transitions[state][ch];
        if (next == null) {
          next = transitions.length;
          transitions[state][ch] = next;
          transitions.add(<int, int>{});
          best.add(null);
        }
        state = next;
      }
      if (rule.isBetterThan(best[state], byAction: byAction)) {
        best[state] = rule;
      }
    }
    if (transitions.length == 1) return null;

    final fail = List<int>.filled(transitions.length, 0);
    final queue = <int>[];
    for (final next in transitions[0].values) {
      queue.add(next);
    }
    var head = 0;
    while (head < queue.length) {
      final u = queue[head++];
      final uTrans = transitions[u];
      if (uTrans.isEmpty) continue;
      for (final entry in uTrans.entries) {
        final ch = entry.key;
        final v = entry.value;
        var f = fail[u];
        while (f != 0 && !transitions[f].containsKey(ch)) {
          f = fail[f];
        }
        final nextFail = transitions[f][ch] ?? 0;
        fail[v] = nextFail;
        final failBest = best[nextFail];
        if (failBest != null &&
            failBest.isBetterThan(best[v], byAction: byAction)) {
          best[v] = failBest;
        }
        queue.add(v);
      }
    }
    final rootAscii = List<int>.filled(128, 0);
    for (final entry in transitions[0].entries) {
      if (entry.key < 128) rootAscii[entry.key] = entry.value;
    }
    return _AhoCorasick._(transitions, rootAscii, fail, best, byAction);
  }

  _CompiledRule? match(String lowerText, {bool stopOnAny = false}) {
    if (lowerText.isEmpty) return null;
    var state = 0;
    _CompiledRule? found;
    final rootTrans = _transitions[0];
    final rootAscii = _rootAscii;
    final len = lowerText.length;
    for (var i = 0; i < len; i++) {
      final ch = lowerText.codeUnitAt(i);
      if (state == 0) {
        state = ch < 128 ? rootAscii[ch] : (rootTrans[ch] ?? 0);
      } else {
        var next = _transitions[state][ch];
        while (next == null && state != 0) {
          state = _fail[state];
          next = state == 0
              ? (ch < 128 ? rootAscii[ch] : (rootTrans[ch] ?? 0))
              : _transitions[state][ch];
        }
        state = next ?? 0;
      }
      if (state != 0) {
        final hit = _best[state];
        if (hit != null) {
          if (stopOnAny) return hit;
          if (hit.isBetterThan(found, byAction: _byAction)) {
            found = hit;
          }
        }
      }
    }
    return found;
  }
}

/// 按规则类型分桶的 O(1) / O(L) 匹配索引。
class _RuleIndex {
  _RuleIndex(List<_CompiledRule> rules, {required this.byAction}) {
    final literals = <_CompiledRule>[];
    final hideLiterals = <_CompiledRule>[];
    for (final c in rules) {
      if (c.lowerValue.isEmpty) continue;
      switch (c.rule.type) {
        case BlockRuleType.user:
          if (c.isBetterThan(_users[c.lowerValue], byAction: byAction)) {
            _users[c.lowerValue] = c;
          }
        case BlockRuleType.noRetweetUser:
          if (c.isBetterThan(_noRetweet[c.lowerValue], byAction: byAction)) {
            _noRetweet[c.lowerValue] = c;
          }
        case BlockRuleType.source:
          _sources.add(c);
        case BlockRuleType.keyword:
          if (c.rule.isRegex) {
            if (c.regex != null) {
              _regexes.add(c);
              if (c.rule.action == BlockAction.hide) _hideRegexes.add(c);
            }
          } else {
            literals.add(c);
            if (c.rule.action == BlockAction.hide) hideLiterals.add(c);
          }
        case BlockRuleType.topic:
          literals.add(c);
          if (c.rule.action == BlockAction.hide) hideLiterals.add(c);
      }
    }
    _literalAc = _AhoCorasick.build(literals, byAction: byAction);
    _hideLiteralAc = byAction
        ? _AhoCorasick.build(hideLiterals, byAction: true)
        : _literalAc;
    isEmpty =
        _users.isEmpty &&
        _noRetweet.isEmpty &&
        _sources.isEmpty &&
        _regexes.isEmpty &&
        _literalAc == null;
  }

  final bool byAction;
  late final bool isEmpty;
  final Map<String, _CompiledRule> _users = <String, _CompiledRule>{};
  final Map<String, _CompiledRule> _noRetweet = <String, _CompiledRule>{};
  final List<_CompiledRule> _sources = <_CompiledRule>[];
  final List<_CompiledRule> _regexes = <_CompiledRule>[];
  final List<_CompiledRule> _hideRegexes = <_CompiledRule>[];
  _AhoCorasick? _literalAc;
  _AhoCorasick? _hideLiteralAc;

  _CompiledRule? _pick(_CompiledRule? best, _CompiledRule? candidate) {
    if (candidate == null) return best;
    return candidate.isBetterThan(best, byAction: byAction) ? candidate : best;
  }

  _CompiledRule? _matchUserMap(Map<String, _CompiledRule> map, User? user) {
    if (user == null || map.isEmpty) return null;
    _CompiledRule? best;
    final uid = user.id.trim().toLowerCase();
    if (uid.isNotEmpty) best = _pick(best, map[uid]);
    final name = user.name.trim().toLowerCase();
    if (name.isNotEmpty) best = _pick(best, map[name]);
    return best;
  }

  _CompiledRule? _matchSourceText(String source, {bool stopOnAny = false}) {
    if (_sources.isEmpty || source.isEmpty) return null;
    final lower = source.toLowerCase();
    _CompiledRule? best;
    for (final c in _sources) {
      if (lower.contains(c.lowerValue)) {
        if (stopOnAny) return c;
        best = _pick(best, c);
      }
    }
    return best;
  }

  _CompiledRule? _matchText(
    String rawText,
    String lowerText, {
    bool stopOnAny = false,
    bool hideOnly = false,
  }) {
    if (rawText.isEmpty) return null;
    _CompiledRule? best;
    final ac = hideOnly ? _hideLiteralAc : _literalAc;
    if (ac != null) {
      final hit = ac.match(lowerText, stopOnAny: stopOnAny);
      if (hit != null) {
        if (stopOnAny) return hit;
        best = _pick(best, hit);
      }
    }
    final regexList = hideOnly ? _hideRegexes : _regexes;
    for (final c in regexList) {
      if (c.regex!.hasMatch(rawText)) {
        if (stopOnAny) return c;
        best = _pick(best, c);
      }
    }
    return best;
  }

  _CompiledRule? findForStatus(Status status, {bool stopOnAny = false}) {
    if (isEmpty) return null;
    _CompiledRule? best;
    final rt = status.retweeted;

    // 1. O(1) 用户 / 不看转发 查表。
    if (_users.isNotEmpty) {
      best = _pick(best, _matchUserMap(_users, status.user));
      if (stopOnAny && best != null) return best;
      if (rt != null) {
        best = _pick(best, _matchUserMap(_users, rt.user));
        if (stopOnAny && best != null) return best;
      }
    }
    if (rt != null && _noRetweet.isNotEmpty) {
      best = _pick(best, _matchUserMap(_noRetweet, status.user));
      if (stopOnAny && best != null) return best;
    }

    // 2. 来源小尾巴匹配。
    if (_sources.isNotEmpty) {
      best = _pick(best, _matchSourceText(status.source, stopOnAny: stopOnAny));
      if (stopOnAny && best != null) return best;
      if (rt != null) {
        best = _pick(best, _matchSourceText(rt.source, stopOnAny: stopOnAny));
        if (stopOnAny && best != null) return best;
      }
    }

    // 3. O(L) Aho-Corasick 关键词 / 话题 + 正则匹配（正文仅转小写一次）。
    if (_literalAc != null || _regexes.isNotEmpty) {
      final text = status.plainText;
      if (text.isNotEmpty) {
        final lower = _literalAc != null ? text.toLowerCase() : '';
        best = _pick(best, _matchText(text, lower, stopOnAny: stopOnAny));
        if (stopOnAny && best != null) return best;
      }
      if (rt != null) {
        final rtText = rt.plainText;
        if (rtText.isNotEmpty) {
          final lowerRt = _literalAc != null ? rtText.toLowerCase() : '';
          best = _pick(best, _matchText(rtText, lowerRt, stopOnAny: stopOnAny));
          if (stopOnAny && best != null) return best;
        }
      }
    }
    return best;
  }

  _CompiledRule? findForComment(Comment comment, {bool stopOnAny = false}) {
    if (isEmpty) return null;
    _CompiledRule? best;
    final reply = comment.reply;

    if (_users.isNotEmpty) {
      best = _pick(best, _matchUserMap(_users, comment.user));
      if (stopOnAny && best != null) return best;
      if (reply != null) {
        best = _pick(best, _matchUserMap(_users, reply.user));
        if (stopOnAny && best != null) return best;
      }
    }
    if (_sources.isNotEmpty) {
      best = _pick(
        best,
        _matchSourceText(comment.source, stopOnAny: stopOnAny),
      );
      if (stopOnAny && best != null) return best;
      if (reply != null) {
        best = _pick(
          best,
          _matchSourceText(reply.source, stopOnAny: stopOnAny),
        );
        if (stopOnAny && best != null) return best;
      }
    }
    if (_literalAc != null || _regexes.isNotEmpty) {
      final text = comment.plainText;
      if (text.isNotEmpty) {
        final lower = _literalAc != null ? text.toLowerCase() : '';
        best = _pick(best, _matchText(text, lower, stopOnAny: stopOnAny));
        if (stopOnAny && best != null) return best;
      }
      if (reply != null) {
        final replyText = reply.plainText;
        if (replyText.isNotEmpty) {
          final lowerReply = _literalAc != null ? replyText.toLowerCase() : '';
          best = _pick(
            best,
            _matchText(replyText, lowerReply, stopOnAny: stopOnAny),
          );
          if (stopOnAny && best != null) return best;
        }
      }
    }
    return best;
  }

  bool matchesHotTitle(String title, {required bool hideOnly}) {
    final ac = hideOnly ? _hideLiteralAc : _literalAc;
    final regexList = hideOnly ? _hideRegexes : _regexes;
    if (ac == null && regexList.isEmpty) return false;
    final lower = ac != null ? title.toLowerCase() : '';
    return _matchText(title, lower, stopOnAny: true, hideOnly: hideOnly) !=
        null;
  }
}

/// 规则评估结果：允许放行、彻底隐藏、折叠成提示条、或高亮标记。
class BlockEvalResult {
  const BlockEvalResult({
    this.action,
    this.ruleId,
    this.reason = '',
  });

  static const allow = BlockEvalResult();

  final BlockAction? action;
  final int? ruleId;
  final String reason;

  bool get shouldHide => action == BlockAction.hide;
  bool get shouldCollapse => action == BlockAction.collapse;
  bool get shouldHighlight => action == BlockAction.highlight;
}

/// 预编译的屏蔽匹配器：使用 Aho-Corasick + 哈希索引，列表滚动过滤达 O(L) / O(1)。
class BlockMatcher {
  BlockMatcher({
    required this.enabled,
    required this.blockVideoStatus,
    this.blockRetweetStatus = false,
    this.blockPromoLinks = false,
    this.blockEmptyRetweet = false,
    this.blockFastRepost = false,
    required List<BlockRule> rules,
  }) : _whiteIndex = _RuleIndex(
         _compileFiltered(rules, whitelist: true),
         byAction: false,
       ),
       _blackIndex = _RuleIndex(
         _compileFiltered(rules, whitelist: false),
         byAction: true,
       );

  static List<_CompiledRule> _compileFiltered(
    List<BlockRule> rules, {
    required bool whitelist,
  }) {
    final out = <_CompiledRule>[];
    var order = 0;
    for (final r in rules) {
      if (r.isWhitelist != whitelist) continue;
      if (_CompiledRule.normalizeValue(r.type, r.value).isEmpty) continue;
      out.add(_CompiledRule(r, order++));
    }
    return out;
  }

  static final BlockMatcher empty = BlockMatcher(
    enabled: false,
    blockVideoStatus: false,
    blockRetweetStatus: false,
    blockPromoLinks: false,
    blockEmptyRetweet: false,
    blockFastRepost: false,
    rules: const [],
  );

  final bool enabled;
  final bool blockVideoStatus;
  final bool blockRetweetStatus;
  final bool blockPromoLinks;
  final bool blockEmptyRetweet;
  final bool blockFastRepost;
  final _RuleIndex _whiteIndex;
  final _RuleIndex _blackIndex;

  bool get isActive =>
      enabled &&
      (blockVideoStatus ||
          blockRetweetStatus ||
          blockPromoLinks ||
          blockEmptyRetweet ||
          blockFastRepost ||
          !_blackIndex.isEmpty);

  /// 完整评估单条微博命中动作（白名单优先放行；多条黑名单命中时强动作优先）。
  BlockEvalResult evaluateStatus(Status status) {
    if (!enabled) return BlockEvalResult.allow;
    if (_whiteIndex.findForStatus(status, stopOnAny: true) != null) {
      return BlockEvalResult.allow;
    }
    if (blockFastRepost && status.isFastRepost) {
      return const BlockEvalResult(action: BlockAction.hide, reason: '快转微博');
    }
    if (blockEmptyRetweet && looksLikeEmptyRetweet(status)) {
      return const BlockEvalResult(action: BlockAction.hide, reason: '原博已删除');
    }
    if (blockRetweetStatus && status.retweeted != null) {
      return const BlockEvalResult(action: BlockAction.hide, reason: '转发微博');
    }
    if (blockVideoStatus &&
        (status.hasVideo || status.retweeted?.hasVideo == true)) {
      return const BlockEvalResult(action: BlockAction.hide, reason: '视频微博');
    }
    if (blockPromoLinks && looksLikePromoLinkStatus(status)) {
      return const BlockEvalResult(action: BlockAction.hide, reason: '推广外链');
    }
    final hit = _blackIndex.findForStatus(status);
    if (hit == null) return BlockEvalResult.allow;
    final reason = switch (hit.rule.type) {
      BlockRuleType.source => '来源：${hit.rule.displayTitle}',
      BlockRuleType.noRetweetUser => '不看 @${hit.rule.displayTitle} 的转发',
      BlockRuleType.user => '用户：${hit.rule.displayTitle}',
      BlockRuleType.topic => '话题：#${hit.rule.displayTitle}#',
      BlockRuleType.keyword => '规则：${hit.rule.displayTitle}',
    };
    return BlockEvalResult(
      action: hit.rule.action,
      ruleId: hit.rule.id,
      reason: reason,
    );
  }

  /// 判断单条微博是否应隐藏。白名单命中优先放行。
  bool shouldBlockStatus(Status status) => evaluateStatus(status).shouldHide;

  /// 返回命中的黑名单规则 id（若由白名单放行或内置开关命中则返回 null）。
  int? matchedBlackRuleIdForStatus(Status status) =>
      evaluateStatus(status).ruleId;

  /// 判断被转发的原微博本身是否命中屏蔽（仅看原博内容与作者）。
  bool shouldBlockQuoted(Status quoted) {
    if (!enabled) return false;
    if (_whiteIndex.findForStatus(quoted, stopOnAny: true) != null) {
      return false;
    }
    if (blockPromoLinks && looksLikePromoLinkStatus(quoted)) return true;
    final hit = _blackIndex.findForStatus(quoted);
    return hit != null && hit.rule.action == BlockAction.hide;
  }

  /// 判断单条评论（或楼中楼回复）是否应隐藏。
  bool shouldBlockComment(Comment comment) {
    if (!enabled) return false;
    if (_whiteIndex.findForComment(comment, stopOnAny: true) != null) {
      return false;
    }
    final hit = _blackIndex.findForComment(comment);
    return hit != null && hit.rule.action == BlockAction.hide;
  }

  int? matchedBlackRuleIdForComment(Comment comment) {
    if (!enabled) return null;
    if (_whiteIndex.findForComment(comment, stopOnAny: true) != null) {
      return null;
    }
    return _blackIndex.findForComment(comment)?.rule.id;
  }

  /// 判断热搜条目是否应隐藏（仅关键词/正则/话题规则生效）。
  bool shouldBlockHotItem(HotItem item) {
    if (!enabled || _blackIndex.isEmpty) return false;
    final title = item.title;
    if (title.isEmpty) return false;
    if (_whiteIndex.matchesHotTitle(title, hideOnly: false)) return false;
    return _blackIndex.matchesHotTitle(title, hideOnly: true);
  }
}

/// 屏蔽规则状态容器，供界面通过 `context.watch<BlockList>()` 实时过滤。
class BlockList extends ChangeNotifier {
  BlockList(this._store, this._settings) {
    _rules = List<BlockRule>.from(_store.blocks());
    _nextId = _rules.fold<int>(0, (maxId, r) => r.id > maxId ? r.id : maxId) + 1;
    _settings.addListener(_onSettingsChanged);
    _rebuildMatcher();
  }

  final Store _store;
  final Settings _settings;

  late List<BlockRule> _rules;
  int _nextId = 1;
  BlockMatcher _matcher = BlockMatcher.empty;
  final Map<int, int> _indexById = <int, int>{};
  final Set<String> _blockedUids = <String>{};
  final Set<String> _noRetweetUids = <String>{};
  final Set<String> _countedHitKeys = <String>{};
  Timer? _hitSaveTimer;
  bool _disposed = false;

  List<BlockRule> get rules => List.unmodifiable(_rules);
  BlockMatcher get matcher => _matcher;

  void _onSettingsChanged() {
    if (_matcher.enabled != _settings.enableBlock ||
        _matcher.blockVideoStatus != _settings.blockVideoStatus ||
        _matcher.blockRetweetStatus != _settings.blockRetweetStatus ||
        _matcher.blockPromoLinks != _settings.blockPromoLinks ||
        _matcher.blockEmptyRetweet != _settings.blockEmptyRetweet ||
        _matcher.blockFastRepost != _settings.blockFastRepost) {
      _rebuildMatcher();
      if (!_disposed) notifyListeners();
    }
  }

  void _rebuildMatcher() {
    _indexById.clear();
    _blockedUids.clear();
    _noRetweetUids.clear();
    for (var i = 0; i < _rules.length; i++) {
      final r = _rules[i];
      _indexById[r.id] = i;
      if (!r.isWhitelist) {
        final v = r.value.trim();
        if (v.isNotEmpty) {
          if (r.type == BlockRuleType.user) _blockedUids.add(v);
          if (r.type == BlockRuleType.noRetweetUser) _noRetweetUids.add(v);
        }
      }
    }
    _matcher = BlockMatcher(
      enabled: _settings.enableBlock,
      blockVideoStatus: _settings.blockVideoStatus,
      blockRetweetStatus: _settings.blockRetweetStatus,
      blockPromoLinks: _settings.blockPromoLinks,
      blockEmptyRetweet: _settings.blockEmptyRetweet,
      blockFastRepost: _settings.blockFastRepost,
      rules: _rules,
    );
  }

  void _persistAndNotify() {
    _store.saveBlocks(_rules);
    _rebuildMatcher();
    if (!_disposed) notifyListeners();
  }

  /// 记录一次规则命中（按 `ruleId:itemKey` 去重且防抖落盘，不触发构建期 notifyListeners）。
  void recordHit(int ruleId, String itemKey) {
    if (ruleId <= 0 || itemKey.isEmpty || _disposed) return;
    final key = '$ruleId:$itemKey';
    if (!_countedHitKeys.add(key)) return;
    if (_countedHitKeys.length > 4000) {
      // 仅淘汰最早的 1000 条，保留近期可见项防重复计数。
      final drop = _countedHitKeys.take(1000).toList(growable: false);
      _countedHitKeys.removeAll(drop);
    }
    final idx = _indexById[ruleId];
    if (idx == null || idx >= _rules.length || _rules[idx].id != ruleId) return;
    final old = _rules[idx];
    _rules[idx] = old.copyWith(hitCount: old.hitCount + 1);
    _hitSaveTimer?.cancel();
    _hitSaveTimer = Timer(const Duration(seconds: 2), () {
      if (!_disposed) _store.saveBlocks(_rules);
    });
  }

  /// 清零所有规则的命中统计。
  void resetHitCounts() {
    var changed = false;
    for (var i = 0; i < _rules.length; i++) {
      if (_rules[i].hitCount != 0) {
        _rules[i] = _rules[i].copyWith(hitCount: 0);
        changed = true;
      }
    }
    _countedHitKeys.clear();
    if (changed) _persistAndNotify();
  }

  /// 单独导出规则 JSON（不含账号 Cookie）。
  String exportRulesJson() => const JsonEncoder.withIndent('  ').convert({
    'schema': 'hobo-block-rules',
    'version': 1,
    'exported_at': DateTime.now().millisecondsSinceEpoch,
    'enable_block': _settings.enableBlock,
    'block_video_status': _settings.blockVideoStatus,
    'block_retweet_status': _settings.blockRetweetStatus,
    'block_promo_links': _settings.blockPromoLinks,
    'block_empty_retweet': _settings.blockEmptyRetweet,
    'block_fast_repost': _settings.blockFastRepost,
    'rules': [for (final r in _rules) r.toJson()],
  });

  static String _dedupKey(
    BlockRuleType type,
    bool isWhitelist,
    bool isRegex,
    String value,
  ) =>
      '${type.index}|${isWhitelist ? 1 : 0}|${isRegex ? 1 : 0}|'
      '${_CompiledRule.normalizeValue(type, value)}';

  /// 导入规则 JSON（兼容纯数组或 `hobo-block-rules` 包装对象），返回实际新增/更新条数。
  int importRulesJson(String raw, {bool replace = false}) {
    final decoded = jsonDecode(raw);
    final List<dynamic> list;
    if (decoded is List) {
      list = decoded;
    } else if (decoded is Map && decoded['rules'] is List) {
      list = decoded['rules'] as List<dynamic>;
    } else {
      throw const FormatException('无法识别的规则 JSON 格式');
    }
    if (replace) {
      _rules.clear();
      _nextId = 1;
      _countedHitKeys.clear();
    }
    final existingIndex = <String, int>{
      for (var i = 0; i < _rules.length; i++)
        _dedupKey(
          _rules[i].type,
          _rules[i].isWhitelist,
          _rules[i].isRegex,
          _rules[i].value,
        ): i,
    };
    final now = DateTime.now().millisecondsSinceEpoch;
    var count = 0;
    for (final item in list) {
      if (item is! Map) continue;
      final rule = BlockRule.fromJson(
        item is Map<String, dynamic>
            ? item
            : {for (final e in item.entries) e.key.toString(): e.value},
      );
      if (_CompiledRule.normalizeValue(rule.type, rule.value).isEmpty) continue;
      if (rule.type == BlockRuleType.keyword &&
          rule.isRegex &&
          validateBlockRegex(rule.value) != null) {
        continue;
      }
      final key = _dedupKey(
        rule.type,
        rule.isWhitelist,
        rule.isRegex,
        rule.value,
      );
      final existingIdx = existingIndex[key];
      if (existingIdx != null) {
        _rules[existingIdx] = _rules[existingIdx].copyWith(
          label: rule.label.isNotEmpty
              ? rule.label
              : _rules[existingIdx].label,
          action: rule.action,
        );
      } else {
        existingIndex[key] = _rules.length;
        _rules.add(
          rule.copyWith(
            id: _nextId++,
            createdAt: rule.createdAt > 0 ? rule.createdAt : now,
          ),
        );
      }
      count++;
    }
    _persistAndNotify();
    return count;
  }

  /// 供整包恢复逻辑直接替换全部规则。
  void replaceAllRules(List<BlockRule> nextRules) {
    _rules = [for (final r in nextRules) if (r.value.trim().isNotEmpty) r];
    _nextId =
        _rules.fold<int>(0, (maxId, r) => r.id > maxId ? r.id : maxId) + 1;
    _countedHitKeys.clear();
    _persistAndNotify();
  }

  @override
  void dispose() {
    _disposed = true;
    _hitSaveTimer?.cancel();
    _settings.removeListener(_onSettingsChanged);
    super.dispose();
  }

  bool isUserBlocked(String uid) {
    final clean = uid.trim();
    return clean.isNotEmpty && _blockedUids.contains(clean);
  }

  BlockRule addRule({
    required BlockRuleType type,
    required String value,
    String label = '',
    bool isRegex = false,
    bool isWhitelist = false,
    BlockAction action = BlockAction.hide,
  }) {
    final cleanValue = value.trim();
    final cleanLabel = label.trim();
    final normKey = _dedupKey(type, isWhitelist, isRegex, cleanValue);
    final existingIdx = _rules.indexWhere(
      (r) => _dedupKey(r.type, r.isWhitelist, r.isRegex, r.value) == normKey,
    );
    if (existingIdx >= 0) {
      final updated = _rules[existingIdx].copyWith(
        label: cleanLabel.isNotEmpty ? cleanLabel : _rules[existingIdx].label,
        action: action,
      );
      _rules[existingIdx] = updated;
      _persistAndNotify();
      return updated;
    }
    final rule = BlockRule(
      id: _nextId++,
      type: type,
      value: cleanValue,
      label: cleanLabel,
      isRegex: isRegex,
      isWhitelist: isWhitelist,
      action: action,
      createdAt: DateTime.now().millisecondsSinceEpoch,
    );
    _rules.insert(0, rule);
    _persistAndNotify();
    return rule;
  }

  bool isUserNoRetweet(String uid) {
    final clean = uid.trim();
    return clean.isNotEmpty && _noRetweetUids.contains(clean);
  }

  /// 一键「不看 TA 的转发」（保留其原创微博）。
  bool toggleNoRetweetUser(User user) {
    final uid = user.id.trim();
    if (uid.isEmpty) return false;
    if (isUserNoRetweet(uid)) {
      _rules.removeWhere(
        (r) =>
            !r.isWhitelist &&
            r.type == BlockRuleType.noRetweetUser &&
            r.value.trim() == uid,
      );
      _persistAndNotify();
      return false;
    }
    addRule(type: BlockRuleType.noRetweetUser, value: uid, label: user.name);
    return true;
  }

  void updateRule(BlockRule rule) {
    final idx = _indexById[rule.id];
    if (idx == null || idx >= _rules.length || _rules[idx].id != rule.id) {
      return;
    }
    _rules[idx] = rule;
    _persistAndNotify();
  }

  void removeRule(int id) {
    final before = _rules.length;
    _rules.removeWhere((r) => r.id == id);
    if (_rules.length != before) _persistAndNotify();
  }

  /// 一键屏蔽 / 取消屏蔽某个用户（按 UID 存储并记录昵称作别名）。
  /// 返回 true 表示现在处于已屏蔽状态，false 表示已取消屏蔽。
  bool toggleBlockUser(User user) {
    final uid = user.id.trim();
    if (uid.isEmpty) return false;
    if (isUserBlocked(uid)) {
      _rules.removeWhere(
        (r) =>
            !r.isWhitelist &&
            r.type == BlockRuleType.user &&
            r.value.trim() == uid,
      );
      _persistAndNotify();
      return false;
    }
    addRule(type: BlockRuleType.user, value: uid, label: user.name);
    return true;
  }

  void clear() {
    if (_rules.isEmpty) return;
    _rules.clear();
    _persistAndNotify();
  }
}

/// 校验用户输入的正则字符串是否合法；空串或合法正则返回 null，非法返回错误说明。
String? validateBlockRegex(String pattern) {
  final trimmed = pattern.trim();
  if (trimmed.isEmpty) return '请输入匹配内容';
  try {
    RegExp(trimmed, caseSensitive: false);
    return null;
  } on FormatException catch (e) {
    return '正则表达式无效：${e.message}';
  }
}
