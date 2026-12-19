// 登录态长期保持回归测试：
// 1. 网页心跳不能只看 savedAt（会被 _T_WM / XSRF-TOKEN 这类短期 cookie 刷新）；
// 2. 刚保存的会话、后台太久回来，都应该补一次 m.weibo.cn 首页心跳；
// 3. 并发调用合并、失败不崩溃也不提前记成功时间。
import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hobo/data/api.dart';
import 'package:hobo/data/follow_tags.dart';
import 'package:hobo/data/repo.dart';
import 'package:hobo/data/settings.dart';
import 'package:hobo/data/store.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late Directory dir;
  late Store store;
  late Settings settings;
  late Repo repo;

  var calls = 0;
  String? lastUrl;
  String? lastCookie;
  Future<String> Function(String url, String? cookie) fetcher = (_, _) async =>
      '<html></html>';

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('hobo_heartbeat_');
    store = await Store.open(dir);
    SharedPreferences.setMockInitialValues({});
    settings = Settings(await SharedPreferences.getInstance());
    store.saveSession(
      'SUB=mobile-sub; SUBP=mobile-subp',
      uid: '1001',
      cookies: {
        '.weibo.cn': 'SUB=mobile-sub\nSUBP=mobile-subp',
        '.weibo.com': 'SUB=desktop-sub\nXSRF-TOKEN=xsrf',
      },
    );
    await store.flushWrites();
    calls = 0;
    lastUrl = null;
    lastCookie = null;
    fetcher = (url, cookie) async {
      calls++;
      lastUrl = url;
      lastCookie = cookie;
      return '<html></html>';
    };
    repo = Repo(
      store: store,
      settings: settings,
      followTags: FollowTags(store),
      webHeartbeatFetcher: (url, cookie) => fetcher(url, cookie),
    );
  });

  tearDown(() async {
    repo.dispose();
    await store.flushWrites();
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  test('刚保存的会话 heartbeatAt 为 0：不能因为 savedAt 新就跳过首次网页心跳', () async {
    final initial = repo.session!;
    expect(initial.savedAt, greaterThan(0));
    expect(initial.heartbeatAt, 0);

    await repo.refreshSessionIfStale(syncWebView: false);

    expect(calls, 1);
    expect(lastUrl, 'https://m.weibo.cn/');
    expect(lastCookie, contains('SUB=mobile-sub'));
    expect(repo.session!.heartbeatAt, greaterThan(0));
    await store.flushWrites();
    expect(store.session()!.heartbeatAt, repo.session!.heartbeatAt);

    // 刚心跳过，再次回到前台不再重复请求。
    await repo.refreshSessionIfStale(syncWebView: false);
    expect(calls, 1);
  });

  test('短期 cookie 滚动更新只刷新 savedAt，不会压住到期的网页心跳', () async {
    await repo.refreshSessionIfStale(syncWebView: false);
    expect(calls, 1);

    // 把「上次网页心跳」拨到 7 小时前，模拟应用在后台挂了一段时间后回来。
    final sevenHoursAgo =
        DateTime.now().millisecondsSinceEpoch - 7 * 60 * 60 * 1000;
    store.markWebHeartbeat('1001', sevenHoursAgo);
    repo.session = repo.session!.copyWith(heartbeatAt: sevenHoursAgo);
    await store.flushWrites();
    final savedBefore = store.session()!.savedAt;
    await Future<void>.delayed(const Duration(milliseconds: 10));

    // 一次普通接口响应滚动更新 _T_WM（短期 cookie），savedAt 被刷新。
    Api.cookieSink!(Uri.parse('https://m.weibo.cn/api/config'), [
      '_T_WM=999; Max-Age=14400; path=/; domain=.weibo.cn',
    ]);
    await store.flushWrites();
    final afterCookie = store.session()!;
    expect(afterCookie.cookie, contains('SUB=mobile-sub'));
    expect(afterCookie.savedAt, greaterThan(savedBefore));
    expect(afterCookie.heartbeatAt, sevenHoursAgo);

    await repo.refreshSessionIfStale(syncWebView: false);
    expect(calls, 2);
    expect(repo.session!.heartbeatAt, greaterThan(sevenHoursAgo));
  });

  test('并发的心跳调用合并成一个请求', () async {
    final gate = Completer<String>();
    fetcher = (url, cookie) {
      calls++;
      lastUrl = url;
      return gate.future;
    };

    final first = repo.refreshSessionIfStale(syncWebView: false);
    final second = repo.refreshSessionIfStale(syncWebView: false);
    await Future<void>.delayed(Duration.zero);
    expect(calls, 1);

    gate.complete('<html></html>');
    await Future.wait([first, second]);
    expect(calls, 1);
    expect(repo.session!.heartbeatAt, greaterThan(0));
  });

  test('心跳失败不抛异常、不记成功时间，并在退避窗口内不重复请求', () async {
    fetcher = (url, cookie) async {
      calls++;
      throw SocketException('offline');
    };

    await repo.refreshSessionIfStale(syncWebView: false);
    expect(calls, 1);
    expect(repo.session!.heartbeatAt, 0);
    await store.flushWrites();
    expect(store.session()!.heartbeatAt, 0);

    await repo.refreshSessionIfStale(syncWebView: false);
    expect(calls, 1);
  });

  test('心跳响应滚动下发新 SUB 时，先收下新 cookie 再记录心跳时间', () async {
    fetcher = (url, cookie) async {
      calls++;
      Api.cookieSink!(Uri.parse(url), [
        'SUB=rotated-sub; Domain=.weibo.cn; Path=/; Max-Age=31536000; HttpOnly',
        'SUBP=rotated-subp; Domain=.weibo.cn; Path=/; Max-Age=31536000',
      ]);
      return '<html></html>';
    };

    await repo.refreshSessionIfStale(syncWebView: false);
    expect(calls, 1);
    final current = repo.session!;
    expect(current.cookie, contains('SUB=rotated-sub'));
    expect(current.cookie, contains('SUBP=rotated-subp'));
    expect(current.heartbeatAt, greaterThan(0));
    await store.flushWrites();
    final saved = store.session()!;
    expect(saved.cookie, contains('SUB=rotated-sub'));
    expect(saved.heartbeatAt, current.heartbeatAt);
  });
}
