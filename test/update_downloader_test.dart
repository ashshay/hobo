import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hobo/data/update.dart';
import 'package:hobo/data/update_downloader.dart';
import 'package:hobo/ui/localizations.dart';
import 'package:hobo/ui/theme.dart';
import 'package:hobo/ui/widgets/update_dialog.dart';
import 'package:path/path.dart' as p;
import 'package:prism_ui/prism_ui.dart';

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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('多 ABI 附件选择与解析辅助', () {
    const assets = [
      {
        'name': 'hobo-2.1.0-universal.apk',
        'browser_download_url': 'https://example.com/universal.apk',
        'size': 60000000,
      },
      {
        'name': 'hobo-2.1.0-arm64.apk',
        'browser_download_url': 'https://example.com/arm64.apk',
        'size': 22000000,
        'digest':
            'sha256:0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef',
      },
      {
        'name': 'hobo-2.1.0-x86_64.apk',
        'browser_download_url': 'https://example.com/x64.apk',
        'size': 24000000,
      },
    ];

    test('按设备 ABI 优先选包，回退 universal', () {
      final arm64 = Updater.selectBestApkAsset(
        assets,
        supportedAbis: const ['arm64-v8a', 'armeabi-v7a'],
      );
      expect(arm64?['name'], 'hobo-2.1.0-arm64.apk');

      final x64 = Updater.selectBestApkAsset(
        assets,
        supportedAbis: const ['x86_64'],
      );
      expect(x64?['name'], 'hobo-2.1.0-x86_64.apk');

      final fallback = Updater.selectBestApkAsset(
        assets,
        supportedAbis: const ['mips'],
      );
      expect(fallback?['name'], 'hobo-2.1.0-universal.apk');
    });

    test('解析 SHA-256 digest、Content-Range、安全文件名与大小格式化', () {
      const hex =
          '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef';
      expect(parseSha256Digest('sha256:$hex'), hex);
      expect(parseSha256Digest('bad-digest'), '');
      expect(parseContentRangeTotal('bytes 100-199/500'), 500);
      expect(parseContentRangeTotal('bytes */500'), 500);
      expect(parseContentRangeTotal(null), 0);
      expect(sanitizeApkFileName('../../evil name.apk', '2.1.0'), 'evil_name.apk');
      expect(sanitizeApkFileName('', '2.1.0'), 'hobo-2.1.0.apk');
      expect(formatTransferBytes(512), '512 B');
      expect(formatTransferBytes(2048), '2.0 KB');
      expect(formatTransferBytes(12 * 1024 * 1024), '12.0 MB');
      expect(formatTransferSpeed(2 * 1024 * 1024), '2.0 MB/s');
    });
  });

  group('UpdateDownloader 流式下载、续传与 SHA-256 校验', () {
    late Directory tmp;
    late HttpServer server;
    late List<int> payload;
    late String payloadSha;
    HttpOverrides? prevHttpOverrides;
    bool supportRange = true;

    setUp(() async {
      prevHttpOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      tmp = await Directory.systemTemp.createTemp('hobo_updater_test_');
      payload = List<int>.generate(128 * 1024, (i) => i % 251);
      payloadSha = sha256.convert(payload).toString();
      supportRange = true;
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((req) async {
        if (req.uri.path == '/apk') {
          final rangeHeader = req.headers.value(HttpHeaders.rangeHeader);
          if (supportRange && rangeHeader != null) {
            final match = RegExp(r'bytes=(\d+)-').firstMatch(rangeHeader);
            if (match != null) {
              final start = int.parse(match.group(1)!);
              if (start >= payload.length) {
                req.response.statusCode = HttpStatus.requestedRangeNotSatisfiable;
                await req.response.close();
                return;
              }
              final slice = payload.sublist(start);
              req.response.statusCode = HttpStatus.partialContent;
              req.response.headers.set(
                HttpHeaders.contentRangeHeader,
                'bytes $start-${payload.length - 1}/${payload.length}',
              );
              req.response.contentLength = slice.length;
              req.response.add(slice);
              await req.response.close();
              return;
            }
          }
          req.response.statusCode = HttpStatus.ok;
          req.response.contentLength = payload.length;
          req.response.add(payload);
          await req.response.close();
          return;
        }
        req.response.statusCode = HttpStatus.notFound;
        await req.response.close();
      });
    });

    tearDown(() async {
      HttpOverrides.global = prevHttpOverrides;
      await server.close(force: true);
      if (tmp.existsSync()) await tmp.delete(recursive: true);
    });

    test('支持完整下载、SHA-256 校验与本地缓存命中', () async {
      final downloader = UpdateDownloader(
        cacheDirProvider: () async => tmp,
        allowHttpForTest: true,
      );
      final info = UpdateInfo(
        version: '2.1.0',
        tag: 'v2.1.0',
        notes: '测试',
        downloadUrl: 'http://127.0.0.1:${server.port}/apk',
        fileName: 'hobo-2.1.0.apk',
        size: payload.length,
        sha256: payloadSha,
      );
      final ok = await downloader.start(info);
      expect(ok, isTrue);
      expect(downloader.state, UpdateDownloadState.ready);
      expect(File(downloader.filePath!).readAsBytesSync(), payload);

      // 再次触发应直接复用缓存。
      final cachedOk = await downloader.start(info);
      expect(cachedOk, isTrue);
      expect(downloader.state, UpdateDownloadState.ready);
    });

    test('支持从 .part 断点续传并拒绝不匹配的 SHA-256', () async {
      final updatesDir = Directory(p.join(tmp.path, 'updates'));
      await updatesDir.create(recursive: true);
      final partFile = File(p.join(updatesDir.path, 'hobo-2.1.0.apk.part'));
      await partFile.writeAsBytes(payload.sublist(0, 32 * 1024));

      final downloader = UpdateDownloader(
        cacheDirProvider: () async => tmp,
        allowHttpForTest: true,
      );
      final ok = await downloader.start(
        UpdateInfo(
          version: '2.1.0',
          tag: 'v2.1.0',
          notes: '续传',
          downloadUrl: 'http://127.0.0.1:${server.port}/apk',
          fileName: 'hobo-2.1.0.apk',
          size: payload.length,
          sha256: payloadSha,
        ),
      );
      expect(ok, isTrue);
      expect(File(downloader.filePath!).readAsBytesSync(), payload);

      final bad = await downloader.start(
        UpdateInfo(
          version: '2.1.1',
          tag: 'v2.1.1',
          notes: '坏包',
          downloadUrl: 'http://127.0.0.1:${server.port}/apk',
          fileName: 'hobo-2.1.1.apk',
          size: payload.length,
          sha256: '0' * 64,
        ),
      );
      expect(bad, isFalse);
      expect(downloader.state, UpdateDownloadState.failed);
      expect(downloader.error, contains('SHA-256'));
    });

    test('拒绝非 HTTPS 下载地址', () async {
      final downloader = UpdateDownloader(cacheDirProvider: () async => tmp);
      final ok = await downloader.start(
        const UpdateInfo(
          version: '2.1.0',
          tag: 'v2.1.0',
          notes: '',
          downloadUrl: 'http://example.com/hobo.apk',
        ),
      );
      expect(ok, isFalse);
      expect(downloader.state, UpdateDownloadState.failed);
    });
  });

  group('UpdateInstaller 通道与下载弹窗 UI', () {
    setUp(() {
      UpdateInstaller.debugEnabledOverride = true;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(UpdateInstaller.channel, (call) async {
            return switch (call.method) {
              'getSupportedAbis' => ['arm64-v8a'],
              'canRequestPackageInstalls' => true,
              'openInstallPermissionSettings' => true,
              'installApk' => 'need_permission',
              _ => null,
            };
          });
    });

    tearDown(() {
      UpdateInstaller.debugEnabledOverride = null;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(UpdateInstaller.channel, null);
    });

    test('透传 ABI 与安装权限状态', () async {
      expect(await UpdateInstaller.getSupportedAbis(), ['arm64-v8a']);
      expect(await UpdateInstaller.canRequestPackageInstalls(), isTrue);
      expect(await UpdateInstaller.openInstallPermissionSettings(), isTrue);
      expect(
        await UpdateInstaller.installApk('/tmp/hobo.apk'),
        UpdateInstallStatus.needPermission,
      );
    });

    testWidgets('下载弹窗在失败态显示重试与浏览器下载入口', (tester) async {
      final tmp = (await tester.runAsync(
        () => Directory.systemTemp.createTemp('hobo_update_ui_'),
      ))!;
      addTearDown(() {
        if (tmp.existsSync()) tmp.deleteSync(recursive: true);
      });
      final downloader = UpdateDownloader(cacheDirProvider: () async => tmp);
      const info = UpdateInfo(
        version: '2.1.0',
        tag: 'v2.1.0',
        notes: '测试更新',
        pageUrl: 'https://github.com/ashshay/hobo/releases/tag/v2.1.0',
        downloadUrl: 'http://example.com/blocked.apk',
      );
      await tester.pumpWidget(
        _host(
          Builder(
            builder: (context) => Center(
              child: TextButton(
                onPressed: () => showUpdateDownloadDialog(
                  context,
                  info,
                  downloader: downloader,
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      expect(find.text('更新下载失败'), findsOneWidget);
      expect(find.text('浏览器下载'), findsOneWidget);
      expect(find.text('重试'), findsOneWidget);
    });
  });
}
