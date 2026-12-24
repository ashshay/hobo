/// 网络类型探测与移动网络省流策略。
///
/// Android 侧走 `hobo/network` 原生通道查询 `ConnectivityManager`；
/// 其他平台或测试环境默认按非蜂窝处理（并允许测试通过 [debugCellularOverride] 覆盖）。
library;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../platform_support.dart';
import 'settings.dart';

/// 是否在当前网络条件下启用省流模式。
bool shouldApplyDataSaver({
  required DataSaverMode mode,
  required bool isCellular,
}) => switch (mode) {
  DataSaverMode.off => false,
  DataSaverMode.cellular => isCellular,
  DataSaverMode.always => true,
};

/// 是否为 GIF / 动图 URL。
bool isGifImageUrl(String url) {
  final clean = url.trim().toLowerCase().split('?').first.split('#').first;
  return clean.endsWith('.gif');
}

/// 将微博图床大尺寸档位降级为省流缩略图（仅处理 `sinaimg.cn`）。
String pickDataSaverUrl(String url, {required bool active}) {
  if (!active) return url;
  final trimmed = url.trim();
  if (trimmed.isEmpty) return trimmed;
  final uri = Uri.tryParse(trimmed);
  final host = uri?.host.toLowerCase() ?? '';
  if (host != 'sinaimg.cn' && !host.endsWith('.sinaimg.cn')) return trimmed;
  return trimmed.replaceFirstMapped(
    RegExp(r'/(large|mw2000|mw1024|orj1080|mw690|bmiddle)/'),
    (_) => '/orj360/',
  );
}

abstract final class NetworkType {
  static const MethodChannel _channel = MethodChannel('hobo/network');

  /// 缓存的当前是否蜂窝网络状态。
  static final ValueNotifier<bool> isCellular = ValueNotifier<bool>(false);

  /// 供测试覆盖蜂窝网络判定。
  static bool? debugCellularOverride;

  static Future<bool> refresh() async {
    final override = debugCellularOverride;
    if (override != null) {
      if (isCellular.value != override) isCellular.value = override;
      return override;
    }
    if (!hoboRuntimeIsAndroid) return isCellular.value;
    try {
      final result = await _channel.invokeMethod<bool>('isCellular');
      final cellular = result ?? false;
      if (isCellular.value != cellular) isCellular.value = cellular;
      return cellular;
    } on Object {
      return isCellular.value;
    }
  }
}
