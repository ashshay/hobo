/// 内置浏览器的外链协议分流（与 TiebaFrosted 1.4.2 的「外链协议支持」同一套）。
///
/// 微博里的分享页经常指向网盘（`bdnetdisk://`）、`intent://`、`mailto:` 等非 http
/// 协议；不拦会把整页覆盖成 `net::ERR_UNKNOWN_URL_SCHEME` 的白页。
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:hobo/data/links.dart';

void main() {
  group('协议判定', () {
    test('取 scheme：大小写归一，畸形地址返回空串', () {
      expect(urlSchemeOf('https://m.weibo.cn/a'), 'https');
      expect(urlSchemeOf('  HTTPS://X.Y/Z  '), 'https');
      expect(urlSchemeOf('bdnetdisk://pan.baidu.com/x'), 'bdnetdisk');
      expect(urlSchemeOf('mailto:a@b.c'), 'mailto');
      expect(urlSchemeOf(''), '');
      expect(urlSchemeOf('   '), '');
    });

    test('本地敏感协议拦下，网页与 data: 放行', () {
      for (final url in [
        'file:///sdcard/secret.txt',
        'content://media/external/images/1',
        'chrome://version',
      ]) {
        expect(isBlockedLocalScheme(url), isTrue, reason: url);
      }
      for (final url in [
        'https://m.weibo.cn/1',
        'about:blank',
        'data:text/html,hi',
        'blob:https://x/y',
        'javascript:void(0)',
      ]) {
        expect(isBlockedLocalScheme(url), isFalse, reason: url);
      }
    });

    test('外部 App 协议认得出来，网页协议不算', () {
      for (final url in [
        'bdnetdisk://pan.baidu.com/s/1abc',
        'intent://scan/#Intent;scheme=zxing;package=com.x;end',
        'mailto:someone@example.com',
        'tel:10086',
        'sinaweibo://wbox?x=1',
      ]) {
        expect(isExternalAppScheme(url), isTrue, reason: url);
      }
      for (final url in [
        'https://m.weibo.cn/1',
        'about:blank',
        'file:///etc/hosts',
        'content://x/y',
        '',
      ]) {
        expect(isExternalAppScheme(url), isFalse, reason: url);
      }
    });
  });

  group('导航分流', () {
    test('本地协议拦下、外部协议交出去、其余留在 WebView', () {
      expect(decideWebNavigation('file:///a'), WebNavAction.blockSilently);
      expect(
        decideWebNavigation('content://media/1'),
        WebNavAction.blockSilently,
      );
      expect(
        decideWebNavigation('bdnetdisk://pan.baidu.com/s/1abc'),
        WebNavAction.openExternalScheme,
      );
      expect(
        decideWebNavigation('mailto:a@b.c'),
        WebNavAction.openExternalScheme,
      );
      expect(
        decideWebNavigation('https://m.weibo.cn/detail/1'),
        WebNavAction.allow,
      );
      expect(decideWebNavigation('about:blank'), WebNavAction.allow);
    });
  });

  group('intent:// 回退网页', () {
    test('取出 browser_fallback_url，并解开百分号编码', () {
      const raw =
          'intent://pan.baidu.com/s/1abc#Intent;scheme=http;package=com.baidu.netdisk;'
          'S.browser_fallback_url=https%3A%2F%2Fpan.baidu.com%2Fs%2F1abc;end';
      expect(
        extractIntentFallbackUrl(raw),
        'https://pan.baidu.com/s/1abc',
      );
    });

    test('没有回退地址 / 不是 http(s) / 不是 intent 都返回 null', () {
      expect(
        extractIntentFallbackUrl(
          'intent://x#Intent;scheme=foo;package=com.x;end',
        ),
        isNull,
      );
      expect(
        extractIntentFallbackUrl(
          'intent://x#Intent;S.browser_fallback_url=ftp%3A%2F%2Fx;end',
        ),
        isNull,
      );
      expect(extractIntentFallbackUrl('https://m.weibo.cn/'), isNull);
      expect(extractIntentFallbackUrl(''), isNull);
    });
  });
}
