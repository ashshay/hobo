/// 消息通知：把「评论」「赞」两类通知聚成一条时间线，负责未读、定时拉取与横幅提醒。
///
/// 消息页（`ui/pages/messages_page.dart`）按类型分栏浏览，这里给的是跨类型的一屏：
/// 设置 → 通知中心。未读按账号存在 [Store] 里（通知 id 集合），所以冷启动、切号、
/// 退出重进都不会把已经看过的再数一遍。
library;

import 'dart:async';

import 'package:flutter/widgets.dart';

import 'models.dart';
import 'repo.dart';
import 'settings.dart';
import 'store.dart';

/// 通知属于哪一类。
enum NoticeKind {
  comment('comment', '评论'),
  like('like', '赞');

  const NoticeKind(this.key, this.label);

  final String key;
  final String label;

  static NoticeKind fromKey(String? key) {
    for (final kind in values) {
      if (kind.key == key) return kind;
    }
    return comment;
  }
}

/// 一条通知：谁、做了什么、什么时候、指向哪条微博。
///
/// 落盘只留渲染与跳转要用的字段（[toJson] / [fromJson]），不存整棵评论树。
class NoticeItem {
  const NoticeItem({
    required this.id,
    required this.kind,
    this.action = '',
    this.html = '',
    this.createdAt = '',
    this.user,
    this.status,
  });

  /// `c:评论 id` / `l:赞 id`：两个来源的 id 空间可能有重叠，带上类型前缀。
  final String id;
  final NoticeKind kind;

  /// 「评论了你的微博」「赞了你的评论」。
  final String action;

  /// 评论 / 被赞评论的正文 HTML；微博被赞时为空。
  final String html;
  final String createdAt;
  final User? user;

  /// 点通知要去的那条微博（评论被赞时是该评论所属的原微博）。
  final Status? status;

  /// [createdAt] 解析时已经被 [normalizeWeiboTime] 换成毫秒串，直接当时间戳用。
  int get millis => int.tryParse(createdAt) ?? 0;

  static NoticeItem? fromComment(Comment comment) {
    if (comment.id.isEmpty) return null;
    final html = comment.textHtml.trim().isNotEmpty
        ? comment.textHtml
        : (comment.pics.isNotEmpty ? '[图片]' : '');
    return NoticeItem(
      id: 'c:${comment.id}',
      kind: NoticeKind.comment,
      action: '评论了你的微博',
      html: html,
      createdAt: comment.createdAt,
      user: comment.user,
      status: comment.status,
    );
  }

  static NoticeItem? fromLike(LikeNotice notice) {
    if (notice.id.isEmpty) return null;
    final comment = notice.comment;
    final html = comment == null
        ? ''
        : (comment.textHtml.trim().isNotEmpty
              ? comment.textHtml
              : (comment.pics.isNotEmpty ? '[图片]' : ''));
    return NoticeItem(
      id: 'l:${notice.id}',
      kind: NoticeKind.like,
      action: notice.isCommentLike ? '赞了你的评论' : '赞了你的微博',
      html: html,
      createdAt: notice.createdAt,
      user: notice.user,
      status: notice.targetStatus,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'kind': kind.key,
    'action': action,
    'html': html,
    'createdAt': createdAt,
    if (user != null) 'user': user!.toJson(),
    if (status != null) 'status': status!.toJson(),
  };

  static NoticeItem? fromJson(Map<String, dynamic> o) {
    final id = o['id']?.toString() ?? '';
    if (id.isEmpty) return null;
    final rawStatus = o['status'];
    return NoticeItem(
      id: id,
      kind: NoticeKind.fromKey(o['kind']?.toString()),
      action: o['action']?.toString() ?? '',
      html: o['html']?.toString() ?? '',
      createdAt: o['createdAt']?.toString() ?? '',
      user: User.from(_mapOf(o['user'])),
      status: rawStatus is Map ? Status.from(_mapOf(rawStatus)) : null,
    );
  }

  static Map<String, dynamic>? _mapOf(Object? raw) {
    if (raw is! Map) return null;
    return {for (final e in raw.entries) e.key.toString(): e.value};
  }
}

/// 一页通知的取数方式（测试里可以换掉）。
typedef CommentNoticeLoader =
    Future<NoticeBatch<Comment>> Function({required bool force});
typedef LikeNoticeLoader =
    Future<NoticeBatch<LikeNotice>> Function({required bool force});

/// 通知中心：拉取、排序、未读与横幅都在这里。
class NoticeCenter extends ChangeNotifier {
  NoticeCenter({
    required this.repo,
    required this.settings,
    required this.store,
    this.commentLoader,
    this.likeLoader,
  }) {
    _uid = repo.session?.uid ?? '';
    _identity = _identityOf();
    _restore();
    _tuning = (settings.notifyComments, settings.notifyLikes, settings.notifyInterval);
    settings.addListener(_onSettings);
    repo.addListener(_onRepo);
  }

  final Repo repo;
  final Settings settings;
  final Store store;

  /// 一页通知的取数方式；不传就走 [Repo]。测试里换掉它，不用真的发请求。
  final CommentNoticeLoader? commentLoader;
  final LikeNoticeLoader? likeLoader;

  /// 一屏最多留多少条、记住多少个已读 id。
  static const maxItems = 40;
  static const maxSeen = 400;

  String _uid = '';
  String _identity = '';
  List<NoticeItem> _items = const [];
  final Set<String> _seen = {};
  List<String> _seenOrder = const [];
  int? _lastCheckedAt;
  bool _loading = false;
  bool _busy = false;
  bool _booted = false;
  bool _disposed = false;
  bool _foreground = true;
  String? _error;
  Timer? _timer;
  (bool, bool, NotifyInterval)? _tuning;

  /// 拿到这一次的新通知（不包含已经见过的）：界面据此弹一条横幅。
  void Function(List<NoticeItem> fresh)? onHeadsUp;

  List<NoticeItem> get items => _items;
  bool get loading => _loading;
  String? get error => _error;
  int? get lastCheckedAt => _lastCheckedAt;

  bool isUnread(String id) => !_seen.contains(id);
  int get unreadCount => _items.where((item) => isUnread(item.id)).length;
  int unreadOf(NoticeKind kind) => _items
      .where((item) => item.kind == kind && isUnread(item.id))
      .length;

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _timer = null;
    settings.removeListener(_onSettings);
    repo.removeListener(_onRepo);
    onHeadsUp = null;
    super.dispose();
  }

  /// 应用起来后调一次：恢复上次的未读、排下一次拉取，并先拉一遍。
  void bootstrap() {
    if (_booted || _disposed) return;
    _booted = true;
    unawaited(refresh(announce: false));
    _schedule();
  }

  /// 前后台切换：后台不排定时拉取，回到前台补一次（把期间的攒着的一起提醒）。
  void setForeground(bool value) {
    if (_foreground == value) return;
    _foreground = value;
    _schedule();
    if (value && _booted) unawaited(refresh());
  }

  /// 手动 / 定时拉取。`announce` 为真时把新到的通知交给 [onHeadsUp]。
  Future<void> refresh({bool announce = true, bool force = true}) async {
    if (_disposed) return;
    if (!repo.hasSession()) {
      if (_items.isEmpty && _seen.isEmpty) return;
      _items = const [];
      _seen.clear();
      _seenOrder = const [];
      _lastCheckedAt = null;
      notifyListeners();
      return;
    }
    if (_busy) return;
    _busy = true;
    if (_items.isEmpty) {
      _loading = true;
      _error = null;
      notifyListeners();
    }
    try {
      // 两路请求同时发出，先发后等。
      final comments = settings.notifyComments
          ? _fetch(() => commentLoader?.call(force: force) ?? repo.commentsToMe(1, force: force))
          : null;
      final likes = settings.notifyLikes
          ? _fetch(() => likeLoader?.call(force: force) ?? repo.likesToMe(1, force: force))
          : null;
      final commentPage = comments == null ? null : await comments;
      final likePage = likes == null ? null : await likes;
      if (_disposed) return;

      final known = {for (final item in _items) item.id};
      final merged = <String, NoticeItem>{
        for (final item in _items) item.id: item,
      };
      Object? error;
      if (commentPage != null) {
        error ??= commentPage.$2;
        for (final comment in commentPage.$1?.items ?? const <Comment>[]) {
          final item = NoticeItem.fromComment(comment);
          if (item != null) merged[item.id] = item;
        }
      }
      if (likePage != null) {
        error ??= likePage.$2;
        for (final like in likePage.$1?.items ?? const <LikeNotice>[]) {
          final item = NoticeItem.fromLike(like);
          if (item != null) merged[item.id] = item;
        }
      }
      final next = merged.values.toList()..sort(_newestFirst);
      final fresh = <NoticeItem>[
        for (final item in next)
          if (!known.contains(item.id) && isUnread(item.id)) item,
      ];
      _items = List.unmodifiable(next.take(maxItems));
      _error = error?.toString();
      _lastCheckedAt = DateTime.now().millisecondsSinceEpoch;
      _persist();
      notifyListeners();
      if (announce && fresh.isNotEmpty && settings.notifyBanner) {
        onHeadsUp?.call(fresh);
      }
    } finally {
      _loading = false;
      _busy = false;
    }
  }

  /// 记一条已读；返回是否真的变过（调用方据此决定要不要刷新界面）。
  bool markSeen(String id) {
    if (id.isEmpty || !_seen.add(id)) return false;
    _rememberSeen([id]);
    _persist();
    notifyListeners();
    return true;
  }

  void markAllSeen() {
    final unread = [
      for (final item in _items)
        if (isUnread(item.id)) item.id,
    ];
    if (unread.isEmpty) return;
    _seen.addAll(unread);
    _rememberSeen(unread);
    _persist();
    notifyListeners();
  }

  Future<(NoticeBatch<T>?, Object?)> _fetch<T>(
    Future<NoticeBatch<T>> Function() load,
  ) async {
    try {
      return (await load(), null);
    } on Object catch (error) {
      return (null, error);
    }
  }

  static int _newestFirst(NoticeItem a, NoticeItem b) {
    final byTime = b.millis.compareTo(a.millis);
    return byTime != 0 ? byTime : a.id.compareTo(b.id);
  }

  /// 已读按最近使用排前面，超出上限就丢掉最早的。
  void _rememberSeen(Iterable<String> ids) {
    final fresh = ids.toSet();
    _seenOrder = [
      ...fresh,
      ..._seenOrder.where((id) => !fresh.contains(id)),
    ].take(maxSeen).toList();
    _seen
      ..clear()
      ..addAll(_seenOrder);
  }

  void _restore() {
    final state = store.noticeState(_uid);
    final rawItems = state['items'];
    final items = <NoticeItem>[];
    if (rawItems is List) {
      for (final raw in rawItems) {
        if (raw is! Map) continue;
        final item = NoticeItem.fromJson(
          NoticeItem._mapOf(raw) ?? const <String, dynamic>{},
        );
        if (item != null) items.add(item);
      }
    }
    _items = List.unmodifiable(items..sort(_newestFirst));
    final rawSeen = state['seen'];
    _seenOrder = rawSeen is List
        ? [for (final id in rawSeen) id.toString()]
        : const [];
    _seen
      ..clear()
      ..addAll(_seenOrder);
    _lastCheckedAt = int.tryParse(state['at']?.toString() ?? '');
  }

  void _persist() {
    if (_uid.isEmpty) return;
    store.saveNoticeState(
      _uid,
      items: [for (final item in _items) item.toJson()],
      seen: _seenOrder,
      checkedAt: _lastCheckedAt,
    );
  }

  /// 设置里改了开关或频率才重排定时器；字号这类无关设置一来就重排会把定时器一直推迟。
  void _onSettings() {
    final tuning = (
      settings.notifyComments,
      settings.notifyLikes,
      settings.notifyInterval,
    );
    if (tuning == _tuning) return;
    _tuning = tuning;
    _schedule();
    if (repo.hasSession()) unawaited(refresh(announce: false));
  }

  /// 换号 / 登录 / 退出：状态按账号走，换号就整份换掉。
  void _onRepo() {
    final identity = _identityOf();
    if (identity == _identity) return;
    _identity = identity;
    _uid = repo.session?.uid ?? '';
    _items = const [];
    _seen.clear();
    _seenOrder = const [];
    _lastCheckedAt = null;
    _restore();
    _schedule();
    notifyListeners();
    if (repo.hasSession()) unawaited(refresh(announce: false));
  }

  /// 账号身份：uid 拿不到时（网页登录有时只落了 cookie）退回登录时间，
  /// 至少换号、重新登录这类变化能认出来。
  String _identityOf() {
    final session = repo.session;
    if (session == null) return '';
    return '${session.uid}:${session.savedAt}';
  }

  void _schedule() {
    _timer?.cancel();
    _timer = null;
    if (_disposed || !_foreground) return;
    final minutes = settings.notifyInterval.minutes;
    if (minutes <= 0) return;
    if (!repo.hasSession()) return;
    if (!settings.notifyComments && !settings.notifyLikes) return;
    _timer = Timer(Duration(minutes: minutes), () {
      _timer = null;
      if (_disposed) return;
      unawaited(
        refresh().whenComplete(_schedule).catchError((Object _) {}),
      );
    });
  }
}
