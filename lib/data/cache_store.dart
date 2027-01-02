/// GET 响应的磁盘缓存。
///
/// 时间线允许过期：进页面先铺上次的内容，只有下拉刷新或显式 reload 才回源。
/// 键里带会话 cookie，多账号之间不会串页。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../app_dirs.dart';

/// 超过 32 KB 的 JSON 放到后台 Isolate 解码，避免滚动续页时阻塞 UI 线程。
const _isolateDecodeThreshold = 32 * 1024;

Map<String, dynamic>? _decodeJsonMap(String raw) {
  final decoded = jsonDecode(raw);
  if (decoded is Map<String, dynamic>) return decoded;
  if (decoded is Map) {
    return {for (final e in decoded.entries) e.key.toString(): e.value};
  }
  return null;
}

class CacheStore {
  CacheStore._(this._dir);

  static CacheStore? _instance;
  static Future<CacheStore>? _pendingInstance;

  static Future<CacheStore> instance() {
    final existing = _instance;
    if (existing != null) return Future<CacheStore>.value(existing);
    return _pendingInstance ??= () async {
      final root = await appDataDir();
      final store = CacheStore._(Directory(p.join(root.path, 'http-cache')));
      await store._dir.create(recursive: true);
      _instance = store;
      return store;
    }();
  }

  final Directory _dir;
  static const _maxBytes = 16 * 1024 * 1024;
  static const _trimInterval = Duration(seconds: 30);
  static const _trimWriteStep = 10;

  int _generation = 0;
  int _tmpSeq = 0;
  int _writesSinceTrim = 0;
  DateTime _lastTrimAt = DateTime.fromMillisecondsSinceEpoch(0);
  bool _trimming = false;

  /// 缓存根目录，供图片磁盘缓存等子目录复用。
  Directory get directory => _dir;

  String key(String url, String? cookie) {
    final c = cookie ?? '';
    return sha256.convert(utf8.encode('${c.length}:$c\n$url')).toString();
  }

  Future<Map<String, dynamic>?> readAsync(String url, String? cookie) async {
    final file = File(p.join(_dir.path, '${key(url, cookie)}.json'));
    try {
      if (!await file.exists()) return null;
      final raw = await file.readAsString();
      if (raw.isEmpty) return null;
      if (raw.length > _isolateDecodeThreshold) {
        return await Isolate.run(() => _decodeJsonMap(raw));
      }
      return _decodeJsonMap(raw);
    } on Object {
      // 缓存坏了就当没有。
      return null;
    }
  }

  /// 直接把原始 JSON 响应字符串异步写盘，省掉一次完整的 UI 线程 jsonEncode。
  void writeRaw(String url, String? cookie, String raw) {
    final gen = _generation;
    final path = p.join(_dir.path, '${key(url, cookie)}.json');
    unawaited(_writeRawAsync(path, raw, gen));
  }

  Future<void> _writeRawAsync(String path, String raw, int gen) async {
    final tmp = File('$path.${++_tmpSeq}.tmp');
    try {
      if (gen != _generation) return;
      final file = File(path);
      await tmp.writeAsString(raw, flush: false);
      if (gen != _generation) {
        if (await tmp.exists()) await tmp.delete();
        return;
      }
      await tmp.rename(file.path);
      _maybeScheduleTrim();
    } on Object {
      // 磁盘写失败不影响本次请求。
      try {
        if (await tmp.exists()) await tmp.delete();
      } on Object {
        // 忽略临时文件清理失败。
      }
    }
  }

  void write(String url, String? cookie, Map<String, dynamic> json) {
    try {
      writeRaw(url, cookie, jsonEncode(json));
    } on Object {
      // 同上。
    }
  }

  void invalidate(String url, String? cookie) {
    final file = File(p.join(_dir.path, '${key(url, cookie)}.json'));
    unawaited(() async {
      try {
        if (await file.exists()) await file.delete();
      } on Object {
        // 同上。
      }
    }());
  }

  void clear() {
    _generation++;
    unawaited(() async {
      try {
        await for (final entity in _dir.list()) {
          if (entity is File) {
            try {
              await entity.delete();
            } on Object {
              // 忽略单个文件删失败。
            }
          }
        }
      } on Object {
        // 同上。
      }
    }());
  }

  void _maybeScheduleTrim() {
    if (_trimming) return;
    _writesSinceTrim++;
    final now = DateTime.now();
    if (_writesSinceTrim < _trimWriteStep &&
        now.difference(_lastTrimAt) < _trimInterval) {
      return;
    }
    _writesSinceTrim = 0;
    _lastTrimAt = now;
    _trimming = true;
    unawaited(_trimAsync());
  }

  Future<void> _trimAsync() async {
    try {
      final entries = <({File file, int size, DateTime modified})>[];
      var total = 0;
      await for (final entity in _dir.list()) {
        if (entity is! File) continue;
        try {
          final stat = await entity.stat();
          total += stat.size;
          entries.add((file: entity, size: stat.size, modified: stat.modified));
        } on Object {
          // 跳过已删除文件。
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
      // 清理失败不影响主流程。
    } finally {
      _trimming = false;
    }
  }
}
