import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../platform_support.dart';

/// 调起系统原生分享面板（Android `ACTION_SEND` chooser / iOS `UIActivityViewController`）。
///
/// 文件会先写入临时目录下的 `shared/` 子目录（对应 Android `file_paths.xml` 里的
/// `<cache-path name="shared" path="shared/" />`），并惰性清理 10 分钟前的过期缓存。
abstract final class SystemShare {
  static const MethodChannel channel = MethodChannel('hobo/share');

  static bool? debugSupportedOverride;

  static bool get isSupported =>
      debugSupportedOverride ?? (hoboRuntimeIsAndroid || hoboIsIOS);

  static String sanitizeFilename(String raw) {
    final cleaned = raw.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
    return cleaned.isEmpty ? 'hobo_share.bin' : cleaned;
  }

  static Future<bool> shareText(String text, {String? subject}) async {
    final body = text.trim();
    if (body.isEmpty || !isSupported) return false;
    try {
      return await channel.invokeMethod<bool>('shareText', {
            'text': body,
            if (subject != null && subject.trim().isNotEmpty)
              'subject': subject.trim(),
          }) ??
          false;
    } on Object {
      return false;
    }
  }

  static Future<bool> shareBytes(
    Uint8List bytes, {
    required String filename,
    String mime = 'image/png',
    String? text,
  }) async {
    if (bytes.isEmpty || !isSupported) return false;
    try {
      final temp = await getTemporaryDirectory();
      final dir = Directory(p.join(temp.path, 'shared'));
      await dir.create(recursive: true);
      unawaited(_pruneOldFiles(dir));
      final safe = sanitizeFilename(filename);
      final target = File(
        p.join(dir.path, '${DateTime.now().millisecondsSinceEpoch}_$safe'),
      );
      await target.writeAsBytes(bytes, flush: true);
      return await channel.invokeMethod<bool>('shareFile', {
            'path': target.path,
            'mime': mime,
            if (text != null && text.trim().isNotEmpty) 'text': text.trim(),
          }) ??
          false;
    } on Object {
      return false;
    }
  }

  static Future<void> _pruneOldFiles(Directory dir) async {
    final cutoff = DateTime.now().subtract(const Duration(minutes: 10));
    try {
      await for (final entity in dir.list()) {
        if (entity is! File) continue;
        final stat = await entity.stat();
        if (stat.modified.isBefore(cutoff)) {
          await entity.delete();
        }
      }
    } on Object {
      // 忽略清理失败。
    }
  }
}
