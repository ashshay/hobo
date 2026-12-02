/// 收藏夹探针：拿真账号一页一页地打 `weibo.com/ajax/favorites/all_fav`，
/// 把「服务端到底给到哪一页」这件事直接打出来。
///
/// 用法（在仓库根目录）：
///
/// ```text
/// dart run tool/fav_probe.dart --cookie "SUB=...; SUBP=...; XSRF-TOKEN=..." [--uid 6827682539] [--max 40]
/// dart run tool/fav_probe.dart --cookie-file cookie.txt --json out/fav_pages.json
/// ```
///
/// 每页打印：页码、HTTP 状态、服务端原始条目数、解析出条数、解析失败数、
/// 这一页最新 / 最旧一条的时间、是否和上一页重复。最后给结论：
/// 是「服务端这一页空了」还是「服务端开始重复回同一页」——
/// 前者是真的没有更旧的收藏了，后者是微博深页被截断（Hobo 以前会把这种情况
/// 当成「没有更多」静默收尾，看起来就像「更早的收藏同步不过来」）。
///
/// 只要 cookie 就能跑，不出网到别的地方；只在本地打印，别把输出贴到公开场合。
library;

import 'dart:convert';
import 'dart:io';

const _ua =
    'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36';
const _favUrl = 'https://weibo.com/ajax/favorites/all_fav';

Future<void> main(List<String> args) async {
  final options = _parseArgs(args);
  var cookie = options['cookie'] ?? Platform.environment['WEIBO_COOKIE'] ?? '';
  final cookieFile = options['cookie-file'];
  if (cookie.isEmpty && cookieFile != null) {
    cookie = (await File(cookieFile).readAsString())
        .replaceAll(RegExp(r'[\r\n]+'), ' ')
        .trim();
  }
  if (cookie.isEmpty) {
    stderr.writeln(
      '缺少 cookie。用 --cookie "SUB=...; SUBP=..." 或 --cookie-file cookie.txt 传进来，'
      '也可以放进环境变量 WEIBO_COOKIE。',
    );
    exit(2);
  }
  final maxPage = int.tryParse(options['max'] ?? '') ?? 40;
  final uid = options['uid'] ?? await _resolveUid(cookie);
  if (uid == null || uid.isEmpty) {
    stderr.writeln('拿不到 uid：补一个 --uid，或确认 cookie 里有 SUB（网页登录态）。');
    exit(2);
  }

  final xsrf = _cookieValue(cookie, 'XSRF-TOKEN');
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
  final pages = <Map<String, dynamic>>[];
  final known = <String>{};
  String? stopReason;
  var page = 1;
  var total = 0;
  String earliest = '';
  String latest = '';
  for (; page <= maxPage; page++) {
    final uri = Uri.parse('$_favUrl?uid=$uid&page=$page');
    final request = await client.getUrl(uri);
    request.headers
      ..set(HttpHeaders.userAgentHeader, _ua)
      ..set('Referer', 'https://weibo.com/fav')
      ..set('X-Requested-With', 'XMLHttpRequest')
      ..set('Accept', 'application/json, text/plain, */*')
      ..set(HttpHeaders.cookieHeader, cookie);
    if (xsrf != null && xsrf.isNotEmpty) {
      request.headers.set('X-XSRF-TOKEN', _decodeUri(xsrf));
    }
    final response = await request.close();
    final body = await response.transform(utf8.decoder).join();
    final status = response.statusCode;
    final location = response.headers.value(HttpHeaders.locationHeader) ?? '';
    if (status >= 300 && status < 400) {
      stdout.writeln('第 $page 页：HTTP $status 跳转到 $location —— cookie 不是网页登录态或已失效。');
      exit(3);
    }
    final root = _decode(body);
    if (root == null) {
      stdout.writeln('第 $page 页：HTTP $status 返回的不是 JSON（前 120 字）：${body.trim()}');
      exit(3);
    }
    final ok = root['ok'];
    if (ok != null && '$ok' != '1') {
      final message = '${root['msg'] ?? root['message'] ?? ''}'.trim();
      stdout.writeln(
        '第 $page 页：HTTP $status，服务端回 ok=$ok'
        '${message.isEmpty ? '' : '「$message」'} —— 登录态不对或接口被拦了。',
      );
      exit(3);
    }
    final entries = _entriesOf(root);
    final ids = <String>[];
    var skipped = 0;
    final times = <String>[];
    for (final entry in entries) {
      final o = entry is Map ? Map<String, dynamic>.from(entry) : null;
      if (o == null) {
        skipped++;
        continue;
      }
      final id = _statusId(o);
      if (id == null || id.isEmpty) {
        skipped++;
        continue;
      }
      ids.add(id);
      final at = jsonEncode(o['created_at'] ?? o['createdAt'] ?? '');
      final text = at.length >= 2 ? at.substring(1, at.length - 1) : '';
      if (text.isNotEmpty) times.add(text);
    }
    final fresh = ids.where(known.add).toList();
    total += fresh.length;
    if (times.isNotEmpty) {
      latest = latest.isEmpty ? times.first : latest;
      earliest = times.last;
    }
    stdout.writeln(
      '第 ${page.toString().padLeft(2)} 页 | HTTP $status | 原始 ${entries.length.toString().padLeft(2)} 条'
      ' | 可用 ${ids.length.toString().padLeft(2)} | 跳过 $skipped'
      ' | 新 ${fresh.length.toString().padLeft(2)}'
      ' | ${times.isEmpty ? '-' : times.first} → ${times.isEmpty ? '-' : times.last}',
    );
    pages.add({
      'page': page,
      'status': status,
      'root': root,
      'ids': ids,
      'fresh': fresh.length,
      'skipped': skipped,
    });
    if (entries.isEmpty) {
      stopReason = '服务端这一页是空的（真的没有更旧的收藏了）';
      break;
    }
    if (fresh.isEmpty) {
      stopReason = '服务端把同一批收藏又回了一遍（深页被截断，不是真的到底）';
      break;
    }
  }
  final json = options['json'];
  if (json != null) {
    final file = File(json);
    await file.parent.create(recursive: true);
    await file.writeAsString(const JsonEncoder.withIndent('  ').convert(pages));
    stdout.writeln('原始响应已写入 ${file.path}');
  }
  stdout
    ..writeln('')
    ..writeln('uid=$uid 共拉到 $total 条可上屏的收藏，翻到第 $page 页停住。')
    ..writeln('最新一条：${latest.isEmpty ? '-' : latest}')
    ..writeln('最早一条：${earliest.isEmpty ? '-' : earliest}')
    ..writeln('停止原因：${stopReason ?? '到达 --max=$maxPage 上限，没跑完'}');
  client.close(force: true);
}

Map<String, String> _parseArgs(List<String> args) {
  final out = <String, String>{};
  for (var i = 0; i < args.length; i++) {
    final arg = args[i];
    if (!arg.startsWith('--')) continue;
    final key = arg.substring(2);
    final eq = key.indexOf('=');
    if (eq >= 0) {
      out[key.substring(0, eq)] = key.substring(eq + 1);
      continue;
    }
    if (i + 1 < args.length && !args[i + 1].startsWith('--')) {
      out[key] = args[++i];
    } else {
      out[key] = '';
    }
  }
  return out;
}

Future<String?> _resolveUid(String cookie) async {
  try {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    final request = await client.getUrl(
      Uri.parse('https://m.weibo.cn/api/config'),
    );
    request.headers
      ..set(HttpHeaders.userAgentHeader, _ua)
      ..set(HttpHeaders.cookieHeader, cookie);
    final response = await request.close();
    final body = await response.transform(utf8.decoder).join();
    client.close(force: true);
    final root = _decode(body);
    final data = root?['data'];
    if (data is Map) {
      final uid = data['uid'];
      if (uid != null && '$uid'.isNotEmpty && '$uid' != '0') return '$uid';
    }
  } on Object {
    // 拿不到就让调用方补 --uid。
  }
  return null;
}

Map<String, dynamic>? _decode(String body) {
  final text = body.trim();
  if (text.isEmpty || !text.startsWith('{')) return null;
  try {
    final decoded = jsonDecode(text);
    if (decoded is Map) {
      return {for (final e in decoded.entries) e.key.toString(): e.value};
    }
  } on Object {
    return null;
  }
  return null;
}

String? _cookieValue(String cookie, String name) {
  for (final part in cookie.split(';')) {
    final piece = part.trim();
    if (piece.toLowerCase().startsWith('${name.toLowerCase()}=')) {
      return piece.substring(name.length + 1);
    }
  }
  return null;
}

String _decodeUri(String raw) {
  try {
    return Uri.decodeComponent(raw);
  } on Object {
    return raw;
  }
}

List<dynamic> _entriesOf(Map<String, dynamic> root) {
  final data = root['data'];
  if (data is List) return data;
  if (data is Map) {
    for (final key in const ['statuses', 'list', 'favorites', 'data']) {
      final value = data[key];
      if (value is List) return value;
    }
  }
  final statuses = root['statuses'];
  if (statuses is List) return statuses;
  return const [];
}

/// 收藏条目可能直接是微博，也可能包一层 `mblog` / `status`。
String? _statusId(Map<String, dynamic> entry) {
  for (final key in const ['mblog', 'status']) {
    final inner = entry[key];
    if (inner is Map) {
      final id = inner['id'];
      if (id != null && '$id'.isNotEmpty) return '$id';
    }
  }
  final id = entry['id'];
  return id == null ? null : '$id';
}
