/// 本地存储：会话、多账号、草稿、浏览历史、收藏、关注标记、私信已读位置。
///
/// 对应 Kotlin 版 `data/Store.kt`：每个领域一个 JSON 文件，写入先落临时文件再改名，
/// 免得进程被杀时留下半截 JSON。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'block_rules.dart';
import 'cookie_vault.dart';
import 'follow_tags.dart';
import 'json.dart';
import 'models.dart';
import 'super_topic.dart';

/// 一条信息流上次渲染过的样子：微博列表、翻页游标，以及停在哪儿。
///
/// 只存最近一次（按账号 + 栏目分格）。恢复时先直接铺回，不阻塞首帧；关注流
/// 会在续看位置落稳后自动做增量刷新，其余栏目等用户下拉刷新才回源。这样
/// 「上次刷到的那条」一定还在列表里，而不是拿新首屏的前 20 条硬套旧下标。
class FeedSnapshot {
  const FeedSnapshot({
    required this.items,
    required this.anchorId,
    required this.index,
    required this.offset,
    this.cursor,
    this.page = 1,
    this.atEnd = false,
    this.pageStarts = const [],
    this.headId,
  });

  final List<Status> items;
  final String anchorId;
  final int index;
  final int offset;
  final String? cursor;
  final int page;
  final bool atEnd;

  /// 上次已知的最新一条微博 id。列表切片可能不包含它（用户滚得很深时
  /// 只保存锚点附近 60 条），刷新据此判断哪些才是真正的新微博。
  final String? headId;

  /// 切片内部各页的起始下标与页起始游标，供恢复后续页准确衔接。
  final List<({int start, String? cursor})> pageStarts;
}

class Store {
  Store._(this._dir);

  static Future<Store> open(Directory dir) async {
    final store = Store._(dir);
    await dir.create(recursive: true);
    return store;
  }

  final Directory _dir;

  /// 内存缓存：避免列表滚动或构建期高频读取 chat-seen / accounts / favorites 时反复同步读盘。
  final Map<String, Object?> _cache = {};

  /// 按文件名串行化的异步落盘队列：写入立即更新内存，实际磁盘 I/O 不阻塞 UI 线程。
  final Map<String, Future<void>> _writeQueues = {};

  /// O(1) 收藏 ID 索引，避免每次 `isFavorite` 深拷贝整个 `favorites.json`。
  Set<String>? _favoriteIdIndex;

  /// 已由 [persistDraftImages] 落盘但尚未挂入 `drafts.json` 的图片路径，
  /// 防止早先排队的异步 `_pruneOrphanDraftImages` 误删刚写入的新草稿图片。
  final Set<String> _protectedDraftImages = <String>{};

  /// 信息流快照清理代次与清理门闩：按栏目分片落盘时，避免旧的异步写盘在
  /// [clearFeedSnapshots] 之后复活已清快照，也避免清理误删其后新写入的分片。
  int _feedSnapshotsEpoch = 0;
  Future<void> _feedSnapshotsClearOp = Future<void>.value();

  File _file(String name) => File(p.join(_dir.path, name));

  Object? _readJson(String name) {
    if (_cache.containsKey(name)) return _cache[name];
    final file = _file(name);
    if (!file.existsSync()) {
      _cache[name] = null;
      return null;
    }
    try {
      final decoded = jsonDecode(file.readAsStringSync());
      _cache[name] = decoded;
      return decoded;
    } on Object {
      _cache[name] = null;
      return null;
    }
  }

  void _enqueueDiskOp(String name, Future<void> Function() op) {
    final previous = _writeQueues[name] ?? Future<void>.value();
    final next = previous.then((_) async {
      try {
        await op();
      } on Object {
        // 落盘失败只影响下次启动，不阻塞当前操作。
      }
    });
    _writeQueues[name] = next;
    unawaited(next);
  }

  void _write(String name, Object value, {bool flush = false}) {
    _cache[name] = value;
    if (name == 'favorites.json') _favoriteIdIndex = null;
    final String encoded;
    try {
      encoded = jsonEncode(value);
    } on Object {
      return;
    }
    final file = _file(name);
    final tmp = File('${file.path}.tmp');
    _enqueueDiskOp(name, () async {
      if (!await _dir.exists()) return;
      await tmp.writeAsString(encoded, flush: flush);
      try {
        await tmp.rename(file.path);
      } on FileSystemException {
        if (await file.exists()) await file.delete();
        await tmp.rename(file.path);
      }
    });
  }

  /// 等待所有挂起的异步磁盘写入完成（测试与关键路径收尾用）。
  Future<void> flushWrites() async {
    await Future.wait(_writeQueues.values.toList());
  }

  List<Map<String, dynamic>> _readArray(String name) {
    final raw = _readJson(name);
    if (raw is! List) return const [];
    final out = <Map<String, dynamic>>[];
    for (final item in raw) {
      if (item is Map<String, dynamic>) {
        out.add(item);
      } else if (item is Map) {
        out.add({for (final e in item.entries) e.key.toString(): e.value});
      }
    }
    return out;
  }

  Map<String, dynamic> _readObjectRaw(String name) {
    final raw = _readJson(name);
    if (raw is Map<String, dynamic>) return raw;
    if (raw is Map) {
      final normalized = {
        for (final e in raw.entries) e.key.toString(): e.value,
      };
      _cache[name] = normalized;
      return normalized;
    }
    return const <String, dynamic>{};
  }

  Map<String, dynamic> _readObject(String name) {
    final raw = _readObjectRaw(name);
    if (raw.isEmpty) return <String, dynamic>{};
    return Map<String, dynamic>.of(raw);
  }

  // ---- 会话 ----

  Session? _sessionRecord() {
    final o = _readObject('session.json');
    if (o.isEmpty) return null;
    final cookies = _cookieMap(o['cookies']);
    var cookie = o['cookie']?.toString() ?? '';
    if (cookie.isEmpty) {
      cookie = CookieVault.authHeader(cookies, 'm.weibo.cn');
    }
    return Session(
      cookie: cookie,
      uid: o['uid']?.toString() ?? '',
      savedAt: _toInt(o['savedAt']),
      heartbeatAt: _toInt(o['heartbeatAt']),
      renewedAt: _toInt(o['renewedAt']),
      gsid: o['gsid']?.toString() ?? '',
      gsidAt: _toInt(o['gsidAt']),
      accessToken: o['accessToken']?.toString() ?? '',
      expires: _toInt(o['expires']),
      source: o['source']?.toString() ?? 'web',
      loginType: o.containsKey('loginType')
          ? _toInt(o['loginType'])
          : ((o['gsid']?.toString() ?? '').isNotEmpty ? 4 : 1),
      cookies: cookies,
    );
  }

  Session? session() {
    final record = _sessionRecord();
    if (record == null || !record.loggedIn) return null;
    return record;
  }

  /// 即使 `SUB` 已缺失也返回原始记录：用来在启动时凭 `ALC` 静默恢复登录。
  Session? sessionForRenewal() => _sessionRecord();

  void saveSession(
    String cookie, {
    String uid = '',
    Map<String, String>? cookies,
  }) {
    final table = (cookies != null && cookies.isNotEmpty)
        ? cookies
        : CookieVault.seed(cookie);
    _write('session.json', {
      'source': 'web',
      'cookie': cookie,
      'uid': uid,
      'savedAt': DateTime.now().millisecondsSinceEpoch,
      'renewedAt': DateTime.now().millisecondsSinceEpoch,
      'loginType': 1,
      'cookies': table,
    }, flush: true);
  }

  /// 只更新 cookie 表：网页端每次响应都可能滚动下发 `SUB` / `ALF`，收到就落盘，
  /// 同时把多域 cookie 同步写回对应账号记录，切号回来时不会丢 `.weibo.com` 等域。
  void updateCookies(Map<String, String> cookies) {
    final o = _readObject('session.json');
    if (o.isEmpty) return;
    final merged = <String, String>{..._cookieMap(o['cookies']), ...cookies};
    final header = CookieVault.authHeader(merged, 'm.weibo.cn');
    o['cookies'] = merged;
    // 用跨域回退后的头：单域 SUB 被删、别的域还有 SUB 时不能把 cookie 头清空；
    // 所有域都没有 SUB 时写成空，store.session() 才会如实返回 null。
    o['cookie'] = header;
    o['savedAt'] = DateTime.now().millisecondsSinceEpoch;
    _write('session.json', o, flush: true);
    final uid = o['uid']?.toString() ?? '';
    if (uid.isNotEmpty) {
      updateAccountCookies(uid, merged, cookie: header);
    }
  }

  /// 记录一次成功的网页心跳（`m.weibo.cn` 首页访问）。
  ///
  /// 只写 `heartbeatAt`，不动 `savedAt`：后者表示最近一次 cookie 变化，被头像缓存等
  /// 逻辑当作版本号用，而且短期 cookie 滚动更新会不停刷新它，不能拿它算心跳间隔。
  void markWebHeartbeat(String uid, int at) {
    final o = _readObject('session.json');
    if (o.isEmpty) return;
    if (uid.isNotEmpty && (o['uid']?.toString() ?? '') != uid) return;
    o['heartbeatAt'] = at;
    _write('session.json', o);
  }

  /// 记录一次成功的 ALC 静默续期。
  void markSessionRenewed(String uid, int at) {
    final o = _readObject('session.json');
    if (o.isEmpty) return;
    if (uid.isNotEmpty && (o['uid']?.toString() ?? '') != uid) return;
    o['renewedAt'] = at;
    _write('session.json', o, flush: true);
  }

  void clearSession() {
    _cache['session.json'] = null;
    final file = _file('session.json');
    _enqueueDiskOp('session.json', () async {
      if (await file.exists()) await file.delete();
    });
  }

  // ---- 访客身份 ----

  String? visitorCookie() {
    final cookie = _readObject('visitor.json')['cookie']?.toString() ?? '';
    return cookie.isEmpty ? null : cookie;
  }

  void saveVisitorCookie(String cookie) {
    _write('visitor.json', {
      'cookie': cookie,
      'savedAt': DateTime.now().millisecondsSinceEpoch,
    });
  }

  // ---- 多账号 ----

  List<Account> accounts() {
    final out = <Account>[];
    for (final o in _readArray('accounts.json')) {
      final cookies = _cookieMap(o['cookies']);
      var cookie = o['cookie']?.toString() ?? '';
      if (cookie.isEmpty && cookies.isNotEmpty) {
        cookie = CookieVault.header(cookies, 'm.weibo.cn');
      }
      if (cookie.isEmpty) continue;
      out.add(
        Account(
          uid: o['uid']?.toString() ?? '',
          name: o['name']?.toString() ?? '',
          avatar: o['avatar']?.toString() ?? '',
          cookie: cookie,
          gsid: o['gsid']?.toString() ?? '',
          gsidAt: _toInt(o['gsidAt']),
          cookies: cookies,
        ),
      );
    }
    return out;
  }

  void saveAccount(Account account) {
    final existing = _readArray('accounts.json');
    final table = account.cookies.isNotEmpty
        ? account.cookies
        : CookieVault.seed(account.cookie);
    final out = <Map<String, dynamic>>[
      {
        'uid': account.uid,
        'name': account.name,
        'avatar': account.avatar,
        'cookie': account.cookie,
        'gsid': account.gsid,
        'gsidAt': account.gsidAt,
        'cookies': table,
      },
    ];
    for (final old in existing) {
      if (out.length >= 10) break;
      if (old['uid']?.toString() == account.uid) continue;
      out.add(old);
    }
    _write('accounts.json', out, flush: true);
  }

  /// Cookie 续期时同步更新账号表里对应 uid 的多域 Cookie。
  void updateAccountCookies(
    String uid,
    Map<String, String> cookies, {
    String? cookie,
  }) {
    if (uid.isEmpty || cookies.isEmpty) return;
    final existing = _readArray('accounts.json');
    if (existing.isEmpty) return;
    var changed = false;
    final out = <Map<String, dynamic>>[];
    for (final raw in existing) {
      if (raw['uid']?.toString() == uid) {
        final copy = Map<String, dynamic>.from(raw);
        copy['cookies'] = Map<String, String>.from(cookies);
        if (cookie != null && cookie.isNotEmpty) {
          copy['cookie'] = cookie;
        }
        out.add(copy);
        changed = true;
      } else {
        out.add(raw);
      }
    }
    if (changed) _write('accounts.json', out, flush: true);
  }

  // ---- 草稿 ----

  Directory _draftImagesDir() => Directory(p.join(_dir.path, 'draft_images'));

  List<Draft> drafts() => [
    for (final o in _readArray('drafts.json'))
      Draft(
        o['text']?.toString() ?? '',
        _toInt(o['time']),
        images: [
          for (final item
              in (o['images'] is List ? o['images'] as List : const []))
            if (item != null && item.toString().trim().isNotEmpty)
              item.toString().trim(),
        ],
        kind: DraftKind.fromName(o['kind']?.toString()),
        draftKey: o['draftKey']?.toString() ?? '',
        targetId: o['targetId']?.toString() ?? '',
        targetMid: o['targetMid']?.toString() ?? '',
        targetParentId: o['targetParentId']?.toString() ?? '',
        targetGid: o['targetGid']?.toString() ?? '',
        targetName: o['targetName']?.toString() ?? '',
        targetAvatar: o['targetAvatar']?.toString() ?? '',
        targetSnippet: o['targetSnippet']?.toString() ?? '',
        alsoForwardOrComment: o['alsoForwardOrComment'] == true,
      ),
  ];

  Draft? draftForKey(String key) {
    final clean = key.trim();
    if (clean.isEmpty) return null;
    for (final draft in drafts()) {
      if (draft.draftKey == clean) return draft;
    }
    return null;
  }

  void removeDraftByKey(String key) {
    final clean = key.trim();
    if (clean.isEmpty) return;
    final out = [
      for (final o in _readArray('drafts.json'))
        if (o['draftKey']?.toString() != clean) o,
    ];
    _write('drafts.json', out, flush: true);
    _pruneOrphanDraftImages(out);
  }

  /// 把发布页选中的图片落到应用私有目录 `draft_images/`，避免系统清理临时缓存导致草稿丢图。
  /// 已经在 `draft_images/` 里的路径直接复用，不重复拷贝。
  Future<List<String>> persistDraftImages(
    List<({List<int> bytes, String? sourcePath, String mime})> items,
  ) async {
    if (items.isEmpty) return const [];
    final dir = _draftImagesDir();
    await dir.create(recursive: true);
    final dirPath = p.normalize(dir.path);
    final stamp = DateTime.now().microsecondsSinceEpoch;
    final out = <String>[];
    for (var i = 0; i < items.length; i++) {
      final item = items[i];
      final existingPath = item.sourcePath?.trim() ?? '';
      if (existingPath.isNotEmpty &&
          p.isWithin(dirPath, p.normalize(existingPath)) &&
          File(existingPath).existsSync()) {
        out.add(existingPath);
        continue;
      }
      if (item.bytes.isEmpty) continue;
      final ext = _draftImageExt(item.mime, existingPath);
      final target = File(p.join(dir.path, 'draft_${stamp}_$i.$ext'));
      _protectedDraftImages.add(p.normalize(target.path));
      await target.writeAsBytes(item.bytes, flush: true);
      out.add(target.path);
    }
    return out;
  }

  static String _draftImageExt(String mime, String path) {
    final lower = mime.toLowerCase();
    if (lower.contains('png')) return 'png';
    if (lower.contains('gif')) return 'gif';
    if (lower.contains('webp')) return 'webp';
    final fromPath = p.extension(path).replaceFirst('.', '').toLowerCase();
    if (const {'jpg', 'jpeg', 'png', 'gif', 'webp'}.contains(fromPath)) {
      return fromPath == 'jpeg' ? 'jpg' : fromPath;
    }
    return 'jpg';
  }

  /// 保存草稿（支持发微博 / 评论 / 回复 / 转发 / 私信；支持纯文字、纯图片或图文混合）。
  ///
  /// 传 [replaceTime] 或 [draftKey] 时替换对应的来源草稿，避免再次存稿出现重复条目。
  /// 只有真正写入内容时才返回 true；空内容返回 false，界面不得误报保存成功。
  bool addDraft(
    String text, {
    List<String> images = const [],
    int? replaceTime,
    DraftKind kind = DraftKind.compose,
    String draftKey = '',
    String targetId = '',
    String targetMid = '',
    String targetParentId = '',
    String targetGid = '',
    String targetName = '',
    String targetAvatar = '',
    String targetSnippet = '',
    bool alsoForwardOrComment = false,
  }) {
    final cleanImages = [
      for (final path in images)
        if (path.trim().isNotEmpty) path.trim(),
    ];
    final cleanKey = draftKey.trim();
    if (text.trim().isEmpty && cleanImages.isEmpty) return false;
    final existing = _readArray('drafts.json');
    var time = DateTime.now().millisecondsSinceEpoch;
    for (final o in existing) {
      final t = _toInt(o['time']);
      if (t >= time) time = t + 1;
    }
    final out = <Map<String, dynamic>>[
      {
        'text': text,
        'time': time,
        if (cleanImages.isNotEmpty) 'images': cleanImages,
        if (kind != DraftKind.compose) 'kind': kind.name,
        if (cleanKey.isNotEmpty) 'draftKey': cleanKey,
        if (targetId.isNotEmpty) 'targetId': targetId,
        if (targetMid.isNotEmpty) 'targetMid': targetMid,
        if (targetParentId.isNotEmpty) 'targetParentId': targetParentId,
        if (targetGid.isNotEmpty) 'targetGid': targetGid,
        if (targetName.isNotEmpty) 'targetName': targetName,
        if (targetAvatar.isNotEmpty) 'targetAvatar': targetAvatar,
        if (targetSnippet.isNotEmpty) 'targetSnippet': targetSnippet,
        if (alsoForwardOrComment) 'alsoForwardOrComment': true,
      },
    ];
    for (final o in existing) {
      if (out.length >= 80) break;
      if (replaceTime != null && _toInt(o['time']) == replaceTime) continue;
      if (cleanKey.isNotEmpty && o['draftKey']?.toString() == cleanKey) {
        continue;
      }
      final oldImages = o['images'] is List
          ? [for (final e in o['images'] as List) e.toString()]
          : const <String>[];
      final oldKind = DraftKind.fromName(o['kind']?.toString());
      if (cleanKey.isEmpty &&
          oldKind == kind &&
          o['text']?.toString() == text &&
          _sameStringList(oldImages, cleanImages)) {
        continue;
      }
      out.add(o);
    }
    for (final path in cleanImages) {
      _protectedDraftImages.remove(p.normalize(path));
    }
    _write('drafts.json', out, flush: true);
    _pruneOrphanDraftImages(out);
    return true;
  }

  void removeDraft(int time) {
    final out = [
      for (final o in _readArray('drafts.json'))
        if (_toInt(o['time']) != time) o,
    ];
    _write('drafts.json', out, flush: true);
    _pruneOrphanDraftImages(out);
  }

  void clearDrafts() {
    _protectedDraftImages.clear();
    _write('drafts.json', const <Object>[], flush: true);
    _pruneOrphanDraftImages(const []);
  }

  static Map<String, dynamic> _draftMetadataToJson(Draft d) => {
    'text': d.text,
    'time': d.time,
    if (d.kind != DraftKind.compose) 'kind': d.kind.name,
    if (d.draftKey.isNotEmpty) 'draftKey': d.draftKey,
    if (d.targetId.isNotEmpty) 'targetId': d.targetId,
    if (d.targetMid.isNotEmpty) 'targetMid': d.targetMid,
    if (d.targetParentId.isNotEmpty) 'targetParentId': d.targetParentId,
    if (d.targetGid.isNotEmpty) 'targetGid': d.targetGid,
    if (d.targetName.isNotEmpty) 'targetName': d.targetName,
    if (d.targetAvatar.isNotEmpty) 'targetAvatar': d.targetAvatar,
    if (d.targetSnippet.isNotEmpty) 'targetSnippet': d.targetSnippet,
    if (d.alsoForwardOrComment) 'alsoForwardOrComment': true,
  };

  /// 用备份里的草稿元数据替换本地草稿（不导入不可移植的本机图片路径）。
  void replaceDrafts(List<Draft> items) {
    final out = [
      for (final d in items.take(80))
        if (d.text.trim().isNotEmpty) _draftMetadataToJson(d),
    ];
    _write('drafts.json', out, flush: true);
    _pruneOrphanDraftImages(out);
  }

  /// 合并备份里的草稿元数据，按 `draftKey` 或 `(kind, time, text)` 去重。
  void mergeDrafts(List<Draft> items) {
    if (items.isEmpty) return;
    final existing = _readArray('drafts.json');
    final keys = <String>{
      for (final o in existing)
        if ((o['draftKey']?.toString() ?? '').isNotEmpty)
          o['draftKey'].toString(),
    };
    final sigs = <String>{
      for (final o in existing)
        '${o['kind'] ?? 'compose'}|${_toInt(o['time'])}|${o['text'] ?? ''}',
    };
    final out = List<Map<String, dynamic>>.from(existing);
    for (final d in items) {
      if (out.length >= 80) break;
      if (d.text.trim().isEmpty) continue;
      if (d.draftKey.isNotEmpty && !keys.add(d.draftKey)) continue;
      final sig = '${d.kind.name}|${d.time}|${d.text}';
      if (!sigs.add(sig)) continue;
      out.add(_draftMetadataToJson(d));
    }
    _write('drafts.json', out, flush: true);
  }

  Set<String> _liveDraftImagePaths() {
    final keep = <String>{};
    for (final o in _readArray('drafts.json')) {
      final raw = o['images'];
      if (raw is! List) continue;
      for (final item in raw) {
        final s = item?.toString().trim() ?? '';
        if (s.isNotEmpty) keep.add(p.normalize(s));
      }
    }
    return keep;
  }

  void _pruneOrphanDraftImages(List<Map<String, dynamic>> _) {
    final dir = _draftImagesDir();
    _enqueueDiskOp('drafts.json', () async {
      if (!await dir.exists()) return;
      await for (final entity in dir.list()) {
        if (entity is! File) continue;
        final norm = p.normalize(entity.path);
        // Re-check live drafts + in-flight protected set right before delete so
        // an earlier queued prune can never remove an image added afterwards.
        if (!_liveDraftImagePaths().contains(norm) &&
            !_protectedDraftImages.contains(norm)) {
          try {
            await entity.delete();
          } on Object {
            // 清理孤立草稿图片失败不影响主流程。
          }
        }
      }
    });
  }

  static bool _sameStringList(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  // ---- 浏览历史 ----

  List<HistoryItem> history() => [
    for (final o in _readArray('history.json'))
      HistoryItem(
        id: o['id']?.toString() ?? '',
        mid: o['mid']?.toString() ?? '',
        text: o['text']?.toString() ?? '',
        user: o['user']?.toString() ?? '',
        time: _toInt(o['time']),
        html: o['html']?.toString() ?? '',
        hasPics: o['hasPics'] == true,
        hasVideo: o['hasVideo'] == true,
        isRetweet: o['isRetweet'] == true,
      ),
  ];

  /// 记一条「点开过」的微博：正文用纯文本，html 留给详情页还原表情与链接。
  void addStatusHistory(Status status) {
    addHistory(
      HistoryItem(
        id: status.id,
        mid: status.mid,
        text: status.plainText,
        user: status.user?.name ?? '',
        time: DateTime.now().millisecondsSinceEpoch,
        html: status.textHtml,
        hasPics:
            status.pics.isNotEmpty || status.retweeted?.pics.isNotEmpty == true,
        hasVideo:
            status.videos.isNotEmpty ||
            status.retweeted?.videos.isNotEmpty == true,
        isRetweet: status.retweeted != null,
      ),
    );
  }

  void addHistory(HistoryItem item) {
    final existing = _readArray('history.json');
    final out = <Map<String, dynamic>>[
      {
        'id': item.id,
        'mid': item.mid,
        'text': item.text,
        'user': item.user,
        'html': item.html,
        'time': DateTime.now().millisecondsSinceEpoch,
        if (item.hasPics) 'hasPics': true,
        if (item.hasVideo) 'hasVideo': true,
        if (item.isRetweet) 'isRetweet': true,
      },
    ];
    for (final o in existing) {
      if (out.length >= 100) break;
      if (o['id']?.toString() == item.id) continue;
      out.add(o);
    }
    _write('history.json', out);
  }

  void removeHistory(String id) {
    _write('history.json', [
      for (final o in _readArray('history.json'))
        if (o['id']?.toString() != id) o,
    ]);
  }

  void clearHistory() => _write('history.json', const <Object>[]);

  // ---- 收藏（全局一份，跨账号保留） ----

  List<Status> favorites() {
    final out = <Status>[];
    for (final o in _readArray('favorites.json')) {
      final status = Status.from(o);
      if (status == null) continue;
      out.add(status.favorited ? status : status.copyWith(favorited: true));
    }
    return out;
  }

  bool isFavorite(String id) {
    if (id.isEmpty) return false;
    var index = _favoriteIdIndex;
    if (index == null) {
      index = <String>{};
      final raw = _readJson('favorites.json');
      if (raw is List) {
        for (final item in raw) {
          if (item is Map) {
            final itemId = item['id']?.toString();
            if (itemId != null && itemId.isNotEmpty) index.add(itemId);
          }
        }
      }
      _favoriteIdIndex = index;
    }
    return index.contains(id);
  }

  void addFavorite(Status status) {
    if (status.id.isEmpty) return;
    final existing = _readArray('favorites.json');
    final out = <Map<String, dynamic>>[
      (status.favorited ? status : status.copyWith(favorited: true)).toJson(),
    ];
    for (final o in existing) {
      if (out.length >= 500) break;
      if (o['id']?.toString() == status.id) continue;
      out.add(o);
    }
    _write('favorites.json', out, flush: true);
  }

  /// 批量合并收藏。在线收藏夹一页二十来条，逐条走 [addFavorite] 会每一条都重写一次
  /// `favorites.json`，低端机上肉眼可见地卡，所以整页只落一次盘。
  void addFavorites(List<Status> statuses) {
    if (statuses.isEmpty) return;
    final existing = _readArray('favorites.json');
    final seen = <String>{for (final o in existing) o['id']?.toString() ?? ''};
    final out = <Map<String, dynamic>>[];
    for (final status in statuses) {
      if (status.id.isEmpty || !seen.add(status.id)) continue;
      out.add(
        (status.favorited ? status : status.copyWith(favorited: true)).toJson(),
      );
    }
    if (out.isEmpty) return;
    for (final o in existing) {
      if (out.length >= 500) break;
      out.add(o);
    }
    _write('favorites.json', out, flush: true);
  }

  void removeFavorite(String id) {
    if (id.isEmpty) return;
    _write('favorites.json', [
      for (final o in _readArray('favorites.json'))
        if (o['id']?.toString() != id) o,
    ], flush: true);
  }

  void replaceFavorites(List<Status> statuses) {
    final seen = <String>{};
    final out = <Map<String, dynamic>>[];
    for (final status in statuses) {
      if (out.length >= 500) break;
      if (status.id.isEmpty || !seen.add(status.id)) continue;
      out.add(
        (status.favorited ? status : status.copyWith(favorited: true)).toJson(),
      );
    }
    _write('favorites.json', out, flush: true);
  }

  bool toggleFavorite(Status status) {
    if (isFavorite(status.id)) {
      removeFavorite(status.id);
      return false;
    }
    addFavorite(status);
    return true;
  }

  // ---- 关注标记 ----

  Map<String, dynamic> _readFollowTags() => _readObject('follows.json');

  bool hasFollowTag(String uid) =>
      _readObjectRaw('follows.json').containsKey(uid);

  FollowTag? followTag(String uid) =>
      FollowTag.of(_readObjectRaw('follows.json')[uid]?.toString());

  Map<String, FollowTag> followTags() {
    final out = <String, FollowTag>{};
    for (final entry in _readObjectRaw('follows.json').entries) {
      final tag = FollowTag.of(entry.value?.toString());
      if (tag != null) out[entry.key] = tag;
    }
    return out;
  }

  void setFollowTag(String uid, FollowTag? tag) {
    final o = _readFollowTags();
    o[uid] = tag?.key ?? '';
    _write('follows.json', o);
  }

  void replaceFollowTags(Map<String, FollowTag> tags) {
    _write('follows.json', {
      for (final entry in tags.entries)
        if (entry.key.isNotEmpty) entry.key: entry.value.key,
    }, flush: true);
  }

  // ---- 已关注博主索引（供搜索候选项即时推荐） ----

  ({List<User> users, int updatedAt}) followedUsers(String ownerUid) {
    if (ownerUid.isEmpty) return (users: const [], updatedAt: 0);
    final root = _readObject('followed_users.json');
    final accounts = root['accounts'];
    if (accounts is! Map) return (users: const [], updatedAt: 0);
    final entry = accounts[ownerUid];
    if (entry is! Map) return (users: const [], updatedAt: 0);
    final raw = entry['users'];
    final out = <User>[];
    if (raw is List) {
      for (final item in raw) {
        if (item is! Map) continue;
        final user = User.from({
          for (final e in item.entries) e.key.toString(): e.value,
        });
        if (user != null) {
          out.add(user.following ? user : user.copyWith(following: true));
        }
      }
    }
    return (users: out, updatedAt: _toInt(entry['updatedAt']));
  }

  void saveFollowedUsers(String ownerUid, List<User> users, {int? updatedAt}) {
    if (ownerUid.isEmpty) return;
    final root = _readObject('followed_users.json');
    final accounts = root['accounts'] is Map
        ? {
            for (final e in (root['accounts'] as Map).entries)
              e.key.toString(): e.value,
          }
        : <String, dynamic>{};
    accounts[ownerUid] = {
      'updatedAt': updatedAt ?? DateTime.now().millisecondsSinceEpoch,
      'users': [
        for (final user in users.take(1000))
          (user.following ? user : user.copyWith(following: true)).toJson(),
      ],
    };
    root['accounts'] = accounts;
    _write('followed_users.json', root);
  }

  Map<String, User> taggedUsers() {
    final root = _readObject('followed_users.json');
    final raw = root['tagged'];
    if (raw is! Map) return <String, User>{};
    final out = <String, User>{};
    for (final entry in raw.entries) {
      if (entry.value is! Map) continue;
      final user = User.from({
        for (final e in (entry.value as Map).entries) e.key.toString(): e.value,
      });
      if (user != null) out[user.id] = user;
    }
    return out;
  }

  void saveTaggedUser(User user) {
    if (user.id.isEmpty || user.name.isEmpty) return;
    final root = _readObject('followed_users.json');
    final tagged = root['tagged'] is Map
        ? {
            for (final e in (root['tagged'] as Map).entries)
              e.key.toString(): e.value,
          }
        : <String, dynamic>{};
    tagged[user.id] = user.toJson();
    root['tagged'] = tagged;
    _write('followed_users.json', root);
  }

  void removeTaggedUser(String uid) {
    if (uid.isEmpty) return;
    final root = _readObject('followed_users.json');
    if (root['tagged'] is! Map) return;
    final tagged = {
      for (final e in (root['tagged'] as Map).entries)
        if (e.key.toString() != uid) e.key.toString(): e.value,
    };
    root['tagged'] = tagged;
    _write('followed_users.json', root);
  }

  // ---- 最近访问的超话 ----

  List<SuperTopicSummary> recentSuperTopics() {
    final out = <SuperTopicSummary>[];
    for (final o in _readArray('super_topics.json')) {
      final item = SuperTopicSummary.fromJson(o);
      if (item != null) out.add(item);
    }
    return out;
  }

  void addRecentSuperTopic(SuperTopicSummary topic) {
    if (topic.containerId.isEmpty || topic.title.isEmpty) return;
    final existing = _readArray('super_topics.json');
    final out = <Map<String, dynamic>>[topic.toJson()];
    for (final o in existing) {
      if (out.length >= 30) break;
      if (o['containerId']?.toString().toLowerCase() ==
          topic.containerId.toLowerCase()) {
        continue;
      }
      out.add(o);
    }
    _write('super_topics.json', out);
  }

  void removeRecentSuperTopic(String containerId) {
    final lower = containerId.toLowerCase();
    _write('super_topics.json', [
      for (final o in _readArray('super_topics.json'))
        if (o['containerId']?.toString().toLowerCase() != lower) o,
    ]);
  }

  void clearRecentSuperTopics() =>
      _write('super_topics.json', const <Object>[]);

  // ---- 关注列表变动快照（纯本地 diff，按账号保存） ----

  List<User> followSnapshot(String uid) {
    if (uid.isEmpty) return const [];
    final root = _readObject('follow_snapshot.json');
    final entry = root[uid];
    if (entry is! List) return const [];
    final out = <User>[];
    for (final raw in entry) {
      final user = User.from(jObj(raw));
      if (user != null) out.add(user);
    }
    return out;
  }

  void saveFollowSnapshot(String uid, List<User> users) {
    if (uid.isEmpty) return;
    final root = Map<String, dynamic>.from(_readObject('follow_snapshot.json'));
    root[uid] = [
      for (final u in users)
        {
          'id': u.id,
          'screen_name': u.name,
          'avatar_large': u.avatar,
          'verified': u.verified,
          'following': true,
          if (u.followMe) 'follow_me': true,
        },
    ];
    _write('follow_snapshot.json', root, flush: true);
  }

  // ---- 超话当日签到记录（按账号 + 北京时间日期键保存） ----

  Set<String> checkedInSuperTopics(String uid, String dateKey) {
    if (uid.isEmpty || dateKey.isEmpty) return <String>{};
    final root = _readObject('super_topic_checkins.json');
    final entry = root[uid];
    if (entry is! Map || entry['date']?.toString() != dateKey) {
      return <String>{};
    }
    final raw = entry['ids'];
    if (raw is! List) return <String>{};
    return {
      for (final item in raw)
        if (item.toString().trim().isNotEmpty)
          item.toString().trim().toLowerCase(),
    };
  }

  void markSuperTopicsCheckedIn(
    String uid,
    Iterable<String> containerIds,
    String dateKey,
  ) {
    if (uid.isEmpty || dateKey.isEmpty) return;
    final clean = <String>[
      for (final raw in containerIds)
        if (raw.trim().isNotEmpty) raw.trim().toLowerCase(),
    ];
    if (clean.isEmpty) return;
    final root = _readObject('super_topic_checkins.json');
    final current = checkedInSuperTopics(uid, dateKey);
    final before = current.length;
    current.addAll(clean);
    final entry = root[uid];
    final sameDate = entry is Map && entry['date']?.toString() == dateKey;
    if (sameDate && current.length == before) return;
    root[uid] = {'date': dateKey, 'ids': current.toList()};
    _write('super_topic_checkins.json', root);
  }

  // ---- 私信已读 ----

  String chatSeen(String uid) =>
      _readObjectRaw('chat-seen.json')[uid]?.toString() ?? '';

  void markChatSeen(String uid, String token) {
    if (uid.isEmpty || token.isEmpty) return;
    final o = _readObject('chat-seen.json');
    if (o[uid]?.toString() == token) return;
    o[uid] = token;
    _write('chat-seen.json', o);
  }

  // ---- 消息通知：每个账号一份（已读 id + 最近一屏） ----

  /// 这个账号上次落盘的通知状态：`items` / `seen` / `at`（上次拉取时间）。
  Map<String, dynamic> noticeState(String uid) {
    if (uid.isEmpty) return <String, dynamic>{};
    final entry = _readObject('notices.json')[uid];
    if (entry is! Map) return <String, dynamic>{};
    return {for (final e in entry.entries) e.key.toString(): e.value};
  }

  void saveNoticeState(
    String uid, {
    required List<Map<String, dynamic>> items,
    required List<String> seen,
    List<String> announced = const [],
    List<String> primedKinds = const [],
    Map<String, int> highWater = const {},
    int? checkedAt,
    bool flush = false,
  }) {
    if (uid.isEmpty) return;
    final root = _readObject('notices.json');
    root[uid] = {
      'items': items,
      'seen': seen,
      if (announced.isNotEmpty) 'announced': announced,
      if (primedKinds.isNotEmpty) 'primed': primedKinds,
      if (highWater.isNotEmpty) 'highWater': highWater,
      'at': ?checkedAt,
    };
    _write('notices.json', root, flush: flush);
  }

  // ---- 未读角标：@我 已读 id 与上次刷新时间，按账号存 ----

  Map<String, dynamic> badgeState(String uid) {
    if (uid.isEmpty) return <String, dynamic>{};
    final entry = _readObject('badges.json')[uid];
    if (entry is! Map) return <String, dynamic>{};
    return {for (final e in entry.entries) e.key.toString(): e.value};
  }

  void saveBadgeState(
    String uid, {
    required List<String> seen,
    int? checkedAt,
    bool flush = false,
  }) {
    if (uid.isEmpty) return;
    final root = _readObject('badges.json');
    root[uid] = {'seen': seen, 'at': ?checkedAt};
    _write('badges.json', root, flush: flush);
  }

  // ---- 信息流续看快照：按账号 + 栏目分片落盘，避免每次滚动序列化全部栏目 ----

  static const _feedSnapshotsFile = 'feed_snapshots.json';
  static const _feedSnapshotsDir = 'feed_snapshots';

  static String _snapshotOwner(String owner) => owner.isEmpty ? 'guest' : owner;

  static String _safeSnapshotToken(String raw) {
    final cleaned = raw.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
    if (cleaned.isEmpty) return 'x';
    return cleaned.length > 24 ? cleaned.substring(0, 24) : cleaned;
  }

  static String _fnv1aHex(String input) {
    var hash = 0x811c9dc5;
    for (final unit in input.codeUnits) {
      hash ^= unit;
      hash = (hash * 0x01000193) & 0xffffffff;
    }
    return hash.toRadixString(16).padLeft(8, '0');
  }

  static String _feedSnapshotShardKey(String owner, String key) {
    final ownerKey = _snapshotOwner(owner);
    final hash = _fnv1aHex('$ownerKey\x00$key');
    return '$_feedSnapshotsDir/'
        '${_safeSnapshotToken(ownerKey)}_${_safeSnapshotToken(key)}_$hash.json';
  }

  FeedSnapshot? _parseFeedSnapshot(Map<String, dynamic> raw) {
    final items = <Status>[];
    final list = raw['items'];
    if (list is List) {
      for (final entry in list) {
        final status = Status.from(jObj(entry));
        if (status != null) items.add(status);
      }
    }
    if (items.isEmpty) return null;
    final anchorId = raw['anchorId']?.toString() ?? '';
    if (anchorId.isEmpty) return null;
    var index = _toInt(raw['index']);
    final found = items.indexWhere((status) => status.id == anchorId);
    index = found >= 0 ? found : index.clamp(0, items.length - 1);
    final offset = _toInt(raw['offset']);
    final page = _toInt(raw['page']);
    final pageStarts = <({int start, String? cursor})>[];
    final starts = raw['pageStarts'];
    if (starts is List) {
      for (final entry in starts) {
        final o = jObj(entry);
        if (o == null) continue;
        final start = _toInt(o['start']);
        if (start <= 0) continue;
        pageStarts.add((start: start, cursor: o['cursor']?.toString()));
      }
    }
    return FeedSnapshot(
      items: items,
      anchorId: items[index].id,
      index: index,
      offset: offset < 0 ? 0 : offset,
      cursor: raw['cursor']?.toString(),
      page: page < 1 ? 1 : page,
      atEnd: raw['atEnd'] == true,
      pageStarts: pageStarts,
      headId: raw['headId']?.toString(),
    );
  }

  /// 读某个账号 / 栏目上次落盘的信息流快照；没有或坏了返回 null。
  /// 优先读按栏目分片文件，不存在时兼容旧版合并文件 `feed_snapshots.json`。
  FeedSnapshot? feedSnapshot(String owner, String key) {
    final shardKey = _feedSnapshotShardKey(owner, key);
    final shardRaw = _readObject(shardKey);
    if (shardRaw.isNotEmpty) {
      return _parseFeedSnapshot(shardRaw);
    }
    final legacyRoot = _readObject(_feedSnapshotsFile);
    final byOwner = jObj(legacyRoot[_snapshotOwner(owner)]);
    final legacyRaw = jObj(byOwner?[key]);
    if (legacyRaw == null) return null;
    return _parseFeedSnapshot(legacyRaw);
  }

  /// 写一格快照：仅编码并原子写入当前 `(owner, key)` 对应分片文件。
  void saveFeedSnapshot(String owner, String key, FeedSnapshot snapshot) {
    final shardKey = _feedSnapshotShardKey(owner, key);
    final payload = <String, dynamic>{
      'anchorId': snapshot.anchorId,
      'index': snapshot.index < 0 ? 0 : snapshot.index,
      'offset': snapshot.offset < 0 ? 0 : snapshot.offset,
      'cursor': snapshot.cursor,
      'page': snapshot.page < 1 ? 1 : snapshot.page,
      'atEnd': snapshot.atEnd,
      'headId': snapshot.headId,
      'pageStarts': [
        for (final pageStart in snapshot.pageStarts)
          {'start': pageStart.start, 'cursor': pageStart.cursor},
      ],
      'savedAt': DateTime.now().millisecondsSinceEpoch,
      'items': [for (final status in snapshot.items) status.toJson()],
    };
    _cache[shardKey] = payload;
    final String encoded;
    try {
      encoded = jsonEncode(payload);
    } on Object {
      return;
    }
    final epoch = _feedSnapshotsEpoch;
    final clearGate = _feedSnapshotsClearOp;
    final file = _file(shardKey);
    final tmp = File('${file.path}.tmp');
    _enqueueDiskOp(shardKey, () async {
      await clearGate;
      if (epoch != _feedSnapshotsEpoch || !await _dir.exists()) return;
      await file.parent.create(recursive: true);
      await tmp.writeAsString(encoded);
      try {
        await tmp.rename(file.path);
      } on FileSystemException {
        if (await file.exists()) await file.delete();
        await tmp.rename(file.path);
      }
    });
  }

  /// 退出登录 / 清账号时把续看快照（含所有分片与旧版合并文件）一起清掉。
  void clearFeedSnapshots() {
    _feedSnapshotsEpoch++;
    _cache.removeWhere((k, _) => k.startsWith('$_feedSnapshotsDir/'));
    _cache[_feedSnapshotsFile] = <String, dynamic>{};
    final pendingShards = <Future<void>>[
      for (final entry in _writeQueues.entries)
        if (entry.key.startsWith('$_feedSnapshotsDir/')) entry.value,
    ];
    final legacyFile = _file(_feedSnapshotsFile);
    final shardsDir = Directory(p.join(_dir.path, _feedSnapshotsDir));
    _enqueueDiskOp(_feedSnapshotsFile, () async {
      if (pendingShards.isNotEmpty) {
        await Future.wait(pendingShards);
      }
      if (await legacyFile.exists()) await legacyFile.delete();
      if (await shardsDir.exists()) {
        await shardsDir.delete(recursive: true);
      }
    });
    _feedSnapshotsClearOp = _writeQueues[_feedSnapshotsFile]!;
  }

  // ---- 关注分组缓存：按账号落盘，冷启动首帧直接恢复上次分组 ----

  static const _followGroupsFile = 'follow_groups.json';

  /// 是否已经为该账号落盘过关注分组列表（区分「未缓存」与「已缓存空表」）。
  bool hasFollowGroups(String owner) {
    final root = _readObject(_followGroupsFile);
    return root[_snapshotOwner(owner)] is List;
  }

  /// 读某个账号上次落盘的关注分组列表；未缓存时返回空表。
  List<FollowGroup> followGroups(String owner) {
    final root = _readObject(_followGroupsFile);
    final raw = root[_snapshotOwner(owner)];
    if (raw is! List) return const [];
    final out = <FollowGroup>[];
    final seen = <String>{};
    for (final entry in raw) {
      final o = jObj(entry);
      if (o == null) continue;
      final gid = o.str('gid');
      if (gid.isEmpty || !seen.add(gid)) continue;
      out.add(FollowGroup(gid, o.str('title')));
    }
    return out;
  }

  /// 保存某个账号的关注分组列表，保留其他账号缓存。
  void saveFollowGroups(String owner, List<FollowGroup> groups) {
    final root = Map<String, dynamic>.from(_readObject(_followGroupsFile));
    root[_snapshotOwner(owner)] = [
      for (final group in groups)
        if (group.gid.isNotEmpty) {'gid': group.gid, 'title': group.title},
    ];
    _write(_followGroupsFile, root);
  }

  /// 退出登录时清掉本地缓存的关注分组列表。
  void clearFollowGroups() {
    _cache[_followGroupsFile] = <String, dynamic>{};
    final file = _file(_followGroupsFile);
    _enqueueDiskOp(_followGroupsFile, () async {
      if (await file.exists()) await file.delete();
    });
  }

  // ---- 屏蔽与白名单规则 ----

  List<BlockRule> blocks() => [
    for (final o in _readArray('blocks.json')) BlockRule.fromJson(o),
  ];

  void saveBlocks(List<BlockRule> rules) {
    _write('blocks.json', [
      for (final rule in rules) rule.toJson(),
    ], flush: true);
  }

  // ---- 私信单会话免打扰 ----

  bool isChatMuted(String key) {
    final clean = key.trim();
    if (clean.isEmpty) return false;
    return _readObjectRaw('chat_mutes.json')[clean] == true;
  }

  void setChatMuted(String key, bool muted) {
    final clean = key.trim();
    if (clean.isEmpty) return;
    final root = Map<String, dynamic>.from(_readObject('chat_mutes.json'));
    if (muted) {
      root[clean] = true;
    } else {
      root.remove(clean);
    }
    _write('chat_mutes.json', root, flush: true);
  }

  // ---- 私信本地消息缓存（供会话内搜索聊天记录） ----

  static const _chatCacheFile = 'chat_cache.json';
  static const _maxCachedChatMessages = 160;

  List<ChatMessage> cachedChatMessages(String key) {
    final clean = key.trim();
    if (clean.isEmpty) return const [];
    final root = _readObject(_chatCacheFile);
    final raw = root[clean];
    if (raw is! List) return const [];
    final out = <ChatMessage>[];
    for (final item in raw) {
      final map = jObj(item);
      if (map == null) continue;
      final id = map.str('id');
      if (id.isEmpty) continue;
      out.add(
        ChatMessage(
          id: id,
          text: map.str('text'),
          senderId: map.str('senderId'),
          recipientId: map.str('recipientId'),
          createdAt: map.str('createdAt'),
          mediaType: map.intOf('mediaType'),
          dmType: map.intOf('dmType'),
          imageUrl: map.str('imageUrl'),
          thumbUrl: map.str('thumbUrl'),
          width: map.intOf('width'),
          height: map.intOf('height'),
        ),
      );
    }
    return out;
  }

  void saveChatMessages(String key, List<ChatMessage> messages) {
    final clean = key.trim();
    if (clean.isEmpty || messages.isEmpty) return;
    final root = Map<String, dynamic>.from(_readObject(_chatCacheFile));
    final seen = <String>{};
    final serialized = <Map<String, dynamic>>[];
    for (final msg in messages) {
      if (msg.pending || msg.failed || msg.id.isEmpty) continue;
      if (!seen.add(msg.id)) continue;
      serialized.add({
        'id': msg.id,
        'text': msg.text,
        'senderId': msg.senderId,
        'recipientId': msg.recipientId,
        'createdAt': msg.createdAt,
        if (msg.mediaType != 0) 'mediaType': msg.mediaType,
        if (msg.dmType != 0) 'dmType': msg.dmType,
        if (msg.imageUrl.isNotEmpty) 'imageUrl': msg.imageUrl,
        if (msg.thumbUrl.isNotEmpty) 'thumbUrl': msg.thumbUrl,
        if (msg.width > 0) 'width': msg.width,
        if (msg.height > 0) 'height': msg.height,
      });
      if (serialized.length >= _maxCachedChatMessages) break;
    }
    root[clean] = serialized;
    // 最多保留最近 40 个会话的本地缓存。
    if (root.length > 40) {
      final drop = root.keys.take(root.length - 40).toList();
      for (final k in drop) {
        root.remove(k);
      }
    }
    _write(_chatCacheFile, root);
  }

  static Map<String, String> _cookieMap(Object? raw) {
    if (raw is! Map) return <String, String>{};
    final out = <String, String>{};
    for (final entry in raw.entries) {
      final value = entry.value?.toString() ?? '';
      if (value.isNotEmpty) out[entry.key.toString()] = value;
    }
    return out;
  }

  static int _toInt(Object? value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse(value?.toString() ?? '') ?? 0;
  }
}
