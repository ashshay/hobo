import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hobo/data/api.dart';
import 'package:hobo/data/cookie_vault.dart';
import 'package:hobo/data/follow_tags.dart';
import 'package:hobo/data/repo.dart';
import 'package:hobo/data/settings.dart';
import 'package:hobo/data/store.dart';
import 'package:hobo/ui/localizations.dart';
import 'package:hobo/ui/theme.dart';
import 'package:hobo/ui/widgets/captcha_dialog.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('parseVerificationRequired', () {
    test('error_type=captcha 的响应解析成需要验证并提取易盾 extra', () {
      final verify = parseVerificationRequired({
        'ok': 0,
        'msg': '本次操作存在异常，请验证后使用',
        'error_type': 'captcha',
        'errno': '105',
        'extra': 'abc123yidunid',
      });
      expect(verify, isA<VerificationRequired>());
      expect(verify, isA<ApiException>());
      expect(verify!.message, '本次操作存在异常，请验证后使用');
      expect(verify.errno, '105');
      expect(verify.captchaId, 'abc123yidunid');
      expect(verify.hasCaptchaId, isTrue);
      expect(verify.validateType, 'yidun');
    });

    test('显式下发 validate_type=geetest 与 btn.url 时完整保留', () {
      final verify = parseVerificationRequired({
        'ok': 0,
        'msg': '请完成验证',
        'error_type': 'captcha',
        'extra': 'gt_id_999',
        'validate_type': 'geetest',
        'btn': {'url': 'https://m.weibo.cn/security/verify'},
      });
      expect(verify, isNotNull);
      expect(verify!.captchaId, 'gt_id_999');
      expect(verify.validateType, 'geetest');
      expect(verify.verifyUrl, 'https://m.weibo.cn/security/verify');
    });

    test('老接口只有「请完成验证」文案也能识别', () {
      final verify = parseVerificationRequired({'ok': 0, 'msg': '请完成验证'});
      expect(verify, isNotNull);
      expect(verify!.message, '请完成验证');
      expect(verify.hasCaptchaId, isFalse);
    });

    test('普通失败不当成验证', () {
      expect(
        parseVerificationRequired({'ok': 0, 'msg': '操作频繁，请稍后再试'}),
        isNull,
      );
    });

    test('成功响应不触发验证', () {
      expect(
        parseVerificationRequired({
          'ok': 1,
          'data': {'following': true},
        }),
        isNull,
      );
    });

    test('只回 data 的成功响应不触发验证', () {
      expect(
        parseVerificationRequired({
          'data': {'following': true},
        }),
        isNull,
      );
    });

    test('error_type=captcha 即使带了 data 也要求验证', () {
      final verify = parseVerificationRequired({
        'ok': 0,
        'msg': '',
        'error_type': 'captcha',
        'data': {'url': 'https://m.weibo.cn/'},
      });
      expect(verify, isNotNull);
      expect(verify!.message, '请完成验证');
      expect(verify.verifyUrl, 'https://m.weibo.cn/');
    });
  });

  group('buildWeiboCaptchaHtml 与无参数兜底弹窗', () {
    test('生成包含官方 validate-loader 与易盾回退脚本的承载页', () {
      final html = buildWeiboCaptchaHtml(
        captchaId: 'demo_captcha_id',
        validateType: 'yidun',
        dark: true,
      );
      expect(html, contains('validate-loader.umd.cjs'));
      expect(html, contains('cstaticdun.126.net/load.min.js'));
      expect(html, contains('demo_captcha_id'));
      expect(html, contains('HoboVerify'));
      expect(html, contains('#1C1C1E'));
    });

    testWidgets('未下发 captchaId 时不再请求已废弃的图片接口，展示网页验证兜底', (tester) async {
      await tester.pumpWidget(
        PrismApp(
          theme: hoboTheme(brightness: Brightness.light, accentArgb: 0xFF007AFF),
          localizationsDelegates: HoboUiLocalizations.delegates,
          supportedLocales: const [Locale('zh', 'CN')],
          locale: const Locale('zh', 'CN'),
          builder: (context, child) => AdaptiveLayoutScope(
            layout: AdaptiveLayout.phone,
            child: ViewScope(
              size: const Size(412, 915),
              isMobile: true,
              child: child ?? const SizedBox.shrink(),
            ),
          ),
          home: Builder(
            builder: (context) => Center(
              child: TextButton(
                onPressed: () {
                  showHoboCaptchaDialog(
                    context,
                    message: '本次操作存在异常，请验证后使用',
                    fallbackUrl: 'https://m.weibo.cn/u/12345',
                  );
                },
                child: const Text('打开验证'),
              ),
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();
      await tester.tap(find.text('打开验证'));
      await tester.pumpAndSettle();

      expect(find.text('本次操作存在异常，请验证后使用'), findsOneWidget);
      expect(find.text('前往网页验证'), findsOneWidget);
      expect(find.text('验证码加载失败，请稍后再试'), findsNothing);

      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(find.text('前往网页验证'), findsNothing);
    });

    testWidgets('环境异常兜底弹窗展示报错并支持取消', (tester) async {
      bool? dialogResult;
      await tester.pumpWidget(
        PrismApp(
          theme: hoboTheme(brightness: Brightness.light, accentArgb: 0xFF007AFF),
          localizationsDelegates: HoboUiLocalizations.delegates,
          supportedLocales: const [Locale('zh', 'CN')],
          locale: const Locale('zh', 'CN'),
          builder: (context, child) => AdaptiveLayoutScope(
            layout: AdaptiveLayout.phone,
            child: ViewScope(
              size: const Size(412, 915),
              isMobile: true,
              child: child ?? const SizedBox.shrink(),
            ),
          ),
          home: Builder(
            builder: (context) => Center(
              child: TextButton(
                onPressed: () async {
                  dialogResult = await showFollowEnvironmentFallbackDialog(
                    context,
                    message: '账号使用环境异常，关注失败',
                    follow: true,
                    targetUrl: 'https://m.weibo.cn/u/1669879400',
                  );
                },
                child: const Text('触发环境异常'),
              ),
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();
      await tester.tap(find.text('触发环境异常'));
      await tester.pumpAndSettle();

      expect(find.text('无法直接关注'), findsOneWidget);
      expect(find.text('账号使用环境异常，关注失败'), findsOneWidget);
      expect(find.text('前往网页关注'), findsOneWidget);

      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(dialogResult, isFalse);
    });
  });

  group('关注环境异常解析、followcardid 与 CookieVault.merge', () {
    test('isFollowEnvironmentError 准确识别环境异常文案与错误码', () {
      expect(isFollowEnvironmentError('账号使用环境异常，关注失败'), isTrue);
      expect(isFollowEnvironmentError('关注失败', '20567'), isTrue);
      expect(isFollowEnvironmentError('操作受限', '20573'), isTrue);
      expect(isFollowEnvironmentError('HTTP 432', '432'), isTrue);
      expect(isFollowEnvironmentError('对方已将你加入黑名单', '20506'), isFalse);
      expect(isFollowEnvironmentError('关注数已达上限'), isFalse);
    });

    test('extractFollowCardId 从 toolbar_menus 提取 followcardid', () {
      final cardId = extractFollowCardId({
        'ok': 1,
        'data': {
          'userInfo': {
            'id': 1669879400,
            'toolbar_menus': [
              {
                'type': 'profile_follow',
                'params': {
                  'uid': 1669879400,
                  'extparams': {
                    'followcardid': '0001980001_1669879400_95d7bc8c',
                  },
                },
              },
            ],
          },
        },
      });
      expect(cardId, '0001980001_1669879400_95d7bc8c');
      expect(extractFollowCardId(const {'ok': 1}), isEmpty);
    });

    test('parseDesktopVerificationRequired 识别 20062 与 20067', () {
      final yidun = parseDesktopVerificationRequired({
        'ok': 0,
        'error_code': 20062,
        'captcha_id': 'pc_yd_001',
        'msg': '请完成验证',
      });
      expect(yidun, isNotNull);
      expect(yidun!.channel, VerificationChannel.desktop);
      expect(yidun.captchaId, 'pc_yd_001');
      expect(yidun.validateType, 'yidun');

      final alitest = parseDesktopVerificationRequired({
        'ok': 0,
        'error_code': 20067,
        'validate': {
          'challenge': 'ali_ch_999',
          'exception_key': 'exc_key_123',
        },
      });
      expect(alitest, isNotNull);
      expect(alitest!.channel, VerificationChannel.desktop);
      expect(alitest.captchaId, 'ali_ch_999');
      expect(alitest.extraFields, {'exception_key': 'exc_key_123'});
    });

    test('CookieVault.merge 覆盖同名键且不丢失已有域与长期凭证 ALC', () {
      final merged = CookieVault.merge(
        {
          '.weibo.cn': 'SUB=old_sub\n_T_WM=111',
          'passport.weibo.com': 'ALC=long_lived_alc',
        },
        {
          '.weibo.cn': 'SUB=new_sub\nmweibo_short_token=abc',
          '.weibo.com': 'XSRF-TOKEN=pc_tok\nWBPSESS=pc_sess',
        },
      );
      expect(
        CookieVault.cookieValue(merged, 'm.weibo.cn', 'SUB'),
        'new_sub',
      );
      expect(
        CookieVault.cookieValue(merged, 'm.weibo.cn', '_T_WM'),
        '111',
      );
      expect(
        CookieVault.cookieValue(merged, 'm.weibo.cn', 'mweibo_short_token'),
        'abc',
      );
      expect(
        CookieVault.cookieValue(merged, 'passport.weibo.com', 'ALC'),
        'long_lived_alc',
      );
      expect(
        CookieVault.cookieValue(merged, 'weibo.com', 'WBPSESS'),
        'pc_sess',
      );
    });
  });

  group('Repo.follow 双通道与 Cookie/短令牌同步', () {
    late Directory tmp;
    late Settings settings;
    late Store store;
    late FollowTags tags;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      settings = Settings(await SharedPreferences.getInstance());
      tmp = Directory.systemTemp.createTempSync('hobo_follow_fix_test_');
      store = await Store.open(tmp);
      tags = FollowTags(store);
      store.saveSession(
        'SUB=login_sub; SUBP=login_subp; XSRF-TOKEN=old_st',
        uid: '10001',
        cookies: {
          '.weibo.cn': 'SUB=login_sub\nSUBP=login_subp\nXSRF-TOKEN=old_st',
          'passport.weibo.com': 'ALC=keep_me',
        },
      );
    });

    tearDown(() async {
      await store.flushWrites();
      if (tmp.existsSync()) tmp.deleteSync(recursive: true);
    });

    test('移动端关注先刷新 config 并使用刷新后的最新 Cookie、_spr 与主页 Referer', () async {
      String? postedCookie;
      String? postedSt;
      String? postedReferer;
      Map<String, String>? postedForm;

      final repo = Repo(
        store: store,
        settings: settings,
        followTags: tags,
        configFetcher: (url, cookie) async {
          Api.cookieSink?.call(Uri.parse(url), [
            'XSRF-TOKEN=fresh_st; path=/; domain=m.weibo.cn',
            'mweibo_short_token=short_15s; Max-Age=15; path=/; domain=.weibo.cn',
          ]);
          return {
            'ok': 1,
            'data': {'login': true, 'uid': '10001', 'st': 'fresh_st'},
          };
        },
        mobileFollowPoster: (url, form, {cookie, st, referer}) async {
          postedCookie = cookie;
          postedSt = st;
          postedReferer = referer;
          postedForm = Map<String, String>.from(form);
          return {'ok': 1, 'data': {'following': true}};
        },
      );
      addTearDown(repo.dispose);

      final ok = await repo.follow('1669879400', follow: true);
      expect(ok, isTrue);
      expect(postedSt, 'fresh_st');
      expect(postedReferer, 'https://m.weibo.cn/u/1669879400');
      expect(postedCookie, contains('XSRF-TOKEN=fresh_st'));
      expect(postedCookie, contains('mweibo_short_token=short_15s'));
      expect(postedForm?['uid'], '1669879400');
      expect(postedForm?['st'], 'fresh_st');
      expect(postedForm?['_spr'], isNotEmpty);
    });

    test('移动端返回「账号使用环境异常，关注失败」时自动预热桌面端并走 weibo.com/ajax/friendships/create 成功', () async {
      final warmedUrls = <String>[];
      String? desktopUrl;
      String? desktopXsrf;
      String? desktopCookie;
      String? desktopReferer;
      Map<String, String>? desktopForm;

      final repo = Repo(
        store: store,
        settings: settings,
        followTags: tags,
        configFetcher: (url, cookie) async => {
          'ok': 1,
          'data': {'login': true, 'uid': '10001', 'st': 'm_st_1'},
        },
        mobileFollowPoster: (url, form, {cookie, st, referer}) async => {
          'ok': 0,
          'errno': '20567',
          'msg': '账号使用环境异常，关注失败',
        },
        desktopWarmFetcher: (url, cookie) async {
          warmedUrls.add(url);
          Api.cookieSink?.call(Uri.parse(url), [
            'XSRF-TOKEN=pc_xsrf_token; path=/; secure',
            'WBPSESS=pc_wbpsess_val; path=/; max-age=86400; secure; httponly',
          ]);
          return '<html>ok</html>';
        },
        desktopFollowPoster: (url, form, {cookie, xsrfToken, required referer}) async {
          desktopUrl = url;
          desktopXsrf = xsrfToken;
          desktopCookie = cookie;
          desktopReferer = referer;
          desktopForm = Map<String, String>.from(form);
          return {'ok': 1, 'data': {'following': true}};
        },
      );
      addTearDown(repo.dispose);

      final ok = await repo.follow('1669879400', follow: true);
      expect(ok, isTrue);
      expect(warmedUrls, ['https://weibo.com/u/1669879400']);
      expect(desktopUrl, 'https://weibo.com/ajax/friendships/create');
      expect(desktopXsrf, 'pc_xsrf_token');
      expect(desktopCookie, contains('WBPSESS=pc_wbpsess_val'));
      expect(desktopCookie, contains('SUB=login_sub'));
      expect(desktopReferer, 'https://weibo.com/u/1669879400');
      expect(desktopForm, {'friend_uid': '1669879400', 'page': 'profile'});
    });

    test('移动端与桌面端均报环境异常时抛出 FollowEnvironmentException', () async {
      final repo = Repo(
        store: store,
        settings: settings,
        followTags: tags,
        configFetcher: (url, cookie) async => {
          'ok': 1,
          'data': {'login': true, 'uid': '10001', 'st': 'm_st_1'},
        },
        mobileFollowPoster: (url, form, {cookie, st, referer}) async => {
          'ok': 0,
          'errno': '20567',
          'msg': '账号使用环境异常，关注失败',
        },
        desktopWarmFetcher: (url, cookie) async {
          Api.cookieSink?.call(Uri.parse(url), [
            'XSRF-TOKEN=pc_xsrf; path=/',
            'WBPSESS=pc_sess; path=/',
          ]);
          return '<html></html>';
        },
        desktopFollowPoster: (url, form, {cookie, xsrfToken, required referer}) async => {
          'ok': 0,
          'msg': '账号使用环境异常，关注失败',
        },
      );
      addTearDown(repo.dispose);

      await expectLater(
        () => repo.follow('1669879400', follow: true),
        throwsA(
          isA<FollowEnvironmentException>()
              .having((e) => e.message, 'message', '账号使用环境异常，关注失败')
              .having((e) => e.errno, 'errno', '20567'),
        ),
      );
    });

    test('桌面端回退触发 20067 验证后可带 exception_key 与 validate 重放成功', () async {
      final desktopForms = <Map<String, String>>[];
      var mobileCalls = 0;

      final repo = Repo(
        store: store,
        settings: settings,
        followTags: tags,
        configFetcher: (url, cookie) async => {
          'ok': 1,
          'data': {'login': true, 'uid': '10001', 'st': 'm_st_1'},
        },
        mobileFollowPoster: (url, form, {cookie, st, referer}) async {
          mobileCalls++;
          return {'ok': 0, 'errno': '20567', 'msg': '账号使用环境异常，关注失败'};
        },
        desktopWarmFetcher: (url, cookie) async {
          Api.cookieSink?.call(Uri.parse(url), [
            'XSRF-TOKEN=pc_xsrf; path=/',
            'WBPSESS=pc_sess; path=/',
          ]);
          return '<html></html>';
        },
        desktopFollowPoster: (url, form, {cookie, xsrfToken, required referer}) async {
          desktopForms.add(Map<String, String>.from(form));
          if (!form.containsKey('validate')) {
            throw ApiHttpException(
              400,
              jsonEncode({
                'ok': 0,
                'error_code': 20067,
                'msg': '请完成安全验证',
                'validate': {
                  'challenge': 'challenge_abc',
                  'exception_key': 'exc_789',
                },
              }),
            );
          }
          return {'ok': 1};
        },
      );
      addTearDown(repo.dispose);

      VerificationRequired? caught;
      try {
        await repo.follow('1669879400', follow: true);
      } on VerificationRequired catch (e) {
        caught = e;
      }
      expect(caught, isNotNull);
      expect(caught!.channel, VerificationChannel.desktop);
      expect(caught.captchaId, 'challenge_abc');
      expect(caught.extraFields, {'exception_key': 'exc_789'});
      expect(mobileCalls, 1);

      final ok = await repo.follow(
        '1669879400',
        follow: true,
        verification: {...caught.extraFields, 'validate': 'yd_pass_val'},
        verificationChannel: caught.channel,
      );
      expect(ok, isTrue);
      // 桌面验证重放直达桌面端，不再重复打移动端。
      expect(mobileCalls, 1);
      expect(desktopForms.last['exception_key'], 'exc_789');
      expect(desktopForms.last['validate'], 'yd_pass_val');
    });

    test('黑名单/关注上限等明确业务拒绝直接抛出，不回退桌面端', () async {
      var desktopCalls = 0;
      final repo = Repo(
        store: store,
        settings: settings,
        followTags: tags,
        configFetcher: (url, cookie) async => {
          'ok': 1,
          'data': {'login': true, 'uid': '10001', 'st': 'm_st_1'},
        },
        mobileFollowPoster: (url, form, {cookie, st, referer}) async => {
          'ok': 0,
          'errno': '20506',
          'msg': '对方将你加入黑名单，无法关注',
        },
        desktopFollowPoster: (url, form, {cookie, xsrfToken, required referer}) async {
          desktopCalls++;
          return {'ok': 1};
        },
      );
      addTearDown(repo.dispose);

      await expectLater(
        () => repo.follow('1669879400', follow: true),
        throwsA(
          isA<ApiException>().having(
            (e) => e is FollowEnvironmentException,
            'isEnv',
            isFalse,
          ),
        ),
      );
      expect(desktopCalls, 0);
    });

    test('syncCookiesFromWebView 合并 WebView 新 Cookie 并保留 ALC', () async {
      final repo = Repo(
        store: store,
        settings: settings,
        followTags: tags,
        webViewCookieReader: () async => {
          '.weibo.cn': 'SUB=web_sub\n_T_WM=999',
          '.weibo.com': 'WBPSESS=web_sess\nXSRF-TOKEN=web_xsrf',
        },
      );
      addTearDown(repo.dispose);

      await repo.syncCookiesFromWebView();
      expect(repo.session?.cookie, contains('SUB=web_sub'));
      expect(
        CookieVault.cookieValue(repo.session!.cookies, 'weibo.com', 'WBPSESS'),
        'web_sess',
      );
      expect(
        CookieVault.cookieValue(
          repo.session!.cookies,
          'passport.weibo.com',
          'ALC',
        ),
        'keep_me',
      );
    });

    test('移动端遇到 HTTP 403 CSRF 时强制刷新 config 并带最新 Cookie 重试成功', () async {
      final seenCookies = <String>[];
      final seenSts = <String>[];
      var cfgCount = 0;

      final repo = Repo(
        store: store,
        settings: settings,
        followTags: tags,
        configFetcher: (url, cookie) async {
          cfgCount++;
          final token = 'st_$cfgCount';
          Api.cookieSink?.call(Uri.parse(url), [
            'XSRF-TOKEN=$token; path=/; domain=m.weibo.cn',
            'mweibo_short_token=short_$cfgCount; Max-Age=15; path=/; domain=.weibo.cn',
          ]);
          return {
            'ok': 1,
            'data': {'login': true, 'uid': '10001', 'st': token},
          };
        },
        mobileFollowPoster: (url, form, {cookie, st, referer}) async {
          seenCookies.add(cookie ?? '');
          seenSts.add(st ?? '');
          if (seenSts.length == 1) {
            throw ApiHttpException(403, '{"ok":0,"errno":"100006","msg":"请求非法"}');
          }
          return {'ok': 1, 'data': {'following': true}};
        },
      );
      addTearDown(repo.dispose);

      final ok = await repo.follow('1669879400', follow: true);
      expect(ok, isTrue);
      expect(seenSts, ['st_1', 'st_2']);
      expect(seenCookies.first, contains('short_1'));
      expect(seenCookies.last, contains('short_2'));
      expect(seenCookies.last, contains('XSRF-TOKEN=st_2'));
    });

    test('取消关注在移动端环境异常时自动回退桌面端 /ajax/friendships/destory', () async {
      String? desktopUrl;
      Map<String, String>? desktopForm;

      final repo = Repo(
        store: store,
        settings: settings,
        followTags: tags,
        configFetcher: (url, cookie) async => {
          'ok': 1,
          'data': {'login': true, 'uid': '10001', 'st': 'm_st_1'},
        },
        mobileFollowPoster: (url, form, {cookie, st, referer}) async => {
          'ok': 0,
          'errno': '20567',
          'msg': '账号使用环境异常，操作失败',
        },
        desktopWarmFetcher: (url, cookie) async {
          Api.cookieSink?.call(Uri.parse(url), [
            'XSRF-TOKEN=pc_xsrf; path=/',
            'WBPSESS=pc_sess; path=/',
          ]);
          return '<html></html>';
        },
        desktopFollowPoster: (url, form, {cookie, xsrfToken, required referer}) async {
          desktopUrl = url;
          desktopForm = Map<String, String>.from(form);
          return {'ok': 1};
        },
      );
      addTearDown(repo.dispose);

      final ok = await repo.follow('1669879400', follow: false);
      expect(ok, isTrue);
      expect(desktopUrl, 'https://weibo.com/ajax/friendships/destory');
      expect(desktopForm, {'uid': '1669879400'});
    });
  });
}
