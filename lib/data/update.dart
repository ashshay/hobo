/// 版本号、GitHub Release 自动检测与更新入口的唯一真源。
///
/// 冷启动在首页自动拉取 GitHub Releases（带 ETag 条件请求避免消耗匿名限流额度），
/// 发现更高版本且用户未勾选「不再提醒」时在首页弹窗提醒；点击「立即更新」直接跳转到
/// GitHub 最新 Release 页面下载安装包。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:package_info_plus/package_info_plus.dart';

import '../platform_support.dart';
import 'native_http.dart';
import 'settings.dart';
import 'update_downloader.dart';

class UpdateInfo {
  const UpdateInfo({
    required this.version,
    required this.tag,
    required this.notes,
    this.name = '',
    this.pageUrl = '',
    this.downloadUrl = '',
    this.fileName = '',
    this.sha256 = '',
    this.size = 0,
    this.prerelease = false,
    this.publishedAt = '',
  });

  final String version;
  final String tag;
  final String name;
  final String notes;

  /// GitHub Release 详情页，例如 `https://github.com/ashshay/hobo/releases/tag/v1.09.0`。
  final String pageUrl;

  /// 当前平台的安装包附件直链（Android 为 APK，iOS 为正式发布的 IPA）；
  /// 没有对应附件时为空串，仍可通过 [pageUrl] 打开 Release 页。
  final String downloadUrl;

  /// 附件文件名（例如 `hobo-2.1.0-arm64.apk`），供内建下载器保存使用。
  final String fileName;

  /// GitHub Release 附件提供的 SHA-256 摘要（小写 64 位十六进制），空串表示无摘要。
  final String sha256;
  final int size;
  final bool prerelease;
  final String publishedAt;

  /// 点击更新时跳转的目标页面：优先具体版本的 Release 页，缺失时退回 `/releases/latest`。
  String get targetReleaseUrl =>
      pageUrl.isNotEmpty ? pageUrl : Updater.latestReleasePage;

  String get sizeLabel {
    if (size <= 0) return '';
    final mb = size / (1024 * 1024);
    return '${mb.toStringAsFixed(mb >= 10 ? 0 : 1)} MB';
  }
}

/// 一次更新检查的结果。
class UpdateCheckResult {
  const UpdateCheckResult({
    required this.currentVersion,
    this.update,
    this.skipped = false,
    this.error,
  });

  final String currentVersion;
  final UpdateInfo? update;

  /// 用户之前对这个版本勾过「不再提醒」。
  final bool skipped;
  final String? error;

  bool get hasUpdate => update != null;

  /// 自动检查时是否应当弹出首页提醒窗口。
  bool get shouldPrompt => update != null && !skipped;
}

abstract final class Updater {
  /// GitHub 账号与仓库名；所有对外地址都由这两段拼出来。
  static const owner = 'ashshay';
  static const repository = 'hobo';

  /// 仓库主页，`https://github.com/ashshay/hobo`。
  static const repoUrl = 'https://github.com/$owner/$repository';

  /// GitHub Pages 站点，`https://ashshay.github.io/hobo/`。
  static const homepage = 'https://$owner.github.io/$repository/';

  /// Releases 列表，`https://github.com/ashshay/hobo/releases`。
  static const releasesPage = '$repoUrl/releases';

  /// GitHub 最新 Release 页面，`https://github.com/ashshay/hobo/releases/latest`。
  static const latestReleasePage = '$releasesPage/latest';

  /// GitHub REST 接口：拉取最近 15 条 release，自己按版本号挑出最新的正式版。
  static const releasesUrl =
      'https://api.github.com/repos/$owner/$repository/releases?per_page=15';

  /// 自动检查网络节流间隔：6 小时内优先复用本地缓存结果，避免频繁打 GitHub 接口。
  static const autoCheckInterval = Duration(hours: 6);

  /// 没有平台插件时的回退版本，与 `pubspec.yaml` 的 `version:` 保持一致。
  static const _fallbackDisplayVersion = '2.1.6';
  static const _fallbackBuildNumber = '62';
  static String _displayVersion = _fallbackDisplayVersion;
  static String _buildNumber = _fallbackBuildNumber;
  static bool _installedVersionLoaded = false;

  /// 当前安装包的版本号。`main()` 在启动前调用 [loadInstalledVersion] 填充；
  /// 未成功读取时退回与 pubspec 对齐的内置值。
  static String get displayVersion => _displayVersion;

  /// 当前安装包的构建号（Android versionCode / iOS CFBundleVersion）。
  static String get buildNumber => _buildNumber;

  /// `1.09（build 11）`
  static String get versionLabel => '$_displayVersion（build $_buildNumber）';

  /// 读取真实安装包版本。重装后 versionName / buildNumber 可能和源码默认值
  /// 不同（例如发布时用 `--build-number` 覆盖），因此显示必须以此为准。
  static Future<void> loadInstalledVersion() async {
    if (_installedVersionLoaded) return;
    try {
      final info = await PackageInfo.fromPlatform();
      final version = info.version.trim();
      final build = info.buildNumber.trim();
      if (version.isNotEmpty) _displayVersion = version;
      if (build.isNotEmpty) _buildNumber = build;
      _installedVersionLoaded = true;
    } on Object {
      // 单元测试或非平台环境下保留与 pubspec 对齐的回退值。
    }
  }

  static Future<String> currentVersion() async {
    if (!_installedVersionLoaded) await loadInstalledVersion();
    return _displayVersion;
  }

  @visibleForTesting
  static void resetInstalledVersionForTest() {
    _displayVersion = _fallbackDisplayVersion;
    _buildNumber = _fallbackBuildNumber;
    _installedVersionLoaded = false;
  }

  /// 检查是否有新版本。
  ///
  /// - [force] 为 false（启动自动检查）：遵守 `settings.autoCheckUpdate` 开关与节流间隔；
  ///   节流窗口内有缓存时直接解析缓存，这样用户上次只点「稍后」没勾「不再提醒」的话，
  ///   下次启动仍会提醒，但不会多发一次网络请求。
  /// - [force] 为 true（设置页手动点击）：无视节流直接向 GitHub 请求（带 ETag 条件头）。
  static Future<UpdateCheckResult> checkForUpdate({
    required Settings settings,
    bool force = false,
    bool includePrerelease = false,
    String? currentVersionOverride,
    int? nowMillis,
    bool? forIOS,
    List<String>? supportedAbisOverride,
  }) async {
    final current = currentVersionOverride ?? await currentVersion();
    final ios = forIOS ?? hoboIsIOS;
    final abis = ios
        ? const <String>[]
        : (supportedAbisOverride ?? await UpdateInstaller.getSupportedAbis());
    UpdateInfo? parse(String body) => parseLatest(
      body,
      current,
      includePrerelease: includePrerelease,
      forIOS: ios,
      supportedAbis: abis,
    );
    if (!force && !settings.autoCheckUpdate) {
      return UpdateCheckResult(currentVersion: current);
    }

    final now = nowMillis ?? DateTime.now().millisecondsSinceEpoch;
    final withinInterval =
        settings.updateCheckedAt > 0 &&
        now - settings.updateCheckedAt < autoCheckInterval.inMilliseconds;

    if (!force && withinInterval && settings.updateCache.isNotEmpty) {
      final info = parse(settings.updateCache);
      return UpdateCheckResult(
        currentVersion: current,
        update: info,
        skipped: info != null && settings.skippedUpdate == info.version,
      );
    }

    try {
      final response = await _fetchReleaseList(
        ifNoneMatch:
            settings.updateEtag.isNotEmpty && settings.updateCache.isNotEmpty
            ? settings.updateEtag
            : null,
      );
      if (response.statusCode == HttpStatus.notModified &&
          settings.updateCache.isNotEmpty) {
        settings.applyUpdateCheckedAt(now);
        final info = parse(settings.updateCache);
        return UpdateCheckResult(
          currentVersion: current,
          update: info,
          skipped: info != null && settings.skippedUpdate == info.version,
        );
      }
      if (response.statusCode == HttpStatus.ok) {
        settings
          ..applyUpdateCache(response.etag ?? '', response.body)
          ..applyUpdateCheckedAt(now);
        final info = parse(response.body);
        return UpdateCheckResult(
          currentVersion: current,
          update: info,
          skipped: info != null && settings.skippedUpdate == info.version,
        );
      }
      final message = _failureMessage(
        response.statusCode,
        response.rateLimitReset,
      );
      if (!force && settings.updateCache.isNotEmpty) {
        final info = parse(settings.updateCache);
        return UpdateCheckResult(
          currentVersion: current,
          update: info,
          skipped: info != null && settings.skippedUpdate == info.version,
        );
      }
      return UpdateCheckResult(currentVersion: current, error: message);
    } on Object {
      if (!force && settings.updateCache.isNotEmpty) {
        final info = parse(settings.updateCache);
        return UpdateCheckResult(
          currentVersion: current,
          update: info,
          skipped: info != null && settings.skippedUpdate == info.version,
        );
      }
      return UpdateCheckResult(
        currentVersion: current,
        error: '检查更新失败，请检查网络或直接访问 GitHub 发布页',
      );
    }
  }

  /// 直接请求 GitHub Releases，返回比 [current] 新的最高版本；失败或已是最新时返回 null。
  static Future<UpdateInfo?> latest(
    String current, {
    bool includePrerelease = false,
    bool? forIOS,
    List<String>? supportedAbisOverride,
  }) async {
    if (releasesUrl.isEmpty) return null;
    try {
      final response = await _fetchReleaseList();
      if (response.statusCode != HttpStatus.ok) return null;
      final ios = forIOS ?? hoboIsIOS;
      final abis = ios
          ? const <String>[]
          : (supportedAbisOverride ?? await UpdateInstaller.getSupportedAbis());
      return parseLatest(
        response.body,
        current,
        includePrerelease: includePrerelease,
        forIOS: ios,
        supportedAbis: abis,
      );
    } on Object {
      return null;
    }
  }

  /// 拉取 GitHub Releases JSON：
  /// - iOS 走 `hobo/http`（原生 URLSession），与接口共用系统网络栈；
  /// - 其它平台沿用 dart:io `HttpClient`，行为与改造前一致。
  static Future<_ReleaseListResponse> _fetchReleaseList({
    String? ifNoneMatch,
  }) async {
    const accept = 'application/vnd.github+json';
    if (hoboIsIOS) {
      final dio = Dio(
        BaseOptions(
          connectTimeout: const Duration(seconds: 10),
          receiveTimeout: const Duration(seconds: 15),
          sendTimeout: const Duration(seconds: 15),
          followRedirects: true,
          validateStatus: (_) => true,
          responseType: ResponseType.plain,
        ),
      );
      dio.httpClientAdapter = createHoboHttpAdapter(useIosNative: true);
      try {
        final response = await dio.get<String>(
          releasesUrl,
          options: Options(
            headers: {
              'Accept': accept,
              'User-Agent': 'Hobo',
              if (ifNoneMatch != null && ifNoneMatch.isNotEmpty)
                'If-None-Match': ifNoneMatch,
            },
          ),
        );
        return _ReleaseListResponse(
          statusCode: response.statusCode ?? 0,
          etag: response.headers.value('etag'),
          rateLimitReset: response.headers.value('x-ratelimit-reset'),
          body: response.data ?? '',
        );
      } finally {
        dio.close(force: true);
      }
    }
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10)
      ..userAgent = 'Hobo';
    try {
      final request = await client
          .getUrl(Uri.parse(releasesUrl))
          .timeout(const Duration(seconds: 12));
      request.headers.set('Accept', accept);
      request.headers.set('User-Agent', 'Hobo');
      if (ifNoneMatch != null && ifNoneMatch.isNotEmpty) {
        request.headers.set('If-None-Match', ifNoneMatch);
      }
      final response = await request.close().timeout(
        const Duration(seconds: 15),
      );
      final body = await response
          .transform(utf8.decoder)
          .join()
          .timeout(const Duration(seconds: 15));
      return _ReleaseListResponse(
        statusCode: response.statusCode,
        etag: response.headers.value('etag'),
        rateLimitReset: response.headers.value('x-ratelimit-reset'),
        body: body,
      );
    } finally {
      client.close(force: true);
    }
  }

  /// 从 GitHub Releases JSON（支持数组与单对象）挑出比 [current] 新的最高版本。
  static UpdateInfo? parseLatest(
    String body,
    String current, {
    bool includePrerelease = false,
    bool forIOS = false,
    List<String> supportedAbis = const [],
  }) {
    if (body.trim().isEmpty) return null;
    final Object? decoded;
    try {
      decoded = jsonDecode(body);
    } on Object {
      return null;
    }
    final List<dynamic> items;
    if (decoded is List) {
      items = decoded;
    } else if (decoded is Map) {
      items = [decoded];
    } else {
      return null;
    }
    final currentNorm = normalizeVersion(current);
    final baseline = currentNorm.isNotEmpty ? currentNorm : current.trim();
    UpdateInfo? best;
    for (final item in items) {
      if (item is! Map) continue;
      final info = fromRelease(
        item,
        forIOS: forIOS,
        supportedAbis: supportedAbis,
      );
      if (info == null) continue;
      if (!includePrerelease && info.prerelease) continue;
      if (compareVersions(info.version, baseline) <= 0) continue;
      if (best == null || compareVersions(info.version, best.version) > 0) {
        best = info;
      }
    }
    return best;
  }

  /// 解析单条 GitHub Release JSON；跳过草稿或无有效版本号的条目。
  static UpdateInfo? fromRelease(
    Map<dynamic, dynamic> release, {
    bool forIOS = false,
    List<String> supportedAbis = const [],
  }) {
    if (release['draft'] == true) return null;
    final tag = release['tag_name']?.toString().trim() ?? '';
    if (tag.isEmpty) return null;
    final version = normalizeVersion(tag);
    if (version.isEmpty) return null;

    var downloadUrl = '';
    var fileName = '';
    var sha256 = '';
    var size = 0;
    final assets = release['assets'];
    if (assets is List) {
      final picked = forIOS
          ? _selectFirstAssetBySuffix(assets, '.ipa')
          : selectBestApkAsset(assets, supportedAbis: supportedAbis);
      if (picked != null) {
        downloadUrl = picked['browser_download_url']?.toString().trim() ?? '';
        fileName = picked['name']?.toString().trim() ?? '';
        sha256 = parseSha256Digest(picked['digest']?.toString());
        size = int.tryParse(picked['size']?.toString() ?? '') ?? 0;
      }
    }

    final rawHtmlUrl = release['html_url']?.toString().trim() ?? '';
    final pageUrl = rawHtmlUrl.isNotEmpty
        ? rawHtmlUrl
        : '$releasesPage/tag/$tag';
    final prerelease = release['prerelease'] == true || tag.contains('-');

    return UpdateInfo(
      version: version,
      tag: tag,
      name: release['name']?.toString().trim() ?? '',
      notes: release['body']?.toString().trim() ?? '',
      pageUrl: pageUrl,
      downloadUrl: downloadUrl,
      fileName: fileName,
      sha256: sha256,
      size: size,
      prerelease: prerelease,
      publishedAt: release['published_at']?.toString() ?? '',
    );
  }

  static Map<dynamic, dynamic>? _selectFirstAssetBySuffix(
    List<dynamic> assets,
    String suffix,
  ) {
    for (final asset in assets) {
      if (asset is! Map) continue;
      final name = asset['name']?.toString().toLowerCase() ?? '';
      if (!name.endsWith(suffix)) continue;
      final url = asset['browser_download_url']?.toString().trim() ?? '';
      if (url.isNotEmpty) return asset;
    }
    return null;
  }

  /// 从多附件 Release 中按设备 ABI 挑选最合适的 APK（优先匹配 ABI，其次 universal，最后任意 APK）。
  static Map<dynamic, dynamic>? selectBestApkAsset(
    List<dynamic> assets, {
    List<String> supportedAbis = const [],
  }) {
    final candidates = <Map<dynamic, dynamic>>[
      for (final asset in assets)
        if (asset is Map &&
            (asset['name']?.toString().toLowerCase().endsWith('.apk') ??
                false) &&
            (asset['browser_download_url']?.toString().trim().isNotEmpty ??
                false))
          asset,
    ];
    if (candidates.isEmpty) return null;

    bool matchesAbi(String name, String abi) {
      final lower = name.toLowerCase();
      return switch (abi.toLowerCase()) {
        'arm64-v8a' => lower.contains('arm64') || lower.contains('aarch64'),
        'armeabi-v7a' =>
          lower.contains('armeabi-v7a') ||
              lower.contains('armv7') ||
              lower.contains('arm32'),
        'x86_64' => lower.contains('x86_64') || lower.contains('x64'),
        'x86' => lower.contains('x86') && !lower.contains('x86_64'),
        _ => lower.contains(abi.toLowerCase()),
      };
    }

    for (final abi in supportedAbis) {
      for (final asset in candidates) {
        final name = asset['name']?.toString() ?? '';
        if (matchesAbi(name, abi)) return asset;
      }
    }
    for (final asset in candidates) {
      final name = asset['name']?.toString().toLowerCase() ?? '';
      if (name.contains('universal')) return asset;
    }
    if (supportedAbis.isEmpty) {
      for (final asset in candidates) {
        if (matchesAbi(asset['name']?.toString() ?? '', 'arm64-v8a')) {
          return asset;
        }
      }
    }
    return candidates.first;
  }

  static final _versionCorePattern = RegExp(r'^\d+(\.\d+)*$');
  static final _mdHeadingPattern = RegExp(r'^#+\s*');
  static final _mdBulletPattern = RegExp(r'^[-*]\s+');

  static String normalizeVersion(String tag) {
    var value = tag.trim();
    if (value.toLowerCase().startsWith('v')) value = value.substring(1);
    final plus = value.indexOf('+');
    if (plus > 0) value = value.substring(0, plus);
    final dash = value.indexOf('-');
    if (dash > 0) {
      final core = value.substring(0, dash);
      final pre = value.substring(dash + 1).trim();
      if (!_versionCorePattern.hasMatch(core)) return '';
      return pre.isEmpty ? core : '$core-$pre';
    }
    return _versionCorePattern.hasMatch(value) ? value : '';
  }

  /// SemVer 段对段比较：核心版本缺失段按 0 算；相同核心版本时预发布号小于正式版，
  /// 预发布段按点分段逐段比（纯数字按数值比，如 `2.1.5-fix.5 < 2.1.5-fix.6 < 2.1.5`）。
  static int compareVersions(String left, String right) {
    (String core, String pre) split(String raw) {
      var v = raw.trim();
      if (v.toLowerCase().startsWith('v')) v = v.substring(1);
      final plus = v.indexOf('+');
      if (plus > 0) v = v.substring(0, plus);
      final dash = v.indexOf('-');
      if (dash > 0) return (v.substring(0, dash), v.substring(dash + 1));
      return (v, '');
    }

    final (leftCore, leftPre) = split(left);
    final (rightCore, rightPre) = split(right);
    final a = leftCore
        .split('.')
        .map((s) => int.tryParse(s.trim()) ?? 0)
        .toList();
    final b = rightCore
        .split('.')
        .map((s) => int.tryParse(s.trim()) ?? 0)
        .toList();
    final length = a.length > b.length ? a.length : b.length;
    for (var i = 0; i < length; i++) {
      final x = i < a.length ? a[i] : 0;
      final y = i < b.length ? b[i] : 0;
      if (x != y) return x.compareTo(y);
    }
    if (leftPre.isEmpty && rightPre.isEmpty) return 0;
    if (leftPre.isEmpty) return 1;
    if (rightPre.isEmpty) return -1;
    final pa = leftPre.split('.');
    final pb = rightPre.split('.');
    final preLen = pa.length < pb.length ? pa.length : pb.length;
    for (var i = 0; i < preLen; i++) {
      final na = int.tryParse(pa[i]);
      final nb = int.tryParse(pb[i]);
      final cmp = (na != null && nb != null)
          ? na.compareTo(nb)
          : pa[i].compareTo(pb[i]);
      if (cmp != 0) return cmp;
    }
    return pa.length.compareTo(pb.length);
  }

  /// 把 Release 说明整理成适合弹窗阅读的纯文本：去掉 Markdown 标记并限制行数。
  static String plainReleaseNotes(String raw, {int maxLines = 14}) {
    final lines = <String>[];
    for (final source in raw.split('\n')) {
      var line = source.trimRight();
      if (line.startsWith('#')) {
        line = line.replaceFirst(_mdHeadingPattern, '');
      }
      line = line.replaceAll('`', '').replaceAll('**', '');
      line = line.replaceFirst(_mdBulletPattern, '· ');
      if (line.trim().isEmpty) continue;
      lines.add(line);
      if (lines.length >= maxLines) break;
    }
    return lines.join('\n');
  }

  static String _failureMessage(int statusCode, String? resetHeader) {
    if (statusCode == 403 || statusCode == 429) {
      final resetAt = int.tryParse(resetHeader ?? '');
      final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      if (resetAt != null && resetAt > nowSec) {
        final minutes = ((resetAt - nowSec) / 60).ceil().clamp(1, 60);
        return 'GitHub 接口请求过于频繁，约 $minutes 分钟后再试';
      }
      return 'GitHub 接口限流，请稍后再试';
    }
    return '检查更新失败（HTTP $statusCode）';
  }
}

class _ReleaseListResponse {
  const _ReleaseListResponse({
    required this.statusCode,
    required this.body,
    this.etag,
    this.rateLimitReset,
  });

  final int statusCode;
  final String body;
  final String? etag;
  final String? rateLimitReset;
}
