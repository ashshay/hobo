import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../platform_support.dart';
import 'update.dart';

/// 应用内更新下载状态。
enum UpdateDownloadState {
  idle,
  downloading,
  verifying,
  ready,
  needPermission,
  failed,
  cancelled,
}

/// 调起系统安装包时的结果。
enum UpdateInstallStatus {
  launched,
  needPermission,
  failed,
}

/// Android 原生 `hobo/updater` 通道封装。
abstract final class UpdateInstaller {
  static const MethodChannel channel = MethodChannel('hobo/updater');

  /// 供单测覆盖平台门禁；运行时默认跟随 [hoboRuntimeIsAndroid]。
  static bool? debugEnabledOverride;

  static bool get isSupported => debugEnabledOverride ?? hoboRuntimeIsAndroid;

  static Future<List<String>> getSupportedAbis() async {
    if (!isSupported) return const [];
    try {
      final raw = await channel.invokeListMethod<String>('getSupportedAbis');
      return raw ?? const [];
    } on Object {
      return const [];
    }
  }

  static Future<bool> canRequestPackageInstalls() async {
    if (!isSupported) return false;
    try {
      return (await channel.invokeMethod<bool>('canRequestPackageInstalls')) ??
          false;
    } on Object {
      return false;
    }
  }

  static Future<bool> openInstallPermissionSettings() async {
    if (!isSupported) return false;
    try {
      return (await channel.invokeMethod<bool>(
            'openInstallPermissionSettings',
          )) ??
          false;
    } on Object {
      return false;
    }
  }

  static Future<UpdateInstallStatus> installApk(String path) async {
    if (!isSupported) return UpdateInstallStatus.failed;
    try {
      final result = await channel.invokeMethod<String>('installApk', {
        'path': path,
      });
      return switch (result) {
        'launched' => UpdateInstallStatus.launched,
        'need_permission' => UpdateInstallStatus.needPermission,
        _ => UpdateInstallStatus.failed,
      };
    } on Object {
      return UpdateInstallStatus.failed;
    }
  }
}

/// 解析 GitHub Release 附件的 `digest` 字段（例如 `sha256:abcdef...`）。
String parseSha256Digest(String? raw) {
  if (raw == null) return '';
  final trimmed = raw.trim().toLowerCase();
  if (trimmed.isEmpty) return '';
  final hex = trimmed.startsWith('sha256:')
      ? trimmed.substring('sha256:'.length).trim()
      : trimmed;
  return RegExp(r'^[0-9a-f]{64}$').hasMatch(hex) ? hex : '';
}

/// 从 HTTP `Content-Range`（例如 `bytes 100-199/500`）解析资源总字节数。
int parseContentRangeTotal(String? header) {
  if (header == null) return 0;
  final match = RegExp(r'/(\d+)\s*$').firstMatch(header.trim());
  if (match == null) return 0;
  return int.tryParse(match.group(1)!) ?? 0;
}

/// 清理附件文件名，避免路径穿越或非法字符；空值退回 `hobo-<version>.apk`。
String sanitizeApkFileName(String rawName, String version) {
  final base = p.basename(rawName.trim()).replaceAll(RegExp(r'[^\w.\-]'), '_');
  if (base.isNotEmpty && base.toLowerCase().endsWith('.apk') && base != '.apk') {
    return base;
  }
  final safeVer = version.trim().replaceAll(RegExp(r'[^\w.\-]'), '_');
  return 'hobo-${safeVer.isEmpty ? 'update' : safeVer}.apk';
}

/// 格式化字节数为易读文案。
String formatTransferBytes(int bytes) {
  if (bytes <= 0) return '0 B';
  if (bytes < 1024) return '$bytes B';
  final kb = bytes / 1024;
  if (kb < 1024) return '${kb.toStringAsFixed(kb >= 100 ? 0 : 1)} KB';
  final mb = kb / 1024;
  return '${mb.toStringAsFixed(mb >= 100 ? 0 : 1)} MB';
}

/// 格式化下载速率为易读文案。
String formatTransferSpeed(double bytesPerSecond) {
  if (!bytesPerSecond.isFinite || bytesPerSecond <= 1) return '';
  final rounded = bytesPerSecond.round();
  return '${formatTransferBytes(rounded)}/s';
}

/// 内建 APK 更新下载器：
/// - 支持 HTTPS 流式下载与 HTTP Range 断点续传（`.part` 暂存，完成后原子重命名）；
/// - 附件带 GitHub `digest` 时自动做 SHA-256 校验；
/// - 单例持有状态，关闭弹窗后可继续在后台下载并在设置页恢复进度或一键安装。
class UpdateDownloader extends ChangeNotifier {
  UpdateDownloader({
    Future<Directory> Function()? cacheDirProvider,
    bool allowHttpForTest = false,
  }) : _cacheDirProvider = cacheDirProvider,
       _allowHttpForTest = allowHttpForTest;

  static final UpdateDownloader instance = UpdateDownloader();

  final Future<Directory> Function()? _cacheDirProvider;
  final bool _allowHttpForTest;

  UpdateDownloadState _state = UpdateDownloadState.idle;
  UpdateInfo? _info;
  int _received = 0;
  int _total = 0;
  double _bytesPerSecond = 0;
  String? _filePath;
  String? _error;

  HttpClient? _activeClient;
  bool _cancelRequested = false;
  int _taskToken = 0;

  UpdateDownloadState get state => _state;
  UpdateInfo? get info => _info;
  int get received => _received;
  int get total => _total;
  double get bytesPerSecond => _bytesPerSecond;
  String? get filePath => _filePath;
  String? get error => _error;

  bool get isBusy =>
      _state == UpdateDownloadState.downloading ||
      _state == UpdateDownloadState.verifying;

  double? get progress {
    if (_total <= 0) return null;
    return (_received / _total).clamp(0.0, 1.0).toDouble();
  }

  Future<Directory> _updatesDir() async {
    final base = _cacheDirProvider != null
        ? await _cacheDirProvider()
        : await getTemporaryDirectory();
    final dir = Directory(p.join(base.path, 'updates'));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  bool _isAllowedUri(Uri? uri) {
    if (uri == null || uri.host.isEmpty) return false;
    final scheme = uri.scheme.toLowerCase();
    if (scheme == 'https') return true;
    return _allowHttpForTest && scheme == 'http';
  }

  /// 开始（或续传）下载指定版本的 APK。
  /// 同一版本若正在下载则保持任务不重开；若已校验落盘则直接进入 [UpdateDownloadState.ready]。
  Future<bool> start(UpdateInfo info) async {
    final url = info.downloadUrl.trim();
    final uri = Uri.tryParse(url);
    if (!_isAllowedUri(uri)) {
      _info = info;
      _state = UpdateDownloadState.failed;
      _error = url.isEmpty ? '该版本未提供 APK 安装包' : '不支持的下载地址（仅支持 HTTPS）';
      notifyListeners();
      return false;
    }

    final samePackage =
        _info?.downloadUrl == info.downloadUrl &&
        _info?.version == info.version &&
        _info?.sha256.toLowerCase() == info.sha256.toLowerCase();
    if (isBusy && samePackage) {
      return false;
    }

    if (_state == UpdateDownloadState.ready &&
        samePackage &&
        _filePath != null &&
        File(_filePath!).existsSync()) {
      return true;
    }

    // 切到新任务时先中断旧连接。
    _abortActiveClient();
    final token = ++_taskToken;
    _cancelRequested = false;
    _info = info;
    _error = null;
    _filePath = null;
    _bytesPerSecond = 0;

    final dir = await _updatesDir();
    final fileName = sanitizeApkFileName(info.fileName, info.version);
    final finalFile = File(p.join(dir.path, fileName));
    final partFile = File('${finalFile.path}.part');

    // 先检查本地是否已有完整且校验通过的缓存包。
    if (await _isCachedApkValid(finalFile, info)) {
      _received = await finalFile.length();
      _total = _received;
      _filePath = finalFile.path;
      _state = UpdateDownloadState.ready;
      notifyListeners();
      return true;
    }

    // 清理其它旧版本的安装包与临时文件，避免缓存越积越大。
    await _cleanOtherFiles(dir, keepNames: {fileName, '$fileName.part'});

    _state = UpdateDownloadState.downloading;
    _total = info.size;
    _received = await partFile.exists() ? await partFile.length() : 0;
    if (_total > 0 && _received > _total) {
      await partFile.delete();
      _received = 0;
    }
    notifyListeners();

    var retriedAfter416 = false;
    while (token == _taskToken && !_cancelRequested) {
      final client = HttpClient()
        ..connectionTimeout = const Duration(seconds: 15)
        ..autoUncompress = false
        ..userAgent = 'Hobo';
      _activeClient = client;
      IOSink? sink;
      try {
        final existingBytes = await partFile.exists() ? await partFile.length() : 0;
        final request = await client.getUrl(uri!).timeout(
          const Duration(seconds: 20),
        );
        request.followRedirects = true;
        request.maxRedirects = 8;
        request.headers.set(HttpHeaders.userAgentHeader, 'Hobo');
        request.headers.set(
          HttpHeaders.acceptHeader,
          'application/octet-stream,*/*',
        );
        if (existingBytes > 0) {
          request.headers.set(HttpHeaders.rangeHeader, 'bytes=$existingBytes-');
        }
        final response = await request.close().timeout(
          const Duration(seconds: 25),
        );
        if (token != _taskToken || _cancelRequested) {
          return false;
        }

        if (response.statusCode == HttpStatus.requestedRangeNotSatisfiable &&
            existingBytes > 0 &&
            !retriedAfter416) {
          retriedAfter416 = true;
          await response.drain<void>();
          if (await partFile.exists()) await partFile.delete();
          _received = 0;
          notifyListeners();
          continue;
        }

        final isPartial =
            response.statusCode == HttpStatus.partialContent && existingBytes > 0;
        if (!isPartial && response.statusCode != HttpStatus.ok) {
          await response.drain<void>();
          _fail(token, '下载失败（HTTP ${response.statusCode}）');
          return false;
        }

        final startOffset = isPartial ? existingBytes : 0;
        final contentLength = response.contentLength;
        final rangeTotal = isPartial
            ? parseContentRangeTotal(
                response.headers.value(HttpHeaders.contentRangeHeader),
              )
            : 0;
        final resolvedTotal = rangeTotal > 0
            ? rangeTotal
            : (contentLength > 0
                  ? startOffset + contentLength
                  : (info.size > 0 ? info.size : 0));

        _received = startOffset;
        _total = resolvedTotal;
        _bytesPerSecond = 0;
        notifyListeners();

        final activeSink = partFile.openWrite(
          mode: isPartial ? FileMode.append : FileMode.write,
        );
        sink = activeSink;
        final stopwatch = Stopwatch()..start();
        var lastNotifyMs = 0;
        var windowBytes = 0;
        var windowStartMs = 0;
        var downloadedNow = 0;

        await for (final chunk in response.timeout(
          const Duration(seconds: 30),
        )) {
          if (token != _taskToken || _cancelRequested) {
            await activeSink.close();
            sink = null;
            return false;
          }
          activeSink.add(chunk);
          downloadedNow += chunk.length;
          _received = startOffset + downloadedNow;
          windowBytes += chunk.length;
          final elapsed = stopwatch.elapsedMilliseconds;
          if (elapsed - lastNotifyMs >= 100) {
            final dtMs = elapsed - windowStartMs;
            if (dtMs >= 200) {
              final instant = windowBytes * 1000.0 / dtMs;
              _bytesPerSecond = _bytesPerSecond <= 0
                  ? instant
                  : _bytesPerSecond * 0.65 + instant * 0.35;
              windowBytes = 0;
              windowStartMs = elapsed;
            }
            lastNotifyMs = elapsed;
            notifyListeners();
          }
        }

        await activeSink.flush();
        await activeSink.close();
        sink = null;

        if (token != _taskToken || _cancelRequested) return false;

        if (contentLength > 0 && downloadedNow != contentLength) {
          _fail(token, '下载未完成，连接已中断，可点击重试继续下载');
          return false;
        }

        final expectedSha = info.sha256.trim().toLowerCase();
        if (expectedSha.isNotEmpty) {
          _state = UpdateDownloadState.verifying;
          _bytesPerSecond = 0;
          notifyListeners();
          final actualSha = await _computeSha256(partFile);
          if (token != _taskToken || _cancelRequested) return false;
          if (actualSha != expectedSha) {
            if (await partFile.exists()) await partFile.delete();
            _fail(token, '安装包校验失败（SHA-256 不匹配），请重新下载');
            return false;
          }
        }

        if (await finalFile.exists()) {
          await finalFile.delete();
        }
        await partFile.rename(finalFile.path);
        _filePath = finalFile.path;
        _received = await finalFile.length();
        _total = _received;
        _bytesPerSecond = 0;
        _state = UpdateDownloadState.ready;
        notifyListeners();
        return true;
      } on TimeoutException {
        if (token != _taskToken || _cancelRequested) return false;
        _fail(token, '下载超时，可点击重试继续下载');
        return false;
      } on SocketException {
        if (token != _taskToken || _cancelRequested) return false;
        _fail(token, '网络连接失败，请检查网络或代理后重试');
        return false;
      } on Object catch (e) {
        if (token != _taskToken || _cancelRequested) return false;
        _fail(token, '下载失败：$e');
        return false;
      } finally {
        if (sink != null) {
          try {
            await sink.close();
          } on Object {
            // 忽略关闭异常。
          }
        }
        if (identical(_activeClient, client)) _activeClient = null;
        client.close(force: true);
      }
    }
    return false;
  }

  /// 取消当前下载并清理 `.part` 临时文件。
  Future<void> cancel() async {
    _cancelRequested = true;
    _taskToken++;
    _abortActiveClient();
    final currentInfo = _info;
    _bytesPerSecond = 0;
    _error = null;
    _state = UpdateDownloadState.cancelled;
    notifyListeners();
    if (currentInfo != null) {
      try {
        final dir = await _updatesDir();
        final fileName = sanitizeApkFileName(
          currentInfo.fileName,
          currentInfo.version,
        );
        final partFile = File(p.join(dir.path, '$fileName.part'));
        if (await partFile.exists()) await partFile.delete();
      } on Object {
        // 清理失败不影响取消状态。
      }
    }
  }

  /// 调起 Android 系统安装器安装已下载好的 APK。
  Future<UpdateInstallStatus> install() async {
    final path = _filePath;
    if (path == null || path.isEmpty || !File(path).existsSync()) {
      _state = UpdateDownloadState.failed;
      _error = '安装包文件已失效，请重新下载';
      notifyListeners();
      return UpdateInstallStatus.failed;
    }
    final status = await UpdateInstaller.installApk(path);
    if (status == UpdateInstallStatus.needPermission) {
      _state = UpdateDownloadState.needPermission;
      _error = null;
      notifyListeners();
    } else if (status == UpdateInstallStatus.launched) {
      _state = UpdateDownloadState.ready;
      _error = null;
      notifyListeners();
    } else {
      _state = UpdateDownloadState.failed;
      _error = '无法调起系统安装器，请改为浏览器下载安装';
      notifyListeners();
    }
    return status;
  }

  /// 回到前台后刷新「未知来源安装权限」状态。
  Future<void> recheckInstallPermission() async {
    if (_state != UpdateDownloadState.needPermission) return;
    final granted = await UpdateInstaller.canRequestPackageInstalls();
    if (granted && _state == UpdateDownloadState.needPermission) {
      _state = UpdateDownloadState.ready;
      _error = null;
      notifyListeners();
    }
  }

  void _abortActiveClient() {
    final client = _activeClient;
    _activeClient = null;
    client?.close(force: true);
  }

  void _fail(int token, String message) {
    if (token != _taskToken) return;
    _bytesPerSecond = 0;
    _error = message;
    _state = UpdateDownloadState.failed;
    notifyListeners();
  }

  Future<bool> _isCachedApkValid(File file, UpdateInfo info) async {
    if (!await file.exists()) return false;
    final len = await file.length();
    if (len <= 0) return false;
    if (info.size > 0 && len != info.size) return false;
    final expectedSha = info.sha256.trim().toLowerCase();
    if (expectedSha.isNotEmpty) {
      final actual = await _computeSha256(file);
      if (actual != expectedSha) return false;
    }
    return true;
  }

  Future<String> _computeSha256(File file) async {
    final digest = await sha256.bind(file.openRead()).first;
    return digest.toString().toLowerCase();
  }

  Future<void> _cleanOtherFiles(
    Directory dir, {
    required Set<String> keepNames,
  }) async {
    try {
      await for (final entity in dir.list(followLinks: false)) {
        if (entity is! File) continue;
        final name = p.basename(entity.path);
        if (!keepNames.contains(name)) {
          await entity.delete();
        }
      }
    } on Object {
      // 忽略清理异常。
    }
  }
}
