import 'dart:async';

import 'package:flutter/services.dart';

import '../platform_support.dart';

/// 视频播放器竖滑/滑块可调节的系统参数类型。
enum VideoAdjustKind { brightness, volume }

/// 是否应当保持屏幕常亮：播放器已就绪、正在播放、未播完且应用位于前台。
bool shouldKeepVideoScreenOn({
  required bool hasController,
  required bool isInitialized,
  required bool isPlaying,
  required bool isCompleted,
  required bool isForeground,
}) {
  return hasController &&
      isInitialized &&
      isPlaying &&
      !isCompleted &&
      isForeground;
}

/// 根据视口高度计算滑满 0→1 所需的有效竖滑距离。
double videoAdjustTrackHeight(double viewportHeight) {
  if (viewportHeight <= 0) return 220.0;
  return (viewportHeight * 0.55).clamp(160.0, 360.0).toDouble();
}

/// 将竖向拖动位移（[deltaY]，向上为负）映射为新的 `[min, max]` 比例值。
double adjustLevelByDrag({
  required double start,
  required double deltaY,
  required double trackHeight,
  double min = 0.0,
  double max = 1.0,
}) {
  if (trackHeight <= 0) return start.clamp(min, max).toDouble();
  return (start - deltaY / trackHeight).clamp(min, max).toDouble();
}

/// 将横滑位移（[deltaX]，向右为正）映射为目标播放位置。
/// 短视频（<= [maxSpan]）拖满屏幕宽对应整段时长；长视频拖满屏幕宽最多扫过 [maxSpan]，
/// 避免轻轻一划跳过十几分钟。
Duration videoScrubTarget({
  required Duration start,
  required Duration duration,
  required double deltaX,
  required double viewportWidth,
  Duration maxSpan = const Duration(seconds: 90),
}) {
  final totalMs = duration.inMilliseconds;
  if (totalMs <= 0) return Duration.zero;
  final startMs = start.inMilliseconds.clamp(0, totalMs);
  if (viewportWidth <= 0) return Duration(milliseconds: startMs);
  final spanMs = totalMs < maxSpan.inMilliseconds
      ? totalMs
      : maxSpan.inMilliseconds;
  final deltaMs = (deltaX / viewportWidth * spanMs).round();
  return Duration(milliseconds: (startMs + deltaMs).clamp(0, totalMs));
}

/// 格式化横滑定位的秒数偏移（例如 `+12s`、`-8s`、`0s`）。
String formatSeekDelta(int deltaSeconds) {
  if (deltaSeconds > 0) return '+${deltaSeconds}s';
  return '${deltaSeconds}s';
}

/// 与 Android `MainActivity` 的 `hobo/player` 通道通信，管理播放期屏幕常亮、
/// 当前窗口亮度、系统媒体音量与画中画（PiP）。非 Android 或测试环境缺省实现时静默降级。
abstract final class VideoDeviceControl {
  static const MethodChannel channel = MethodChannel('hobo/player');

  /// 供单测覆盖原生门禁；运行时默认跟随 [hoboRuntimeIsAndroid]。
  static bool? debugEnabledOverride;

  static bool get isSupported => debugEnabledOverride ?? hoboRuntimeIsAndroid;

  static ValueChanged<bool>? _pipListener;

  static void setPipListener(ValueChanged<bool>? onChanged) {
    _pipListener = onChanged;
    if (onChanged == null) {
      channel.setMethodCallHandler(null);
      return;
    }
    channel.setMethodCallHandler((call) async {
      if (call.method == 'onPipChanged') {
        final args = call.arguments;
        final enabled = args is Map && args['enabled'] == true;
        _pipListener?.call(enabled);
      }
    });
  }

  static Future<bool> supportsPip() async {
    if (!isSupported) return false;
    try {
      return await channel.invokeMethod<bool>('supportsPip') ?? false;
    } on Object {
      return false;
    }
  }

  static Future<bool> enterPip({int width = 16, int height = 9}) async {
    if (!isSupported) return false;
    try {
      return await channel.invokeMethod<bool>('enterPip', {
            'width': width > 0 ? width : 16,
            'height': height > 0 ? height : 9,
          }) ??
          false;
    } on Object {
      return false;
    }
  }

  static Future<void> setKeepScreenOn(bool enabled) async {
    if (!isSupported) return;
    try {
      await channel.invokeMethod<void>('setKeepScreenOn', {'enabled': enabled});
    } on Object {
      // 忽略不支持的平台或通道异常，避免干扰播放。
    }
  }

  static Future<double> getBrightness({double fallback = 0.5}) async {
    if (!isSupported) return fallback;
    try {
      final value = await channel.invokeMethod<num>('getBrightness');
      if (value == null) return fallback;
      return value.toDouble().clamp(0.01, 1.0).toDouble();
    } on Object {
      return fallback;
    }
  }

  static Future<void> setBrightness(double value) async {
    if (!isSupported) return;
    final clamped = value.clamp(0.01, 1.0).toDouble();
    try {
      await channel.invokeMethod<double>('setBrightness', {'value': clamped});
    } on Object {
      // 忽略通道异常。
    }
  }

  static Future<void> resetBrightness() async {
    if (!isSupported) return;
    try {
      await channel.invokeMethod<void>('resetBrightness');
    } on Object {
      // 忽略通道异常。
    }
  }

  static Future<double> getVolume({double fallback = 0.5}) async {
    if (!isSupported) return fallback;
    try {
      final value = await channel.invokeMethod<num>('getVolume');
      if (value == null) return fallback;
      return value.toDouble().clamp(0.0, 1.0).toDouble();
    } on Object {
      return fallback;
    }
  }

  static Future<double> setVolume(double value) async {
    final clamped = value.clamp(0.0, 1.0).toDouble();
    if (!isSupported) return clamped;
    try {
      final applied = await channel.invokeMethod<num>('setVolume', {
        'value': clamped,
      });
      return applied?.toDouble().clamp(0.0, 1.0).toDouble() ?? clamped;
    } on Object {
      return clamped;
    }
  }
}
