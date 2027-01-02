/// 消息未读统计：底栏「消息」角标与消息页顶栏四个分栏计数的统一来源。
///
/// - 评论 / 赞：直接取 [NoticeCenter] 已持久化的未读（进通知中心看过的即已读）；
/// - @我：取 `mentionsAt` + `mentionsCmt` 首屏，按 id 记已读，切到「@我」分栏时全部标记；
/// - 私信：会话列表首屏里有未读的会话数，进会话即清。
///
/// 刷新节奏跟随通知中心：它每次拉取后顺带补一次（[minGap] 内不重复请求），
/// 应用回到前台、消息页下拉刷新时再显式刷一次。
library;

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';

import 'notice_center.dart';
import 'repo.dart';
import 'settings.dart';
import 'store.dart';

class UnreadBadges extends ChangeNotifier {
  UnreadBadges({
    required this.repo,
    required this.settings,
    required this.store,
    required this.notices,
  }) {
    _uid = repo.session?.uid ?? '';
    _identity = _identityOf();
    _restore();
    notices.addListener(_onNotices);
    repo.addListener(_onRepo);
    unawaited(refresh(force: true));
  }

  final Repo repo;
  final Settings settings;
  final Store store;
  final NoticeCenter notices;

  /// 两次自动刷新之间的最小间隔：通知中心每次 notify 都会走到这里，节流一下。
  static const minGap = Duration(seconds: 25);
  static const maxSeen = 300;

  String _uid = '';
  String _identity = '';
  Set<String> _atIds = const {};
  final Set<String> _atSeen = {};
  List<String> _atSeenOrder = const [];
  int _dm = 0;
  int _lastAt = 0;
  bool _busy = false;
  bool _disposed = false;

  /// @我（含 @我的微博 与 @我的评论）未读数。
  int get atMe => _atIds.where((id) => !_atSeen.contains(id)).length;

  /// 评论未读数。
  int get comment => notices.unreadOf(NoticeKind.comment);

  /// 赞未读数。
  int get like => notices.unreadOf(NoticeKind.like);

  /// 私信未读数（有未读的会话数）。
  int get dm => _dm;

  /// 底栏「消息」上的总未读数。
  int get messageTotal => atMe + comment + like + dm;

  /// 角标文案：0 表示不显示，超过 99 显示 `99+`。
  static String badgeText(int count) {
    if (count <= 0) return '';
    return count > 99 ? '99+' : '$count';
  }

  /// 胶囊分栏文案：有未读时在栏目名后面缀一个数字。
  static String tabLabel(String base, int count) =>
      count <= 0 ? base : '$base ${badgeText(count)}';

  @override
  void dispose() {
    _disposed = true;
    notices.removeListener(_onNotices);
    repo.removeListener(_onRepo);
    super.dispose();
  }

  void _onNotices() {
    if (_disposed) return;
    // 评论 / 赞的未读数直接取自 NoticeCenter：它标记已读 / 拉到新通知后这里必须
    // 立刻通知界面重建。只调 refresh() 会被里面的 minGap / _busy 提前 return 吞掉，
    // 表现就是读完通知后顶栏胶囊和底栏角标停在旧数字上。
    notifyListeners();
    unawaited(refresh());
  }

  /// 换号 / 登录 / 退出：状态按账号走。
  void _onRepo() {
    final identity = _identityOf();
    if (identity == _identity) return;
    _identity = identity;
    _uid = repo.session?.uid ?? '';
    _atIds = const {};
    _atSeen.clear();
    _atSeenOrder = const [];
    _dm = 0;
    _lastAt = 0;
    _restore();
    notifyListeners();
    unawaited(refresh(force: true));
  }

  String _identityOf() {
    final session = repo.session;
    if (session == null) return '';
    return '${session.uid}:${session.savedAt}';
  }

  /// 拉一遍 @我 / 私信未读；评论与赞这两个不在这里取数。
  Future<void> refresh({bool force = false}) async {
    if (_disposed) return;
    if (!repo.hasSession()) {
      if (_atIds.isEmpty && _dm == 0 && _atSeen.isEmpty) return;
      _atIds = const {};
      _atSeen.clear();
      _atSeenOrder = const [];
      _dm = 0;
      _lastAt = 0;
      notifyListeners();
      return;
    }
    if (_busy) return;
    _busy = true;
    final startedIdentity = _identity;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (!force && _lastAt > 0 && now - _lastAt < minGap.inMilliseconds) {
      _busy = false;
      return;
    }
    _lastAt = now;
    try {
      final atMeFuture = _safe(() => repo.atMe(1, force: true));
      final atCommentFuture = _safe(() => repo.atComments(1, force: true));
      final dmFuture = _safe(() => repo.messages(1, force: true));
      final atPage = await atMeFuture;
      final atCommentPage = await atCommentFuture;
      final messages = await dmFuture;
      if (_disposed || _identity != startedIdentity) return;

      if (atPage != null || atCommentPage != null) {
        final ids = <String>{};
        if (atPage != null) {
          for (final status in atPage.items) {
            if (status.id.isNotEmpty) ids.add('s:${status.id}');
          }
        } else {
          for (final id in _atIds) {
            if (id.startsWith('s:')) ids.add(id);
          }
        }
        if (atCommentPage != null) {
          for (final comment in atCommentPage.items) {
            if (comment.id.isNotEmpty) ids.add('c:${comment.id}');
          }
        } else {
          for (final id in _atIds) {
            if (id.startsWith('c:')) ids.add(id);
          }
        }
        _atIds = ids;
      }
      if (messages != null) {
        var dm = 0;
        for (final message in messages) {
          if (message.unread <= 0) continue;
          final key = message.user?.id ?? message.gid;
          if (store.isChatMuted(key)) continue;
          if (store.chatSeen(key) == message.id) continue;
          dm++;
        }
        _dm = dm;
      }
      _persist();
      notifyListeners();
    } finally {
      _busy = false;
    }
  }

  /// 请求失败返回 null：保留上一次的计数，不把角标错误清零。
  Future<T?> _safe<T>(Future<T> Function() run) async {
    try {
      return await run();
    } on Object {
      return null;
    }
  }

  /// 打开「@我」分栏后把当前已知条目全部记为已读。
  void markAtMeSeen() {
    if (_atIds.isEmpty) return;
    final added = [
      for (final id in _atIds)
        if (_atSeen.add(id)) id,
    ];
    if (added.isEmpty) return;
    _atSeenOrder = [
      ...added,
      ..._atSeenOrder.where((id) => !added.contains(id)),
    ].take(maxSeen).toList();
    _atSeen
      ..clear()
      ..addAll(_atSeenOrder);
    _persist();
    notifyListeners();
  }

  void _restore() {
    final state = store.badgeState(_uid);
    final rawSeen = state['seen'];
    _atSeenOrder = rawSeen is List
        ? [for (final id in rawSeen) id.toString()]
        : const [];
    _atSeen
      ..clear()
      ..addAll(_atSeenOrder);
    _lastAt = int.tryParse(state['at']?.toString() ?? '') ?? 0;
  }

  void _persist({bool flush = false}) {
    if (_uid.isEmpty) return;
    store.saveBadgeState(
      _uid,
      seen: _atSeenOrder,
      checkedAt: _lastAt,
      flush: flush,
    );
  }
}

/// 未挂载 [UnreadBadges] 的界面（独立页面、单测）返回 null，调用方降级为不显示角标。
UnreadBadges? maybeWatchUnreadBadges(BuildContext context) {
  try {
    return Provider.of<UnreadBadges>(context);
  } on ProviderNotFoundException {
    return null;
  }
}

/// 回调里用：只取实例不订阅重建。
UnreadBadges? maybeReadUnreadBadges(BuildContext context) {
  try {
    return Provider.of<UnreadBadges>(context, listen: false);
  } on ProviderNotFoundException {
    return null;
  }
}
