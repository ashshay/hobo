import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;

import '../platform_support.dart';
import 'native_http.dart';

/// 轻量异步图片磁盘缓存：避免信息流回滑或切栏时把被内存 ImageCache 挤出的图片重新走网络下载。
///
/// 目录未初始化时（例如单测环境）自动退化为直连拉取，由测试环境的 HttpOverrides 正常接管。
abstract final class ImageDiskCache {
  static Directory? _dir;
  static const _maxBytes = 64 * 1024 * 1024;
  static const _trimWriteStep = 20;
  static const _trimInterval = Duration(seconds: 60);

  static int _generation = 0;
  static int _writesSinceTrim = 0;
  static DateTime _lastTrimAt = DateTime.fromMillisecondsSinceEpoch(0);
  static bool _trimming = false;

  static final HttpClient _client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 15)
    ..idleTimeout = const Duration(seconds: 30)
    ..maxConnectionsPerHost = 12;

  /// iOS 上图片也走 hobo/http 的系统 URLSession，与接口共用同一套网络栈。
  static Dio? _iosDio;

  static Dio _iosClient() {
    final existing = _iosDio;
    if (existing != null) return existing;
    final dio = Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 15),
        receiveTimeout: const Duration(seconds: 30),
        sendTimeout: const Duration(seconds: 30),
        followRedirects: true,
        validateStatus: (_) => true,
      ),
    );
    dio.httpClientAdapter = createHoboHttpAdapter(useIosNative: true);
    _iosDio = dio;
    return dio;
  }

  /// 同一个 URL 的在途网络请求合并，避免九宫格/头像重复发多条相同下载。
  static final Map<String, Future<Uint8List>> _inflight = {};

  static Future<void> init(Directory httpCacheRoot) async {
    final dir = Directory(p.join(httpCacheRoot.path, 'images'));
    await dir.create(recursive: true);
    _dir = dir;
  }

  static void clear() {
    _generation++;
    final dir = _dir;
    if (dir == null) return;
    unawaited(() async {
      try {
        await for (final entity in dir.list()) {
          if (entity is File) {
            try {
              await entity.delete();
            } on Object {
              // 忽略单个文件删失败。
            }
          }
        }
      } on Object {
        // 清理失败不影响主流程。
      }
    }());
  }

  static String _fileName(String url) =>
      sha256.convert(utf8.encode(url)).toString();

  /// 返回已落盘的图片缓存文件（供超长图原生分块解码器按路径切片读取）。
  static Future<File?> cachedFileOf(String url) async {
    final dir = _dir;
    if (dir == null || url.trim().isEmpty) return null;
    final file = File(p.join(dir.path, _fileName(url)));
    try {
      return await file.exists() ? file : null;
    } on Object {
      return null;
    }
  }

  static Future<Uint8List> load(
    String url, {
    Map<String, String>? headers,
    StreamController<ImageChunkEvent>? chunkEvents,
  }) async {
    final dir = _dir;
    File? cacheFile;
    if (dir != null) {
      cacheFile = File(p.join(dir.path, _fileName(url)));
      try {
        if (await cacheFile.exists()) {
          final bytes = await cacheFile.readAsBytes();
          if (bytes.isNotEmpty) return bytes;
        }
      } on Object {
        // 读缓存失败继续走网络。
      }
    }
    final existing = _inflight[url];
    if (existing != null) return existing;
    final future = _fetch(url, headers: headers, chunkEvents: chunkEvents);
    _inflight[url] = future;
    try {
      final bytes = await future;
      if (cacheFile != null && bytes.isNotEmpty) {
        _writeAsync(cacheFile, bytes, _generation);
      }
      return bytes;
    } finally {
      if (identical(_inflight[url], future)) {
        _inflight.remove(url);
      }
    }
  }

  static Future<Uint8List> _fetch(
    String url, {
    Map<String, String>? headers,
    StreamController<ImageChunkEvent>? chunkEvents,
  }) async {
    final uri = Uri.base.resolve(url);
    if (hoboIsIOS) {
      final headerMap = <String, String>{...?headers};
      final host = uri.host.toLowerCase();
      final hasReferer = headerMap.keys.any(
        (key) => key.toLowerCase() == HttpHeaders.refererHeader,
      );
      if ((host == 'sinaimg.cn' || host.endsWith('.sinaimg.cn')) &&
          !hasReferer) {
        headerMap[HttpHeaders.refererHeader] = 'https://m.weibo.cn/';
      }
      final response = await _iosClient().get<List<int>>(
        uri.toString(),
        options: Options(responseType: ResponseType.bytes, headers: headerMap),
      );
      final status = response.statusCode ?? 0;
      if (status != HttpStatus.ok) {
        throw NetworkImageLoadException(statusCode: status, uri: uri);
      }
      final data = response.data;
      final bytes = data == null
          ? Uint8List(0)
          : (data is Uint8List ? data : Uint8List.fromList(data));
      if (bytes.isEmpty) {
        throw StateError('NetworkImage is an empty file: $uri');
      }
      // 原生通道一次返回完整响应体；进度事件补在末尾，保证已加载态能正常收敛。
      if (chunkEvents != null && !chunkEvents.isClosed) {
        chunkEvents.add(
          ImageChunkEvent(
            cumulativeBytesLoaded: bytes.length,
            expectedTotalBytes: bytes.length,
          ),
        );
      }
      return bytes;
    }
    final request = await _client.getUrl(uri);
    headers?.forEach((name, value) => request.headers.set(name, value));
    final host = uri.host.toLowerCase();
    if ((host == 'sinaimg.cn' || host.endsWith('.sinaimg.cn')) &&
        request.headers.value(HttpHeaders.refererHeader) == null) {
      request.headers.set(HttpHeaders.refererHeader, 'https://m.weibo.cn/');
    }
    final response = await request.close();
    if (response.statusCode != HttpStatus.ok) {
      await response.drain<List<int>>(<int>[]);
      throw NetworkImageLoadException(
        statusCode: response.statusCode,
        uri: uri,
      );
    }
    final bytes = await consolidateHttpClientResponseBytes(
      response,
      onBytesReceived: chunkEvents == null
          ? null
          : (cumulative, total) {
              if (!chunkEvents.isClosed) {
                chunkEvents.add(
                  ImageChunkEvent(
                    cumulativeBytesLoaded: cumulative,
                    expectedTotalBytes: total,
                  ),
                );
              }
            },
    );
    if (bytes.isEmpty) {
      throw StateError('NetworkImage is an empty file: $uri');
    }
    return bytes;
  }

  static int _tmpSeq = 0;

  static Future<void> evict(String url) async {
    final dir = _dir;
    if (dir == null || url.trim().isEmpty) return;
    final file = File(p.join(dir.path, _fileName(url)));
    try {
      if (await file.exists()) await file.delete();
    } on Object {
      // 忽略删除失败。
    }
  }

  static void _writeAsync(File file, Uint8List bytes, int gen) {
    final tmp = File('${file.path}.${++_tmpSeq}.tmp');
    unawaited(() async {
      try {
        if (gen != _generation) return;
        await tmp.writeAsBytes(bytes, flush: false);
        if (gen != _generation) {
          if (await tmp.exists()) await tmp.delete();
          return;
        }
        await tmp.rename(file.path);
        _maybeScheduleTrim();
      } on Object {
        // 写缓存失败不影响显示。
        try {
          if (await tmp.exists()) await tmp.delete();
        } on Object {
          // 忽略。
        }
      }
    }());
  }

  static void _maybeScheduleTrim() {
    final dir = _dir;
    if (dir == null || _trimming) return;
    _writesSinceTrim++;
    final now = DateTime.now();
    if (_writesSinceTrim < _trimWriteStep &&
        now.difference(_lastTrimAt) < _trimInterval) {
      return;
    }
    _writesSinceTrim = 0;
    _lastTrimAt = now;
    _trimming = true;
    unawaited(_trimAsync(dir));
  }

  static Future<void> _trimAsync(Directory dir) async {
    try {
      final entries = <({File file, int size, DateTime modified})>[];
      var total = 0;
      await for (final entity in dir.list()) {
        if (entity is! File) continue;
        try {
          final stat = await entity.stat();
          total += stat.size;
          entries.add((file: entity, size: stat.size, modified: stat.modified));
        } on Object {
          // 跳过已删除项。
        }
      }
      if (total <= _maxBytes) return;
      entries.sort((a, b) => a.modified.compareTo(b.modified));
      for (final entry in entries) {
        if (total <= _maxBytes) break;
        total -= entry.size;
        try {
          await entry.file.delete();
        } on Object {
          // 忽略。
        }
      }
    } on Object {
      // 忽略清理异常。
    } finally {
      _trimming = false;
    }
  }
}

/// 带异步磁盘缓存的网络图片提供器，可无缝配合 [ResizeImage] 下采样解码。
@immutable
class HoboNetworkImage extends ImageProvider<HoboNetworkImage> {
  const HoboNetworkImage(this.url, {this.scale = 1.0, this.headers});

  final String url;
  final double scale;
  final Map<String, String>? headers;

  @override
  Future<HoboNetworkImage> obtainKey(ImageConfiguration configuration) {
    return SynchronousFuture<HoboNetworkImage>(this);
  }

  @override
  ImageStreamCompleter loadImage(
    HoboNetworkImage key,
    ImageDecoderCallback decode,
  ) {
    final chunkEvents = StreamController<ImageChunkEvent>();
    return MultiFrameImageStreamCompleter(
      codec: _loadAsync(key, chunkEvents, decode),
      chunkEvents: chunkEvents.stream,
      scale: key.scale,
      debugLabel: key.url,
      informationCollector: () => <DiagnosticsNode>[
        DiagnosticsProperty<ImageProvider>('Image provider', this),
        DiagnosticsProperty<HoboNetworkImage>('Image key', key),
      ],
    );
  }

  Future<ui.Codec> _loadAsync(
    HoboNetworkImage key,
    StreamController<ImageChunkEvent> chunkEvents,
    ImageDecoderCallback decode,
  ) async {
    try {
      final bytes = await ImageDiskCache.load(
        key.url,
        headers: key.headers,
        chunkEvents: chunkEvents,
      );
      final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
      return await decode(buffer);
    } catch (_) {
      unawaited(ImageDiskCache.evict(key.url));
      scheduleMicrotask(() {
        PaintingBinding.instance.imageCache.evict(key);
      });
      rethrow;
    } finally {
      unawaited(chunkEvents.close());
    }
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is HoboNetworkImage &&
        other.url == url &&
        other.scale == scale &&
        mapEquals(other.headers, headers);
  }

  @override
  int get hashCode => Object.hash(
    url,
    scale,
    headers == null
        ? 0
        : Object.hashAllUnordered(
            headers!.entries.map((e) => Object.hash(e.key, e.value)),
          ),
  );

  @override
  String toString() =>
      '${objectRuntimeType(this, 'HoboNetworkImage')}("$url", scale: $scale)';
}
