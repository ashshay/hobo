import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hobo/data/native_http.dart';
import 'package:hobo/data/settings.dart';
import 'package:hobo/data/update.dart';
import 'package:hobo/ui/localizations.dart';
import 'package:hobo/ui/theme.dart';
import 'package:hobo/ui/widgets/update_dialog.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

Widget _host(Widget child) {
  return PrismApp(
    theme: hoboTheme(brightness: Brightness.light, accentArgb: 0),
    localizationsDelegates: HoboUiLocalizations.delegates,
    supportedLocales: const [Locale('zh', 'CN')],
    locale: const Locale('zh', 'CN'),
    builder: (context, inner) => ViewScope(
      size: MediaQuery.sizeOf(context),
      isMobile: true,
      child: inner ?? const SizedBox.shrink(),
    ),
    home: child,
  );
}

String _releaseJson({required bool includeIpa}) {
  return jsonEncode([
    {
      'tag_name': 'v1.20.0',
      'prerelease': false,
      'draft': false,
      'html_url': 'https://github.com/ashshay/hobo/releases/tag/v1.20.0',
      'body': '- iOS 适配',
      'assets': [
        {
          'name': 'hobo-1.20.0-universal.apk',
          'browser_download_url': 'https://github.com/ashshay/hobo/releases/download/v1.20.0/hobo-1.20.0-universal.apk',
          'size': 23000000,
        },
        if (includeIpa)
          {
            'name': 'Hobo-1.20.0-unsigned.ipa',
            'browser_download_url': 'https://github.com/ashshay/hobo/releases/download/v1.20.0/Hobo-1.20.0-unsigned.ipa',
            'size': 12582912,
          },
      ],
    },
  ]);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final channel = HoboNativeHttpAdapter.defaultChannel;
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
    debugDefaultTargetPlatformOverride = null;
  });

  group('iOS 更新解析', () {
    test('iOS 选 IPA 附件，不拿 Android APK 当安装包', () {
      final body = _releaseJson(includeIpa: true);
      final android = Updater.parseLatest(body, '1.19.7');
      expect(android, isNotNull);
      expect(android!.downloadUrl, endsWith('.apk'));
      expect(android.sizeLabel, '22 MB');

      final ios = Updater.parseLatest(body, '1.19.7', forIOS: true);
      expect(ios, isNotNull);
      expect(ios!.downloadUrl, endsWith('.ipa'));
      expect(ios.downloadUrl, contains('Hobo-1.20.0-unsigned.ipa'));
      expect(ios.sizeLabel, '12 MB');
    });

    test('iOS 没有 IPA 附件时下载地址为空、不显示 Android 包大小', () {
      final body = _releaseJson(includeIpa: false);
      final ios = Updater.parseLatest(body, '1.19.7', forIOS: true);
      expect(ios, isNotNull);
      expect(ios!.downloadUrl, isEmpty);
      expect(ios.sizeLabel, isEmpty);
      expect(
        ios.targetReleaseUrl,
        'https://github.com/ashshay/hobo/releases/tag/v1.20.0',
      );
    });
  });

  test('iOS 检查更新走 hobo/http 原生通道并解析 IPA 安装包', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    SharedPreferences.setMockInitialValues({});
    final settings = Settings(await SharedPreferences.getInstance());
    final captured = <Map<String, dynamic>>[];
    final releaseBody = _releaseJson(includeIpa: true);
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'request');
      final args = Map<String, dynamic>.from(call.arguments as Map);
      captured.add(args);
      return <String, dynamic>{
        'statusCode': 200,
        'reasonPhrase': 'OK',
        'headers': <String, List<String>>{
          'etag': ['"etag-1"'],
          'content-type': ['application/json; charset=utf-8'],
        },
        'body': Uint8List.fromList(utf8.encode(releaseBody)),
        'isRedirect': false,
        'redirects': <Map<String, dynamic>>[],
      };
    });

    final result = await Updater.checkForUpdate(
      settings: settings,
      force: true,
      currentVersionOverride: '1.19.7',
      nowMillis: 1234567890000,
    );

    expect(result.hasUpdate, isTrue);
    expect(result.error, isNull);
    expect(result.update!.version, '1.20.0');
    expect(result.update!.downloadUrl, endsWith('.ipa'));
    expect(result.update!.sizeLabel, '12 MB');
    expect(settings.updateEtag, '"etag-1"');
    expect(settings.updateCache, isNotEmpty);
    expect(captured, hasLength(1));
    expect(captured.single['method'], 'GET');
    expect(captured.single['url'], Updater.releasesUrl);
    final headers = Map<String, dynamic>.from(
      captured.single['headers'] as Map,
    );
    expect(headers['Accept'], 'application/vnd.github+json');
    expect(headers['User-Agent'], 'Hobo');
  });

  testWidgets('iOS 更新弹窗显示「前往发布页」且不承诺应用内安装', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    try {
      const sample = UpdateInfo(
        version: '1.20.0',
        tag: 'v1.20.0',
        notes: '- iOS 适配',
        pageUrl: 'https://github.com/ashshay/hobo/releases/tag/v1.20.0',
      );
      UpdateDialogResult? result;
      await tester.pumpWidget(
        _host(
          Builder(
            builder: (context) => Center(
              child: TextButton(
                onPressed: () async {
                  result = await showUpdateDialog(
                    context,
                    sample,
                    currentVersion: '1.19.7',
                  );
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      expect(find.text('发现新版本 v1.20.0'), findsOneWidget);
      expect(find.text('前往发布页'), findsOneWidget);
      expect(find.text('立即更新'), findsNothing);
      expect(find.textContaining('iOS 版不在应用内下载安装'), findsOneWidget);

      await tester.tap(find.text('前往发布页'));
      await tester.pumpAndSettle();
      expect(result, isNotNull);
      expect(result!.update, isTrue);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}
